import Foundation

public struct AgentConfig: Sendable {
    /// After each executed action: wait until the screen is quiet for this long (bounded by the timeout).
    public var actionSettleQuiet: Double = 0.08
    public var actionSettleTimeout: Double = 0.35
    /// Minimum pause after a click, key press or element action before the next command runs.
    public var minFocusGap: Double = 0.18
    /// Between turns, before the next frame is taken.
    public var turnSettleQuiet: Double = 0.15
    public var turnSettleTimeout: Double = 1.5
    /// Physical input newer than this aborts the running batch.
    public var userActiveWindow: Double = 0.35
    /// The loop resumes once the user has been quiet for this long.
    public var userQuietSeconds: Double = 1.5
    /// Estimated context size at which the conversation is rolled over into a fresh session.
    public var contextTokenBudget: Int = 90_000
    /// Number of earlier commands replayed as text after a rollover.
    public var historyOnRollover: Int = 40
    /// Consecutive turns without any effect before the task fails.
    public var maxStallTurns: Int = 3
    /// Guide mode: how long to wait for the user to perform a step.
    public var guideWaitSeconds: Double = 45
    /// Guide mode: the user's step counts as finished once their input has paused this long.
    public var guideUserPause: Double = 0.9
    /// Consecutive brain failures tolerated before the task fails.
    public var maxBrainFailures: Int = 2
    /// Silence limits for a model reply: before its first token, and between tokens.
    public var firstTokenTimeout: Double = 25
    public var tokenGapTimeout: Double = 15
    /// Current frontmost app / secure input, re-read before every action. nil = use the turn's observation.
    public var liveState: (@Sendable () -> LiveState)?
    /// Live accessibility hit-test for a screen point (what a click there would reach). nil = not available.
    public var hitTest: (@Sendable (Point) -> HitInfo?)?
    /// Physical input within this time after the user answered a confirm/ask prompt is not treated as a takeover.
    public var promptGrace: Double = 0.4
    public init() {}
}

/// The perceive → think → act loop.
public final class AgentLoop: @unchecked Sendable {
    private let perceiver: Perceiver
    private let actuator: Actuator
    private let makeBrain: @Sendable (BrainConfig) -> Brain
    private let ui: AgentUI
    private let activity: UserActivitySource?
    private let safety: SafetyPolicy
    private let config: AgentConfig
    private let onEvent: @Sendable (AgentEvent) -> Void
    private let memory: MemoryStore?
    private let search: FileSearcher?

    private let lock = NSLock()
    private var stopRequested = false
    private var runningTask: Task<TaskResult, Never>?
    private var promptAnsweredAt = Date.distantPast      // touched only from the loop's task
    private var taskID = ""                               // touched only from the loop's task

    public init(perceiver: Perceiver, actuator: Actuator, makeBrain: @escaping @Sendable (BrainConfig) -> Brain,
                ui: AgentUI, activity: UserActivitySource? = nil, safety: SafetyPolicy = SafetyPolicy(),
                config: AgentConfig = AgentConfig(), memory: MemoryStore? = nil, search: FileSearcher? = nil,
                onEvent: @escaping @Sendable (AgentEvent) -> Void = { _ in }) {
        self.perceiver = perceiver; self.actuator = actuator; self.makeBrain = makeBrain; self.ui = ui
        self.activity = activity; self.safety = safety; self.config = config; self.onEvent = onEvent
        self.memory = memory; self.search = search
    }

    /// Runs one task to completion. Call `stop()` from anywhere to end it early.
    public func run(_ request: TaskRequest, id: String = UUID().uuidString) async -> TaskResult {
        let task = Task { await self.loop(request, id: id) }
        if register(task) { task.cancel() }
        return await task.value
    }

    /// Remembers the running task; returns true if a stop was already requested.
    private func register(_ task: Task<TaskResult, Never>) -> Bool {
        lock.lock(); defer { lock.unlock() }
        runningTask = task
        return stopRequested
    }

