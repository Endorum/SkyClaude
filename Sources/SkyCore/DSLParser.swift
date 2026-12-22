import Foundation

// MARK: - Key names

public enum KeyNames {
    /// Canonical named keys.
    public static let named: [String] = [
        "return", "tab", "space", "delete", "forwarddelete", "esc", "up", "down", "left", "right",
        "home", "end", "pageup", "pagedown",
    ] + (1...12).map { "f\($0)" }

    /// Canonical modifier names.
    public static let modifiers: [String] = ["cmd", "ctrl", "opt", "shift", "fn"]

    /// Order of modifiers in a canonical combo (the key comes last).
    static let comboOrder: [String] = ["ctrl", "opt", "shift", "cmd", "fn"]

    private static let modifierAliases: [String: String] = [
        "cmd": "cmd", "command": "cmd", "meta": "cmd", "super": "cmd", "win": "cmd",
        "ctrl": "ctrl", "control": "ctrl", "ctl": "ctrl",
        "opt": "opt", "option": "opt", "alt": "opt",
        "shift": "shift",
        "fn": "fn", "function": "fn", "globe": "fn",
    ]

    private static let keyAliases: [String: String] = [
        "enter": "return", "ret": "return",
        "escape": "esc",
        "backspace": "delete", "del": "delete",
        "fwddelete": "forwarddelete", "forwarddel": "forwarddelete",
        "spacebar": "space",
        "arrowup": "up", "uparrow": "up", "arrowdown": "down", "downarrow": "down",
        "arrowleft": "left", "leftarrow": "left", "arrowright": "right", "rightarrow": "right",
        "pgup": "pageup", "pgdn": "pagedown", "pgdown": "pagedown",
    ]

    private static let symbolModifiers: [Character: String] = ["⌘": "cmd", "⇧": "shift", "⌥": "opt", "⌃": "ctrl"]

    private static let symbolKeys: [Character: String] = [
        "↩": "return", "⏎": "return", "⌤": "return", "⇥": "tab", "⎋": "esc", "⌫": "delete", "⌦": "forwarddelete",
        "↑": "up", "↓": "down", "←": "left", "→": "right", "␣": "space", "⇞": "pageup", "⇟": "pagedown",
        "↖": "home", "↘": "end",
    ]

    /// Normalises a combo like "Command+Shift+T", "⌘⇧t", "ctrl-c", "Enter" to canonical "shift+cmd+t" form; nil if invalid.
    /// A combo is zero or more modifiers plus exactly one key (a named key or a single character).
    public static func normalize(_ combo: String) -> String? {
        var s = combo.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return nil }
        let separators: Set<Character> = ["+", "-"]

        // A trailing separator character is the key itself ("cmd++", "ctrl--", "⌘-", "-").
        var finalKey: String?
        if let last = s.last, separators.contains(last) {
            let rest = s.dropLast()
            if rest.isEmpty {
                finalKey = String(last); s = ""
            } else if let prev = rest.last, separators.contains(prev) {
                finalKey = String(last); s = String(rest.dropLast())
            } else if let prev = rest.last, symbolModifiers[prev] != nil || prev == " " {
                finalKey = String(last); s = String(rest)
            }
        }

        var mods = Set<String>()
        var keys: [String] = []
        for token in s.split(whereSeparator: { separators.contains($0) || $0.isWhitespace }) {
            var rest = token
            while let c = rest.first, let m = symbolModifiers[c] {
                mods.insert(m)
                rest = rest.dropFirst()
            }
            if rest.isEmpty { continue }
            if let m = modifierAliases[String(rest)] { mods.insert(m) } else { keys.append(String(rest)) }
        }
        if let finalKey { keys.append(finalKey) }
        guard keys.count == 1 else { return nil }

        var key = keys[0]
        if key.count == 1 {
            if let named = symbolKeys[key.first!] { key = named }
        } else {
            let squashed = key.replacingOccurrences(of: "_", with: "")
            key = keyAliases[squashed] ?? squashed
            guard named.contains(key) else { return nil }
        }
        return (comboOrder.filter(mods.contains) + [key]).joined(separator: "+")
    }
}

// MARK: - Rendering helpers

