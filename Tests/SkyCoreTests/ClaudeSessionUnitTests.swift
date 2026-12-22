import Foundation
import Testing
@testable import SkyCore

@Test func lineSplitterHandlesPartialAndMultipleLines() {
    var s = LineSplitter()
    #expect(s.append(Data("abc".utf8)).isEmpty)
    #expect(s.append(Data("def\ngh".utf8)) == [Data("abcdef".utf8)])
    #expect(s.append(Data("i\n\njk\n".utf8)) == [Data("ghi".utf8), Data(), Data("jk".utf8)])
    #expect(s.append(Data()).isEmpty)
    #expect(s.pendingByteCount == 0)
}

@Test func lineSplitterHandlesVeryLargeLineInSmallChunks() {
    var s = LineSplitter()
    let big = Data(repeating: UInt8(ascii: "x"), count: 3_000_000)
    var out: [Data] = []
    var offset = 0
    while offset < big.count {
        let end = min(offset + 65_536, big.count)
        out += s.append(big.subdata(in: offset..<end))
        offset = end
    }
    #expect(out.isEmpty)
    out += s.append(Data("\ntail".utf8))
    #expect(out.count == 1)
    #expect(out.first == big)
    #expect(s.pendingByteCount == 4)
}

@Test func encodesUserLineWithTextBeforeImage() throws {
    let line = ClaudeSession.encodeUserLine(BrainMessage(text: "what \"colour\"?\nline2", imageJPEG: Data([0xFF, 0xD8, 0xFF])))
    #expect(line.last == UInt8(ascii: "\n"))
    #expect(line.dropLast().allSatisfy { $0 != UInt8(ascii: "\n") })
    let obj = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
    #expect(obj["type"] as? String == "user")
    let message = try #require(obj["message"] as? [String: Any])
    #expect(message["role"] as? String == "user")
    let content = try #require(message["content"] as? [[String: Any]])
    #expect(content.count == 2)
    #expect(content[0]["type"] as? String == "text")
    #expect(content[0]["text"] as? String == "what \"colour\"?\nline2")
    #expect(content[1]["type"] as? String == "image")
    let source = try #require(content[1]["source"] as? [String: Any])
    #expect(source["type"] as? String == "base64")
    #expect(source["media_type"] as? String == "image/jpeg")
    #expect(source["data"] as? String == "/9j/")

    let textOnly = ClaudeSession.encodeUserLine(BrainMessage(text: "hi"))
    let obj2 = try #require(try JSONSerialization.jsonObject(with: textOnly) as? [String: Any])
    #expect(((obj2["message"] as? [String: Any])?["content"] as? [[String: Any]])?.count == 1)
}

@Test func childEnvironmentDropsNestedSessionVariables() {
    let env = ClaudeSession.childEnvironment(from: ["PATH": "/bin", "CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli", "HOME": "/h"])
    #expect(env == ["PATH": "/bin", "HOME": "/h"])
}

@Test func argumentsMatchTheProvenInvocation() {
    let args = ClaudeSession.arguments(for: BrainConfig(model: "haiku", systemPrompt: "SP", effort: "low"))
    #expect(args == ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
                     "--include-partial-messages", "--verbose", "--model", "haiku", "--safe-mode",
                     "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence",
                     "--tools", "", "--system-prompt", "SP", "--effort", "low"])
    #expect(!ClaudeSession.arguments(for: BrainConfig(model: "haiku", systemPrompt: "SP")).contains("--effort"))
}

