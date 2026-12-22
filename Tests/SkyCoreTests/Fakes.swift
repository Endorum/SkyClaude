import Foundation
@testable import SkyCore

final class Locked<T>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()
    init(_ value: T) { self.value = value }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ v: T) { lock.lock(); value = v; lock.unlock() }
    @discardableResult func mutate<R>(_ f: (inout T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return f(&value) }
}

func makeObservation(bundleID: String = "com.example.app", elements: [AXElementInfo] = [],
                     secure: Bool = false, withImage: Bool = true) -> Observation {
    Observation(frame: withImage ? Frame(jpeg: Data([0xFF, 0xD8, 0xFF]), width: 1470, height: 956, timestamp: Date()) : nil,
                screenSize: Point(x: 1470, y: 956), appName: "Example", bundleID: bundleID, windowTitle: "Window",
                elements: elements, secureInputActive: secure, cursor: Point(x: 5, y: 6))
}

final class FakePerceiver: Perceiver, @unchecked Sendable {
    let observation: Locked<Observation>
    let observeCount = Locked(0)
    let changeAnswers = Locked<[Bool]>([])     // consumed per waitForChange call, then `defaultChange`
    let defaultChange = Locked(true)
    let waitForChangeCalls = Locked(0)
    let failObserve = Locked(false)
    init(_ obs: Observation = makeObservation()) { observation = Locked(obs) }
    func observe(includeImage: Bool) async throws -> Observation {
        if failObserve.get() { throw ActionError("capture down") }
        observeCount.mutate { $0 += 1 }
        return observation.get()
    }
    func waitForSettle(quiet: Double, timeout: Double) async {}
    func waitForChange(timeout: Double) async -> Bool {
        waitForChangeCalls.mutate { $0 += 1 }
        let fallback = defaultChange.get()
        return changeAnswers.mutate { $0.isEmpty ? fallback : $0.removeFirst() }
    }
}

final class FakeActuator: Actuator, @unchecked Sendable {
    let performed = Locked<[Command]>([])
    let failOn = Locked<Command?>(nil)
    let releases = Locked(0)
    func perform(_ command: Command) async throws {
        if let f = failOn.get(), f == command { throw ActionError("boom") }
        performed.mutate { $0.append(command) }
    }
    func releaseAll() async { releases.mutate { $0 += 1 } }
}

/// Replays scripted replies, one per `send`. Each reply is streamed in small chunks.
final class ScriptedBrain: Brain, @unchecked Sendable {
    let replies: Locked<[String]>
    let received = Locked<[BrainMessage]>([])
    let failSends = Locked(0)                 // number of upcoming sends that throw
    let hang = Locked(false)                  // never finish the stream (until cancelled)
    let started = Locked(0)
    let shutdowns = Locked(0)
    let chunk: Int
    init(_ replies: [String], chunk: Int = 7) { self.replies = Locked(replies); self.chunk = chunk }
    func start() async throws { started.mutate { $0 += 1 } }
    func send(_ message: BrainMessage) -> AsyncThrowingStream<BrainEvent, Error> {
        received.mutate { $0.append(message) }
        let fail = failSends.mutate { n -> Bool in if n > 0 { n -= 1; return true }; return false }
        let reply = replies.mutate { $0.isEmpty ? "look" : $0.removeFirst() }
        let hang = self.hang.get()
        let size = chunk
        return AsyncThrowingStream { continuation in
            let task = Task {
                if fail { continuation.finish(throwing: BrainError("network down")); return }
                if hang {
                    while !Task.isCancelled { try? await Task.sleep(nanoseconds: 5_000_000) }
                    continuation.finish(throwing: CancellationError()); return
                }
                var rest = Substring(reply)
                while !rest.isEmpty {
                    let piece = rest.prefix(size)
                    continuation.yield(.textDelta(String(piece)))
                    rest = rest.dropFirst(piece.count)
                }
                continuation.yield(.turnEnd(BrainUsage(inputTokens: 10, outputTokens: 5, costUSD: 0.001)))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    func shutdown() async { shutdowns.mutate { $0 += 1 } }
}

final class FakeUI: AgentUI, @unchecked Sendable {
    let phases = Locked<[AgentPhase]>([])
    let overlays = Locked<[Command]>([])
    let said = Locked<[String]>([])
    let confirms = Locked<[String]>([])
    let asks = Locked<[String]>([])
    let acted = Locked<[Point?]>([])
    let confirmAnswer = Locked(true)
    let askAnswer = Locked<String?>(nil)
    func phaseChanged(_ phase: AgentPhase) async { phases.mutate { $0.append(phase) } }
    func overlay(_ command: Command) async { overlays.mutate { $0.append(command) } }
    func willAct(_ command: Command, at point: Point?) async { acted.mutate { $0.append(point) } }
    func say(_ text: String) async { said.mutate { $0.append(text) } }
    func confirm(_ question: String) async -> Bool { confirms.mutate { $0.append(question) }; return confirmAnswer.get() }
    func ask(_ question: String) async -> String? { asks.mutate { $0.append(question) }; return askAnswer.get() }
}

final class FakeActivity: UserActivitySource, @unchecked Sendable {
    /// Values returned by successive calls; the last one repeats.
    let answers: Locked<[Double]>
    let synthetic = Locked(0)
    init(_ answers: [Double]) { self.answers = Locked(answers) }
    func secondsSinceUserInput() -> Double { answers.mutate { $0.count > 1 ? $0.removeFirst() : ($0.first ?? 999) } }
    func noteSyntheticInput() { synthetic.mutate { $0 += 1 } }
    let forgotten = Locked(0)
    func forgetUserInput() { forgotten.mutate { $0 += 1 }; answers.set([999]) }
}

/// Bundles the fakes and builds an AgentLoop around them.
final class Rig: @unchecked Sendable {
    let perceiver: FakePerceiver
    let actuator = FakeActuator()
    let ui = FakeUI()
    let brains = Locked<[ScriptedBrain]>([])
    let events = Locked<[AgentEvent]>([])
    var activity: FakeActivity?
    var config = AgentConfig()
    private let scripts: Locked<[[String]]>

    /// `scripts`: replies for the first brain, the second brain (after rollover/failure), …
    init(_ scripts: [String]..., observation: Observation = makeObservation()) {
        self.scripts = Locked(scripts)
        self.perceiver = FakePerceiver(observation)
        config.actionSettleTimeout = 0; config.turnSettleTimeout = 0; config.minFocusGap = 0
        config.userQuietSeconds = 0.05; config.guideWaitSeconds = 0.2
    }

    func loop() -> AgentLoop {
        AgentLoop(perceiver: perceiver, actuator: actuator, makeBrain: { [self] _ in
            let script = scripts.mutate { $0.isEmpty ? [] : $0.removeFirst() }
            let b = ScriptedBrain(script)
            brains.mutate { $0.append(b) }
            return b
        }, ui: ui, activity: activity, config: config, onEvent: { [events] e in events.mutate { $0.append(e) } })
    }

    func run(_ request: TaskRequest = TaskRequest(prompt: "do the thing")) async -> TaskResult {
        await loop().run(request, id: "t1")
    }

    var outcomes: [String] {
        events.get().compactMap { if case .command(let raw, let outcome) = $0 { return "\(raw) -> \(outcome)" }; return nil }
    }
    func message(_ brain: Int, _ index: Int) -> String { brains.get()[brain].received.get()[index].text }
}

/// Polls a condition for up to a second (for effects that happen off the hot path).
func eventually(_ condition: @Sendable () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return condition()
}