/// JSON string literal (always single-line: control characters and U+2028/2029 are escaped).
func jsonQuoted(_ s: String) -> String {
    var out = "\""
    for u in s.unicodeScalars {
        switch u {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\n": out += "\\n"
        case "\t": out += "\\t"
        case "\r": out += "\\r"
        default:
            if u.value < 0x20 || u.value == 0x7F || u.value == 0x2028 || u.value == 0x2029 {
                out += String(format: "\\u%04x", u.value)
            } else {
                out.unicodeScalars.append(u)
            }
        }
    }
    return out + "\""
}

private func num(_ d: Double) -> String {
    if d == d.rounded(), abs(d) < 1e15 { return String(Int(d)) }
    return "\(d)"
}

private func pt(_ p: Point) -> String { "\(num(p.x)),\(num(p.y))" }

// MARK: - Argument scanner

private struct ArgScanner {
    let verb: String
    let usage: String
    var rest: Substring

    func bad(_ why: String) -> ParseError { ParseError("\(verb): \(why) — expected `\(usage)`") }

    mutating func skipSpaces() { rest = rest.drop(while: { $0 == " " || $0 == "\t" }) }

    mutating func eat(_ c: Character) -> Bool {
        guard rest.first == c else { return false }
        rest = rest.dropFirst()
        return true
    }

    /// Optional sign, digits, optional fraction. Does not skip leading spaces.
    mutating func number() -> Double? {
        func isDigit(_ c: Character) -> Bool { ("0"..."9").contains(c) }
        var i = rest.startIndex
        if i < rest.endIndex, rest[i] == "-" || rest[i] == "+" { i = rest.index(after: i) }
        let digitsStart = i
        while i < rest.endIndex, isDigit(rest[i]) { i = rest.index(after: i) }
        guard i > digitsStart else { return nil }
        if i < rest.endIndex, rest[i] == "." {
            var j = rest.index(after: i)
            let fractionStart = j
            while j < rest.endIndex, isDigit(rest[j]) { j = rest.index(after: j) }
            if j > fractionStart { i = j }
        }
        guard let d = Double(rest[rest.startIndex..<i]), d.isFinite else { return nil }
        rest = rest[i...]
        return d
    }

    /// `n` numbers separated by commas and/or spaces, optionally wrapped in parentheses.
    mutating func numbers(_ n: Int, what: String, allowNegative: Bool = false) throws -> [Double] {
        skipSpaces()
        _ = eat(",")   // tolerate a comma between groups
        skipSpaces()
        let open = eat("(")
        var out: [Double] = []
        for i in 0..<n {
            skipSpaces()
            if i > 0 { _ = eat(","); skipSpaces() }
            guard let d = number() else { throw bad("missing or non-numeric \(what)") }
            if !allowNegative, d < 0 { throw bad("\(what) must not be negative (got \(num(d)))") }
            out.append(d)
        }
        skipSpaces()
        if open, !eat(")") { throw bad("missing `)`") }
        return out
    }

    mutating func point() throws -> Point {
        let v = try numbers(2, what: "coordinates")
        return Point(x: v[0], y: v[1])
    }

    mutating func id() throws -> Int {
        skipSpaces()
        _ = eat("#")
        let digits = rest.prefix(while: { ("0"..."9").contains($0) })
        guard !digits.isEmpty, let v = Int(digits) else { throw bad("missing or invalid element id") }
        rest = rest[digits.endIndex...]
        if let c = rest.first, c != " ", c != "\t" { throw bad("invalid element id") }
        return v
    }

    /// The rest of the line as a string: a JSON string literal, else verbatim (trimmed, one pair of quotes stripped).
    mutating func optionalString() -> String? {
        let t = rest.trimmingCharacters(in: .whitespaces)
        rest = ""
        guard !t.isEmpty else { return nil }
        if t.hasPrefix("\""), let data = t.data(using: .utf8),
           let v = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? String {
            return v
        }
        let pairs: [(Character, Character)] = [("\"", "\""), ("'", "'"), ("“", "”"), ("‘", "’"), ("„", "“")]
        if t.count >= 2, let f = t.first, let l = t.last, pairs.contains(where: { $0.0 == f && $0.1 == l }) {
            return String(t.dropFirst().dropLast())
        }
        return t
    }

