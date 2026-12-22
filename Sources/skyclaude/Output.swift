import Foundation
import SkyCore

/// Terminal output helpers: colour only on a TTY, JSON pretty-printed with stable keys.
struct Output {
    let stdoutTTY = isatty(1) != 0
    let stderrTTY = isatty(2) != 0

    enum Stream { case out, err }

    func write(_ s: String, to stream: Stream = .out) {
        let handle = stream == .out ? FileHandle.standardOutput : FileHandle.standardError
        handle.write(Data((s + "\n").utf8))
    }

    func styled(_ s: String, _ code: String, on stream: Stream = .out) -> String {
        (stream == .out ? stdoutTTY : stderrTTY) ? "\u{1B}[\(code)m\(s)\u{1B}[0m" : s
    }

    func dim(_ s: String, on stream: Stream = .out) -> String { styled(s, "2", on: stream) }
    func bold(_ s: String, on stream: Stream = .out) -> String { styled(s, "1", on: stream) }
    func green(_ s: String, on stream: Stream = .out) -> String { styled(s, "32", on: stream) }
    func red(_ s: String, on stream: Stream = .out) -> String { styled(s, "31", on: stream) }
    func yellow(_ s: String, on stream: Stream = .out) -> String { styled(s, "33", on: stream) }

    func json<T: Encodable>(_ value: T) {
        let data = (try? IPCCodec.encoder(pretty: true).encode(value)) ?? Data("{}".utf8)
        write(String(decoding: data, as: UTF8.self))
    }

    func error(_ message: String) {
        write(red("skyclaude: ", on: .err) + message, to: .err)
    }

    // MARK: Formatting

    /// A coordinate as a whole number; never traps on NaN or infinity.
    static func whole(_ v: Double) -> String { v.isFinite && abs(v) < 1e15 ? String(Int(v)) : "?" }

    static func seconds(_ s: Double) -> String {
        s < 60 ? String(format: "%.1f s", s) : String(format: "%d:%02d min", Int(s) / 60, Int(s) % 60)
    }

    static func glyph(_ status: TaskStatus) -> String {
        switch status {
        case .done: return "✓"
        case .failed: return "✗"
        case .stopped: return "■"
        case .needsInput: return "?"
        case .running: return "…"
        }
    }

    func resultLine(_ r: TaskResult, on stream: Stream = .out) -> String {
        let stats = dim("(\(Output.seconds(r.seconds)), \(r.turns) turn\(r.turns == 1 ? "" : "s"), \(r.actions) action\(r.actions == 1 ? "" : "s"))", on: stream)
        switch r.status {
        case .done: return green("✓ Done", on: stream) + " — \(r.summary) " + stats
        case .failed: return red("✗ Failed", on: stream) + " — \(r.summary) " + stats
        case .stopped: return yellow("■ Stopped", on: stream) + " — \(r.summary) " + stats
        case .needsInput: return yellow("? Needs your input", on: stream) + " — \(r.summary) " + stats
        case .running: return "… Running"
        }
    }

    /// One progress line for an agent event; nil for events that are not shown.
    func progressLine(_ event: AgentEvent, on stream: Stream) -> String? {
        switch event {
        case .taskStarted(let id, let request):
            return dim("SkyClaude · \(request.mode == .guide ? "guide" : "do") · \(request.model) · task \(id)", on: stream)
        case .command(let raw, let outcome):
            guard case .success(let command)? = Command.parseLine(raw) else {
                // The model thinking aloud: show it as a comment, not as a failed command.
                if outcome.hasPrefix("ignored") { return "  " + dim("# " + raw, on: stream) }
                return "  " + dim(raw, on: stream) + "  " + yellow(outcome, on: stream)
            }
            switch command {
            case .look: return nil
            case .say(let text): return "  " + bold("“\(text)”", on: stream)
            case .done, .fail: return nil                         // reported by the result line
            default: break
            }
            let ok = outcome == "ok" || outcome.hasPrefix("ok:") || outcome == "answered" || outcome.hasPrefix("approved")
            let mark = ok ? green("✓", on: stream) : outcome.hasPrefix("error") || outcome.hasPrefix("denied") ? red("✗", on: stream) : yellow("·", on: stream)
            let detail = outcome == "ok" ? "" : "  " + (ok ? dim(outcome, on: stream) : yellow(outcome, on: stream))
            return "  \(mark) \(raw)\(detail)"
        case .userInterrupted:
            return "  " + yellow("‖ you took control — waiting", on: stream)
        case .turnStarted, .observed, .modelText, .turnEnded, .taskEnded:
            return nil
        }
    }

    /// On-screen text on one line: newlines, line/paragraph separators and control characters become spaces, so
    /// a window title can never start what reads as a new line of our output.
    static func flat(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar -> Unicode.Scalar in
            CharacterSet.newlines.contains(scalar) || CharacterSet.controlCharacters.contains(scalar)
                || scalar.value == 0x2028 || scalar.value == 0x2029 ? " " : scalar
        }))
    }

    static func elementLine(_ e: AXElementInfo) -> String {
        var s = "#\(e.id) \(flat(e.role)) \"\(flat(e.title))\""
        if e.secure { s += " value=(hidden)" } else if let v = e.value, !v.isEmpty { s += " value=\"\(flat(v))\"" }
        s += " @\(whole(e.frame.x)),\(whole(e.frame.y)),\(whole(e.frame.width)),\(whole(e.frame.height))"
        if e.focused { s += " focused" }
        if !e.enabled { s += " disabled" }
        if e.secure { s += " password" }
        return s
    }

    func recordLine(_ r: TaskRecord) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        let prompt = CommandDescriber.truncate(r.prompt, 60)
        return "\(Output.glyph(r.status)) \(String(r.id.prefix(8)))  \(f.string(from: r.startedAt))  \(r.mode.rawValue.padding(toLength: 5, withPad: " ", startingAt: 0)) "
            + "\(Output.seconds(r.seconds).padding(toLength: 9, withPad: " ", startingAt: 0)) \(prompt)"
    }
}

extension Command {
    /// Parse result for a raw line from an event (nil when the line is skipped by the parser, e.g. blank).
    static func parseLine(_ raw: String) -> Result<Command, ParseError>? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        do { return .success(try Command.parse(t)) } catch let e as ParseError { return .failure(e) } catch { return nil }
    }
}