@Test func resolvesBinaryInDocumentedOrder() throws {
    let all: Set<String> = ["/cfg/claude", "/env/claude", "/p2/claude", "/h/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
    let env = ["SKYCLAUDE_CLAUDE_PATH": "/env/claude", "PATH": "/p1:/p2"]
    func resolve(_ configured: String?, _ env: [String: String], _ present: Set<String>) throws -> String {
        try ClaudeSession.resolveClaudePath(configured: configured, environment: env, home: "/h") { present.contains($0) }
    }
    #expect(try resolve("/cfg/claude", env, all) == "/cfg/claude")
    #expect(try resolve(nil, env, all) == "/env/claude")
    #expect(try resolve(nil, ["PATH": "/p1:/p2"], all) == "/p2/claude")
    #expect(try resolve(nil, ["PATH": "/p1"], all) == "/h/.local/bin/claude")
    #expect(try resolve(nil, [:], ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"]) == "/opt/homebrew/bin/claude")
    #expect(try resolve(nil, [:], ["/usr/local/bin/claude"]) == "/usr/local/bin/claude")
    #expect(throws: BrainError.self) { try resolve(nil, ["PATH": "/p1"], []) }
    // an explicitly configured path that does not exist is an error, not a silent fallback
    #expect(throws: BrainError.self) { try resolve("/missing/claude", env, all) }
}

@Test func missingBinaryFailsStartAndSend() async {
    let session = ClaudeSession(config: BrainConfig(model: "haiku", systemPrompt: "x", claudePath: "/nonexistent/claude"))
    await #expect(throws: BrainError.self) { try await session.start() }
    await #expect(throws: BrainError.self) {
        for try await _ in session.send(BrainMessage(text: "hi")) {}
    }
    await session.shutdown()
}

/// A fake `claude` (shell script) lets us exercise process handling without the network.
private func fakeCLI(_ body: String) throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skyclaude-fake-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let path = dir.appendingPathComponent("claude").path
    try ("#!/bin/sh\n" + body + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    return path
}

private func collect(_ stream: AsyncThrowingStream<BrainEvent, Error>) async throws -> [BrainEvent] {
    var events: [BrainEvent] = []
    for try await e in stream { events.append(e) }
    return events
}

@Test func processDyingMidTurnThrowsWithStderrTail() async throws {
    let path = try fakeCLI("""
    read line
    echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"partial"}}}'
    echo "kaboom: something broke" >&2
    exit 3
    """)
    let session = ClaudeSession(config: BrainConfig(model: "haiku", systemPrompt: "x", claudePath: path))
    var got: [BrainEvent] = []
    do {
        for try await e in session.send(BrainMessage(text: "hi")) { got.append(e) }
        Issue.record("stream finished without throwing")
    } catch let error as BrainError {
        #expect(error.message.contains("kaboom: something broke"))
        #expect(error.message.contains("3"))
    }
    #expect(got == [.textDelta("partial")])
    // the session is dead now
    await #expect(throws: BrainError.self) { _ = try await collect(session.send(BrainMessage(text: "again"))) }
    await session.shutdown()
}

@Test func fakeTurnsStreamAndSecondConcurrentSendThrows() async throws {
    // Replies to each stdin line after a short delay; cumulative cost grows by 1 per turn.
    let path = try fakeCLI("""
    n=0
    while read line; do
      n=$((n+1))
      echo '{"type":"system","subtype":"init","model":"fake-model","apiKeySource":"none"}'
      sleep 0.3
      echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"a"}}}'
      echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"b"}}}'
      echo '{"type":"result","is_error":false,"total_cost_usd":'$n',"usage":{"input_tokens":1,"output_tokens":2,"cache_read_input_tokens":3,"cache_creation_input_tokens":4}}'
    done
    """)
    let session = ClaudeSession(config: BrainConfig(model: "haiku", systemPrompt: "x", claudePath: path))
    try await session.start()
    try await session.start() // idempotent
    #expect(session.info == nil)
    #expect(session.imagesSent == 0)

    let first = session.send(BrainMessage(text: "one", imageJPEG: Data([1, 2, 3])))
    try await Task.sleep(nanoseconds: 100_000_000)
    await #expect(throws: BrainError.self) { _ = try await collect(session.send(BrainMessage(text: "concurrent"))) }
    let usage = BrainUsage(inputTokens: 1, outputTokens: 2, cacheReadTokens: 3, cacheWriteTokens: 4, costUSD: 1)
    #expect(try await collect(first) == [.textDelta("a"), .textDelta("b"), .turnEnd(usage)])
    #expect(session.info?.model == "fake-model")
    #expect(session.info?.apiKeySource == "none")
    #expect(session.imagesSent == 1)

    // second turn: cost is the delta, not the cumulative 2
    #expect(try await collect(session.send(BrainMessage(text: "two"))).last == .turnEnd(usage))
    #expect(session.imagesSent == 1)

    let pid = try #require(session.processIdentifier)
    #expect(kill(pid, 0) == 0)
    await session.shutdown()
    #expect(kill(pid, 0) == -1)
    await #expect(throws: BrainError.self) { _ = try await collect(session.send(BrainMessage(text: "after shutdown"))) }
    await session.shutdown() // idempotent
}

