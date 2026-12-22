import AppKit
import SwiftUI
import SkyCore

@MainActor
final class LauncherModel: ObservableObject {
    @Published var text = ""
    @Published var mode: TaskMode = .doIt
    @Published var model: ModelChoice = .fast
    @Published var focusTick = 0
    var history: [String] = []
    var historyIndex = -1            // -1 = the user's own draft
    var draft = ""
    /// Mode or model was changed with the mouse.
    var configured: (() -> Void)?

    // Voice input
    static let levelCount = 30
    @Published var voice: VoiceState = .idle
    @Published var levels: [Float] = Array(repeating: 0, count: LauncherModel.levelCount)
    @Published var voiceEnabled = false
    @Published var voiceAvailable = false
    @Published var voiceReason = ""
    /// One line under the field: why voice input did not work.
    @Published var hint: String?
    var micClicked: (() -> Void)?

    var voiceBusy: Bool { voice == .listening || voice == .transcribing }
}

// MARK: - View

struct LauncherView: View {
    @ObservedObject var model: LauncherModel
    @FocusState private var focused: Bool
    @Namespace private var modeSpace

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "cursorarrow.rays")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 28)
                ZStack(alignment: .leading) {
                    // The field stays in place (and keeps focus) while voice input covers it.
                    TextField("", text: $model.text, prompt: Text(Strings.placeholder).foregroundColor(.secondary.opacity(0.75)))
                        .textFieldStyle(.plain)
                        .font(.system(size: 22, weight: .regular))
                        .focused($focused)
                        .accessibilityLabel(Strings.placeholder)
                        .opacity(model.voiceBusy ? 0 : 1)
                    if model.voice == .listening {
                        HStack(spacing: 14) {
                            Waveform(levels: model.levels)
                            Text(Strings.listening).font(.system(size: 17, weight: .regular)).foregroundStyle(.secondary)
                        }
                        .transition(.opacity)
                    } else if model.voice == .transcribing {
                        HStack(spacing: 12) {
                            ProgressView().controlSize(.small)
                            Text(Strings.transcribing).font(.system(size: 17, weight: .regular)).foregroundStyle(.secondary)
                        }
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeOut(duration: 0.15), value: model.voice)
                if !model.voiceBusy {
                    KeyCap("↩", label: Strings.hintRun, prominent: true)
                        .opacity(model.text.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : 1)
                        .animation(.easeOut(duration: 0.12), value: model.text.isEmpty)
                }
                if model.voiceEnabled { micButton }
            }
            .padding(.leading, 22)
            .padding(.trailing, model.voiceEnabled ? 14 : 22)
            .frame(height: 62)

            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)

            HStack(spacing: 10) {
                modeSwitch
                modelButton
                Spacer(minLength: 8)
                if let hint = model.hint {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10, weight: .semibold))
                        Text(hint).font(.system(size: 11, weight: .medium)).lineLimit(2).truncationMode(.tail)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: 320, alignment: .trailing)
                    .foregroundStyle(Theme.failure)
                    .help(hint)
                    .transition(.opacity)
                } else {
                    KeyCap("⇥", label: Strings.hintMode)
                    KeyCap("⌘M", label: Strings.hintModel)
                    if model.voiceEnabled && model.voiceAvailable {
                        KeyCap("⌥", label: Strings.hintTalk)
                    } else {
                        KeyCap("↑", label: Strings.hintHistory)
                    }
                }
            }
            .animation(.easeOut(duration: 0.15), value: model.hint)
            .padding(.horizontal, 14)
            .frame(height: 44)
        }
        .frame(width: Theme.launcherWidth)
        .overlay(RoundedRectangle(cornerRadius: Theme.launcherCorner, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
        .onAppear { focused = true }
        .onChange(of: model.focusTick) { _, _ in focused = true }
    }

    private var micButton: some View {
        let listening = model.voice == .listening
        let usable = model.voiceAvailable && model.voice != .transcribing
        return Button {
            model.micClicked?()
        } label: {
            Image(systemName: model.voiceAvailable ? (listening ? "mic.fill" : "mic") : "mic.slash")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(listening ? Color.white : Color.primary.opacity(model.voiceAvailable ? 0.7 : 0.35))
                .frame(width: 34, height: 34)
                .background(Circle().fill(listening ? Theme.accent : Color.primary.opacity(0.07)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!usable)
        .help(model.voiceAvailable ? (listening ? Strings.voiceStop : Strings.voiceStart) : model.voiceReason)
        .accessibilityLabel(listening ? Strings.voiceStop : Strings.voiceStart)
        .animation(.easeOut(duration: 0.15), value: listening)
    }

    private var modeSwitch: some View {
        HStack(spacing: 2) {
            modeSegment(.doIt, Strings.modeDo, "cursorarrow.click.2")
            modeSegment(.guide, Strings.modeGuide, "scope")
        }
        .padding(2)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
    }

    private func modeSegment(_ mode: TaskMode, _ title: String, _ symbol: String) -> some View {
        let selected = model.mode == mode
        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { model.mode = mode }
            model.configured?()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.7))
            .padding(.horizontal, 11)
            .frame(height: 24)
            .background {
                if selected {
                    Capsule().fill(Theme.accent).matchedGeometryEffect(id: "mode", in: modeSpace)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var modelButton: some View {
        Button {
            model.model = model.model.next
            model.configured?()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: model.model.symbol).font(.system(size: 11, weight: .medium)).frame(width: 14)
                Text(model.model.label).font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.5)
            }
            .foregroundStyle(Color.primary.opacity(0.75))
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(model.model.rawValue.capitalized)
    }
}

/// Live input level: the most recent values as bars, newest on the right.
struct Waveform: View {
    var levels: [Float]

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(Theme.accent.opacity(0.55 + 0.45 * Double(level)))
                    .frame(width: 3, height: 4 + CGFloat(min(1, max(0, level))) * 26)
            }
        }
        .frame(height: 32)
        .animation(.linear(duration: 0.06), value: levels)
        .accessibilityHidden(true)
    }
}

