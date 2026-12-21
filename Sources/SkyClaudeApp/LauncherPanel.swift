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
                TextField("", text: $model.text, prompt: Text(Strings.placeholder).foregroundColor(.secondary.opacity(0.75)))
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .regular))
                    .focused($focused)
                    .accessibilityLabel(Strings.placeholder)
                KeyCap("↩", label: Strings.hintRun, prominent: true)
                    .opacity(model.text.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : 1)
                    .animation(.easeOut(duration: 0.12), value: model.text.isEmpty)
            }
            .padding(.horizontal, 22)
            .frame(height: 62)

            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)

            HStack(spacing: 10) {
                modeSwitch
                modelButton
                Spacer(minLength: 8)
                KeyCap("⇥", label: Strings.hintMode)
                KeyCap("⌘M", label: Strings.hintModel)
                KeyCap("↑", label: Strings.hintHistory)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
        }
        .frame(width: Theme.launcherWidth)
        .overlay(RoundedRectangle(cornerRadius: Theme.launcherCorner, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
        .onAppear { focused = true }
        .onChange(of: model.focusTick) { _, _ in focused = true }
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
    var onSubmit: ((String, TaskMode, String) -> Void)?
    /// The panel is open with this mode/model selected (used to pre-warm the model session).
    var onConfigure: ((TaskMode, String) -> Void)?
    /// Closed without submitting.
    var onDismiss: (() -> Void)?

    private let model = LauncherModel()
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
        hide(submitted: true)
        panel.orderOut(nil)                              // give the keyboard back right away, before the fade ends
        onSubmit?(prompt, mode, choice)
    }

    // MARK: Keys

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, event.window === self.panel else { return false }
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
            return false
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
