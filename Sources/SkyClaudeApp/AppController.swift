import AppKit
import SkyCore
import SkyMac

/// Owns the services, the one running task, and the UI. Implements `AgentUI` by forwarding to the views.
@MainActor
final class AppController: NSObject, NSApplicationDelegate, AgentUI {
    let options: LaunchOptions
    let platform: PlatformServices
    private(set) var settings: AppSettings
    private(set) var phase: AgentPhase = .idle
    private(set) var hotkeyRegistered = false
    let focus = FocusKeeper()

    private var store: TaskStore?
    private var ipc: IPCServer?
    private let pool = BrainPool()
    private var current: RunningTask?
    /// What the model was shown this turn; used to describe commands in plain words.
    private var lastObservation: Observation?
    /// Result of the latest `observe` over IPC; `act` resolves element ids against it.
    var actObservation: Observation?
    var directActionRunning = false
    /// The running `skyclaude act` batch; cancelled by Esc Esc, the stop hotkey and `skyclaude stop`.
    var directTask: Task<[IPCActOutcome], Never>?
    private var quitting = false
    private var didShutDown = false
    private var signalSources: [DispatchSourceSignal] = []
    /// Identifies this build to the CLI (see `BuildInfo`); read once at launch, so a rebuilt bundle is noticed.
    let buildStamp: String = BuildInfo.stamp(forAppBinary: Bundle.main.executablePath ?? CommandLine.arguments[0]) ?? "unknown"
    /// Which install this is (the CLI only restarts an app that runs from its own bundle).
    let executablePath: String = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath().path
    private var stopHotkeyActive = false
    private var voice: VoiceService?
    private let speaker = Speaker()

    private(set) var launcher: LauncherController!
    private(set) var pill: PillController!
    private(set) var overlay: OverlayController!
    private var statusItem: StatusItemController!

    final class RunningTask {
        let id: String
        let request: TaskRequest
        let loop: AgentLoop
        let sink: EventSink
        let startedAt = Date()
        var turns = 0
        var stopRequested = false
        /// Questions are spoken and answered by voice, `say` texts and the result are read out.
        var handsFree = false
        var task: Task<TaskResult, Never>?
        init(id: String, request: TaskRequest, loop: AgentLoop, sink: EventSink) {
            self.id = id; self.request = request; self.loop = loop; self.sink = sink
        }
    }

    init(options: LaunchOptions, platform: PlatformServices) {
        self.options = options
        self.platform = platform
        let (loaded, outcome) = AppSettings.load(from: options.configURL)
        settings = loaded
        super.init()
        switch outcome {
        case .created: Log.info("created \(options.configURL.path) with default settings")
        case .replacedInvalid: Log.warn("config.json was unreadable; kept as config.invalid.json and reset to defaults")
        case .loaded: break
        }
    }

    var isBusy: Bool { current != nil }
    var isDemo: Bool { options.demo }
    /// Long-term memory shared by all tasks (a JSON file the user can read and edit).
    lazy var memory = MemoryStore(directory: options.dataDir.appendingPathComponent("memory", isDirectory: true))
    var currentStatus: IPCTaskStatus? {
        current.map { IPCTaskStatus(id: $0.id, prompt: $0.request.prompt, mode: $0.request.mode, model: $0.request.model,
                                    turns: $0.turns, seconds: Date().timeIntervalSince($0.startedAt)) }
    }
    var screenSize: Point {
        let size = NSScreen.screens.first?.frame.size ?? NSSize(width: 1470, height: 956)
        return Point(x: size.width, y: size.height)
    }

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.info("SkyClaude \(Self.version) build \(buildStamp) starting (pid \(getpid()), platform \(platform.name), data \(options.dataDir.path))")

        do {
            let store = try TaskStore(directory: options.dataDir)
            try store.markStaleRunningAsStopped()
            self.store = store
        } catch {
            Log.error("task store unavailable: \(error)")
        }

