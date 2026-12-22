import AppKit
import SwiftUI
import SkyCore
import SkyMac

/// Colours and metrics shared by all SkyClaude surfaces. One warm accent; everything else is system material.
enum Theme {
    /// Warm coral. Slightly brighter in dark appearance so it keeps its weight on dark material.
    static let accentNS = NSColor(name: "SkyAccent") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 1.00, green: 0.50, blue: 0.34, alpha: 1)
            : NSColor(srgbRed: 0.93, green: 0.38, blue: 0.22, alpha: 1)
    }
    /// Overlay strokes sit on arbitrary content, so they use one fixed tone in both appearances.
    static let overlayAccent = NSColor(srgbRed: 1.00, green: 0.47, blue: 0.30, alpha: 1)
    /// Calmer tint for the screen-edge glow in guide mode.
    static let guideTint = NSColor(srgbRed: 0.36, green: 0.72, blue: 0.80, alpha: 1)
    static let successNS = NSColor(srgbRed: 0.24, green: 0.72, blue: 0.45, alpha: 1)
    static let failureNS = NSColor(srgbRed: 0.90, green: 0.30, blue: 0.28, alpha: 1)
    static let cautionNS = NSColor(srgbRed: 0.95, green: 0.66, blue: 0.20, alpha: 1)

    static let accent = Color(nsColor: accentNS)
    static let success = Color(nsColor: successNS)
    static let failure = Color(nsColor: failureNS)
    static let caution = Color(nsColor: cautionNS)

    static let launcherWidth: CGFloat = 640
    static let launcherCorner: CGFloat = 18
    static let pillWidth: CGFloat = 392
    static let pillHeight: CGFloat = 44
    static let cardCorner: CGFloat = 16
}

/// User-facing strings, English and German.
enum Strings {
    static var lang: Lang { Lang.current }
    private static func t(_ en: String, _ de: String) -> String { lang.pick(en, de) }

    static var placeholder: String { t("What should I do?", "Was soll ich tun?") }
    static var modeDo: String { t("Do it", "Erledigen") }
    static var modeGuide: String { t("Guide", "Anleiten") }
    static var modelFast: String { t("Fast", "Schnell") }
    static var modelBalanced: String { t("Balanced", "Ausgewogen") }
    static var modelDeep: String { t("Deep", "Gründlich") }
    static var hintMode: String { t("mode", "Modus") }
    static var hintModel: String { t("model", "Modell") }
    static var hintRun: String { t("run", "starten") }
    static var hintHistory: String { t("history", "Verlauf") }

    static var readingAloud: String { t("Reading the question…", "Ich lese die Frage vor…") }
    static var voiceFallBack: String { t("I didn't catch that — please answer here.", "Das habe ich nicht verstanden – bitte antworte hier.") }
    static var voiceAnswer: String { t("Answer by voice (or hold ⌥)", "Per Sprache antworten (oder ⌥ halten)") }
    static var yesNoTitle: String { t("Quick question", "Kurze Frage") }
    static var yes: String { t("Yes", "Ja") }
    static var no: String { t("No", "Nein") }
    static var menuVoiceReplies: String { t("Spoken Questions", "Gesprochene Rückfragen") }
    static var menuVoiceRepliesAuto: String { t("For Tasks Started by Voice", "Bei per Sprache gestarteten Aufgaben") }
    static var menuVoiceRepliesAlways: String { t("Always", "Immer") }
    static var menuVoiceRepliesNever: String { t("Never", "Nie") }
    static var listening: String { t("Listening…", "Ich höre zu…") }
    static var transcribing: String { t("Transcribing…", "Schreibe mit…") }
    static var voiceStart: String { t("Dictate (or hold right ⌥)", "Diktieren (oder rechte ⌥ halten)") }
    static var voiceStop: String { t("Stop listening", "Zuhören beenden") }
    static var voiceNothingHeard: String { t("I didn't catch anything.", "Ich habe nichts verstanden.") }
    static var hintTalk: String { t("hold to talk", "halten & sprechen") }
    static var menuVoice: String { t("Voice", "Sprache") }
    static var menuVoiceEnabled: String { t("Voice Input", "Spracheingabe") }
    static var menuVoiceAutoSubmit: String { t("Run When I Release the Key", "Beim Loslassen der Taste starten") }
    static var menuVoiceLanguage: String { t("Language", "Sprache") }
    static var menuVoiceAuto: String { t("Automatic", "Automatisch") }
    static var menuSpeakReplies: String { t("Speak Replies", "Antworten vorlesen") }

