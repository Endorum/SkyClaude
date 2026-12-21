import Foundation

/// Live machine state that can change in the middle of a batch (the turn's Observation may be stale).
public struct LiveState: Equatable, Sendable {
    public var bundleID: String
    public var secureInputActive: Bool
    public init(bundleID: String, secureInputActive: Bool) {
        self.bundleID = bundleID; self.secureInputActive = secureInputActive
    }
}

public enum SafetyVerdict: Equatable, Sendable {
    case allow
    case deny(String)
    case needsConfirm(String)
}

/// Client-side rules that hold regardless of what the model says.
public struct SafetyPolicy: Sendable {
    /// Apps the agent never operates: password managers and credential stores.
    public var forbiddenBundleIDs: Set<String>
    /// Words on a click target that make the click irreversible enough to require a confirmation.
    public var sensitiveWords: [String]

    public init(forbiddenBundleIDs: Set<String> = SafetyPolicy.defaultForbidden,
                sensitiveWords: [String] = SafetyPolicy.defaultSensitiveWords) {
        self.forbiddenBundleIDs = forbiddenBundleIDs
        self.sensitiveWords = sensitiveWords
    }

    public static let defaultForbidden: Set<String> = [
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.1password.1password", "com.agilebits.onepassword7", "com.agilebits.onepassword-osx",
        "com.bitwarden.desktop",
        "com.dashlane.dashlanephonefinal", "com.dashlane.Dashlane",
        "com.nordpass.macos.NordPass", "com.nordsec.nordpass",
        "me.proton.pass.electron", "me.proton.pass.catalyst",
        "com.lastpass.LastPass", "com.lastpass.lastpassmacdesktop",
        "org.keepassxc.keepassxc", "com.apple.systempreferences.passwordsettings",
    ]

    /// Words on a button/menu item/link that mean "this affects other people or money". Deliberately narrow:
    /// generic words such as "delete" or "reset" also label harmless controls (Calculator's "Clear all" is
    /// "Alles löschen" in German), so destructive file/data operations are left to the model's `confirm` rule.
    public static let defaultSensitiveWords: [String] = [
        // English
        "send", "send now", "pay", "pay now", "buy", "buy now", "purchase", "checkout", "place order", "order now",
        "publish", "post", "tweet", "submit", "transfer", "empty trash", "delete all", "erase all", "unsubscribe",
        "delete permanently", "delete immediately",
        // German
        "senden", "absenden", "bezahlen", "jetzt bezahlen", "kaufen", "jetzt kaufen", "bestellen",
        "zahlungspflichtig bestellen", "veröffentlichen", "posten", "überweisen", "papierkorb entleeren",
        "alle löschen", "endgültig löschen", "sofort löschen",
    ]

    /// Decides whether `command` may run.
    /// - Parameters:
    ///   - observation: the frame/outline the model based this command on.
    ///   - live: current frontmost app and secure-input state.
    ///   - mode: guide mode never synthesizes input.
    ///   - protectedBundleIDs: per-task apps to leave alone (e.g. the calling terminal).
    ///   - confirmedThisTurn: the user already approved a `confirm` in this reply.
    public func check(_ command: Command, observation: Observation, live: LiveState, mode: TaskMode,
                      protectedBundleIDs: [String] = [], confirmedThisTurn: Bool = false) -> SafetyVerdict {
        guard command.isAction else { return .allow }

        if mode == .guide {
            return .deny("guide mode: you may only draw overlays and talk; the user performs the actions")
        }

        // Leaving an app is always possible.
        let leaves: Bool = { if case .openApp = command { return true }; if case .openURL = command { return true }; return false }()

        if !leaves {
            if forbiddenBundleIDs.contains(live.bundleID) {
                return .deny("the frontmost app (\(live.bundleID)) stores credentials; SkyClaude never operates it. Use open_app to go elsewhere or stop")
            }
            if protectedBundleIDs.contains(live.bundleID) {
                return .deny("the frontmost app (\(live.bundleID)) is protected in this task; switch to the target app with open_app first")
            }
        }

        for p in command.points {
            if p.x < 0 || p.y < 0 || p.x > observation.screenSize.x || p.y > observation.screenSize.y {
                return .deny("coordinate \(Int(p.x)),\(Int(p.y)) is outside the screen (\(Int(observation.screenSize.x))x\(Int(observation.screenSize.y)))")
            }
        }

        switch command {
        case .type:
            if live.secureInputActive {
                return .deny("a password field is focused; SkyClaude never types secrets. Ask the user to enter it")
            }
        case .key(let combo):
            // Named keys and shortcuts are fine; a bare printable character would be typing into the secure field.
            if live.secureInputActive, !combo.contains("+"), combo.count == 1 {
                return .deny("a password field is focused; SkyClaude never types secrets. Ask the user to enter it")
            }
        case .set(let id, _):
            guard let el = observation.element(id) else { return .deny("no element #\(id) in the current outline") }
            if el.secure { return .deny("element #\(id) is a password field; SkyClaude never fills secrets") }
        case .press(let id), .focus(let id):
            guard observation.element(id) != nil else { return .deny("no element #\(id) in the current outline") }
        default:
            break
        }

        if !confirmedThisTurn, let title = sensitiveTargetTitle(of: command, in: observation) {
            return .needsConfirm("SkyClaude is about to activate “\(title)”. Allow?")
        }
        return .allow
    }

    /// Title of the element a click/press would activate, if it looks irreversible.
    func sensitiveTargetTitle(of command: Command, in observation: Observation) -> String? {
        let target: AXElementInfo?
        switch command {
        case .click(let p, let button, _):
            guard button == .left else { return nil }
            target = observation.element(at: p)
        case .press(let id):
            target = observation.element(id)
        default:
            return nil
        }
        guard let el = target, ["button", "menuitem", "link"].contains(el.role) else { return nil }
        return isSensitive(el.title) ? el.title : nil
    }

    /// Whole-word match against the sensitive word list (case- and diacritic-insensitive).
    public func isSensitive(_ title: String) -> Bool {
        let hay = " " + SafetyPolicy.words(title).joined(separator: " ") + " "
        guard hay.count > 2 else { return false }
        return sensitiveWords.contains { word in
            hay.contains(" " + SafetyPolicy.words(word).joined(separator: " ") + " ")
        }
    }

    static func words(_ s: String) -> [String] {
        s.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }
}

extension Command {
    /// Screen points this command refers to.
    var points: [Point] {
        switch self {
        case .click(let p, _, _), .move(let p), .scroll(let p, _, _): return [p]
        case .drag(let a, let b): return [a, b]
        default: return []
        }
    }

    /// Where the agent cursor will be for this command (first point), if any.
    public var targetPoint: Point? { points.first }
}
