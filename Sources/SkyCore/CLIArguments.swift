import Foundation

// Argument parsing for the `skyclaude` command line client. Kept in SkyCore so it can be unit-tested.

public struct RunOptions: Equatable, Sendable {
    public var prompt: String
    public var mode: TaskMode = .doIt
    public var model: String = "haiku"
    public var json = false
    public var noWait = false
    public var confirm: ConfirmPolicy = .ask
    public var maxTurns = 60
    public var maxSeconds: Double = 600
    public var quiet = false
    public var allowTerminal = false
    /// Hands-free: questions are spoken and answered by voice, the result is read out.
    public var voice = false
    public init(prompt: String) { self.prompt = prompt }

    /// The request sent to the app. The terminal hosting the caller is protected unless `--allow-terminal` was given.
    public func taskRequest(environment: [String: String]) -> TaskRequest {
        var protected: [String] = []
        if !allowTerminal, let terminal = CLIEnvironment.hostTerminalBundleID(environment) { protected.append(terminal) }
        var request = TaskRequest(prompt: prompt, mode: mode, model: model, maxTurns: maxTurns, maxSeconds: maxSeconds,
                                  confirmPolicy: confirm, protectedBundleIDs: protected)
        if voice { request.voice = true }
        return request
    }
}

public enum AppAction: String, Equatable, Sendable, CaseIterable { case start, quit, restart, status }

public enum CLICommand: Equatable, Sendable {
    case run(RunOptions)
    case stop
    case status(json: Bool)
    case history(limit: Int, json: Bool)
    case show(id: String, json: Bool)
    case memory(action: MemoryAction, json: Bool)
    case observe(imagePath: String?, json: Bool)
    case act(lines: [String], json: Bool, allowTerminal: Bool)
    case app(AppAction)
    case doctor(json: Bool)
    case version
    case help
}

public struct CLIInvocation: Equatable, Sendable {
    public var command: CLICommand
    /// `--socket PATH` (tests and side-by-side instances); nil = default socket.
    public var socketPath: String?
    public init(command: CLICommand, socketPath: String? = nil) { self.command = command; self.socketPath = socketPath }
}

public struct CLIUsageError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

public enum CLIExit {
    public static let done: Int32 = 0
    public static let failed: Int32 = 1
    public static let stopped: Int32 = 2
    public static let needsInput: Int32 = 3
    public static let appError: Int32 = 4
    public static let usage: Int32 = 64

    public static func code(for status: TaskStatus) -> Int32 {
        switch status {
        case .done: return done
        case .failed: return failed
        case .stopped: return stopped
        case .needsInput: return needsInput
        case .running: return done            // --no-wait: the task was started
        }
    }
}

public enum CLIEnvironment {
    static let terminalBundleIDs: [String: String] = [
        "apple_terminal": "com.apple.Terminal",
        "iterm.app": "com.googlecode.iterm2",
        "ghostty": "com.mitchellh.ghostty",
        "vscode": "com.microsoft.VSCode",
        "warpterminal": "dev.warp.Warp-Stable",
        "wezterm": "com.github.wez.wezterm",
        "kitty": "net.kovidgoyal.kitty",
    ]

    /// Bundle id of the terminal app this process runs in, when we were called from a terminal-hosted session
    /// (`CLAUDECODE=1` or `TERM_PROGRAM` set). Unknown terminals fall back to `__CFBundleIdentifier`, which
    /// LaunchServices sets for every process tree started from a GUI app.
    public static func hostTerminalBundleID(_ environment: [String: String]) -> String? {
        let term = environment["TERM_PROGRAM"] ?? ""
        guard environment["CLAUDECODE"] == "1" || !term.isEmpty else { return nil }
        if let known = terminalBundleIDs[term.lowercased()] { return known }
        if let inherited = environment["__CFBundleIdentifier"], !inherited.isEmpty, inherited != SkyClaudeInfo.bundleID {
            return inherited
        }
        return nil
    }
}