    static var thinking: String { t("Thinking…", "Denke nach…") }
    static var looking: String { t("Looking at the screen", "Sehe auf den Bildschirm") }
    static var working: String { t("Working…", "Arbeite…") }
    static var waitingForYou: String { t("Waiting for you", "Warte auf dich") }
    static var yourTurn: String { t("Your turn — I'm watching", "Du bist dran – ich schaue zu") }
    static var pausedYouHaveControl: String { t("Paused — you have control", "Pausiert – du steuerst") }
    static var stop: String { t("Stop", "Stopp") }
    static var stopHint: String { t("Stop the task", "Aufgabe stoppen") }
    static var turn: String { t("turn", "Schritt") }
    static var youTookControl: String { t("You took control — waiting until you are done", "Du hast übernommen – ich warte, bis du fertig bist") }

    static var allow: String { t("Allow", "Erlauben") }
    static var cancel: String { t("Cancel", "Abbrechen") }
    static var send: String { t("Answer", "Antworten") }
    static var skip: String { t("Skip", "Überspringen") }
    static var confirmTitle: String { t("Approve this step?", "Diesen Schritt erlauben?") }
    static var askTitle: String { t("SkyClaude needs your input", "SkyClaude braucht eine Angabe") }
    static var askPlaceholder: String { t("Your answer", "Deine Antwort") }
    static func proceedsIn(_ s: Int) -> String { t("Continues in \(s) s", "Weiter in \(s) s") }
    static var tabToProceed: String { t("now", "sofort") }
    static var cancelsAutomatically: String { t("Cancels after 60 s", "Bricht nach 60 s ab") }
    static var approved: String { t("Approved", "Erlaubt") }
    static var denied: String { t("Not approved", "Nicht erlaubt") }
    static var answered: String { t("You answered", "Deine Antwort") }

    static var done: String { t("Done", "Fertig") }
    static var failed: String { t("Could not finish", "Nicht abgeschlossen") }
    static var stopped: String { t("Stopped", "Gestoppt") }
    static var needsInput: String { t("Needs your input", "Braucht deine Angabe") }

    static var menuAsk: String { t("Ask SkyClaude…", "SkyClaude fragen …") }
    static var menuStop: String { t("Stop", "Stoppen") }
    static var menuRecent: String { t("Recent Tasks", "Letzte Aufgaben") }
    static var menuNoRecent: String { t("No tasks yet", "Noch keine Aufgaben") }
    static var menuSettings: String { t("Settings", "Einstellungen") }
    static var menuDefaultMode: String { t("Default Mode", "Standardmodus") }
    static var menuModel: String { t("Model", "Modell") }
    static var menuConfirm: String { t("Confirmations", "Bestätigungen") }
    static var menuConfirmStrict: String { t("Wait for my approval", "Auf meine Zustimmung warten") }
    static var menuConfirmCountdown: String { t("Continue after a countdown", "Nach Countdown fortfahren") }
    static var menuSpeed: String { t("Action Speed", "Aktionstempo") }
    static var speedDeliberate: String { t("Deliberate", "Bedächtig") }
    static var speedBalanced: String { t("Balanced", "Ausgewogen") }
    static var speedFast: String { t("Fast", "Schnell") }
    static var menuEdgeGlow: String { t("Glow at Screen Edges", "Leuchten am Bildschirmrand") }
    static var menuLogs: String { t("Open Logs Folder", "Protokollordner öffnen") }
    static var menuQuit: String { t("Quit SkyClaude", "SkyClaude beenden") }
    static var menuDemo: String { t("Demo", "Demo") }