/// A key hint: the key in a small rounded cap, followed by what it does.
struct KeyCap: View {
    var key: String
    var label: String
    var prominent = false
    init(_ key: String, label: String, prominent: Bool = false) { self.key = key; self.label = label; self.prominent = prominent }

    var body: some View {
        HStack(spacing: 5) {
            Text(key)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(prominent ? Theme.accent : Color.primary.opacity(0.6))
                .padding(.horizontal, 5)
                .frame(minWidth: 20, minHeight: 19)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(prominent ? Theme.accent.opacity(0.14) : Color.primary.opacity(0.07)))
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .fixedSize()
    }
}

// MARK: - Controller

/// The prompt panel: floats near the top of the screen with the pointer, takes keys without activating the app.
@MainActor
final class LauncherController: NSObject, NSWindowDelegate {
    /// (prompt, mode, model id) — called after the panel has been hidden.
    /// The last value tells whether the task was dictated (voice input put text into the field).
    var onSubmit: ((String, TaskMode, String, Bool) -> Void)?
    private var spoken = false
    /// The panel is open with this mode/model selected (used to pre-warm the model session).
    var onConfigure: ((TaskMode, String) -> Void)?
    /// Closed without submitting.
    var onDismiss: (() -> Void)?

    /// Current settings (voice options are read each time they matter).
    var settings: () -> AppSettings = { AppSettings() }
    /// Voice input; nil = not offered. Replaceable (the language setting creates a new service).
    var voice: VoiceService? { didSet { oldValue?.cancel(); wireVoice() } }

    private let model = LauncherModel()
    private var trigger = VoiceTrigger(holdThreshold: 0.35)   // a little longer: the left Option key is also used for typing
    private let panel: KeyPanel
    private let focus: FocusKeeper
    private var keyMonitor: Any?
    private(set) var isShown = false
    private static let size = NSSize(width: Theme.launcherWidth, height: 107)

