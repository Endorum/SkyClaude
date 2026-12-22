import Foundation

/// UI language. SkyClaude ships English and German.
public enum Lang: String, Sendable, CaseIterable {
    case en, de

    public static var current: Lang { from(preferredLanguages: Locale.preferredLanguages) }

    public static func from(preferredLanguages: [String]) -> Lang {
        for l in preferredLanguages {
            let code = l.lowercased()
            if code.hasPrefix("de") { return .de }
            if code.hasPrefix("en") { return .en }
        }
        return .en
    }

    public func pick(_ en: String, _ de: String) -> String { self == .de ? de : en }
}

/// Human-readable key combos for menus and the status pill ("ctrl+opt+space" → "⌃⌥Space").
public enum KeyDisplay {
    private static let modifierSymbols: [String: String] = ["ctrl": "⌃", "opt": "⌥", "shift": "⇧", "cmd": "⌘", "fn": "fn "]
    private static let keySymbols: [String: String] = [
        "return": "↩", "tab": "⇥", "esc": "⎋", "delete": "⌫", "forwarddelete": "⌦", "space": "Space",
        "up": "↑", "down": "↓", "left": "←", "right": "→", "home": "↖", "end": "↘", "pageup": "⇞", "pagedown": "⇟",
    ]

    public static func symbols(_ combo: String) -> String {
        guard let canonical = KeyNames.normalize(combo) else { return combo }
        var parts = canonical.components(separatedBy: "+")
        // A trailing "+" key ("cmd++") splits into empty parts.
        if canonical.hasSuffix("+") { parts = Array(parts.dropLast(2)) + ["+"] }
        guard let key = parts.last else { return combo }
        let mods = parts.dropLast().map { modifierSymbols[$0] ?? $0 }.joined()
        let shown = keySymbols[key] ?? (key.count > 1 && key.hasPrefix("f") ? key.uppercased() : key.uppercased())
        return mods + shown
    }
}

/// Turns a command into the short phrase shown in the status pill.
public enum CommandDescriber {
    public static func describe(_ command: Command, in observation: Observation? = nil, lang: Lang = .current) -> String {
        func quoted(_ s: String) -> String {
            let t = truncate(s, 32)
            return lang == .de ? "„\(t)“" : "“\(t)”"
        }
        func target(at p: Point) -> String? {
            guard let t = observation?.element(at: p)?.title, !t.isEmpty else { return nil }
            return quoted(t)
        }
        func target(id: Int) -> String? {
            guard let t = observation?.element(id)?.title, !t.isEmpty else { return nil }
            return quoted(t)
        }
        func with(_ en: String, _ de: String, _ target: String?, enJoin: String = " ", deJoin: String = " auf ") -> String {
            guard let target else { return lang.pick(en, de) }
            return lang.pick(en + enJoin + target, de + deJoin + target)
        }

        switch command {
        case let .click(p, button, count):
            if button == .right { return with("Right-clicking", "Rechtsklick", target(at: p)) }
            switch count {
            case 2: return with("Double-clicking", "Doppelklick", target(at: p))
            case 3: return with("Triple-clicking", "Dreifachklick", target(at: p))
            default: return with("Clicking", "Klicke", target(at: p))
            }
        case .move:
            return lang.pick("Moving the pointer", "Bewege den Zeiger")
        case .drag:
            return lang.pick("Dragging", "Ziehe")
        case let .scroll(_, dx, dy):
            if abs(dy) >= abs(dx) {
                return dy >= 0 ? lang.pick("Scrolling down", "Scrolle nach unten") : lang.pick("Scrolling up", "Scrolle nach oben")
            }
            return dx >= 0 ? lang.pick("Scrolling right", "Scrolle nach rechts") : lang.pick("Scrolling left", "Scrolle nach links")
        case .type:
            return lang.pick("Typing…", "Tippe…")
        case let .key(combo):
            return lang.pick("Pressing ", "Drücke ") + KeyDisplay.symbols(combo)
        case let .press(id):
            return with("Pressing", "Betätige", target(id: id), deJoin: " ")
        case let .set(id, _):
            guard let t = target(id: id) else { return lang.pick("Filling in a field", "Fülle ein Feld aus") }
            return lang.pick("Filling in \(t)", "Fülle \(t) aus")
        case let .focus(id):
            return with("Focusing", "Fokussiere", target(id: id), deJoin: " ")
        case let .openApp(name):
            return lang.pick("Opening ", "Öffne ") + truncate(name, 32)
        case let .openURL(url):
            let host = URL(string: url)?.host ?? url
            return lang.pick("Opening ", "Öffne ") + truncate(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host, 36)
        case let .find(query):
            return lang.pick("Searching for ", "Suche nach ") + quoted(query)
        case let .openFile(path):
            return lang.pick("Opening ", "Öffne ") + truncate((path as NSString).lastPathComponent, 36)
        case let .reveal(path):
            return lang.pick("Showing ", "Zeige ") + truncate((path as NSString).lastPathComponent, 36)
        case .remember:
            return lang.pick("Making a note", "Merke mir das")
        case .forget:
            return lang.pick("Dropping a note", "Vergesse eine Notiz")
        case .wait:
            return lang.pick("Waiting", "Warte")
        case .waitChange:
            return lang.pick("Waiting for the screen", "Warte auf den Bildschirm")
        case .circle, .highlight, .arrow, .label:
            return lang.pick("Showing you where", "Zeige die Stelle")
        case .clear:
            return lang.pick("Clearing marks", "Entferne Markierungen")
        case let .say(text):
            return truncate(text, 60)
        case .confirm:
            return lang.pick("Asking for your approval", "Bitte um deine Zustimmung")
        case .ask:
            return lang.pick("Asking you a question", "Stelle dir eine Frage")
        case .yesNo:
            return lang.pick("Checking with you", "Frage kurz nach")
        case .look:
            return lang.pick("Looking at the screen", "Sehe auf den Bildschirm")
        case .done:
            return lang.pick("Done", "Fertig")
        case .fail:
            return lang.pick("Could not finish", "Nicht abgeschlossen")
        }
    }