public enum CLIParser {
    public static func parse(_ arguments: [String]) throws -> CLIInvocation {
        var args = arguments
        var socket: String?

        // Global options may appear before the command.
        while let first = args.first, first.hasPrefix("-") {
            switch first {
            case "-h", "--help": return CLIInvocation(command: .help, socketPath: socket)
            case "--version", "-V": return CLIInvocation(command: .version, socketPath: socket)
            case "--socket":
                args.removeFirst()
                guard let v = args.first else { throw CLIUsageError("--socket needs a path") }
                socket = v
                args.removeFirst()
            default:
                if first.hasPrefix("--socket=") { socket = String(first.dropFirst("--socket=".count)); args.removeFirst() }
                else { throw CLIUsageError("unknown option \(first)") }
            }
        }
        guard let verb = args.first else { return CLIInvocation(command: .help, socketPath: socket) }
        let beforeDashes = args.dropFirst().prefix(while: { $0 != "--" })
        if beforeDashes.contains("-h") || beforeDashes.contains("--help") { return CLIInvocation(command: .help, socketPath: socket) }
        var scanner = Scanner(command: verb, args: Array(args.dropFirst()))
        let command: CLICommand

        switch verb {
        case "help":
            command = .help
        case "version":
            command = .version
        case "run":
            var o = RunOptions(prompt: "")
            while let opt = try scanner.nextOption() {
                switch opt {
                case "--mode":
                    let v = try scanner.value(opt)
                    guard let m = TaskMode(rawValue: v) else { throw CLIUsageError("--mode must be do or guide (got \(v))") }
                    o.mode = m
                case "--model":
                    let v = try scanner.value(opt).lowercased()
                    guard ["haiku", "sonnet", "opus"].contains(v) || v.hasPrefix("claude-") else {
                        throw CLIUsageError("--model must be haiku, sonnet, opus or a full claude-… model id (got \(v))")
                    }
                    o.model = v
                case "--confirm":
                    let v = try scanner.value(opt)
                    guard let p = ConfirmPolicy(rawValue: v) else { throw CLIUsageError("--confirm must be ask, allow or deny (got \(v))") }
                    o.confirm = p
                case "--max-turns":
                    o.maxTurns = try scanner.positiveInt(opt)
                case "--max-seconds":
                    let v = try scanner.value(opt)
                    guard let s = Double(v), s.isFinite, s > 0 else { throw CLIUsageError("--max-seconds needs a positive number (got \(v))") }
                    o.maxSeconds = s
                case "--json": o.json = true
                case "--no-wait": o.noWait = true
                case "--quiet", "-q": o.quiet = true
                case "--allow-terminal": o.allowTerminal = true
                case "--voice": o.voice = true
                default: throw scanner.unknown(opt)
                }
            }
            o.prompt = scanner.positionals.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !o.prompt.isEmpty else { throw CLIUsageError("run needs a task, e.g. skyclaude run \"Open Notes and create a note\"") }
            command = .run(o)
        case "stop":
            try scanner.noMore()
            command = .stop
        case "status":
            command = .status(json: try scanner.onlyJSON())
        case "history":
            var limit = 10, json = false
            while let opt = try scanner.nextOption() {
                switch opt {
                case "-n", "--limit": limit = try scanner.positiveInt(opt)
                case "--json": json = true
                default: throw scanner.unknown(opt)
                }
            }
            try scanner.noPositionals()
            command = .history(limit: limit, json: json)
        case "memory":
            let json = try scanner.onlyJSON(allowPositionals: true)
            let words = scanner.positionals
            switch words.first ?? "list" {
            case "list": command = .memory(action: .list, json: json)
            case "path": command = .memory(action: .path, json: json)
            case "add":
                guard words.count == 2 else { throw CLIUsageError("memory add needs one quoted fact, e.g. skyclaude memory add \"The plan for project X is ~/Documents/X/plan.pdf\"") }
                command = .memory(action: .add(words[1]), json: json)
            case "remove", "rm", "forget":
                guard words.count == 2 else { throw CLIUsageError("memory remove needs an id (m12) or some words of the entry") }
                command = .memory(action: .remove(words[1]), json: json)
            default:
                throw CLIUsageError("memory: use list, add \"fact\", remove <id>, or path")
            }
        case "show":
            let json = try scanner.onlyJSON(allowPositionals: true)
            guard scanner.positionals.count == 1 else { throw CLIUsageError("show needs exactly one task id (see skyclaude history)") }
            command = .show(id: scanner.positionals[0], json: json)
        case "observe":
            var image: String?, json = false
            while let opt = try scanner.nextOption() {
                switch opt {
                case "--image": image = try scanner.value(opt)
                case "--json": json = true
                default: throw scanner.unknown(opt)
                }
            }
            try scanner.noPositionals()
            command = .observe(imagePath: image, json: json)
        case "act":
            var json = false, allow = false
            while let opt = try scanner.nextOption() {
                switch opt {
                case "--json": json = true
                case "--allow-terminal": allow = true
                default: throw scanner.unknown(opt)
                }
            }
            let lines = scanner.positionals.flatMap { $0.split(whereSeparator: \.isNewline).map(String.init) }
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !lines.isEmpty else { throw CLIUsageError("act needs at least one command line, e.g. skyclaude act \"click 120,48\"") }
            command = .act(lines: lines, json: json, allowTerminal: allow)
        case "app":
            try scanner.collect()
            guard scanner.positionals.count == 1, let action = AppAction(rawValue: scanner.positionals[0]) else {
                throw CLIUsageError("usage: skyclaude app start|quit|restart|status")
            }
            command = .app(action)
        case "doctor":
            command = .doctor(json: try scanner.onlyJSON())
        default:
            throw CLIUsageError("unknown command \(verb)")
        }
        return CLIInvocation(command: command, socketPath: socket ?? scanner.socket)
    }

