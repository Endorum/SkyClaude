import Foundation

/// Live machine state that can change in the middle of a batch (the turn's Observation may be stale).
public struct LiveState: Equatable, Sendable {
    public var bundleID: String
    public var secureInputActive: Bool
    public init(bundleID: String, secureInputActive: Bool) {
        self.bundleID = bundleID; self.secureInputActive = secureInputActive
    }
}

/// What is under a screen point right now (live accessibility hit-test), regardless of which app is frontmost.
public struct HitInfo: Equatable, Sendable {
    public var bundleID: String
    public var role: String      // "button", "menuitem", "link", … or a raw AX role such as "AXButton"
    public var title: String
    public init(bundleID: String, role: String, title: String) {
        self.bundleID = bundleID; self.role = role; self.title = title
    }
    var shortRole: String {
        let r = role.lowercased()
        return r.hasPrefix("ax") ? String(r.dropFirst(2)) : r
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
        "publish", "post", "tweet", "submit", "transfer", "empty trash", "unsubscribe",
        "delete permanently", "delete immediately",
        // German
        "senden", "absenden", "bezahlen", "jetzt bezahlen", "kaufen", "jetzt kaufen", "bestellen",
        "zahlungspflichtig bestellen", "veröffentlichen", "posten", "überweisen", "papierkorb entleeren",
        "endgültig löschen", "sofort löschen",
    ]

    /// Decides whether `command` may run.
    /// - Parameters:
    ///   - observation: the frame/outline the model based this command on.
    ///   - live: current frontmost app and secure-input state.
    ///   - mode: guide mode never synthesizes input.
    ///   - protectedBundleIDs: per-task apps to leave alone (e.g. the calling terminal).
    ///   - confirmedThisTurn: the user already approved a `confirm` in this reply.
    ///   - hits: live hit-test results for the command's points (same order), when available. A click reaches
    ///     whatever window is under the pointer, which need not belong to the frontmost app.
    public func check(_ command: Command, observation: Observation, live: LiveState, mode: TaskMode,
                      protectedBundleIDs: [String] = [], confirmedThisTurn: Bool = false,
                      hits: [HitInfo?] = []) -> SafetyVerdict {
        guard command.isAction else { return .allow }

        if mode == .guide {
            return .deny("guide mode: you may only draw overlays and talk; the user performs the actions")
        }

        // Leaving an app is always possible.
        let leaves: Bool = {
            switch command {
            case .openApp, .openURL, .openFile, .reveal: return true
            default: return false
            }
        }()

        if !leaves {
            if forbiddenBundleIDs.contains(live.bundleID) {
                return .deny("the frontmost app (\(live.bundleID)) stores credentials; SkyClaude never operates it. Use open_app to go elsewhere or stop")
            }
            if protectedBundleIDs.contains(live.bundleID) {
                return .deny("the frontmost app (\(live.bundleID)) is protected in this task; switch to the target app with open_app first")
            }
        }

        // What the pointer would actually hit.
        for hit in hits.compactMap({ $0 }) {
            if forbiddenBundleIDs.contains(hit.bundleID) {
                return .deny("that point is on a window of \(hit.bundleID), which stores credentials; SkyClaude never operates it")
            }
            if protectedBundleIDs.contains(hit.bundleID) {
                return .deny("that point is on a window of \(hit.bundleID), which is protected in this task")
            }
        }

        // Element actions go to the app that was observed, wherever it is now.
        switch command {
        case .press, .set, .focus:
            if forbiddenBundleIDs.contains(observation.bundleID) || protectedBundleIDs.contains(observation.bundleID) {
                return .deny("the element belongs to \(observation.bundleID), which SkyClaude must not operate")
            }
            if observation.bundleID != live.bundleID {
                return .deny("the frontmost app changed since this screenshot; end the reply with look and use the new ELEMENTS list")
            }
        case .openURL(let url):
            let lower = url.trimmingCharacters(in: .whitespaces).lowercased()
            guard lower.hasPrefix("https://") || lower.hasPrefix("http://") else {
                return .deny("open_url only opens http and https links")
            }
        case .openFile(let path):
            if let reason = FilePolicy.refusal(forOpening: FilePolicy.expand(path)) { return .deny(reason) }
        case .reveal(let path):
            if let reason = FilePolicy.refusal(forRevealing: FilePolicy.expand(path)) { return .deny(reason) }
        case .openApp(let name):
            if name.contains("/") || name.contains("..") || name.hasPrefix("~") || name.hasPrefix(".") {
                return .deny("open_app takes an application name, not a path")
            }
            if forbiddenBundleIDs.contains(name) {
                return .deny("SkyClaude never opens credential managers")
            }
        default:
            break
        }

        for p in command.points {
            if !p.x.isFinite || !p.y.isFinite { return .deny("invalid coordinate") }
            if p.x < 0 || p.y < 0 || p.x > observation.screenSize.x || p.y > observation.screenSize.y {
                return .deny("coordinate \(Int(p.x)),\(Int(p.y)) is outside the screen")
            }
        }

        switch command {
        case .type:
            if live.secureInputActive {
                return .deny("a password field is focused; SkyClaude never types secrets. Ask the user to enter it")
            }
        case .key(let combo):
            // In a password field: navigation keys and ordinary shortcuts (cmd+l, cmd+w, …) are fine, anything
            // that could put characters into the field is not — bare or shift/option characters, space, paste.
            if live.secureInputActive {
                let parts = combo.split(separator: "+").map(String.init)
                let key = parts.last ?? ""
                let command = parts.contains("cmd") || parts.contains("ctrl")
                let typesText = (!KeyNames.named.contains(key) || key == "space") && !command
                if typesText || combo == "cmd+v" {
                    return .deny("a password field is focused and this key would enter text into it; SkyClaude never types secrets. Ask the user to enter it")
                }
            }
        case .set(let id, _):
            guard let el = observation.element(id) else { return .deny("no element #\(id) in the current outline") }
            if el.secure { return .deny("element #\(id) is a password field; SkyClaude never fills secrets") }
        case .press(let id), .focus(let id):
            guard observation.element(id) != nil else { return .deny("no element #\(id) in the current outline") }
        default:
            break
        }

        if !confirmedThisTurn, let title = sensitiveTargetTitle(of: command, in: observation, hits: hits) {
            return .needsConfirm("SkyClaude is about to activate “\(title)”. Allow?")
        }
        return .allow
    }