    public func stop() {
        lock.lock(); stopRequested = true; let task = runningTask; lock.unlock()
        task?.cancel()
    }

    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopRequested }

    // MARK: - Loop

    private enum TurnEnd { case look, done(String), fail(String), needsInput(String) }

    private struct TurnState {
        var results: [Prompts.CommandOutcome] = []
        var aborted = false
        var end: TurnEnd?
        var confirmed = false
        var actions = 0
        var effects = 0          // overlays, say, confirm, ask, waits
        var notes: [String] = []
    }

    private func loop(_ request: TaskRequest, id: String) async -> TaskResult {
        let started = Date()
        var usage = BrainUsage()
        var turns = 0, actions = 0
        var log: [Prompts.CommandOutcome] = []
        var results: [Prompts.CommandOutcome] = []
        var notes: [String] = []
        var brain: Brain?
        var contextTokens = 0
        var needTask = true
        var stall = 0, guideIdle = 0, brainFailures = 0
        var final: (TaskStatus, String)?

        taskID = id
        onEvent(.taskStarted(id: id, request: request))

        while final == nil {
            if isStopped { final = (.stopped, "Stopped by the user."); break }
            if turns >= request.maxTurns { final = (.failed, "Reached the limit of \(request.maxTurns) turns before finishing."); break }
            if Date().timeIntervalSince(started) > request.maxSeconds {
                final = (.failed, "Reached the time limit of \(Int(request.maxSeconds)) s before finishing."); break
            }

            if brain == nil || contextTokens > config.contextTokenBudget {
                if let old = brain { retire(old) }
                let fresh = makeBrain(BrainConfig(model: request.model, systemPrompt: Prompts.system(mode: request.mode)))
                do { try await fresh.start() } catch {
                    final = (.failed, "Could not start Claude: \(error)"); break
                }
                brain = fresh; contextTokens = 0; needTask = true
            }
            guard let activeBrain = brain else { break }

            await ui.phaseChanged(.thinking)
            let obs: Observation
            do { obs = try await perceiver.observe(includeImage: true) } catch {
                final = (.failed, "Could not capture the screen: \(error)"); break
            }

            turns += 1
            onEvent(.turnStarted(turn: turns))
            let text = Prompts.turnMessage(task: needTask ? request.prompt : nil,
                                           history: needTask ? Array(log.suffix(config.historyOnRollover)) : [],
                                           results: needTask ? [] : results, notes: notes, observation: obs,
                                           context: needTask ? Prompts.contextLine() : nil,
                                           memory: needTask ? memory?.relevant(to: request.prompt) : nil)
            needTask = false
            notes = []
            onEvent(.observed(turn: turns, observation: obs, message: text))
            contextTokens += Prompts.estimateTokens(text: text, frame: obs.frame)

            let turnStarted = Date()
            var turn = TurnState()
            var turnUsage = BrainUsage()
            let parser = StreamingLineParser()
            do {
                let reply = withStallWatchdog(activeBrain.send(BrainMessage(text: text, imageJPEG: obs.frame?.jpeg)),
                                              firstTimeout: config.firstTokenTimeout, gapTimeout: config.tokenGapTimeout)
                for try await event in reply {
                    switch event {
                    case .textDelta(let s):
                        onEvent(.modelText(s))
                        contextTokens += s.utf8.count / 3
                        for line in parser.feed(s) { await handle(line, request: request, obs: obs, turn: &turn) }
                    case .turnEnd(let u):
                        turnUsage = u
                        for line in parser.finish() { await handle(line, request: request, obs: obs, turn: &turn) }
                    }
                    if isStopped { break }
                }
                brainFailures = 0
            } catch {
                if isStopped { final = (.stopped, "Stopped by the user."); }
                else {
                    brainFailures += 1
                    retire(activeBrain)
                    brain = nil
                    if brainFailures >= config.maxBrainFailures {
                        final = (.failed, "Claude stopped responding: \(error)")
                    } else {
                        notes.append("Your previous reply was cut off by a connection error; continue from the current screenshot.")
                    }
                }
            }

            usage.add(turnUsage)
            actions += turn.actions
            log.append(contentsOf: turn.results)
            results = turn.results
            notes.append(contentsOf: turn.notes)
            onEvent(.turnEnded(turn: turns, seconds: Date().timeIntervalSince(turnStarted), usage: turnUsage))
            if final != nil { break }
            if isStopped { final = (.stopped, "Stopped by the user."); break }

            switch turn.end {
            case .done(let s): final = (.done, s)
            case .fail(let s): final = (.failed, s.isEmpty ? "The task could not be completed." : s)
            case .needsInput(let q): final = (.needsInput, q)
            case .look, .none: break
            }
            if final != nil { break }

            if turn.actions == 0 && turn.effects == 0 { stall += 1 } else { stall = 0 }
            if stall >= config.maxStallTurns {
                final = (.failed, "No progress: \(stall) replies in a row without any action."); break
            }

            if request.mode == .guide {
                await ui.phaseChanged(.waitingForUser)
                if await waitForUserStep() {
                    guideIdle = 0
                } else {
                    guideIdle += 1
                    if guideIdle >= 2 { final = (.stopped, "Guide ended: no activity."); break }
                    notes.append("Nothing changed on screen for \(Int(config.guideWaitSeconds)) s; the user has not performed the step yet.")
                }
                await perceiver.waitForSettle(quiet: 0.4, timeout: 3)
            } else {
                await perceiver.waitForSettle(quiet: config.turnSettleQuiet, timeout: config.turnSettleTimeout)
            }
        }

        if let b = brain { retire(b) }
        await actuator.releaseAll()
        if request.mode == .guide { await ui.overlay(.clear) }
        let (status, summary) = final ?? (.failed, "Ended unexpectedly.")
        let result = TaskResult(id: id, status: status, summary: summary, turns: turns, actions: actions,
                                seconds: Date().timeIntervalSince(started), usage: usage)
        onEvent(.taskEnded(result))
        await ui.phaseChanged(.finished)
        return result
    }

    /// Shuts a session down off the hot path (the CLI needs up to a second to exit).
    private func retire(_ brain: Brain) {
        Task.detached { await brain.shutdown() }
    }

    // MARK: - Lines

    private func record(_ raw: String, _ outcome: String, _ turn: inout TurnState) {
        turn.results.append(.init(raw: raw, outcome: outcome))
        onEvent(.command(raw: raw, outcome: outcome))
    }

    private func handle(_ line: ParsedLine, request: TaskRequest, obs: Observation, turn: inout TurnState) async {
        let raw = line.raw
        if turn.end != nil { return }                       // anything after look/done/fail/ask is dropped
        if turn.aborted || isStopped {
            if case .success(.look) = line.result { return }     // nothing to report for a dropped `look`
            record(raw, "skipped: not executed", &turn); return
        }

        let command: Command
        switch line.result {
        case .failure(let e):
            if e.message.hasPrefix("unknown command") {
                record(raw, "ignored: not a command", &turn)            // stray prose does not abort the batch
            } else {
                record(raw, "error: \(e.message)", &turn); turn.aborted = true
            }
            return
        case .success(let c):
            switch resolveByTitle(c, expected: line.expectedTitle, obs: obs) {
            case .success(let resolved): command = resolved
            case .failure(let e): record(raw, "error: \(e.message)", &turn); turn.aborted = true; return
            }
        }

        switch command {
        case .look:
            turn.end = .look
        case .done(let s):
            if turn.actions > 0 {
                record(raw, "deferred: check the next screenshot first", &turn)
                turn.notes.append("You wrote done in the same reply as actions. Verify on this screenshot that the task is complete; if it is, reply with done only.")
                turn.end = .look
            } else {
                turn.end = .done(s)
            }
        case .fail(let s):
            turn.end = .fail(s)
        case .ask(let q):
            guard request.confirmPolicy == .ask else {       // unattended run: nobody is there to answer
                turn.end = .needsInput(q); return
            }
            await ui.phaseChanged(.waitingForUser)
            let answer = await ui.ask(q)
            await afterPrompt()
            if let answer, !answer.isEmpty {
                record(raw, "answered: \(Prompts.truncate(answer, 200))", &turn)
                turn.notes.append("USER ANSWER to \(Prompts.quote(q)): \(answer)")
                turn.effects += 1
                turn.end = .look
            } else {
                turn.end = .needsInput(q)
            }
        case .say(let t):
            await ui.say(t); record(raw, "ok", &turn); turn.effects += 1
        case .confirm(let q):
            turn.effects += 1
            let answer = await resolveConfirm(q, request: request)
            if answer.yes {
                turn.confirmed = true
                record(raw, "approved by the user" + remarkSuffix(answer), &turn)
            } else {
                record(raw, "denied by the user" + remarkSuffix(answer), &turn); turn.aborted = true
                turn.notes.append(answer.remark == nil
                    ? "The user did not approve that step. Do not perform it; ask what to do instead or stop."
                    : "The user did not approve that step and said: \(Prompts.quote(answer.remark!)). Act on that.")
            }
        case .yesNo(let q):
            // A question about a candidate ("Is this the right address?"). Not an approval for anything irreversible.
            guard request.confirmPolicy == .ask else { turn.end = .needsInput(q); return }
            await ui.phaseChanged(.waitingForUser)
            let answer = await ui.yesNo(q, irreversible: false)
            await afterPrompt()
            turn.effects += 1
            if answer.yes {
                record(raw, "answered: yes" + remarkSuffix(answer), &turn)
            } else {
                record(raw, "answered: no" + remarkSuffix(answer), &turn); turn.aborted = true
                turn.notes.append(answer.remark == nil
                    ? "The user said no. If you have no other candidate, ask for the right one."
                    : "The user said no and added: \(Prompts.quote(answer.remark!)). Use that.")
            }
        case .circle, .highlight, .arrow, .label, .clear:
            await ui.overlay(command); record(raw, "ok", &turn); turn.effects += 1
        case .remember(let fact):
            guard let memory else { record(raw, "error: long-term memory is not available in this run", &turn); return }
            do {
                let saved = try memory.remember(fact, source: taskID)
                record(raw, saved.isNew ? "ok: saved as [\(saved.entry.id)]" : "ok: updated [\(saved.entry.id)]", &turn)
                turn.effects += 1
            } catch {
                record(raw, "error: \(error)", &turn)          // not fatal for the batch
            }
        case .forget(let key):
            guard let memory else { record(raw, "error: long-term memory is not available in this run", &turn); return }
            let removed = memory.forget(key)
            record(raw, removed.isEmpty ? "error: no memory entry matches \(Prompts.quote(key))"
                                        : "ok: removed " + removed.map { "[\($0.id)]" }.joined(separator: " "), &turn)
            turn.effects += 1
        case .find(let query):
            guard let search else { record(raw, "error: file search is not available in this run", &turn); turn.end = .look; return }
            let hits = await search.search(query, limit: 12)
            record(raw, Prompts.describe(hits: hits, query: query), &turn)
            turn.effects += 1
            turn.end = .look                                 // the matches are delivered with the next turn
        case .wait(let s):
            try? await Task.sleep(nanoseconds: UInt64(max(0, s) * 1_000_000_000)); record(raw, "ok", &turn); turn.effects += 1
        case .waitChange(let s):
            let changed = await perceiver.waitForChange(timeout: s)
            record(raw, changed ? "ok: the screen changed" : "ok: no change within \(s) s", &turn); turn.effects += 1
        default:
            await act(command, raw: raw, request: request, obs: obs, turn: &turn)
        }
    }

    private func act(_ command: Command, raw: String, request: TaskRequest, obs: Observation,
                     turn: inout TurnState) async {
        if request.mode == .doIt, let activity, userJustActed(activity) {
            record(raw, "skipped: the user took control", &turn)
            turn.aborted = true
            turn.notes.append(Self.takeoverNote)
            await yieldToUser(activity)
            return
        }

        let live = config.liveState?() ?? LiveState(bundleID: obs.bundleID, secureInputActive: obs.secureInputActive)
        let hits: [HitInfo?] = config.hitTest.map { test in command.points.map(test) } ?? []
        let sensitive = safety.sensitiveTargetTitle(of: command, in: obs, hits: hits) != nil
        switch safety.check(command, observation: obs, live: live, mode: request.mode,
                            protectedBundleIDs: request.protectedBundleIDs, confirmedThisTurn: turn.confirmed, hits: hits) {
        case .deny(let reason):
            record(raw, "error: refused — \(reason)", &turn); turn.aborted = true; return
        case .needsConfirm(let question):
            let answer = await resolveConfirm(question, request: request)
            guard answer.yes else {
                record(raw, "error: the user did not approve this step" + remarkSuffix(answer), &turn); turn.aborted = true
                turn.notes.append("The user did not approve that step. Do not perform it; ask what to do instead or stop.")
                return
            }
            turn.confirmed = true
        case .allow:
            break
        }
        if sensitive { turn.confirmed = false }      // one approval covers one irreversible action

        await ui.phaseChanged(.acting)
        await ui.willAct(command, at: command.targetPoint ?? elementCenter(command, obs))
        activity?.noteSyntheticInput()
        do {
            try await actuator.perform(command)
            record(raw, "ok", &turn)
            turn.actions += 1
            let performed = Date()
            await perceiver.waitForSettle(quiet: config.actionSettleQuiet, timeout: config.actionSettleTimeout)
            // Apps need a moment to move keyboard focus after a click or key press (Finder's inline rename field,
            // sheets, menus). That is often too small to register as a screen change, so keep a minimum gap
            // before the next command; otherwise text typed right after lands in the old focus.
            if command.changesFocus {
                let remaining = config.minFocusGap - Date().timeIntervalSince(performed)
                if remaining > 0 { try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
            }
        } catch {
            if "\(error)".contains("the user took control"), request.mode == .doIt, let activity {
                // The actuator noticed physical input in the middle of the command: same as a takeover between commands.
                record(raw, "interrupted: the user took control", &turn)
                turn.aborted = true
                turn.notes.append(Self.takeoverNote)
                await yieldToUser(activity)
            } else {
                record(raw, "error: \(error)", &turn); turn.aborted = true
            }
        }
    }

    private static let takeoverNote = "The user briefly used the mouse/keyboard during your last reply, so the remaining commands were not executed. The user has let go again and you have control back: check on this screenshot what changed, then carry on with the task. Do not wait for the user."

    /// `press #18 "1"`: the id must carry that title. If it does not, but exactly one element does, that element is
    /// used (ids are easy to mix up on keypads and grids; the title is what the model means). Otherwise the command fails.
    private func resolveByTitle(_ command: Command, expected: String?, obs: Observation) -> Result<Command, ParseError> {
        guard let expected, !expected.isEmpty else { return .success(command) }
        let id: Int
        switch command {
        case .press(let i), .focus(let i): id = i
        default: return .success(command)
        }
        func norm(_ s: String) -> String { s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
        let want = norm(expected)
        if let el = obs.element(id), norm(el.title) == want || (want.count >= 3 && norm(el.title).contains(want)) {
            return .success(command)
        }
        let matches = obs.elements.filter { norm($0.title) == want }
        if matches.count == 1 {
            if case .press = command { return .success(.press(matches[0].id)) }
            return .success(.focus(matches[0].id))
        }
        let actual = obs.element(id).map { "is \(Prompts.quote($0.title))" } ?? "does not exist"
        return .failure(ParseError("element #\(id) \(actual), not \(Prompts.quote(expected)); check the ELEMENTS list"))
    }

    private func elementCenter(_ command: Command, _ obs: Observation) -> Point? {
        switch command {
        case .press(let id), .focus(let id), .set(let id, _): return obs.element(id)?.frame.center
        default: return nil
        }
    }

    private func resolveConfirm(_ question: String, request: TaskRequest) async -> YesNoAnswer {
        switch request.confirmPolicy {
        case .allow: return YesNoAnswer(yes: true)
        case .deny: return YesNoAnswer(yes: false)
        case .ask:
            await ui.phaseChanged(.waitingForUser)
            let answer = await ui.yesNo(question, irreversible: true)
            await afterPrompt()
            return answer
        }
    }

    private func remarkSuffix(_ answer: YesNoAnswer) -> String {
        guard let r = answer.remark, !r.isEmpty else { return "" }
        return " — the user said: " + Prompts.quote(Prompts.truncate(r, 200))
    }

    /// The user just answered one of our prompts with a key or click: let them finish the gesture (pointer
    /// drifting off the button), then start with a clean slate so that this input is not read as a takeover.
    private func afterPrompt() async {
        if let activity {
            let deadline = Date().addingTimeInterval(1.5)
            while !isStopped && Date() < deadline && activity.secondsSinceUserInput() < 0.3 {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            activity.forgetUserInput()
        }
        promptAnsweredAt = Date()
    }

    /// True when the human used mouse or keyboard just now — not counting the key press or click with which
    /// they answered our own confirm/ask prompt.
    private func userJustActed(_ activity: UserActivitySource) -> Bool {
        let sinceInput = activity.secondsSinceUserInput()
        guard sinceInput < config.userActiveWindow else { return false }
        let sincePrompt = Date().timeIntervalSince(promptAnsweredAt)
        return sinceInput < sincePrompt - config.promptGrace
    }

    /// The human grabbed the controls: let go of everything and wait until they have been quiet for a while.
    private func yieldToUser(_ activity: UserActivitySource) async {
        await actuator.releaseAll()
        onEvent(.userInterrupted)
        await ui.phaseChanged(.paused)
        while !isStopped && activity.secondsSinceUserInput() < config.userQuietSeconds {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// Guide mode: wait until the user has performed a step. False on timeout.
    /// With an activity source the signal is the user's own input followed by a short pause (small visual
    /// effects such as a changed status line are below the screen-change threshold, so pixels alone are not
    /// reliable). Without one, any screen change counts.
    private func waitForUserStep() async -> Bool {
        let started = Date()
        let deadline = started.addingTimeInterval(config.guideWaitSeconds)
        while Date() < deadline && !isStopped {
            if let activity {
                let sinceInput = activity.secondsSinceUserInput()
                let inputDuringWait = sinceInput < Date().timeIntervalSince(started)
                if inputDuringWait && sinceInput >= config.guideUserPause { return true }
                try? await Task.sleep(nanoseconds: 100_000_000)
            } else {
                let slice = min(1.0, max(0.05, deadline.timeIntervalSinceNow))
                if await perceiver.waitForChange(timeout: slice) { return true }
            }
        }
        return false
    }
}

extension Command {
    /// Commands after which the app may move keyboard focus.
    var changesFocus: Bool {
        switch self {
        case .click, .key, .press, .focus, .openApp, .openURL: return true
        default: return false
        }
    }
}

extension BrainUsage {
    public mutating func add(_ other: BrainUsage) {
        inputTokens += other.inputTokens; outputTokens += other.outputTokens
        cacheReadTokens += other.cacheReadTokens; cacheWriteTokens += other.cacheWriteTokens
        costUSD += other.costUSD
    }
}

/// Wraps a brain reply so that silence fails closed: if no event arrives for `firstTimeout` seconds
/// (before the first event) or `gapTimeout` seconds (afterwards), the stream throws and the reply is cancelled.
func withStallWatchdog(_ base: AsyncThrowingStream<BrainEvent, Error>, firstTimeout: Double, gapTimeout: Double)
    -> AsyncThrowingStream<BrainEvent, Error> {
    AsyncThrowingStream { continuation in
        let lastEvent = WatchdogClock()
        let reader = Task {
            do {
                for try await event in base {
                    lastEvent.touch()
                    continuation.yield(event)
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        let timer = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                let (idle, seen) = lastEvent.idle()
                let limit = seen ? gapTimeout : firstTimeout
                if idle > limit {
                    // Finish first: cancelling the reader makes it finish the stream too, and its
                    // CancellationError must not win the race against the real reason.
                    continuation.finish(throwing: BrainError("no response from Claude for \(Int(limit)) s"))
                    reader.cancel()
                    return
                }
            }
        }
        continuation.onTermination = { _ in reader.cancel(); timer.cancel() }
    }
}

private final class WatchdogClock: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date()
    private var seen = false
    func touch() { lock.lock(); last = Date(); seen = true; lock.unlock() }
    func idle() -> (Double, Bool) { lock.lock(); defer { lock.unlock() }; return (Date().timeIntervalSince(last), seen) }
}
