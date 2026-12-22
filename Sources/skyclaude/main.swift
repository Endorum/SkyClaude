import Foundation
import SkyCore

// skyclaude — command line client for SkyClaude.app. See `skyclaude --help`.

let out = Output()
let environment = ProcessInfo.processInfo.environment

func fail(_ message: String, code: Int32 = CLIExit.appError) -> Never {
    out.error(message)
    exit(code)
}

let invocation: CLIInvocation
do {
    invocation = try CLIParser.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
    out.error("\(error)")
    out.write("Try `skyclaude --help`.", to: .err)
    exit(CLIExit.usage)
}

let customSocket = invocation.socketPath ?? environment["SKYCLAUDE_SOCKET"]
let socketPath = customSocket ?? IPCPaths.defaultSocket

/// Sends one request to a running app.
func call(_ request: IPCRequest, timeout: Double? = 30, onEvent: (AgentEvent) -> Void = { _ in }) -> IPCResponse {
    do {
        let response = try IPCClient.call(path: socketPath, request, timeout: timeout, onEvent: onEvent)
        if !response.ok { fail(response.error ?? "the app reported an error") }
        return response
    } catch {
        fail("\(error)")
    }
}

func ensureApp() {
    do { try AppLauncher.ensureRunning(socket: socketPath, customSocket: customSocket != nil) } catch { fail("\(error)") }
}

/// While a `run` or `act` is waiting: SIGINT asks the app to stop and keeps waiting for the result; SIGTERM and
/// SIGHUP ask it to stop and then exit with the usual 128+signal status. (If this process is killed outright the
/// app notices the closed connection and stops as well.)
func stopOnSignals() -> [DispatchSourceSignal] {
    [SIGINT, SIGTERM, SIGHUP].map { number in
        Signals.handleWithoutIgnoring(number)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
        source.setEventHandler {
            _ = try? IPCClient.call(path: socketPath, IPCRequest(op: .stop), timeout: 5)
            if number != SIGINT { exit(128 + number) }
        }
        source.resume()
        return source
    }
}

var storeExists: Bool { FileManager.default.fileExists(atPath: IPCPaths.supportDirectory.appendingPathComponent("tasks.sqlite3").path) }

var appIsRunning: Bool { IPCClient.ping(path: socketPath, timeout: 1) != nil }

func quitApp() -> Bool {
    guard appIsRunning else { return false }
    _ = try? IPCClient.call(path: socketPath, IPCRequest(op: .quit), timeout: 5)
    let deadline = Date().addingTimeInterval(5)
    while Date() < deadline, appIsRunning { usleep(100_000) }
    return true
}