    /// Title of the element a click/press would activate, if it looks irreversible.
    public func sensitiveTargetTitle(of command: Command, in observation: Observation, hits: [HitInfo?] = []) -> String? {
        let target: AXElementInfo?
        switch command {
        case .click(let p, let button, _):
            guard button == .left else { return nil }
            // Prefer the live hit-test: the turn's outline can be stale and only covers the frontmost window.
            // Ask both the live hit-test and the turn's outline; either one saying "irreversible" is enough.
            // (The hit-test can land on an untitled child of the button; the outline can be stale.)
            if let hit = hits.first ?? nil, ["button", "menuitem", "link"].contains(hit.shortRole), isSensitive(hit.title) {
                return hit.title
            }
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
    public var points: [Point] {
        switch self {
        case .click(let p, _, _), .move(let p), .scroll(let p, _, _): return [p]
        case .drag(let a, let b): return [a, b]
        default: return []
        }
    }

    /// Where the agent cursor will be for this command (first point), if any.
    public var targetPoint: Point? { points.first }
}


/// What `open_file` and `reveal` may touch. Opening must never run code; neither may go into credential stores.
public enum FilePolicy {
    /// File types that execute something when opened.
    static let executableExtensions: Set<String> = [
        "app", "command", "tool", "sh", "zsh", "bash", "fish", "csh", "ksh", "terminal", "scpt", "scptd", "applescript",
        "workflow", "action", "shortcut", "pkg", "mpkg", "dmg", "jar", "py", "rb", "pl", "php", "js", "jse", "osascript",
        "prefpane", "kext", "plugin", "bundle", "saver", "qlgenerator", "mobileconfig", "inetloc", "fileloc", "webloc",
        "url", "terminalprofile", "itermcolors", "service", "safariextz", "xpi", "crx", "exe", "bat", "cmd", "ps1",
    ]

    /// Folders that hold credentials or keys.
    static let privateFolders = ["/.ssh", "/.gnupg", "/.aws", "/.kube", "/.config/gcloud", "/.docker", "/.netrc",
                                 "/Library/Keychains", "/Library/Cookies", "/.password-store"]

    /// Expands `~` and removes `..`/`.` components.
    public static func expand(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        return ((trimmed as NSString).expandingTildeInPath as NSString).standardizingPath
    }

    /// nil when the (already expanded) path may be opened; otherwise the reason for the model.
    public static func refusal(forOpening path: String) -> String? {
        if let r = refusal(forRevealing: path) { return r }
        let ext = (path as NSString).pathExtension.lowercased()
        if executableExtensions.contains(ext) {
            return "open_file does not open .\(ext) files because that would run code; use open_app for applications, or reveal to show the file in Finder"
        }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue,
           FileManager.default.isExecutableFile(atPath: path) {
            return "open_file does not open executable files; use reveal to show it in Finder"
        }
        return nil
    }

    public static func refusal(forRevealing path: String) -> String? {
        guard path.hasPrefix("/") else { return "give the full path, starting with / or ~" }
        let lower = path.lowercased()
        for folder in privateFolders where lower.contains(folder.lowercased()) {
            return "that location holds credentials; SkyClaude does not go there"
        }
        return nil
    }
}
