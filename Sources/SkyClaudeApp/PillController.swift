import AppKit
import SwiftUI
import SkyCore
import SkyMac

/// The status pill: a floating capsule that shows what the agent is doing, with a transcript, the confirm/ask
/// prompts and the result. Lives in one fixed-size transparent panel so nothing jumps when it grows.
@MainActor
final class PillController: NSObject {
    var onStop: (() -> Void)?
    var onOpenLauncher: (() -> Void)?
    /// Top-centre of the pill in top-left screen coordinates, after the user dragged it.
    var onPositionChanged: ((Point) -> Void)?
    /// True while the pointer is where the agent put it (not where the human pointed): the pill then lets clicks
    /// through to what is underneath, which is what the model saw.
    var pointerPlacedByAgent: () -> Bool = { false }
    /// An unanswered question is given up after this long, so a task never waits for ever.
    nonisolated static let askTimeout: TimeInterval = 120
    nonisolated static let confirmTimeout: TimeInterval = 60

    /// Voice input for answering prompts; nil when it is turned off or not installed.
    var voiceForPrompts: () -> VoiceService? = { nil }
    /// Reads questions aloud in hands-free tasks.
    var speaker: Speaker?
    /// A prompt's voice session is over: whoever else uses the voice service can take its callbacks back.
    var onVoiceReleased: () -> Void = {}

    let model = PillModel()
    private let panel: KeyPanel
    private let focus: FocusKeeper
    private static let size = NSSize(width: 460, height: 440)
    private static let topInset: CGFloat = 14

    private var confirmContinuation: CheckedContinuation<YesNoAnswer, Never>?
    private var voiceSession: PromptVoiceSession?
    private var voiceTrigger = VoiceTrigger()
    private var promptTimeout: (seconds: TimeInterval, fire: @MainActor () -> Void)?
    private var askContinuation: CheckedContinuation<String?, Never>?
    private var promptTimer: Timer?
    private var captionTimer: Timer?
    private var dismissTimer: Timer?
    private var stopFocusTimer: Timer?
    private var hitTimer: Timer?
    private var keyMonitor: Any?
    private var hovering = false
    private var dragStart: (origin: NSPoint, mouse: NSPoint)?
    private var position: Point?