@Test func shutdownKillsProcessThatIgnoresSIGTERM() async throws {
    let path = try fakeCLI("""
    trap '' TERM
    while true; do sleep 0.2; done
    """)
    let session = ClaudeSession(config: BrainConfig(model: "haiku", systemPrompt: "x", claudePath: path))
    try await session.start()
    let pid = try #require(session.processIdentifier)
    try await Task.sleep(nanoseconds: 300_000_000) // let the shell install its trap
    let t0 = Date()
    await session.shutdown()
    let elapsed = Date().timeIntervalSince(t0)
    #expect(kill(pid, 0) == -1)
    #expect(elapsed >= 0.9 && elapsed < 8)   // generous upper bound: the machine may be busy
}

@Test func unresponsiveInterruptKillsSessionAndLaterSendsThrowInterrupted() async throws {
    // Never answers the interrupt control request and never finishes the turn.
    let path = try fakeCLI("""
    read line
    echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"x"}}}'
    while true; do sleep 0.2; done
    """)
    let session = ClaudeSession(config: BrainConfig(model: "haiku", systemPrompt: "x", claudePath: path))
    session.interruptGraceSeconds = 0.3
    for try await _ in session.send(BrainMessage(text: "hi")) { break } // consumer walks away mid-turn
    let pid = try #require(session.processIdentifier)
    do {
        _ = try await collect(session.send(BrainMessage(text: "next")))
        Issue.record("expected session interrupted")
    } catch let error as BrainError {
        #expect(error.message.contains("session interrupted"))
    }
    try await Task.sleep(nanoseconds: 1_500_000_000)
    #expect(kill(pid, 0) == -1)
    await session.shutdown()
}

@Test func deinitTerminatesTheProcess() async throws {
    let path = try fakeCLI("while read line; do :; done")
    var session: ClaudeSession? = ClaudeSession(config: BrainConfig(model: "haiku", systemPrompt: "x", claudePath: path))
    try await session!.start()
    let pid = try #require(session!.processIdentifier)
    #expect(kill(pid, 0) == 0)
    session = nil
    var gone = false
    for _ in 0..<40 where !gone {
        try await Task.sleep(nanoseconds: 50_000_000)
        gone = kill(pid, 0) == -1
    }
    #expect(gone)
}

@Test func childEnvironmentDropsAPIKeysUnlessOptedInAndKeepsSignInSelectors() {
    let base = ["PATH": "/bin", "ANTHROPIC_API_KEY": "k", "ANTHROPIC_BASE_URL": "u", "CLAUDE_CONFIG_DIR": "/c",
                "CLAUDE_CODE_OAUTH_TOKEN": "t", "CLAUDECODE": "1"]
    let env = ClaudeSession.childEnvironment(from: base)
    #expect(env == ["PATH": "/bin", "CLAUDE_CONFIG_DIR": "/c", "CLAUDE_CODE_OAUTH_TOKEN": "t"])
    var opted = base; opted["SKYCLAUDE_ALLOW_API_KEY"] = "1"
    #expect(ClaudeSession.childEnvironment(from: opted)["ANTHROPIC_API_KEY"] == "k")
}
