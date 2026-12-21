import Foundation
import SkyCore

/// Receives every AgentEvent on the agent's thread: writes the trace and forwards to IPC subscribers.
final class EventSink: @unchecked Sendable {
    private let lock = NSLock()
    private let trace: TraceWriter?
    private var subscribers: [IPCServer.Emit]
    private var modelText = ""

    init(trace: TraceWriter?, subscriber: IPCServer.Emit?) {
        self.trace = trace
        self.subscribers = subscriber.map { [$0] } ?? []
    }

    func handle(_ event: AgentEvent) {
        lock.lock()
        let targets = subscribers
        writeTrace(event)
        lock.unlock()
        for emit in targets { emit(event) }
    }

    /// UI-side facts that are not agent events (what the user answered, what was said aloud).
    func note(_ kind: String, _ fields: [String: String]) {
        trace?.log(kind, fields)
    }

    private func writeTrace(_ event: AgentEvent) {
        guard let trace else { return }
        switch event {
        case let .taskStarted(id, request):
            trace.log("task", ["id": id, "prompt": request.prompt, "mode": request.mode.rawValue, "model": request.model,
                               "confirm": request.confirmPolicy.rawValue, "maxTurns": String(request.maxTurns),
                               "maxSeconds": String(request.maxSeconds),
                               "protected": request.protectedBundleIDs.joined(separator: ",")])
        case let .turnStarted(turn):
            modelText = ""
            trace.log("turn", ["turn": String(turn)])
        case let .observed(turn, observation, message):
            if let jpeg = observation.frame?.jpeg { trace.saveFrame(jpeg, turn: turn) }
            trace.log("observed", ["turn": String(turn), "app": observation.appName, "bundleID": observation.bundleID,
                                   "window": observation.windowTitle, "elements": String(observation.elements.count),
                                   "frame": observation.frame == nil ? "" : String(format: "frames/turn-%03d.jpg", turn),
                                   "message": message])
        case let .modelText(text):
            modelText += text                                  // logged once per turn, not once per token
        case let .command(raw, outcome):
            trace.log("command", ["raw": raw, "outcome": outcome])
        case .userInterrupted:
            trace.log("userInterrupted", [:])
        case let .turnEnded(turn, seconds, usage):
            trace.log("model", ["turn": String(turn), "text": modelText])
            modelText = ""
            trace.log("turnEnd", ["turn": String(turn), "seconds": String(format: "%.3f", seconds),
                                  "inputTokens": String(usage.inputTokens), "outputTokens": String(usage.outputTokens),
                                  "cacheReadTokens": String(usage.cacheReadTokens), "costUSD": String(usage.costUSD)])
        case let .taskEnded(result):
            trace.log("result", ["status": result.status.rawValue, "summary": result.summary, "turns": String(result.turns),
                                 "actions": String(result.actions), "seconds": String(format: "%.3f", result.seconds),
                                 "costUSD": String(result.usage.costUSD)])
        }
    }
}

/// Keeps one pre-warmed Claude session: started while the launcher is open so the first turn does not pay for
/// process launch. Handed to the agent loop if its configuration matches; discarded otherwise or after a minute.
final class BrainPool: @unchecked Sendable {
    private let lock = NSLock()
    private var warm: (config: BrainConfig, brain: ClaudeSession, since: Date)?
    private var generation = 0
    static let maxAge: TimeInterval = 60

    func prewarm(_ config: BrainConfig) {
        lock.lock()
        if let w = warm, w.config == config, Date().timeIntervalSince(w.since) < Self.maxAge { lock.unlock(); return }
        let old = warm?.brain
        let session = ClaudeSession(config: config)
        warm = (config, session, Date())
        generation += 1
        let mine = generation
        lock.unlock()
        Task.detached { [weak self] in
            await old?.shutdown()
            do { try await session.start() } catch {
                Log.warn("pre-warm failed: \(error)")
                self?.drop(session)
                return
            }
            try? await Task.sleep(nanoseconds: UInt64(Self.maxAge * 1_000_000_000))
            self?.expire(generation: mine)
        }
    }

    /// The warm session if it was started for exactly this configuration.
    func take(_ config: BrainConfig) -> Brain? {
        lock.lock()
        let w = warm
        warm = nil
        lock.unlock()
        guard let w else { return nil }
        if w.config == config, Date().timeIntervalSince(w.since) < Self.maxAge { return w.brain }
        Task.detached { await w.brain.shutdown() }
        return nil
    }

    func discard() {
        lock.lock()
        let old = warm?.brain
        warm = nil
        lock.unlock()
        if let old { Task.detached { await old.shutdown() } }
    }

    private func drop(_ session: ClaudeSession) {
        lock.lock()
        if warm?.brain === session { warm = nil }
        lock.unlock()
    }

    private func expire(generation: Int) {
        lock.lock()
        guard self.generation == generation, let old = warm?.brain else { lock.unlock(); return }
        warm = nil
        lock.unlock()
        Task.detached { await old.shutdown() }
    }
}