    init(focus: FocusKeeper, position: Point?) {
        self.focus = focus
        self.position = position
        panel = KeyPanel.make(size: Self.size)
        super.init()
        panel.allowsKey = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.title = "SkyClaude Status"

        var actions = PillActions()
        actions.stop = { [weak self] in self?.onStop?() }
        actions.tapPill = { [weak self] in self?.tapped() }
        actions.allow = { [weak self] in self?.resolveConfirm(true) }
        actions.deny = { [weak self] in self?.denyOrSkip() }
        actions.submitAnswer = { [weak self] in self?.submitAnswer() }
        actions.mic = { [weak self] in self?.voiceSession?.toggleMic() }
        actions.dragChanged = { [weak self] in self?.dragChanged() }
        actions.dragEnded = { [weak self] in self?.dragEnded() }
        let host = NSHostingView(rootView: PillRootView(model: model, actions: actions))
        host.frame = NSRect(origin: .zero, size: Self.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
    }

    // MARK: - Task lifecycle

    func begin(prompt: String, mode: TaskMode) {
        dismissTimer?.invalidate()
        model.transcript = [.init(kind: .user, text: prompt)]
        model.mode = mode
        model.turn = 0
        model.startedAt = Date()
        model.summary = ""
        model.caption = nil
        model.expanded = false
        model.stopFocused = false
        model.phase = .thinking
        model.activity = Strings.thinking
        show()
        model.stage = .running
    }

    func setPhase(_ phase: AgentPhase) {
        guard model.stage == .running else { return }
        model.phase = phase
        switch phase {
        case .thinking: model.activity = model.turn <= 1 ? Strings.thinking : Strings.looking
        case .waitingForUser: model.activity = model.mode == .guide && model.prompt == nil ? Strings.yourTurn : Strings.waitingForYou
        case .paused: model.activity = Strings.pausedYouHaveControl
        case .acting, .idle, .finished: break
        }
    }

    func setActivity(_ text: String) {
        guard model.stage == .running, !text.isEmpty else { return }
        model.activity = text
    }

    func setTurn(_ turn: Int) { model.turn = turn }

    func say(_ text: String) {
        append(.init(kind: .say, text: text))
        show()
        model.caption = text
        captionTimer?.invalidate()
        captionTimer = schedule(6) { [weak self] in
            self?.model.caption = nil
            self?.hideIfIdle()
        }
    }

    /// Adds an executed command to the transcript. `description` is the plain-words form, nil for non-commands.
    func appendCommand(raw: String, description: String?, outcome: String) {
        if let command = CommandDescriber.command(raw: raw) {
            switch command {
            case .look, .say, .done, .fail, .clear: return          // shown elsewhere, or not worth a line
            default: break
            }
        }
        let ok = outcome == "ok" || outcome.hasPrefix("ok:") || outcome == "answered" || outcome.hasPrefix("approved")
        let failed = outcome.hasPrefix("error") || outcome.hasPrefix("denied")
        let detail: String? = outcome == "ok" ? nil : outcome.hasPrefix("ok: ") ? String(outcome.dropFirst(4)) : outcome
        append(.init(kind: ok ? .ok : failed ? .error : .note, text: description ?? raw, detail: detail))
    }

    func note(_ text: String) { append(.init(kind: .note, text: text)) }

    private func append(_ entry: PillModel.Entry) {
        model.transcript.append(entry)
        if model.transcript.count > 300 { model.transcript.removeFirst(model.transcript.count - 300) }
    }

    func finish(_ result: TaskResult) {
        releaseKey()
        model.stopFocused = false
        model.expanded = false
        model.summary = result.summary
        model.stage = .finished(result.status)
        dismissTimer?.invalidate()
        scheduleDismiss(after: 6)
    }

    private func scheduleDismiss(after seconds: TimeInterval) {
        dismissTimer = schedule(seconds) { [weak self] in
            guard let self, case .finished = self.model.stage else { return }
            if self.hovering { self.scheduleDismiss(after: 1); return }   // stays while the pointer rests on it
            self.model.stage = .hidden
            self.hideIfIdle()
        }
    }

    /// A confirm or ask is waiting for the user.
    var hasOpenPrompt: Bool { confirmContinuation != nil || askContinuation != nil }

    // MARK: - Confirm / ask

    /// Shows the question and waits. Strict: Return/Allow approves, Esc/Cancel denies, auto-deny after 60 s.
    /// Countdown: approves by itself after `seconds` unless cancelled; Tab (or Return) approves at once.
    func confirm(_ question: String, mode: ConfirmMode, seconds: Double) async -> Bool {
        await yesNo(question, irreversible: true, mode: mode, seconds: seconds, handsFree: false).yes
    }

    /// A yes/no question. `irreversible`: an approval (Allow / Cancel, optional countdown); otherwise a plain
    /// question (Yes / No, never answered by a countdown). `handsFree`: the question is read aloud and the answer
    /// is taken by voice, with the panel as the fallback; whichever answer comes first wins.
    func yesNo(_ question: String, irreversible: Bool, mode: ConfirmMode, seconds: Double, handsFree: Bool) async -> YesNoAnswer {
        cancelPrompts()
        // Nothing approves itself while the question is still being read out.
        let countdown = irreversible && mode == .countdown && !handsFree ? seconds : nil
        present(.confirm(question: question, countdown: countdown, irreversible: irreversible),
                kind: .yesNo(irreversible: irreversible), question: question, handsFree: handsFree)
        startPromptTimer(countdown ?? Self.confirmTimeout) { [weak self] in self?.resolveConfirm(countdown != nil) }
        return await withCheckedContinuation { confirmContinuation = $0 }
    }

    /// Shows the question with a text field. nil when the user skips it or does not answer within `timeout`.
    func ask(_ question: String, timeout: TimeInterval = PillController.askTimeout, handsFree: Bool = false) async -> String? {
        cancelPrompts()
        present(.ask(question: question), kind: .open, question: question, handsFree: handsFree)
        startPromptTimer(timeout) { [weak self] in self?.resolveAsk(nil) }
        return await withCheckedContinuation { askContinuation = $0 }
    }

    private func startPromptTimer(_ seconds: TimeInterval, _ fire: @escaping @MainActor () -> Void) {
        promptTimeout = (seconds, fire)
        promptTimer?.invalidate()
        promptTimer = schedule(seconds, fire)
    }

    /// The voice path ended without an answer: the panel waits on with its full timeout.
    private func restartPromptTimer() {
        guard hasOpenPrompt, let timeout = promptTimeout else { return }
        if case .confirm(_, let countdown?, _)? = model.prompt, countdown > 0 { return }      // a countdown keeps running
        model.promptStarted = Date()
        promptTimer?.invalidate()
        promptTimer = schedule(timeout.seconds, timeout.fire)
    }

    private func present(_ prompt: PillModel.Prompt, kind: VoiceDialogue.Kind, question: String, handsFree: Bool) {
        stopFocusTimer?.invalidate()
        model.stopFocused = false
        model.answer = ""
        model.promptStarted = Date()
        model.promptVoice = .off
        _ = voiceTrigger.cancel()
        show()
        model.prompt = prompt
        takeKey()

        if let voice = voiceForPrompts(), let speaker {
            let session = PromptVoiceSession(model: model, voice: voice, speaker: speaker, kind: kind, question: question,
                                             resolve: { [weak self] resolution in
                switch resolution {
                case .yesNo(let answer, let heard): self?.resolveConfirm(answer.yes, remark: answer.remark, heard: heard)
                case .text(let text): self?.resolveAsk(text)
                }
            }, onFallBack: { [weak self] in self?.restartPromptTimer() })
            voiceSession = session
            model.promptMic = true
            if handsFree { session.start(speaks: true) }
        } else {
            model.promptMic = false
            if handsFree {                                       // no voice input: at least read the question aloud
                speaker?.stop()
                speaker?.speak(SpeechText.shorten(question, limit: 400))
            }
        }
    }

    private func resolveConfirm(_ approved: Bool, remark: String? = nil, heard: String? = nil) {
        guard let continuation = confirmContinuation else { return }
        confirmContinuation = nil
        if case .confirm(let question, _, let irreversible)? = model.prompt {
            let verdict = irreversible ? (approved ? Strings.approved : Strings.denied) : (approved ? Strings.yes : Strings.no)
            append(.init(kind: approved ? .ok : (irreversible ? .error : .note), text: question,
                         detail: heard.map { "\(verdict) — „\($0)“" } ?? verdict))
        }
        endPrompt()
        continuation.resume(returning: YesNoAnswer(yes: approved, remark: remark))
    }

    private func resolveAsk(_ answer: String?) {
        guard let continuation = askContinuation else { return }
        askContinuation = nil
        if case .ask(let question)? = model.prompt {
            append(.init(kind: .note, text: question))
            if let answer { append(.init(kind: .user, text: answer)) }
        }
        endPrompt()
        continuation.resume(returning: answer)
    }

    private func endPrompt() {
        promptTimer?.invalidate()
        promptTimer = nil
        promptTimeout = nil
        if let session = voiceSession {                 // stops speech and closes the microphone, whoever answered
            voiceSession = nil
            session.end()
            onVoiceReleased()
        }
        _ = voiceTrigger.cancel()
        model.promptVoice = .off
        model.prompt = nil
        releaseKey()
        hideIfIdle()
    }

    private func submitAnswer() {
        let answer = model.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { NSSound.beep(); return }
        resolveAsk(answer)
    }

    private func denyOrSkip() {
        if confirmContinuation != nil { resolveConfirm(false) } else { resolveAsk(nil) }
    }

    /// Resolves any open prompt as "no" (task stopped or ended).
    func cancelPrompts() {
        resolveConfirm(false)
        resolveAsk(nil)
    }

    // MARK: - Stop focus (hotkey while a task runs)

    /// Expands the pill and arms Stop: Return or Space stops, Esc dismisses. Gives the keyboard back after a few seconds.
    func focusStop() {
        guard model.stage == .running, model.prompt == nil else { return }
        if model.stopFocused { releaseStopFocus(); return }
        model.expanded = true
        model.stopFocused = true
        takeKey()
        stopFocusTimer?.invalidate()
        stopFocusTimer = schedule(5) { [weak self] in self?.releaseStopFocus() }
    }

    private func releaseStopFocus() {
        stopFocusTimer?.invalidate()
        guard model.stopFocused else { return }
        model.stopFocused = false
        if model.prompt == nil { releaseKey() }
    }

    private func tapped() {
        switch model.stage {
        case .running: model.expanded.toggle()
        case .finished:
            dismissTimer?.invalidate()
            model.stage = .hidden
            hideIfIdle()
            onOpenLauncher?()
        case .hidden: break
        }
    }

    // MARK: - Keyboard

    private func takeKey() {
        focus.capture()
        panel.allowsKey = true
        panel.makeKeyAndOrderFront(nil)
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
                let consumed = MainActor.assumeIsolated { () -> Bool in
                    guard let self, event.window === self.panel else { return false }
                    if KeyPanel.isAgentEvent(event) { return false }       // the agent's keystrokes are not the user's
                    if event.type == .flagsChanged { self.handleFlags(event); return false }
                    self.performVoice(self.voiceTrigger.otherKeyPressed())  // ⌥L = @ is typing, not talking
                    return self.handleKey(event)
                }
                return consumed ? nil : event
            }
        }
    }

    /// Hands the keyboard back to the app the user was in, without hiding the pill.
    private func releaseKey() {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        guard panel.allowsKey else { return }
        panel.allowsKey = false
        if panel.isKeyWindow {
            panel.orderOut(nil)                    // resigning key returns key focus to the active app …
            panel.orderFrontRegardless()           // … and the pill is back before the next frame is drawn
        }
    }

    /// Either Option key held on its own = push-to-talk for the open prompt.
    private func handleFlags(_ event: NSEvent) {
        guard event.keyCode == 58 || event.keyCode == 61, voiceSession != nil, model.prompt != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if event.modifierFlags.contains(.option) {
            guard event.modifierFlags.intersection([.command, .control, .shift]).isEmpty else { return }
            voiceTrigger.keyDown(at: now)
            _ = schedule(voiceTrigger.holdThreshold) { [weak self] in
                guard let self, self.voiceSession != nil else { return }
                self.performVoice(self.voiceTrigger.holdElapsed(at: ProcessInfo.processInfo.systemUptime))
            }
        } else {
            performVoice(voiceTrigger.keyUp(at: now, autoSubmit: true))
        }
    }

    private func performVoice(_ action: VoiceTrigger.Action) {
        switch action {
        case .none: break
        case .start: voiceSession?.start(speaks: false)
        case .finish: voiceSession?.finishListening()
        case .cancel: voiceSession?.stopByUser(hint: nil)
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        let composing = (panel.firstResponder as? NSTextView)?.hasMarkedText() == true
        // While the voice side is busy, Esc only takes the question back to the keyboard; a second Esc answers no.
        if let session = voiceSession, session.isRunning, model.prompt != nil {
            if event.keyCode == 53 { _ = voiceTrigger.cancel(); session.stopByUser(hint: nil); return true }
            if case .ask? = model.prompt {
                if isReturn, model.answer.isEmpty, session.isListening { session.finishListening(); return true }
                if !isReturn, flags.isEmpty || flags == [.shift] { session.stopByUser(hint: nil) }   // typing takes over
            }
        }
        switch model.prompt {
        case .confirm(_, let countdown, _)?:
            if isReturn { resolveConfirm(true); return true }
            if event.keyCode == 48 { if countdown != nil { resolveConfirm(true) }; return true }    // Tab
            if event.keyCode == 53 { resolveConfirm(false); return true }                           // Esc
            return flags.isEmpty || flags == [.shift]            // swallow stray typing meant for the other app
        case .ask?:
            if composing { return false }
            if isReturn { submitAnswer(); return true }
            if event.keyCode == 53 { resolveAsk(nil); return true }
            return EditShortcuts.handle(event)
        case nil:
            guard model.stopFocused else { return false }
            if isReturn || event.keyCode == 49 { onStop?(); releaseStopFocus(); return true }       // Return, Space
            if event.keyCode == 53 { model.expanded = false; releaseStopFocus(); return true }
            return true
        }
    }

    // MARK: - Window

    private func show() {
        if !panel.isVisible {
            placePanel()
            panel.orderFrontRegardless()
        }
        if hitTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateHitTesting() }
            }
            RunLoop.main.add(timer, forMode: .common)
            hitTimer = timer
        }
    }

    private func hideIfIdle() {
        guard model.stage == .hidden, model.prompt == nil, model.caption == nil else { return }
        _ = schedule(0.4) { [weak self] in                       // let the fade-out finish
            guard let self, self.model.stage == .hidden, self.model.prompt == nil, self.model.caption == nil else { return }
            self.panel.orderOut(nil)
            self.hitTimer?.invalidate()
            self.hitTimer = nil
        }
    }

    /// The panel is mostly empty: let clicks through unless the pointer is over one of the visible blocks.
    private func updateHitTesting() {
        let mouse = NSEvent.mouseLocation
        let frame = panel.frame
        let inside = model.hitRects.contains { r in
            NSRect(x: frame.minX + r.minX, y: frame.maxY - r.maxY, width: r.width, height: r.height).insetBy(dx: -2, dy: -2).contains(mouse)
        }
        hovering = inside
        // A pointer parked on the pill by the agent does not count: its click belongs to the window underneath.
        let ignore = (!inside || pointerPlacedByAgent()) && dragStart == nil
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
    }

    private func placePanel() {
        let primary = NSScreen.screens.first ?? NSScreen.main
        let primaryHeight = NSScreen.primaryHeight
        var top: Point
        if let p = position {
            top = p
        } else {
            let visible = primary?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1470, height: 900)
            top = Point(x: visible.midX, y: primaryHeight - visible.maxY + 4)
        }
        var origin = NSPoint(x: top.x - Self.size.width / 2, y: primaryHeight - top.y + Self.topInset - Self.size.height)
        // Keep the pill itself on some screen even if displays changed since it was dragged.
        let pillRect = NSRect(x: top.x - Theme.pillWidth / 2, y: primaryHeight - top.y - Theme.pillHeight, width: Theme.pillWidth, height: Theme.pillHeight)
        if !NSScreen.screens.contains(where: { $0.frame.contains(pillRect) }), let visible = primary?.visibleFrame {
            top = Point(x: visible.midX, y: primaryHeight - visible.maxY + 4)
            origin = NSPoint(x: top.x - Self.size.width / 2, y: primaryHeight - top.y + Self.topInset - Self.size.height)
        }
        panel.setFrameOrigin(origin)
    }

    private func dragChanged() {
        let mouse = NSEvent.mouseLocation
        if dragStart == nil { dragStart = (panel.frame.origin, mouse) }
        guard let start = dragStart else { return }
        panel.setFrameOrigin(NSPoint(x: start.origin.x + mouse.x - start.mouse.x, y: start.origin.y + mouse.y - start.mouse.y))
    }

    private func dragEnded() {
        guard dragStart != nil else { return }
        dragStart = nil
        let frame = panel.frame
        let top = Point(x: frame.midX, y: NSScreen.primaryHeight - frame.maxY + Self.topInset)
        position = top
        onPositionChanged?(top)
    }

    private func schedule(_ seconds: TimeInterval, _ body: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { body() } }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