    /// A string that must be quoted (JSON literal, or one matching pair of straight/typographic quotes).
    /// Used wherever unquoted prose could otherwise be mistaken for a command argument.
    mutating func quotedString() throws -> String {
        let t = rest.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { throw bad("missing text") }
        let pairs: [(Character, Character)] = [("\"", "\""), ("'", "'"), ("“", "”"), ("‘", "’"), ("„", "“")]
        guard t.count >= 2, let f = t.first, let l = t.last, pairs.contains(where: { $0.0 == f && $0.1 == l }) else {
            throw bad("the text must be in double quotes")
        }
        guard let s = optionalString() else { throw bad("missing text") }
        return s
    }

    var restIsEmpty: Bool { rest.trimmingCharacters(in: .whitespaces).isEmpty }

    mutating func string() throws -> String {
        guard let s = optionalString() else { throw bad("missing text") }
        return s
    }

    mutating func end() throws {
        skipSpaces()
        if !rest.isEmpty { throw bad("unexpected text `\(rest)`") }
    }
}

// MARK: - Command parsing / rendering

public extension Command {
    /// Parses one complete line. Throws ParseError with a message useful to the model (it is fed back verbatim).
    static func parse(_ line: String) throws -> Command {
        var label: String?
        return try parse(line, expectedTitle: &label)
    }

    /// Like `parse`, and also returns the optional title echoed after an element id (`press #12 "Save"`).
    static func parse(_ line: String, expectedTitle: inout String?) throws -> Command {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ParseError("empty command") }

        let verbEnd = trimmed.firstIndex(where: { !($0.isLetter || $0 == "_" || $0 == "-") }) ?? trimmed.endIndex
        let written = String(trimmed[..<verbEnd])
        let unknown = ParseError("unknown command: \(written.isEmpty ? String(trimmed.prefix(while: { !$0.isWhitespace })) : written)")
        // Verbs are case-insensitive; `double-click` / `doubleclick` are accepted for `double_click`.
        let verb = written.lowercased().filter { $0 != "_" && $0 != "-" }
        guard let usage = usages[verb] else { throw unknown }
        var a = ArgScanner(verb: usage.prefix(while: { $0 != " " }).description, usage: usage, rest: trimmed[verbEnd...])