        overlay = OverlayController()
        overlay.glowEnabled = settings.showEdgeGlow
        pill = PillController(focus: focus, position: settings.pillPosition)
        pill.onStop = { [weak self] in self?.stopTask(reason: "stop button") }
        pill.onOpenLauncher = { [weak self] in self?.showLauncher() }
        pill.onPositionChanged = { [weak self] p in self?.updateSettings { $0.pillPosition = p } }
        pill.pointerPlacedByAgent = { [platform] in platform.pointerPlacedByAgent }
        pill.speaker = speaker
        pill.voiceForPrompts = { [weak self] in
            guard let self, self.settings.voiceEnabled, let voice = self.voice, voice.availability().ok else { return nil }
            return voice
        }
        pill.onVoiceReleased = { [weak self] in self?.launcher.rewireVoice() }
        launcher = LauncherController(focus: focus)
        launcher.onSubmit = { [weak self] prompt, mode, model, spoken in
            self?.submitFromLauncher(prompt: prompt, mode: mode, model: model, spoken: spoken)
        }
        launcher.onConfigure = { [weak self] mode, model in self?.prewarm(mode: mode, model: model) }
        launcher.onDismiss = { [weak self] in self?.pool.discard() }
        launcher.settings = { [weak self] in self?.settings ?? AppSettings() }
        voice = makeVoiceService()
        launcher.voice = voice
        statusItem = StatusItemController(app: self)
        overlay.onWindowsChanged = { [weak self] in
            guard let platform = self?.platform else { return }
            Task { await platform.refreshWindowExclusion() }
        }

        startIPC()

        platform.speed = settings.speed.factor
        platform.onDoubleEscape = { [weak self] in
            DispatchQueue.main.async { self?.stopTask(reason: "Esc Esc") }
        }
        if options.noHotkey {
            Log.info("hotkey disabled by --no-hotkey")
        } else {
            registerMainHotkey()
        }
        Task {
            do { try await platform.start() } catch { Log.error("platform start failed: \(error)") }
            await platform.refreshWindowExclusion()
            let p = platform.permissions()
            func show(_ v: Bool?) -> String { v.map { $0 ? "granted" : "MISSING" } ?? "n/a" }
            Log.info("permissions: accessibility \(show(p.accessibility)), screen recording \(show(p.screenRecording)), input control \(show(p.postEvent))")
        }