    /// Walks the arguments after the command word: options in any position, `--` ends option parsing.
    private struct Scanner {
        let command: String
        var args: [String]
        var positionals: [String] = []
        var socket: String?
        private var optionsEnded = false
        private var inlineValue: String?

        init(command: String, args: [String]) { self.command = command; self.args = args }

        /// Next option name; positionals met on the way are collected. nil when the arguments are used up.
        mutating func nextOption() throws -> String? {
            if let stray = inlineValue { inlineValue = nil; throw CLIUsageError("option does not take a value: \(stray)") }
            while !args.isEmpty {
                let a = args.removeFirst()
                if optionsEnded || !a.hasPrefix("-") || a == "-" || isNegativeNumber(a) { positionals.append(a); continue }
                if a == "--" { optionsEnded = true; continue }
                var name = a
                if a.hasPrefix("--"), let eq = a.firstIndex(of: "=") {
                    name = String(a[..<eq]); inlineValue = String(a[a.index(after: eq)...])
                }
                if name == "--socket" { socket = try value(name); continue }
                return name
            }
            return nil
        }

        private func isNegativeNumber(_ s: String) -> Bool { Double(s) != nil }

        mutating func value(_ option: String) throws -> String {
            if let v = inlineValue { inlineValue = nil; return v }
            guard !args.isEmpty else { throw CLIUsageError("\(option) needs a value") }
            return args.removeFirst()
        }

        mutating func positiveInt(_ option: String) throws -> Int {
            let v = try value(option)
            guard let n = Int(v), n > 0 else { throw CLIUsageError("\(option) needs a positive whole number (got \(v))") }
            return n
        }

        func unknown(_ option: String) -> CLIUsageError { CLIUsageError("unknown option \(option) for \(command)") }

        /// Consumes everything, allowing no command-specific options.
        mutating func collect() throws {
            while let opt = try nextOption() { throw unknown(opt) }
        }