        switch verb {
        case "click", "doubleclick", "tripleclick", "rightclick":
            // `click #12` is a common slip for `press #12`: accept it for plain left clicks.
            if verb == "click", a.rest.drop(while: { $0 == " " }).hasPrefix("#") {
                let id = try a.id()
                expectedTitle = a.optionalString()
                try a.end()
                return .press(id)
            }
            let p = try a.point()
            var count = verb == "doubleclick" ? 2 : verb == "tripleclick" ? 3 : 1
            a.skipSpaces()
            if a.eat("x") || a.eat("×") {   // explicit count, e.g. `right_click 1,2 x2`
                let digits = a.rest.prefix(while: { ("0"..."9").contains($0) })
                guard let n = Int(digits), n >= 1 else { throw a.bad("invalid click count") }
                a.rest = a.rest[digits.endIndex...]
                count = n
            }
            try a.end()
            return .click(p, button: verb == "rightclick" ? .right : .left, count: count)
        case "move":
            let p = try a.point(); try a.end()
            return .move(p)
        case "drag":
            let p1 = try a.point(), p2 = try a.point(); try a.end()
            return .drag(p1, p2)
        case "scroll":
            let p = try a.point()
            let d = try a.numbers(2, what: "scroll deltas", allowNegative: true)
            try a.end()
            // Clamp to a sane amount per command (a page or two); larger jumps take several scrolls with a look between.
            func clamp(_ v: Double) -> Int { Int(max(-50, min(50, v.rounded()))) }
            return .scroll(at: p, dx: clamp(d[0]), dy: clamp(d[1]))
        case "type":
            return .type(try a.quotedString())
        case "key":
            let arg = try a.string()
            guard let combo = KeyNames.normalize(arg) else {
                throw ParseError("invalid key: \(arg) — use modifiers (\(KeyNames.modifiers.joined(separator: ", "))) joined by + "
                    + "and one key: a single character or one of \(KeyNames.named.joined(separator: ", "))")
            }
            return .key(combo)
        case "press":
            let id = try a.id(); expectedTitle = a.optionalString(); try a.end()
            return .press(id)
        case "set":
            let id = try a.id()
            return .set(id, try a.quotedString())
        case "focus":
            let id = try a.id(); expectedTitle = a.optionalString(); try a.end()
            return .focus(id)
        case "openapp":
            return .openApp(try a.quotedString())
        case "openurl":
            return .openURL(try a.quotedString())
        case "find":
            return .find(try a.quotedString())
        case "openfile":
            return .openFile(try a.quotedString())
        case "reveal":
            return .reveal(try a.quotedString())
        case "remember":
            return .remember(try a.quotedString())
        case "forget":
            // `forget m12`, `forget [m12]` or `forget "some words"`
            let bare = a.rest.trimmingCharacters(in: .whitespaces)
            if bare.range(of: #"^\[?#?m\d+\]?$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                a.rest = ""
                return .forget(bare.trimmingCharacters(in: CharacterSet(charactersIn: "[]#")).lowercased())
            }
            return .forget(try a.quotedString())
        case "wait", "waitchange":
            let v = try a.numbers(1, what: "seconds", allowNegative: true)[0]
            a.skipSpaces()
            if ["s", "sec", "secs", "second", "seconds"].contains(a.rest.lowercased()) { a.rest = "" }
            try a.end()
            let s = min(max(v, 0), 30)
            return verb == "wait" ? .wait(s) : .waitChange(s)
        case "circle":
            let p = try a.point()
            let r = try a.numbers(1, what: "radius")[0]
            return .circle(p, radius: r, label: a.optionalString())
        case "highlight":
            let v = try a.numbers(4, what: "rectangle values")
            return .highlight(Rect(x: v[0], y: v[1], width: v[2], height: v[3]), label: a.optionalString())
        case "arrow":
            let p1 = try a.point(), p2 = try a.point()
            return .arrow(p1, p2, label: a.optionalString())
        case "label":
            let p = try a.point()
            return .label(p, try a.quotedString())
        case "clear":
            try a.end(); return .clear
        case "say":
            do { return .say(try a.quotedString()) } catch { throw unknown }
        case "confirm":
            return .confirm(try a.quotedString())       // a malformed confirm must stop the batch, never be skipped
        case "ask":
            return .ask(try a.quotedString())       // a malformed ask must stop the batch, never be skipped
        case "yesno":
            return .yesNo(try a.quotedString())
        case "look":
            try a.end(); return .look
        case "done":
            if a.restIsEmpty { return .done("") }
            do { return .done(try a.quotedString()) } catch { throw unknown }   // "Done with step one…" is prose
        case "fail":
            if a.restIsEmpty { return .fail("") }
            do { return .fail(try a.quotedString()) } catch { throw unknown }
        default:
            throw unknown
        }
    }

    /// Canonical single-line rendering; `try Command.parse(c.rendered) == c` holds for every command the parser can
    /// produce (canonical key combos, non-negative coordinates, waits within 0...30, click counts >= 1).
    var rendered: String {
        func opt(_ label: String?) -> String { label.map { " " + jsonQuoted($0) } ?? "" }
        switch self {
        case let .click(p, button, count):
            switch (button, count) {
            case (.left, 1): return "click \(pt(p))"
            case (.left, 2): return "double_click \(pt(p))"
            case (.left, 3): return "triple_click \(pt(p))"
            case (.right, 1): return "right_click \(pt(p))"
            case (.left, _): return "click \(pt(p)) x\(count)"
            case (.right, _): return "right_click \(pt(p)) x\(count)"
            }
        case let .move(p): return "move \(pt(p))"
        case let .drag(a, b): return "drag \(pt(a)) \(pt(b))"
        case let .scroll(p, dx, dy): return "scroll \(pt(p)) \(dx),\(dy)"
        case let .type(s): return "type \(jsonQuoted(s))"
        case let .key(k): return "key \(k)"
        case let .press(id): return "press #\(id)"
        case let .set(id, v): return "set #\(id) \(jsonQuoted(v))"
        case let .focus(id): return "focus #\(id)"
        case let .openApp(n): return "open_app \(jsonQuoted(n))"
        case let .openURL(u): return "open_url \(jsonQuoted(u))"
        case let .find(q): return "find \(jsonQuoted(q))"
        case let .openFile(p): return "open_file \(jsonQuoted(p))"
        case let .reveal(p): return "reveal \(jsonQuoted(p))"
        case let .remember(t): return "remember \(jsonQuoted(t))"
        case let .forget(k): return k.range(of: #"^m\d+$"#, options: .regularExpression) != nil ? "forget \(k)" : "forget \(jsonQuoted(k))"
        case let .wait(s): return "wait \(num(s))"
        case let .waitChange(s): return "wait_change \(num(s))"
        case let .circle(p, r, l): return "circle \(pt(p)) \(num(r))\(opt(l))"
        case let .highlight(r, l): return "highlight \(num(r.x)),\(num(r.y)),\(num(r.width)),\(num(r.height))\(opt(l))"
        case let .arrow(a, b, l): return "arrow \(pt(a)) \(pt(b))\(opt(l))"
        case let .label(p, t): return "label \(pt(p)) \(jsonQuoted(t))"
        case .clear: return "clear"
        case let .say(t): return "say \(jsonQuoted(t))"
        case let .confirm(t): return "confirm \(jsonQuoted(t))"
        case let .ask(t): return "ask \(jsonQuoted(t))"
        case let .yesNo(t): return "yesno \(jsonQuoted(t))"
        case .look: return "look"
        case let .done(t): return "done \(jsonQuoted(t))"
        case let .fail(t): return "fail \(jsonQuoted(t))"
        }
    }
}