switch invocation.command {
case .help:
    out.write(CLIHelp.text)

case .version:
    out.write("skyclaude \(SkyClaudeInfo.version)")

case .run(let options):
    ensureApp()
    let progress: Output.Stream? = options.quiet ? nil : (options.json ? .err : .out)
    let request = IPCRequest(op: .run, request: options.taskRequest(environment: environment),
                             stream: progress != nil && !options.noWait, wait: !options.noWait)

    // Ctrl-C stops the task in the app; the run call then returns the "stopped" result. SIGTERM / SIGHUP (a
    // tool timeout, a closed terminal) stop it too and end this process. Not for --no-wait: that task is
    // meant to outlive the command.
    let signals = options.noWait ? [] : stopOnSignals()

    let response = call(request, timeout: nil) { event in
        if let stream = progress, let line = out.progressLine(event, on: stream) { out.write(line, to: stream) }
    }
    _ = signals
    if options.noWait {
        let id = response.taskId ?? ""
        if options.json { out.json(["taskId": id]) } else { out.write("Started task \(id). Follow it with `skyclaude status`.") }
        exit(CLIExit.done)
    }
    guard let result = response.result else { fail("the app sent no result") }
    if options.json { out.json(result) } else { out.write(out.resultLine(result)) }
    exit(CLIExit.code(for: result.status))

case .stop:
    guard appIsRunning else { out.write("SkyClaude is not running."); exit(CLIExit.done) }
    let response = call(IPCRequest(op: .stop))
    out.write(response.taskId == nil ? "No task is running." : response.taskId == "direct actions" ? "Stopping direct actions." : "Stopping task \(response.taskId!).")

case .status(let json):
    struct Status: Encodable { var running: Bool; var phase: AgentPhase?; var task: IPCTaskStatus? }
    guard appIsRunning else {
        if json { out.json(Status(running: false)) } else { out.write("SkyClaude is not running.") }
        exit(CLIExit.done)
    }
    let response = call(IPCRequest(op: .status))
    if json {
        out.json(Status(running: true, phase: response.phase, task: response.current))
    } else if let t = response.current {
        out.write("\(out.bold("Working")) (\(response.phase?.rawValue ?? "?")) · task \(t.id) · \(t.mode.rawValue) · \(t.model) · turn \(t.turns) · \(Output.seconds(t.seconds))")
        out.write("  \(t.prompt)")
    } else {
        out.write("Idle.")
    }

case .history(let limit, let json):
    var records: [TaskRecord]
    if appIsRunning {
        records = call(IPCRequest(op: .history, limit: limit)).tasks ?? []
    } else {
        // The store is a WAL SQLite file; reading it without the app is safe.
        records = (storeExists ? try? TaskStore(directory: IPCPaths.supportDirectory).recent(limit: limit) : nil) ?? []
    }
    if json { out.json(records) }
    else if records.isEmpty { out.write("No tasks yet.") }
    else { records.forEach { out.write(out.recordLine($0)) } }

case .memory(let action, let json):
    // The memory is a plain JSON file; the CLI reads and writes it directly (the app re-reads it for every task).
    let memory = MemoryStore(directory: IPCPaths.supportDirectory.appendingPathComponent("memory", isDirectory: true))
    switch action {
    case .list:
        let entries = memory.all()
        if json { out.json(entries) }
        else if entries.isEmpty { out.write("Memory is empty. SkyClaude adds notes as it learns; you can add one with: skyclaude memory add \"…\"") }
        else { entries.forEach { out.write("[\($0.id)] \($0.text)") } }
    case .add(let fact):
        do {
            let saved = try memory.remember(fact, source: "user")
            out.write("\(saved.isNew ? "Saved" : "Updated") [\(saved.entry.id)] \(saved.entry.text)")
        } catch { out.error("\(error)"); exit(1) }
    case .remove(let key):
        let removed = memory.forget(key)
        if removed.isEmpty { out.error("No memory entry matches \(key)."); exit(1) }
        removed.forEach { out.write("Removed [\($0.id)] \($0.text)") }
    case .path:
        out.write(memory.fileURL.path)
    }

case .show(let id, let json):
    struct Shown: Encodable { var task: TaskRecord; var tracePath: String }
    let shown: Shown
    if appIsRunning {
        let r = call(IPCRequest(op: .show, taskId: id))
        guard let task = r.task else { fail("no such task: \(id)", code: CLIExit.failed) }
        shown = Shown(task: task, tracePath: r.tracePath ?? "")
    } else {
        guard storeExists, let store = try? TaskStore(directory: IPCPaths.supportDirectory), let task = try? store.get(id: id) else {
            fail("no such task: \(id)", code: CLIExit.failed)
        }
        shown = Shown(task: task, tracePath: store.taskDirectory(id: task.id).appendingPathComponent("trace.jsonl").path)
    }
    if json { out.json(shown) } else {
        let t = shown.task
        out.write("\(Output.glyph(t.status)) \(out.bold(t.prompt))")
        out.write("  id        \(t.id)")
        out.write("  status    \(t.status.rawValue)\(t.summary.isEmpty ? "" : " — \(t.summary)")")
        out.write("  mode      \(t.mode.rawValue) · \(t.model)")
        out.write("  effort    \(t.turns) turns, \(t.actions) actions, \(Output.seconds(t.seconds))" + (t.costUSD > 0 ? String(format: ", $%.4f", t.costUSD) : ""))
        out.write("  started   \(ISO8601DateFormatter().string(from: t.startedAt))")
        out.write("  trace     \(shown.tracePath)")
    }

case .observe(let imagePath, let json):
    ensureApp()
    let absolute = imagePath.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    let response = call(IPCRequest(op: .observe, imagePath: absolute))
    guard let o = response.observation else { fail("the app sent no observation") }
    if json { out.json(o) } else {
        out.write("SCREEN: \(Output.whole(o.screen.x))x\(Output.whole(o.screen.y)). Frontmost app: \(o.app.isEmpty ? "unknown" : Output.flat(o.app)) (\(Output.flat(o.bundleID)))"
                  + (o.window.isEmpty ? "" : " — window \"\(Output.flat(o.window))\"") + ". Pointer at \(Output.whole(o.cursor.x)),\(Output.whole(o.cursor.y))."
                  + (o.secureInput ? " A password field has keyboard focus." : ""))
        if let path = o.imagePath { out.write("IMAGE: \(path)") }
        if o.elements.isEmpty { out.write("ELEMENTS: none available; go by the screenshot.") }
        else {
            out.write("ELEMENTS:")
            o.elements.forEach { out.write(Output.elementLine($0)) }
        }
    }

case .act(let lines, let json, let allowTerminal):
    ensureApp()
    var protected: [String] = []
    if !allowTerminal, let terminal = CLIEnvironment.hostTerminalBundleID(environment) { protected.append(terminal) }
    let signals = stopOnSignals()
    let response = call(IPCRequest(op: .act, lines: lines, protectedBundleIDs: protected), timeout: nil)
    _ = signals
    let outcomes = response.outcomes ?? []
    if json { out.json(outcomes) } else {
        for o in outcomes { out.write("\(o.isOK ? out.green("✓") : out.red("✗")) \(o.line)  \(out.dim("->")) \(o.outcome)") }
    }
    exit(outcomes.allSatisfy(\.isOK) && outcomes.count == lines.count ? CLIExit.done : CLIExit.failed)

case .app(let action):
    switch action {
    case .start:
        if appIsRunning { out.write("SkyClaude is already running.") } else { ensureApp(); out.write("SkyClaude started.") }
    case .quit:
        out.write(quitApp() ? "SkyClaude quit." : "SkyClaude is not running.")
    case .restart:
        _ = quitApp()
        ensureApp()
        out.write("SkyClaude restarted.")
    case .status:
        if let pong = IPCClient.ping(path: socketPath, timeout: 1) {
            out.write("SkyClaude \(pong.version ?? "?")\(pong.build.map { " build \($0)" } ?? "") is running (pid \(pong.pid.map(String.init) ?? "?"), \(pong.phase?.rawValue ?? "idle")).")
        } else {
            out.write("SkyClaude is not running.")
            exit(CLIExit.failed)
        }
    }

case .doctor(let json):
    let report = Doctor.report(socket: socketPath)
    if json { out.json(report) } else { Doctor.print(report, out: out) }
    exit(report.healthy ? CLIExit.done : CLIExit.failed)
}