        mutating func noMore() throws {
            try collect()
            try noPositionals()
        }

        func noPositionals() throws {
            if let extra = positionals.first { throw CLIUsageError("unexpected argument for \(command): \(extra)") }
        }

        mutating func onlyJSON(allowPositionals: Bool = false) throws -> Bool {
            var json = false
            while let opt = try nextOption() {
                guard opt == "--json" else { throw unknown(opt) }
                json = true
            }
            if !allowPositionals { try noPositionals() }
            return json
        }
    }
}

public enum CLIHelp {
    public static let text = """
    skyclaude — hand a task on your Mac to SkyClaude, or drive the screen yourself.

    USAGE
      skyclaude run "task" [options]      Let SkyClaude do (or guide you through) a task
      skyclaude stop                      Stop the running task
      skyclaude status [--json]           What is SkyClaude doing right now?
      skyclaude history [-n N] [--json]   Recent tasks (default 10)
      skyclaude show <task-id> [--json]   One task and the path of its trace
      skyclaude memory [list|add "fact"|remove <id>|path] [--json]
                                          What SkyClaude has learned across tasks (it adds notes itself;
                                          you can add, correct or delete them)
      skyclaude observe [--image PATH] [--json]
                                          Frontmost app, window, pointer and interactive elements;
                                          --image also writes a screenshot (JPEG, 1 pixel = 1 screen point)
      skyclaude act "<command>" … [--json]
                                          Run command lines directly, in order, stopping at the first error
      skyclaude app start|quit|restart|status
      skyclaude doctor [--json]           Check permissions, Claude login, hotkey and paths
      skyclaude --version | --help

    RUN OPTIONS
      --mode do|guide          do: SkyClaude operates the Mac (default). guide: it shows you where to click.
      --model haiku|sonnet|opus   haiku is fastest (default); sonnet and opus are more careful.
      --confirm ask|allow|deny What to do before irreversible steps (send, delete, pay, publish):
                               ask on screen (default), allow without asking, or deny.
      --max-turns N            Give up after N model turns (default 60)
      --max-seconds S          Give up after S seconds (default 600)
      --json                   Print only the final result as JSON on stdout (progress goes to stderr)
      --quiet                  No progress output
      --voice                  Hands-free: questions are read aloud and answered by voice, the result is spoken
      --no-wait                Start the task and return immediately
      --allow-terminal         Let the agent operate the terminal this command runs in (protected by default)

    COMMAND LINES (for act; coordinates are screen points, origin top-left)
      click X,Y · double_click X,Y · right_click X,Y · triple_click X,Y · move X,Y · drag X1,Y1 X2,Y2
      scroll X,Y DX,DY · type "text" · key cmd+shift+t · press #ID · set #ID "value" · focus #ID
      open_app "Name" · open_url "https://…" · wait S · wait_change S
      circle X,Y R "label" · highlight X,Y,W,H "label" · arrow X1,Y1 X2,Y2 "label" · label X,Y "text" · clear
      (#ID refers to the element ids printed by the latest `skyclaude observe`)

    EXAMPLES
      skyclaude run "Create a note in Notes that says Buy milk"
      skyclaude run --mode guide "How do I turn on Dark Mode?"
      skyclaude run --model sonnet --json --confirm deny "Export the open Numbers sheet as CSV to the Desktop"
      skyclaude observe --image /tmp/screen.jpg
      skyclaude act 'open_app "TextEdit"' 'wait 1' 'key cmd+n' 'type "Hello"'
      skyclaude history -n 5 && skyclaude show 3f2a

    EXIT CODES
      0 done · 1 failed · 2 stopped · 3 needs your input · 4 app or connection problem · 64 usage error

    The app is started on demand. Stop a running task at any time with Esc Esc, the Stop button, or `skyclaude stop`.
    """
}


public enum MemoryAction: Equatable, Sendable {
    case list
    case add(String)
    case remove(String)
    case path
}