    init(focus: FocusKeeper) {
        self.focus = focus
        panel = KeyPanel.make(size: Self.size)
        super.init()
        panel.hasShadow = true
        panel.delegate = self
        panel.title = "SkyClaude"

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: Self.size))
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = Self.maskImage(radius: Theme.launcherCorner)
        let host = NSHostingView(rootView: LauncherView(model: model))
        host.frame = effect.bounds
        host.autoresizingMask = [.width, .height]
        effect.addSubview(host)
        panel.contentView = effect
        model.configured = { [weak self] in
            guard let self else { return }
            self.onConfigure?(self.model.mode, self.model.model.rawValue)
        }
        model.micClicked = { [weak self] in
            guard let self else { return }
            self.perform(self.trigger.toggle())
        }
    }

    // MARK: Voice

    /// Takes the voice service's callbacks (back) for the launcher.
    func rewireVoice() { wireVoice() }

    private func wireVoice() {
        voice?.onState = { [weak self] state in
            guard let self else { return }
            if case .error(let message) = state {
                _ = self.trigger.cancel()
                self.model.hint = message
                self.model.voice = .idle
            } else {
                self.model.voice = state
            }
        }
        voice?.onLevel = { [weak self] level in
            guard let self, self.model.voice == .listening else { return }
            self.model.levels.removeFirst()
            self.model.levels.append(level)
        }
        voice?.onAutoStop = { [weak self] in
            guard let self else { return }
            self.perform(self.trigger.autoStop(autoSubmit: self.settings().voiceAutoSubmit))
        }
    }

    /// Voice controls for this showing: offered when enabled, usable when whisper and its model are installed.
    private func prepareVoice() {
        model.hint = nil
        model.voice = .idle
        _ = trigger.cancel()
        guard let voice, settings().voiceEnabled else { model.voiceEnabled = false; return }
        let availability = voice.availability()
        model.voiceEnabled = true
        model.voiceAvailable = availability.ok
        model.voiceReason = availability.reason
        if availability.ok { voice.prewarm() }                 // loads the model; no microphone, no prompt
    }

    private func perform(_ action: VoiceTrigger.Action) {
        if action != .none { Log.info("voice: \(action)") }
        switch action {
        case .none:
            break
        case .start:
            guard let voice, model.voiceEnabled, model.voiceAvailable else {
                _ = trigger.cancel()
                if model.voiceEnabled { model.hint = model.voiceReason }
                return
            }
            model.hint = nil
            model.levels = Array(repeating: 0, count: LauncherModel.levelCount)
            voice.startListening()
        case .finish(let submitAfter):
            finishVoice(submitAfter: submitAfter)
        case .cancel:
            voice?.cancel()
        }
    }

    private func finishVoice(submitAfter: Bool) {
        guard let voice, model.voice == .listening else { return }
        Task { [weak self] in
            guard let text = try? await voice.finish() else { return }      // errors arrive through onState; cancel is silent
            guard let self, self.isShown else { return }
            let heard = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !heard.isEmpty else { self.model.hint = Strings.voiceNothingHeard; return }
            self.model.historyIndex = -1
            self.model.text = self.model.text.isEmpty ? heard : self.model.text + " " + heard
            self.spoken = true
            if submitAfter {
                self.submit()
            } else {
                DispatchQueue.main.async { [weak self] in self?.editor?.moveToEndOfDocument(nil) }
            }
        }
    }

    private func cancelVoice() {
        _ = trigger.cancel()
        if model.voiceBusy { voice?.cancel() }
        model.voice = .idle
    }

    /// Either Option key held on its own for a moment = push-to-talk.
    private func handleFlags(_ event: NSEvent) {
        guard event.keyCode == 58 || event.keyCode == 61, model.voiceEnabled else { return }   // left / right Option
        let now = ProcessInfo.processInfo.systemUptime
        let others: NSEvent.ModifierFlags = [.command, .control, .shift]
        if event.modifierFlags.contains(.option) {
            guard event.modifierFlags.intersection(others).isEmpty else { return }           // a shortcut, not talking
            Log.info("voice: option key down (key code \(event.keyCode))")
            trigger.keyDown(at: now)
            let delay = trigger.holdThreshold
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.isShown else { return }
                self.perform(self.trigger.holdElapsed(at: ProcessInfo.processInfo.systemUptime))
            }
        } else {
            perform(trigger.keyUp(at: now, autoSubmit: settings().voiceAutoSubmit))
        }
    }

    private static func maskImage(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    func toggle(defaults: AppSettings, history: [String]) {
        if isShown { hide(submitted: false) } else { show(defaults: defaults, history: history) }
    }

    func show(defaults: AppSettings, history: [String]) {
        guard !isShown else { panel.makeKeyAndOrderFront(nil); return }
        isShown = true
        focus.capture()
        model.mode = defaults.defaultMode
        model.model = ModelChoice(model: defaults.defaultModel)
        model.history = history
        model.historyIndex = -1
        prepareVoice()
        if model.text.isEmpty { spoken = false }

        let screen = NSScreen.withPointer.frame
        let origin = NSPoint(x: (screen.midX - Self.size.width / 2).rounded(),
                             y: (screen.maxY - screen.height * 0.22 - Self.size.height).rounded())
        panel.setFrame(NSRect(origin: NSPoint(x: origin.x, y: origin.y + 8), size: Self.size), display: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        model.focusTick += 1
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(origin)
        }
        installKeyMonitor()
        onConfigure?(model.mode, model.model.rawValue)
    }

    func hide(submitted: Bool) {
        guard isShown else { return }
        isShown = false
        removeKeyMonitor()
        cancelVoice()
        if submitted { model.text = ""; model.draft = "" }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.1
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isShown else { return }
                self.panel.orderOut(nil)
            }
        })
        if !submitted { onDismiss?() }
    }

    func windowDidResignKey(_ notification: Notification) {
        if isShown { hide(submitted: false) }           // the user clicked elsewhere
    }

    private func submit() {
        let prompt = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { NSSound.beep(); return }
        let mode = model.mode, choice = model.model.rawValue
        let dictated = spoken
        hide(submitted: true)
        panel.orderOut(nil)                              // give the keyboard back right away, before the fade ends
        onSubmit?(prompt, mode, choice, dictated)
    }

    // MARK: Keys

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, event.window === self.panel else { return false }
                if KeyPanel.isAgentEvent(event) { return false }
                if event.type == .flagsChanged { self.handleFlags(event); return false }
                // Typing with Option held (⌥L = @) is typing, not push-to-talk.
                self.perform(self.trigger.otherKeyPressed())
                return self.handleKey(event)
            }
            return consumed ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
    }

    private var editor: NSTextView? { panel.firstResponder as? NSTextView }

    /// True when the key was consumed.
    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if editor?.hasMarkedText() == true { return false }             // an input method is composing
        if model.voiceBusy {
            // The field is covered: Esc cancels listening first, Return ends it; nothing is typed blind.
            if event.keyCode == 53 { cancelVoice(); return true }
            if event.keyCode == 36 || event.keyCode == 76, trigger.active != nil {
                _ = trigger.cancel()
                finishVoice(submitAfter: false)
            }
            return !flags.contains(.command)
        }
        switch (event.keyCode, flags) {
        case (53, []):                                                    // Esc
            hide(submitted: false); return true
        case (36, []), (76, []):                                          // Return, Enter
            submit(); return true
        case (48, []), (48, [.shift]):                                    // Tab
            setMode(model.mode == .doIt ? .guide : .doIt); return true
        case (18, [.command]):                                            // ⌘1
            setMode(.doIt); return true
        case (19, [.command]):                                            // ⌘2
            setMode(.guide); return true
        case (46, [.command]):                                            // ⌘M
            model.model = model.model.next
            onConfigure?(model.mode, model.model.rawValue)
            return true
        case (126, []):                                                   // ↑
            guard model.text.isEmpty || model.historyIndex >= 0 else { return false }
            recall(older: true); return true
        case (125, []):                                                   // ↓
            guard model.historyIndex >= 0 else { return false }
            recall(older: false); return true
        default:
            return EditShortcuts.handle(event)
        }
    }

    private func setMode(_ mode: TaskMode) {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { model.mode = mode }
        onConfigure?(mode, model.model.rawValue)
    }

    private func recall(older: Bool) {
        if older {
            guard model.historyIndex + 1 < model.history.count else { return }
            if model.historyIndex == -1 { model.draft = model.text }
            model.historyIndex += 1
            model.text = model.history[model.historyIndex]
        } else if model.historyIndex > 0 {
            model.historyIndex -= 1
            model.text = model.history[model.historyIndex]
        } else {
            model.historyIndex = -1
            model.text = model.draft
        }
        DispatchQueue.main.async { [weak self] in self?.editor?.moveToEndOfDocument(nil) }
    }
}