/// Usage strings by squashed verb (lowercase, no `_`); the first word is the canonical verb.
private let usages: [String: String] = [
    "click": "click X,Y",
    "doubleclick": "double_click X,Y",
    "tripleclick": "triple_click X,Y",
    "rightclick": "right_click X,Y",
    "move": "move X,Y",
    "drag": "drag X1,Y1 X2,Y2",
    "scroll": "scroll X,Y DX,DY",
    "type": "type \"text\"",
    "key": "key combo",
    "press": "press #ID",
    "set": "set #ID \"value\"",
    "focus": "focus #ID",
    "openapp": "open_app \"Name\"",
    "openurl": "open_url \"https://…\"",
    "find": "find \"words\"",
    "openfile": "open_file \"/path/to/file\"",
    "reveal": "reveal \"/path/to/file\"",
    "remember": "remember \"fact\"",
    "forget": "forget m12",
    "wait": "wait S",
    "waitchange": "wait_change S",
    "circle": "circle X,Y R \"label\"",
    "highlight": "highlight X,Y,W,H \"label\"",
    "arrow": "arrow X1,Y1 X2,Y2 \"label\"",
    "label": "label X,Y \"text\"",
    "clear": "clear",
    "say": "say \"text\"",
    "confirm": "confirm \"question\"",
    "ask": "ask \"question\"",
    "yesno": "yesno \"question\"",
    "look": "look",
    "done": "done \"summary\"",
    "fail": "fail \"reason\"",
]

// MARK: - Streaming

/// Splits streamed model text into lines and parses each one as it completes.
public final class StreamingLineParser {
    private var buffer = String.UnicodeScalarView()

    public init() {}

    /// Feed a streamed text chunk; returns every line completed by this chunk (in order).
    public func feed(_ chunk: String) -> [ParsedLine] {
        buffer.append(contentsOf: chunk.unicodeScalars)
        var out: [ParsedLine] = []
        while let nl = buffer.firstIndex(of: "\n") {
            let line = String(String.UnicodeScalarView(buffer[..<nl]))
            buffer.removeSubrange(...nl)
            if let parsed = Self.parseLine(line) { out.append(parsed) }
        }
        return out
    }

    /// Flush the trailing partial line at end of message.
    public func finish() -> [ParsedLine] {
        let line = String(buffer)
        buffer = String.UnicodeScalarView()
        return Self.parseLine(line).map { [$0] } ?? []
    }

    /// nil for lines that are skipped (blank, code fences, `//` comments).
    static func parseLine(_ line: String) -> ParsedLine? {
        let raw = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !raw.hasPrefix("```"), !raw.hasPrefix("//"), raw.lowercased() != "<br>", raw.lowercased() != "<br/>" else { return nil }
        var body = Substring(raw)
        if body.hasPrefix("- ") || body.hasPrefix("* ") {
            body = body.dropFirst(2).drop(while: { $0 == " " || $0 == "\t" })
        }
        if body.count >= 2, body.first == "`", body.last == "`" {
            body = body.dropFirst().dropLast()
        }
        let text = body.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        do {
            var label: String?
            let command = try Command.parse(text, expectedTitle: &label)
            return ParsedLine(raw: raw, result: .success(command), expectedTitle: label)
        } catch let e as ParseError {
            return ParsedLine(raw: raw, result: .failure(e))
        } catch {
            return ParsedLine(raw: raw, result: .failure(ParseError("\(error)")))
        }
    }
}
