import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import SkyCore

/// Live tests against the real, signed-in `claude` CLI. Run with `SKY_LIVE=1 swift test --filter Live`.
private let liveEnabled = ProcessInfo.processInfo.environment["SKY_LIVE"] == "1"

private struct TurnOutcome {
    var text = ""
    var usage: BrainUsage?
    var firstDelta: Double?
    var total: Double = 0
}

private func runTurn(_ session: ClaudeSession, _ message: BrainMessage, label: String) async throws -> TurnOutcome {
    var outcome = TurnOutcome()
    let t0 = Date()
    for try await event in session.send(message) {
        switch event {
        case .textDelta(let text):
            if outcome.firstDelta == nil { outcome.firstDelta = Date().timeIntervalSince(t0) }
            outcome.text += text
        case .turnEnd(let usage):
            outcome.usage = usage
        }
    }
    outcome.total = Date().timeIntervalSince(t0)
    print(String(format: "[live] %@: first delta %.2f s, total %.2f s, cost $%.6f — %@", label,
                 outcome.firstDelta ?? -1, outcome.total, outcome.usage?.costUSD ?? 0,
                 String(outcome.text.prefix(60)).replacingOccurrences(of: "\n", with: " ")))
    return outcome
}

private func redSquareJPEG() throws -> Data {
    let width = 400, height = 300
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 120, y: 70, width: 160, height: 160))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

private func liveSession(_ prompt: String = "You are a terse assistant. Answer in as few words as possible.") -> ClaudeSession {
    ClaudeSession(config: BrainConfig(model: "haiku", systemPrompt: prompt))
}

@Suite(.enabled(if: liveEnabled), .serialized)
struct ClaudeSessionLiveTests {
    @Test func twoTurnConversationKeepsContext() async throws {
        let session = liveSession()
        let t0 = Date()
        try await session.start()
        print(String(format: "[live] start() took %.3f s", Date().timeIntervalSince(t0)))
        let first = try await runTurn(session, BrainMessage(text: "Remember this word: zeppelin. Reply only OK."), label: "turn 1 (text)")
        #expect(first.usage != nil)
        let info = try #require(session.info)
        print("[live] model=\(info.model) apiKeySource=\(info.apiKeySource)")
        #expect(info.model.contains("haiku"))
        let second = try await runTurn(session, BrainMessage(text: "Which word did I ask you to remember? Reply with the word only."), label: "turn 2 (text)")
        #expect(second.text.lowercased().contains("zeppelin"))
        #expect((second.usage?.costUSD ?? 0) > 0)
        #expect(session.imagesSent == 0)
        await session.shutdown()
    }

    @Test func imageTurnSeesTheRedSquare() async throws {
        let session = liveSession()
        try await session.start()
        let jpeg = try redSquareJPEG()
        let outcome = try await runTurn(session, BrainMessage(text: "What colour is the square in this image? One word.", imageJPEG: jpeg),
                                        label: "image turn (\(jpeg.count) B jpeg)")
        #expect(outcome.text.lowercased().contains("red"))
        #expect(session.imagesSent == 1)
        let again = try await runTurn(session, BrainMessage(text: "And the background colour? One word.", imageJPEG: jpeg), label: "image turn 2")
        #expect(again.text.lowercased().contains("white"))
        #expect(session.imagesSent == 2)
        await session.shutdown()
    }

    /// Cancelling mid-stream interrupts generation via the CLI's interrupt control request;
    /// the session stays usable and keeps its context.
    @Test func cancelMidStreamInterruptsAndSessionStaysUsable() async throws {
        let session = liveSession("You are a helpful assistant.")
        _ = try await runTurn(session, BrainMessage(text: "The secret number is 4172. Reply only OK."), label: "cancel setup")
        let pid = try #require(session.processIdentifier)

        let t0 = Date()
        var deltas = 0
        var sawEnd = false
        for try await event in session.send(BrainMessage(text: "Write a 700 word essay about the history of bridges.")) {
            if case .turnEnd = event { sawEnd = true }
            if case .textDelta = event {
                deltas += 1
                if deltas == 3 { break } // walk away mid-answer
            }
        }
        let cancelledAt = Date()
        #expect(!sawEnd)
        print(String(format: "[live] cancelled after %d deltas at %.2f s", deltas, cancelledAt.timeIntervalSince(t0)))

        // Sent immediately: waits for the interrupted turn to be closed, then runs in the same process.
        let next = try await runTurn(session, BrainMessage(text: "Do not write the essay. What is the secret number? Digits only."), label: "turn after cancel")
        print(String(format: "[live] cancel → next turn complete: %.2f s (a 700-word essay takes far longer)", Date().timeIntervalSince(cancelledAt)))
        #expect(next.text.contains("4172"))
        #expect(next.text.count < 200)
        #expect(session.processIdentifier == pid)
        #expect(kill(pid, 0) == 0)

        // Cancelling the consuming task works the same way.
        let task = Task { () -> Int in
            var count = 0
            for try await event in session.send(BrainMessage(text: "Now do write that 700 word essay.")) {
                if case .textDelta = event { count += 1 }
            }
            return count
        }
        try await Task.sleep(nanoseconds: 1_200_000_000)
        task.cancel()
        _ = await task.result
        let last = try await runTurn(session, BrainMessage(text: "Reply with just the secret number again, nothing else."), label: "turn after task cancel")
        #expect(last.text.contains("4172"))
        await session.shutdown()
    }

    @Test func shutdownLeavesNoChildProcess() async throws {
        let session = liveSession()
        try await session.start()
        _ = try await runTurn(session, BrainMessage(text: "Say hi."), label: "shutdown setup")
        let pid = try #require(session.processIdentifier)
        #expect(kill(pid, 0) == 0)
        let t0 = Date()
        await session.shutdown()
        print(String(format: "[live] shutdown took %.3f s", Date().timeIntervalSince(t0)))
        #expect(kill(pid, 0) == -1)
        #expect(errno == ESRCH)
        await #expect(throws: BrainError.self) {
            for try await _ in session.send(BrainMessage(text: "hi")) {}
        }
    }

    @Test func invalidModelSurfacesReadableError() async throws {
        let session = ClaudeSession(config: BrainConfig(model: "not-a-real-model-xyz", systemPrompt: "x"))
        do {
            for try await _ in session.send(BrainMessage(text: "hi")) {}
            Issue.record("expected an error")
        } catch let error as BrainError {
            print("[live] invalid model error: \(error.message)")
            #expect(error.message.contains("not-a-real-model-xyz"))
        }
        await session.shutdown()
    }
}
