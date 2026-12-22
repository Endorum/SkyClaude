import AppKit
import SkyCore

extension AppController {
    /// Serves one request from the `skyclaude` CLI.
    func handleIPC(_ request: IPCRequest, emit: @escaping IPCServer.Emit) async -> IPCResponse {
        var response = IPCResponse()
        switch request.op {
        case .ping:
            response.version = Self.version
            response.build = buildStamp
            response.protocolVersion = SkyClaudeInfo.protocolVersion
            response.executable = executablePath
            response.busy = isBusy || directActionRunning || launcher.isShown || pill.hasOpenPrompt
            response.pid = getpid()
            response.phase = phase
            response.diagnostics = diagnostics()

        case .run:
            guard let task = request.request else { return .failure("run needs a request") }
            guard !task.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure("the task is empty") }
            switch startTask(task, subscriber: request.stream == true ? emit : nil) {
            case .failure(let error):
                return .failure(error.message)
            case .success(let running):
                response.taskId = running.id
                if request.wait != false, let handle = running.task {
                    // The caller is waiting for this task. If it goes away (killed, timed out, terminal closed) the
                    // server cancels this request, and nobody is left to watch the agent: stop it.
                    let id = running.id
                    response.result = await withTaskCancellationHandler {
                        await handle.value
                    } onCancel: {
                        Task { @MainActor [weak self] in self?.stopTask(reason: "client disconnected", onlyID: id) }
                    }
                }
            }

        case .stop:
            response.taskId = stopTask(reason: "skyclaude stop")

        case .status:
            response.phase = phase
            response.current = currentStatus

        case .history:
            response.tasks = recentTasks(limit: max(1, min(request.limit ?? 10, 500)))

        case .show:
            guard let id = request.taskId, let record = taskRecord(id: id) else {
                return .failure("no such task: \(request.taskId ?? "")")
            }
            response.task = record
            response.tracePath = taskDirectory(id: record.id)?.appendingPathComponent("trace.jsonl").path

        case .observe:
            // An observation replaces the element-id table. The running agent's `press #7` must keep meaning the
            // element that was checked, so nobody else may observe while it works.
            guard !isBusy else { return .failure("busy: a task is running; observe is refused until it ends (see `skyclaude status`)") }
            guard !directActionRunning else { return .failure("busy: direct actions are still being executed") }
            do {
                let wantsImage = request.imagePath != nil
                let observation = try await platform.perceiver.observe(includeImage: wantsImage)
                actObservation = observation
                var written: String?
                if let path = request.imagePath {
                    guard let jpeg = observation.frame?.jpeg else {
                        return .failure(RedactingPerceiver.isRedacted(observation)
                                        ? "no screenshot: a credential manager is in front and is never captured"
                                        : "no screenshot available (\(platform.name) platform)")
                    }
                    do {
                        let url = URL(fileURLWithPath: path)
                        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try jpeg.write(to: url, options: .atomic)
                        written = url.path
                    } catch {
                        return .failure("could not write \(path): \(error.localizedDescription)")
                    }
                }
                response.observation = IPCObservation(observation, imagePath: written)
            } catch {
                return .failure("could not observe the screen: \(error)")
            }

        case .act:
            guard let lines = request.lines, !lines.isEmpty else { return .failure("act needs lines") }
            guard !isBusy else { return .failure("busy: a task is running; direct actions are refused until it ends") }
            guard !directActionRunning else { return .failure("busy: other direct actions are still being executed") }
            directActionRunning = true
            setStopHotkeyForDirectActions(active: true)
            let protected = request.protectedBundleIDs ?? []
            let batch = Task { await self.runDirect(lines: lines, protected: protected) }
            directTask = batch
            // Esc Esc, the stop hotkey and `skyclaude stop` cancel `batch`; so does the caller going away.
            // A caller that goes away also takes its open confirm prompt with it, so the app is free at once.
            response.outcomes = await withTaskCancellationHandler { await batch.value } onCancel: {
                batch.cancel()
                Task { @MainActor [weak self] in self?.cancelDirectActions(batch, reason: "client disconnected") }
            }
            directTask = nil
            setStopHotkeyForDirectActions(active: false)
            directActionRunning = false

        case .prompt:
            showLauncher()

        case .quit:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.requestQuit(reason: "IPC") }
        }
        return response
    }

    /// `skyclaude act`: runs DSL lines through the safety policy and the actuator, in order, stopping at the first error.
    private func runDirect(lines: [String], protected: [String]) async -> [IPCActOutcome] {
        var outcomes: [IPCActOutcome] = []
        let perceiver = platform.perceiver
        let safety = SafetyPolicy()
        var confirmed = false
        var failed = false
        var observation: Observation?
        var started = ProcessInfo.processInfo.systemUptime
        /// The user answered our prompt with a key or click: that is not a takeover. Let the gesture finish (input
        /// quiet for 0.3 s, at most 1.5 s), then count only input from here on.
        func afterPrompt() async {
            if let activity = platform.activity {
                let deadline = Date().addingTimeInterval(1.5)
                while !Task.isCancelled, Date() < deadline, activity.secondsSinceUserInput() < 0.3 {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                activity.forgetUserInput()
            }
            started = ProcessInfo.processInfo.systemUptime
        }
        /// Why the rest of the batch is not executed (stop request or the human taking over), nil while running.
        func interruption() -> String? {
            if Task.isCancelled { return "stopped" }
            if let activity = platform.activity,
               activity.secondsSinceUserInput() < ProcessInfo.processInfo.systemUptime - started {
                return "the user took control"
            }
            return nil
        }
        var skipReason = "not executed"

        /// Element ids refer to the caller's latest `observe`, as long as the same app is still in front.
        func currentObservation() async throws -> Observation {
            if let o = observation { return o }
            if let cached = actObservation, cached.bundleID == platform.liveState().bundleID { observation = cached; return cached }
            let fresh = try await perceiver.observe(includeImage: false)
            actObservation = fresh
            observation = fresh
            return fresh
        }

        for line in lines {
            if !failed, let why = interruption() { failed = true; skipReason = why }
            if failed { outcomes.append(IPCActOutcome(line: line, outcome: "skipped: \(skipReason)")); continue }
            let command: Command
            do { command = try Command.parse(line) } catch {
                outcomes.append(IPCActOutcome(line: line, outcome: "error: \(error)")); failed = true; continue
            }
            var outcome = "ok"
            switch command {
            case .circle, .highlight, .arrow, .label, .clear:
                overlay.draw(command)
            case .wait(let seconds):
                let end = ProcessInfo.processInfo.systemUptime + max(0, min(seconds, 600))
                while ProcessInfo.processInfo.systemUptime < end, interruption() == nil {
                    try? await Task.sleep(nanoseconds: UInt64(min(0.1, max(0.005, end - ProcessInfo.processInfo.systemUptime)) * 1_000_000_000))
                }
                if let why = interruption() { outcome = "error: wait interrupted — \(why)"; failed = true; skipReason = why }
            case .waitChange(let seconds):
                outcome = await perceiver.waitForChange(timeout: seconds) ? "ok: the screen changed" : "ok: no change within \(seconds) s"
            case .say(let text):
                pill.say(text)
            case .confirm(let question):
                let approved = await confirm(question)
                await afterPrompt()
                if approved { confirmed = true; outcome = "ok: approved by the user" }
                else { outcome = "error: denied by the user"; failed = true }
            case .ask, .look, .done, .fail:
                outcome = "error: not available in act; use `skyclaude run` for conversations"; failed = true
            default:
                do {
                    let obs = try await currentObservation()
                    // Same rule set as the agent loop: live front app plus a live hit-test of every target point.
                    // (`Command.points` is internal to SkyCore: the first point plus a drag's end point.)
                    var points = command.targetPoint.map { [$0] } ?? []
                    if case .drag(_, let end) = command { points.append(end) }
                    let hits = points.map { platform.hitTest($0) }
                    let verdict = safety.check(command, observation: obs, live: platform.liveState(), mode: .doIt,
                                               protectedBundleIDs: protected + [SkyClaudeInfo.bundleID], confirmedThisTurn: confirmed,
                                               hits: hits)
                    var allowed = true
                    switch verdict {
                    case .allow: break
                    case .deny(let reason):
                        outcome = "error: refused — \(reason)"; allowed = false
                    case .needsConfirm(let question):
                        let approved = await confirm(question)
                        await afterPrompt()
                        if approved { confirmed = true } else { outcome = "error: the user did not approve this step"; allowed = false }
                    }
                    if allowed {
                        let point: Point? = command.targetPoint ?? {
                            switch command {
                            case .press(let id), .focus(let id), .set(let id, _): return obs.element(id)?.frame.center
                            default: return nil
                            }
                        }()
                        overlay.agentWillAct(command, at: point, speed: settings.speed.factor)
                        platform.activity?.noteSyntheticInput()
                        confirmed = false                    // an approval covers the next action only
                        try await platform.actuator.perform(command)
                        await perceiver.waitForSettle(quiet: 0.08, timeout: 0.35)
                    } else {
                        failed = true
                    }
                } catch {
                    outcome = "error: \(error)"; failed = true
                    if let why = interruption() { skipReason = why }
                }
            }
            outcomes.append(IPCActOutcome(line: line, outcome: outcome))
        }
        if failed { await platform.actuator.releaseAll() }
        overlay.hideCursor(after: 1.2)
        Log.info("act: \(outcomes.count) line(s), \(outcomes.filter(\.isOK).count) ok")
        return outcomes
    }
}