        if let scenario = options.scenario {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.runDemo(scenario) }
        }
    }

    private func makeVoiceService() -> VoiceService {
        if isDemo {
            let demo = DemoVoiceService()
            demo.failsToStart = options.demoVoice == "denied"
            demo.unavailable = options.demoVoice == "missing"
            demo.answers = options.demoVoiceAnswers
            return demo
        }
        return WhisperVoiceService(language: settings.voiceLanguage)
    }

    /// Reads a reply aloud: always in a hands-free task, otherwise when the user turned that on. Kept short.
    private func speak(_ text: String, handsFree: Bool) {
        guard handsFree || settings.speakReplies, !text.isEmpty else { return }
        speaker.speak(SpeechText.shorten(text))
    }

    func applicationWillTerminate(_ notification: Notification) {
        shutDown()
    }

    /// SIGTERM / SIGINT / SIGHUP end the app the same way as Quit: stop, release input, end children.
    func installSignalHandlers() {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            Signals.handleWithoutIgnoring(number)       // not SIG_IGN: children (claude, whisper-server) would inherit it
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.requestQuit(reason: "signal \(number)") }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    /// Every way out (menu, IPC quit, signals): stop what is running, give it a moment to wind down so the task
    /// is recorded as stopped, then clean up synchronously and exit. A second request exits at once.
    func requestQuit(reason: String) {
        if quitting {
            shutDown()
            exit(0)
        }
        quitting = true
        Log.info("quit requested (\(reason))")
        stopTask(reason: "quit")
        Task { @MainActor in
            let deadline = Date().addingTimeInterval(2)
            while current != nil || directTask != nil, Date() < deadline {
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
            // The task has ended, but the handler of its waiting `run` still has to resume on this actor and
            // queue the final response: let it, then make sure the bytes are out before the sockets close.
            let drained = Date().addingTimeInterval(0.5)
            while ipc?.hasPendingWork == true, Date() < drained {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            shutDown()
            exit(0)
        }
    }

    /// Synchronous and idempotent: nothing here may depend on the run loop continuing.
    private func shutDown() {
        guard !didShutDown else { return }
        didShutDown = true
        quitting = true
        current?.loop.stop()
        directTask?.cancel()
        platform.releaseHeldInput()            // a button or modifier we hold must not outlive the process
        voice?.shutdown()                      // ends whisper-server
        speaker.stop()
        pool.discard()
        ClaudeSession.terminateAll()           // `claude` children, including a pre-warmed one mid-startup
        ipc?.flush(timeout: 0.3)               // a waiting client gets its final response
        ipc?.stop()
        Log.info("SkyClaude quitting")
        Log.shared.flush()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    static var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? SkyClaudeInfo.version
    }

    private func startIPC() {
        let server = IPCServer(path: options.socket) { [weak self] request, emit in
            guard let self else { return .failure("the app is shutting down") }
            return await self.handleIPC(request, emit: emit)
        }
        do {
            try server.start()
            ipc = server
            Log.info("IPC listening on \(options.socket)")
        } catch let error as IPCError where error == .alreadyRunning {
            Log.warn("another SkyClaude instance owns \(options.socket); exiting")
            Log.shared.flush()
            exit(0)
        } catch {
            // Without the socket nobody could reach this instance (not even to quit it) while it holds the hotkey.
            Log.error("IPC server failed to start: \(error); exiting")
            Log.shared.flush()
            exit(1)
        }
    }

    // MARK: - Settings

    func updateSettings(_ change: (inout AppSettings) -> Void) {
        let old = settings
        var new = settings
        change(&new)
        new.normalize()
        guard new != old else { return }
        settings = new
        do { try new.save(to: options.configURL) } catch { Log.error("could not save settings: \(error)") }
        platform.speed = new.speed.factor
        overlay.glowEnabled = new.showEdgeGlow
        if new.voiceLanguage != old.voiceLanguage {
            voice?.shutdown()
            voice = makeVoiceService()
            launcher.voice = voice
        }
        if !new.voiceEnabled, old.voiceEnabled { voice?.shutdown() }       // gives the speech model's memory back
        if !new.speakReplies, old.speakReplies { speaker.stop() }
        if new.hotkey != old.hotkey, !options.noHotkey {
            platform.unregisterHotkey(old.hotkey)
            registerMainHotkey()
        }
        statusItem.refresh()
    }

    private func registerMainHotkey() {
        hotkeyRegistered = platform.registerHotkey(settings.hotkey) { [weak self] in
            DispatchQueue.main.async { self?.hotkeyPressed() }
        }
        if hotkeyRegistered { Log.info("hotkey \(settings.hotkey) registered") }
        else { Log.warn("hotkey \(settings.hotkey) could not be registered") }
    }

    private func setStopHotkey(active: Bool) {
        guard active != stopHotkeyActive, !options.noHotkey else { return }
        if active {
            stopHotkeyActive = platform.registerHotkey(settings.stopHotkey) { [weak self] in
                DispatchQueue.main.async { self?.stopTask(reason: "stop hotkey") }
            }
            if !stopHotkeyActive { Log.warn("stop hotkey \(settings.stopHotkey) could not be registered; Esc Esc and the Stop button still work") }
        } else {
            platform.unregisterHotkey(settings.stopHotkey)
            stopHotkeyActive = false
        }
    }

    // MARK: - Launcher

    /// The global hotkey: opens the launcher, or — while a task runs — brings up the pill with Stop ready.
    func hotkeyPressed() {
        if isBusy { pill.focusStop() } else { launcher.toggle(defaults: settings, history: promptHistory()) }
    }

    func showLauncher() {
        if isBusy { pill.focusStop() } else { launcher.show(defaults: settings, history: promptHistory()) }
    }

    /// Earlier prompts, newest first, without repeats.
    private func promptHistory() -> [String] {
        var seen = Set<String>()
        return ((try? store?.recent(limit: 50)) ?? []).map(\.prompt).filter { seen.insert($0).inserted }
    }

    func recentTasks(limit: Int) -> [TaskRecord] { (try? store?.recent(limit: limit)) ?? [] }
    func taskRecord(id: String) -> TaskRecord? { (try? store?.get(id: id)) ?? nil }
    func taskDirectory(id: String) -> URL? { store?.taskDirectory(id: id) }

    private func prewarm(mode: TaskMode, model: String) {
        guard !isDemo, !isBusy else { return }
        pool.prewarm(BrainConfig(model: model, systemPrompt: Prompts.system(mode: mode)))
    }

    private func submitFromLauncher(prompt: String, mode: TaskMode, model: String, spoken: Bool) {
        Task {
            // The agent acts on the frontmost app: hand focus back before the first frame is taken.
            await focus.restore()
            var request = TaskRequest(prompt: prompt, mode: mode, model: model, confirmPolicy: .ask)
            if spoken { request.voice = true }                    // said, not typed: the task talks back
            if case .failure(let error) = startTask(request, subscriber: nil) {
                Log.warn("launcher submit refused: \(error)")
                NSSound.beep()
            }
        }
    }

    func runDemo(_ scenario: DemoScenario) {
        var request = TaskRequest(prompt: DemoBrain.prompt(for: scenario, lang: .current),
                                  mode: scenario == .guide ? .guide : .doIt, model: settings.defaultModel)
        if !options.demoVoiceAnswers.isEmpty { request.voice = true }
        _ = startTask(request, subscriber: nil, demoScenario: scenario)
    }

    // MARK: - Tasks

    @discardableResult
    func startTask(_ request: TaskRequest, subscriber: IPCServer.Emit?, demoScenario: DemoScenario? = nil) -> Result<RunningTask, IPCError> {
        if let running = current { return .failure(IPCError(Strings.busy(running.id))) }
        if directActionRunning { return .failure(IPCError("busy: direct actions are being executed")) }
        launcher.hide(submitted: true)

        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12))
        var request = request
        if !request.protectedBundleIDs.contains(SkyClaudeInfo.bundleID) { request.protectedBundleIDs.append(SkyClaudeInfo.bundleID) }

        var trace: TraceWriter?
        if let store {
            do {
                try store.begin(id: id, request: request, startedAt: Date())
                trace = try TraceWriter(directory: store.taskDirectory(id: id))
            } catch {
                Log.error("could not record task \(id): \(error)")
            }
        }
        let sink = EventSink(trace: trace, subscriber: subscriber)

        let makeBrain: @Sendable (BrainConfig) -> Brain
        if isDemo {
            let scenario = demoScenario ?? DemoBrain.scenario(forPrompt: request.prompt, mode: request.mode)
            let screen = screenSize
            makeBrain = { _ in DemoBrain(scenario: scenario, screen: screen) }
        } else {
            let pool = self.pool
            makeBrain = { config in pool.take(config) ?? ClaudeSession(config: config) }
        }

        var config = AgentConfig()
        let platform = self.platform
        config.liveState = { platform.liveState() }
        config.hitTest = { platform.hitTest($0) }
        platform.speed = settings.speed.factor

        let loop = AgentLoop(perceiver: platform.perceiver, actuator: platform.actuator, makeBrain: makeBrain, ui: self,
                             activity: platform.activity, safety: SafetyPolicy(), config: config,
                             memory: memory, search: isDemo ? nil : SpotlightSearch()) { [weak self] event in
            sink.handle(event)
            DispatchQueue.main.async { self?.handleEvent(event, taskID: id) }
        }
        let running = RunningTask(id: id, request: request, loop: loop, sink: sink)
        running.handsFree = settings.voiceReplies.handsFree(requestVoice: request.voice)
        if running.handsFree, settings.voiceEnabled, voice?.availability().ok == true {
            voice?.prewarm()                   // the speech model is loaded by the time the first question is asked
        }
        current = running
        lastObservation = nil
        actObservation = nil

        Log.info("task \(id) started: mode \(request.mode.rawValue), model \(request.model), confirm \(request.confirmPolicy.rawValue)\(running.handsFree ? ", hands-free" : ""), prompt \(CommandDescriber.truncate(request.prompt, 120))")
        pill.begin(prompt: request.prompt, mode: request.mode)
        setPhase(.thinking)
        setStopHotkey(active: true)

        running.task = Task { [weak self] in
            let result = await loop.run(request, id: id)
            self?.finishTask(result)
            return result
        }
        return .success(running)
    }

    private func finishTask(_ result: TaskResult) {
        guard let running = current, running.id == result.id else { return }
        current = nil
        do { try store?.finish(result, endedAt: Date()) } catch { Log.error("could not store result of \(result.id): \(error)") }
        Log.info("task \(result.id) ended: \(result.status.rawValue) after \(String(format: "%.1f", result.seconds)) s, \(result.turns) turns, \(result.actions) actions — \(CommandDescriber.truncate(result.summary, 160))")
        setStopHotkey(active: false)
        pill.cancelPrompts()
        pill.finish(result)
        overlay.endTask()
        if running.handsFree {
            let announcement = SpeechText.resultAnnouncement(status: result.status, summary: result.summary, lang: Strings.lang)
            Task { [speaker] in
                if result.status == .stopped { await speaker.interrupt() }   // otherwise a `say` being read finishes first
                speaker.speak(announcement)
            }
        } else if result.status != .stopped {
            speak(result.summary, handsFree: false)
        }
        setPhase(.idle)
        statusItem.refresh()
    }

    /// Stops the running task (Esc Esc, Stop button, stop hotkey, menu, IPC). Returns its id.
    /// Also ends a running `skyclaude act` batch. `onlyID` limits the stop to that task (a client that went away
    /// must not stop a later task).
    @discardableResult
    func stopTask(reason: String, onlyID: String? = nil) -> String? {
        guard let running = current else {
            guard onlyID == nil, let direct = directTask, !direct.isCancelled else { return nil }
            Log.info("stop requested for direct actions (\(reason))")
            direct.cancel()
            pill.cancelPrompts()
            return "direct actions"
        }
        if let onlyID, running.id != onlyID { return nil }
        Log.info("stop requested for task \(running.id) (\(reason))")
        running.stopRequested = true
        running.loop.stop()
        pill.cancelPrompts()                   // also ends a spoken question and closes the microphone
        speaker.stop()
        return running.id
    }

    /// No question is put to the user once the work it belongs to has been stopped.
    private var promptsRefused: Bool {
        if quitting { return true }
        if let running = current { return running.stopRequested }
        if let direct = directTask { return direct.isCancelled }
        return false
    }

    func setStopHotkeyForDirectActions(active: Bool) { setStopHotkey(active: active) }

    /// The caller of this `act` batch is gone: end the batch and take its confirm prompt off the screen.
    func cancelDirectActions(_ batch: Task<[IPCActOutcome], Never>, reason: String) {
        guard current == nil, directTask == batch else { return }
        Log.info("direct actions cancelled (\(reason))")
        batch.cancel()
        pill.cancelPrompts()
    }

    private func setPhase(_ phase: AgentPhase) {
        self.phase = phase
        statusItem?.update(phase: phase)
        let mode = current?.request.mode ?? .doIt
        pill.setPhase(phase)
        switch (phase, mode) {
        case (.thinking, .doIt), (.acting, .doIt): overlay.setControl(.agent)
        case (.thinking, .guide), (.acting, .guide), (.waitingForUser, .guide): overlay.setControl(.guide)
        default: overlay.setControl(nil)
        }
    }

    private func handleEvent(_ event: AgentEvent, taskID: String) {
        guard let running = current, running.id == taskID else { return }
        switch event {
        case .turnStarted(let turn):
            running.turns = turn
            pill.setTurn(turn)
        case .observed(_, let observation, _):
            lastObservation = observation
        case .command(let raw, let outcome):
            pill.appendCommand(raw: raw, description: CommandDescriber.describe(raw: raw, in: lastObservation, lang: Strings.lang),
                               outcome: outcome)
        case .userInterrupted:
            pill.note(Strings.youTookControl)
        case .taskStarted, .modelText, .turnEnded, .taskEnded:
            break
        }
    }

    // MARK: - AgentUI

    func phaseChanged(_ phase: AgentPhase) async {
        guard isBusy else { return }
        setPhase(phase == .finished ? .idle : phase)
    }

    func overlay(_ command: Command) async {
        overlay.draw(command)
        if case .clear = command {} else { pill.setActivity(CommandDescriber.describe(command, in: lastObservation, lang: Strings.lang)) }
    }

    func willAct(_ command: Command, at point: Point?) async {
        pill.setActivity(CommandDescriber.describe(command, in: lastObservation, lang: Strings.lang))
        overlay.agentWillAct(command, at: point, speed: settings.speed.factor)
    }

    func say(_ text: String) async {
        pill.say(text)
        speak(text, handsFree: current?.handsFree ?? false)
    }

    func confirm(_ question: String) async -> Bool {
        await yesNo(question, irreversible: true).yes
    }

    /// Approvals (`irreversible`) and plain yes/no questions. In a hands-free task the question is read aloud and
    /// answered by voice; the panel is there all the while and whichever answer comes first counts.
    func yesNo(_ question: String, irreversible: Bool) async -> YesNoAnswer {
        guard !promptsRefused else { return YesNoAnswer(yes: false) }
        let handsFree = current?.handsFree ?? false
        Log.info("\(irreversible ? "confirm" : "yesno") asked\(handsFree ? " (spoken)" : ""): \(CommandDescriber.truncate(question, 160))")
        let answer = await pill.yesNo(question, irreversible: irreversible, mode: settings.confirmMode,
                                      seconds: settings.countdownSeconds, handsFree: handsFree)
        current?.sink.note(irreversible ? "confirm" : "yesno",
                           ["question": question, "approved": answer.yes ? "true" : "false", "remark": answer.remark ?? ""])
        Log.info("\(irreversible ? "confirm" : "yesno") answered \(answer.yes ? "yes" : "no")\(answer.remark == nil ? "" : " with a remark")")
        await focus.restore()
        return answer
    }

    func ask(_ question: String) async -> String? {
        guard !promptsRefused else { return nil }
        let handsFree = current?.handsFree ?? false
        Log.info("ask\(handsFree ? " (spoken)" : ""): \(CommandDescriber.truncate(question, 160))")
        let answer = await pill.ask(question, handsFree: handsFree)
        current?.sink.note("ask", ["question": question, "answered": answer == nil ? "false" : "true"])
        await focus.restore()
        return answer
    }

    // MARK: - Menu actions

    /// Opens the memory file in the default editor (creating an empty one first, so there is something to open).
    func openMemory() {
        let url = memory.fileURL
        if !FileManager.default.fileExists(atPath: url.path) { try? "[]\n".write(to: url, atomically: true, encoding: .utf8) }
        NSWorkspace.shared.open(url)
    }

    func openLogsFolder() {
        NSWorkspace.shared.open(options.logURL.deletingLastPathComponent())
    }

    func revealTask(_ id: String) {
        guard let dir = taskDirectory(id: id) else { return }
        let trace = dir.appendingPathComponent("trace.jsonl")
        NSWorkspace.shared.activateFileViewerSelecting([FileManager.default.fileExists(atPath: trace.path) ? trace : dir])
    }

    func diagnostics() -> IPCDiagnostics {
        let p = platform.permissions()
        var d = IPCDiagnostics(platform: platform.name, accessibility: p.accessibility, screenRecording: p.screenRecording,
                               postEvent: p.postEvent, hotkey: settings.hotkey, hotkeyRegistered: hotkeyRegistered,
                               configPath: options.configURL.path, logPath: options.logURL.path,
                               dataDirectory: options.dataDir.path)
        d.voice = voice?.diagnostics(enabled: settings.voiceEnabled)
        return d
    }
}
