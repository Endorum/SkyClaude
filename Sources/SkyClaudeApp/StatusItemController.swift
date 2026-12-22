import AppKit
import SkyCore

/// Menu bar item: a template glyph that mirrors the agent's phase, and the app's only menu.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private unowned let app: AppController
    private let item: NSStatusItem
    private let menu = NSMenu()

    init(app: AppController) {
        self.app = app
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        item.button?.toolTip = "SkyClaude"
        update(phase: .idle)
    }

    func update(phase: AgentPhase) {
        let symbol: String
        switch phase {
        case .idle, .finished: symbol = "cursorarrow.rays"
        case .thinking: symbol = "ellipsis"
        case .acting: symbol = "cursorarrow.click.2"
        case .waitingForUser: symbol = "hand.raised"
        case .paused: symbol = "pause"
        }
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "SkyClaude")?.withSymbolConfiguration(config)
        image?.isTemplate = true
        item.button?.image = image
    }

    func refresh() {}                                    // the menu is rebuilt each time it opens

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = app.settings

        let ask = add(Strings.menuAsk, #selector(askAction))
        if let (key, mask) = Self.keyEquivalent(for: s.hotkey), app.hotkeyRegistered {
            ask.keyEquivalent = key
            ask.keyEquivalentModifierMask = mask
        }
        let stop = add(Strings.menuStop, #selector(stopAction))
        stop.isEnabled = app.isBusy
        if let (key, mask) = Self.keyEquivalent(for: s.stopHotkey) {
            stop.keyEquivalent = key
            stop.keyEquivalentModifierMask = mask
        }

        menu.addItem(.separator())
        let header = NSMenuItem(title: Strings.menuRecent, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        let recent = app.recentTasks(limit: 8)
        if recent.isEmpty {
            let none = NSMenuItem(title: Strings.menuNoRecent, action: nil, keyEquivalent: "")
            none.isEnabled = false
            none.indentationLevel = 1
            menu.addItem(none)
        }
        for record in recent {
            let entry = add(CommandDescriber.truncate(record.prompt, 46), #selector(revealAction(_:)))
            entry.representedObject = record.id
            entry.image = Self.statusImage(record.status)
            entry.toolTip = record.summary.isEmpty ? record.prompt : record.summary
        }

        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: Strings.menuSettings, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        settingsItem.submenu = sub
        menu.addItem(settingsItem)

        func choice(_ parent: NSMenu, _ title: String, _ options: [(String, String, Bool)], _ action: Selector) {
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu()
            for (label, value, on) in options {
                let o = NSMenuItem(title: label, action: action, keyEquivalent: "")
                o.target = self
                o.representedObject = value
                o.state = on ? .on : .off
                m.addItem(o)
            }
            entry.submenu = m
            parent.addItem(entry)
        }
        choice(sub, Strings.menuDefaultMode, [(Strings.modeDo, TaskMode.doIt.rawValue, s.defaultMode == .doIt),
                                              (Strings.modeGuide, TaskMode.guide.rawValue, s.defaultMode == .guide)], #selector(setMode(_:)))
        choice(sub, Strings.menuModel, ModelChoice.allCases.map { ("\($0.label) (\($0.rawValue.capitalized))", $0.rawValue, s.defaultModel == $0.rawValue) },
               #selector(setModel(_:)))
        choice(sub, Strings.menuConfirm, [(Strings.menuConfirmStrict, ConfirmMode.strict.rawValue, s.confirmMode == .strict),
                                          (Strings.menuConfirmCountdown, ConfirmMode.countdown.rawValue, s.confirmMode == .countdown)],
               #selector(setConfirm(_:)))
        choice(sub, Strings.menuSpeed, [(Strings.speedDeliberate, ActionSpeed.deliberate.rawValue, s.speed == .deliberate),
                                        (Strings.speedBalanced, ActionSpeed.balanced.rawValue, s.speed == .balanced),
                                        (Strings.speedFast, ActionSpeed.fast.rawValue, s.speed == .fast)], #selector(setSpeed(_:)))
        let voiceItem = NSMenuItem(title: Strings.menuVoice, action: nil, keyEquivalent: "")
        let voiceMenu = NSMenu()
        voiceMenu.autoenablesItems = false
        func toggle(_ title: String, _ on: Bool, _ action: Selector, enabled: Bool = true) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.state = on ? .on : .off
            entry.isEnabled = enabled
            voiceMenu.addItem(entry)
        }
        toggle(Strings.menuVoiceEnabled, s.voiceEnabled, #selector(toggleVoice))
        toggle(Strings.menuVoiceAutoSubmit, s.voiceAutoSubmit, #selector(toggleVoiceAutoSubmit), enabled: s.voiceEnabled)
        choice(voiceMenu, Strings.menuVoiceLanguage, [(Strings.menuVoiceAuto, "auto", s.voiceLanguage == "auto"),
                                                      ("Deutsch", "de", s.voiceLanguage == "de"),
                                                      ("English", "en", s.voiceLanguage == "en")], #selector(setVoiceLanguage(_:)))
        choice(voiceMenu, Strings.menuVoiceReplies, [(Strings.menuVoiceRepliesAuto, VoiceReplies.auto.rawValue, s.voiceReplies == .auto),
                                                     (Strings.menuVoiceRepliesAlways, VoiceReplies.always.rawValue, s.voiceReplies == .always),
                                                     (Strings.menuVoiceRepliesNever, VoiceReplies.never.rawValue, s.voiceReplies == .never)],
               #selector(setVoiceReplies(_:)))
        voiceMenu.addItem(.separator())
        toggle(Strings.menuSpeakReplies, s.speakReplies, #selector(toggleSpeakReplies))
        voiceItem.submenu = voiceMenu
        sub.addItem(voiceItem)
        sub.addItem(.separator())
        let glow = NSMenuItem(title: Strings.menuEdgeGlow, action: #selector(toggleGlow), keyEquivalent: "")
        glow.target = self
        glow.state = s.showEdgeGlow ? .on : .off
        sub.addItem(glow)

        if app.isDemo {
            let demo = NSMenuItem(title: Strings.menuDemo, action: nil, keyEquivalent: "")
            let m = NSMenu()
            for scenario in DemoScenario.allCases {
                let o = NSMenuItem(title: scenario.rawValue, action: #selector(demoAction(_:)), keyEquivalent: "")
                o.target = self
                o.representedObject = scenario.rawValue
                o.isEnabled = !app.isBusy
                m.addItem(o)
            }
            m.autoenablesItems = false
            demo.submenu = m
            menu.addItem(demo)
        }

        add(Lang.current.pick("Open Memory (what SkyClaude has learned)…", "Gedächtnis öffnen (was SkyClaude gelernt hat)…"), #selector(memoryAction))
        add(Strings.menuLogs, #selector(logsAction))
        menu.addItem(.separator())
        let quit = add(Strings.menuQuit, #selector(quitAction))
        quit.keyEquivalent = "q"
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        menu.addItem(entry)
        return entry
    }

    private static func statusImage(_ status: TaskStatus) -> NSImage? {
        let (symbol, color): (String, NSColor)
        switch status {
        case .done: (symbol, color) = ("checkmark.circle.fill", Theme.successNS)
        case .failed: (symbol, color) = ("xmark.circle.fill", Theme.failureNS)
        case .stopped: (symbol, color) = ("stop.circle.fill", .secondaryLabelColor)
        case .needsInput: (symbol, color) = ("questionmark.circle.fill", Theme.cautionNS)
        case .running: (symbol, color) = ("circle.dotted", .secondaryLabelColor)
        }
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular).applying(.init(paletteColors: [.white, color]))
        return NSImage(systemSymbolName: symbol, accessibilityDescription: status.rawValue)?.withSymbolConfiguration(config)
    }

    /// Menu key equivalent that displays a hotkey combo ("ctrl+opt+space" → ⌃⌥Space). Display only.
    static func keyEquivalent(for combo: String) -> (String, NSEvent.ModifierFlags)? {
        guard let canonical = KeyNames.normalize(combo) else { return nil }
        var parts = canonical.components(separatedBy: "+")
        if canonical.hasSuffix("+") { parts = Array(parts.dropLast(2)) + ["+"] }
        guard let key = parts.last else { return nil }
        var mask: NSEvent.ModifierFlags = []
        for m in parts.dropLast() {
            switch m {
            case "ctrl": mask.insert(.control)
            case "opt": mask.insert(.option)
            case "shift": mask.insert(.shift)
            case "cmd": mask.insert(.command)
            default: break
            }
        }
        let named: [String: String] = ["space": " ", "return": "\r", "tab": "\t", "esc": "\u{1B}", "delete": "\u{8}"]
        if let k = named[key] { return (k, mask) }
        return key.count == 1 ? (key, mask) : nil
    }

    // MARK: Actions

    @objc private func askAction() { app.showLauncher() }
    @objc private func stopAction() { app.stopTask(reason: "menu") }
    @objc private func logsAction() { app.openLogsFolder() }
    @objc private func memoryAction() { app.openMemory() }
    @objc private func quitAction() { app.requestQuit(reason: "menu") }
    @objc private func toggleGlow() { app.updateSettings { $0.showEdgeGlow.toggle() } }

    @objc private func toggleVoice() { app.updateSettings { $0.voiceEnabled.toggle() } }
    @objc private func toggleVoiceAutoSubmit() { app.updateSettings { $0.voiceAutoSubmit.toggle() } }
    @objc private func toggleSpeakReplies() { app.updateSettings { $0.speakReplies.toggle() } }
    @objc private func setVoiceReplies(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let value = VoiceReplies(rawValue: raw) else { return }
        app.updateSettings { $0.voiceReplies = value }
    }

    @objc private func setVoiceLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        app.updateSettings { $0.voiceLanguage = raw }
    }

    @objc private func revealAction(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { app.revealTask(id) }
    }

    @objc private func setMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = TaskMode(rawValue: raw) else { return }
        app.updateSettings { $0.defaultMode = mode }
    }

    @objc private func setModel(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        app.updateSettings { $0.defaultModel = raw }
    }

    @objc private func setConfirm(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = ConfirmMode(rawValue: raw) else { return }
        app.updateSettings { $0.confirmMode = mode }
    }

    @objc private func setSpeed(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let speed = ActionSpeed(rawValue: raw) else { return }
        app.updateSettings { $0.speed = speed }
    }

    @objc private func demoAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let scenario = DemoScenario(rawValue: raw) else { return }
        app.runDemo(scenario)
    }
}