    static func busy(_ id: String) -> String { "busy: a task is already running (\(id)); stop it first with `skyclaude stop`" }
}

/// The three model tiers offered in the launcher.
enum ModelChoice: String, CaseIterable, Identifiable {
    case fast = "haiku", balanced = "sonnet", deep = "opus"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .fast: return Strings.modelFast
        case .balanced: return Strings.modelBalanced
        case .deep: return Strings.modelDeep
        }
    }
    var symbol: String {
        switch self {
        case .fast: return "hare"
        case .balanced: return "circle.lefthalf.filled"
        case .deep: return "sparkles"
        }
    }
    var next: ModelChoice {
        let all = ModelChoice.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
    init(model: String) { self = ModelChoice(rawValue: model) ?? .fast }
}

/// Behind-window blur usable as a SwiftUI background.
struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .behindWindow
        v.state = .active
        v.material = material
        v.isEmphasized = true
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

/// A panel that can take keyboard focus without activating the app.
final class KeyPanel: NSPanel {
    var allowsKey = true
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    /// Our panels belong to the human. A click, drag, scroll or key press synthesized by our own actuator (it
    /// carries our event tag) is aimed at what the model saw in the frame — from which our windows are excluded —
    /// and must not press Stop (Return/Space while the pill has the keyboard) or type into the launcher.
    override func sendEvent(_ event: NSEvent) {
        if KeyPanel.isAgentEvent(event) { return }
        super.sendEvent(event)
    }

    static func isAgentEvent(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
             .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel, .keyDown, .keyUp, .flagsChanged:
            return event.cgEvent?.getIntegerValueField(.eventSourceUserData) == skySyntheticEventTag
        default:
            return false
        }
    }

    static func make(size: NSSize) -> KeyPanel {
        let p = KeyPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: true)
        p.isFloatingPanel = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.animationBehavior = .none
        p.isMovable = false
        p.becomesKeyOnlyIfNeeded = false
        return p
    }
}

/// Standard editing shortcuts for text fields in our panels. An accessory app has no Edit menu, so ⌘A/⌘C/⌘V/⌘X/⌘Z
/// would otherwise do nothing.
enum EditShortcuts {
    /// True when the event was an editing shortcut and has been carried out.
    @MainActor static func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags == [.command] || flags == [.command, .shift], let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let action: Selector
        switch (key, flags.contains(.shift)) {
        case ("a", false): action = #selector(NSText.selectAll(_:))
        case ("c", false): action = #selector(NSText.copy(_:))
        case ("v", false): action = #selector(NSText.paste(_:))
        case ("x", false): action = #selector(NSText.cut(_:))
        case ("z", false): action = Selector(("undo:"))
        case ("z", true): action = Selector(("redo:"))
        default: return false
        }
        return NSApp.sendAction(action, to: nil, from: nil)
    }
}

/// Remembers which app the user was in, and hands the keyboard back to it.
@MainActor final class FocusKeeper {
    private(set) var previous: NSRunningApplication?

    func capture() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previous = front }
    }

    /// Makes the remembered app frontmost again if it is not, and waits (briefly) until it is.
    func restore() async {
        guard let app = previous, !app.isTerminated else { return }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return }
        app.activate()
        for _ in 0..<30 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

extension NSScreen {
    /// The screen under the pointer.
    static var withPointer: NSScreen {
        let p = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(p, $0.frame, false) } ?? main ?? screens[0]
    }
    /// Height of the primary display: the origin of SkyClaude's top-left coordinate space.
    static var primaryHeight: CGFloat { screens.first?.frame.height ?? 0 }
}