    /// Phrase for a raw DSL line from an event stream; nil when the line is not a command.
    public static func describe(raw: String, in observation: Observation? = nil, lang: Lang = .current) -> String? {
        command(raw: raw).map { describe($0, in: observation, lang: lang) }
    }

    /// The command in a raw line as the agent loop reports it (tolerates list markers and backticks); nil for prose.
    public static func command(raw: String) -> Command? {
        guard case .success(let c)? = StreamingLineParser.parseLine(raw)?.result else { return nil }
        return c
    }

    public static func truncate(_ s: String, _ n: Int) -> String {
        let flat = s.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return flat.count > n ? String(flat.prefix(n - 1)) + "…" : flat
    }
}

// MARK: - Overlay geometry

public enum OverlayGeometry {
    /// Top-left corner for a label of `size` (x = width, y = height) next to `target`: below, above, right or left —
    /// the first spot that lies fully on `screen` (inset by `margin`) and does not touch the target.
    /// Falls back to the on-screen spot with the least overlap.
    public static func labelOrigin(size: Point, target: Rect, screen: Rect, gap: Double = 10, margin: Double = 8) -> Point {
        let minX = screen.x + margin, maxX = screen.x + screen.width - margin - size.x
        let minY = screen.y + margin, maxY = screen.y + screen.height - margin - size.y
        func clampX(_ x: Double) -> Double { maxX < minX ? minX : min(max(x, minX), maxX) }
        func clampY(_ y: Double) -> Double { maxY < minY ? minY : min(max(y, minY), maxY) }
        let cx = target.x + target.width / 2 - size.x / 2
        let cy = target.y + target.height / 2 - size.y / 2
        let candidates = [
            Point(x: clampX(cx), y: target.y + target.height + gap),             // below
            Point(x: clampX(cx), y: target.y - gap - size.y),                    // above
            Point(x: target.x + target.width + gap, y: clampY(cy)),              // right
            Point(x: target.x - gap - size.x, y: clampY(cy)),                    // left
        ]
        func rect(_ p: Point) -> Rect { Rect(x: p.x, y: p.y, width: size.x, height: size.y) }
        func onScreen(_ p: Point) -> Bool { p.x >= minX - 0.01 && p.x <= maxX + 0.01 && p.y >= minY - 0.01 && p.y <= maxY + 0.01 }
        if let free = candidates.first(where: { onScreen($0) && overlap(rect($0), target) == 0 }) { return free }
        let clamped = candidates.map { Point(x: clampX($0.x), y: clampY($0.y)) }
        return clamped.min { overlap(rect($0), target) < overlap(rect($1), target) } ?? Point(x: clampX(cx), y: clampY(cy))
    }

    /// Overlapping area of two rectangles.
    public static func overlap(_ a: Rect, _ b: Rect) -> Double {
        let w = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
        let h = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
        return w > 0 && h > 0 ? w * h : 0
    }
}
