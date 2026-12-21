import AppKit
import SkyCore

extension AppController {
    /// Serves one request from the `skyclaude` CLI.
    func handleIPC(_ request: IPCRequest, emit: @escaping IPCServer.Emit) async -> IPCResponse {
        var response = IPCResponse()
        switch request.op {
        case .ping:
            response.version = Self.version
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
                    response.result = await handle.value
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
            do {
                let wantsImage = request.imagePath != nil
                let observation = try await platform.perceiver.observe(includeImage: wantsImage)
                actObservation = observation
                var written: String?
                if let path = request.imagePath {
                    guard let jpeg = observation.frame?.jpeg else { return .failure("no screenshot available (\(platform.name) platform)") }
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
            response.outcomes = await runDirect(lines: lines, protected: request.protectedBundleIDs ?? [])
            directActionRunning = false

        case .prompt:
            showLauncher()

        case .quit:
            Log.info("quit requested over IPC")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { NSApp.terminate(nil) }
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
            if failed { outcomes.append(IPCActOutcome(line: line, outcome: "skipped: not executed")); continue }
            let command: Command
            do { command = try Command.parse(line) } catch {
                outcomes.append(IPCActOutcome(line: line, outcome: "error: \(error)")); failed = true; continue
            }
            var outcome = "ok"
            switch command {
            case .circle, .highlight, .arrow, .label, .clear:
                overlay.draw(command)
            case .wait(let seconds):
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            case .waitChange(let seconds):
                outcome = await perceiver.waitForChange(timeout: seconds) ? "ok: the screen changed" : "ok: no change within \(seconds) s"
            case .say(let text):
                pill.say(text)
            case .confirm(let question):
                if await confirm(question) { confirmed = true; outcome = "ok: approved by the user" }
                else { outcome = "error: denied by the user"; failed = true }
            case .ask, .look, .done, .fail:
                outcome = "error: not available in act; use `skyclaude run` for conversations"; failed = true
            default:
                do {
                    let obs = try await currentObservation()
                    let verdict = safety.check(command, observation: obs, live: platform.liveState(), mode: .doIt,
                                               protectedBundleIDs: protected + [SkyClaudeInfo.bundleID], confirmedThisTurn: confirmed)
                    var allowed = true
                    switch verdict {
                    case .allow: break
                    case .deny(let reason):
                        outcome = "error: refused — \(reason)"; allowed = false
                    case .needsConfirm(let question):
                        if await confirm(question) { confirmed = true } else { outcome = "error: the user did not approve this step"; allowed = false }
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
                        try await platform.actuator.perform(command)
                        await perceiver.waitForSettle(quiet: 0.08, timeout: 0.35)
                    } else {
                        failed = true
                    }
                } catch {
                    outcome = "error: \(error)"; failed = true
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
