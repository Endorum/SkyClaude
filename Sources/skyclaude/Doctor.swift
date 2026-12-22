import Foundation
import SkyCore

/// `skyclaude doctor`: everything needed to tell why SkyClaude does not work.
struct DoctorReport: Encodable {
    struct Claude: Encodable {
        var path: String?
        var loggedIn: Bool?
        var authMethod: String?
        var subscription: String?
        var note: String?
    }
    var appRunning: Bool
    var appVersion: String?
    var appPID: Int32?
    var appBinary: String?
    var socket: String
    var claude: Claude
    var diagnostics: IPCDiagnostics?
    var configPath: String
    var logPath: String

    var healthy: Bool {
        guard appRunning, claude.path != nil, claude.loggedIn != false, let d = diagnostics else { return false }
        return d.accessibility != false && d.screenRecording != false && d.postEvent != false
    }
}

enum Doctor {
    static func report(socket: String) -> DoctorReport {
        let pong = IPCClient.ping(path: socket, timeout: 1.5)
        let d = pong?.diagnostics
        return DoctorReport(appRunning: pong != nil, appVersion: pong?.version, appPID: pong?.pid,
                            appBinary: try? AppLauncher.locateAppBinary(), socket: socket, claude: claudeState(),
                            diagnostics: d,
                            configPath: d?.configPath ?? IPCPaths.supportDirectory.appendingPathComponent("config.json").path,
                            logPath: d?.logPath ?? IPCPaths.logDirectory.appendingPathComponent("app.log").path)
    }

    static func findClaude(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var candidates = (environment["PATH"] ?? "").split(separator: ":").map { String($0) + "/claude" }
        candidates += [home + "/.local/bin/claude", home + "/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) && !FileManager.default.isDirectory($0) }
    }

    /// Login state from `claude auth status`. Only the method and plan are reported — never the account.
    static func claudeState() -> DoctorReport.Claude {
        guard let path = findClaude() else {
            return .init(note: "claude CLI not found on PATH; install Claude Code and sign in with `claude`")
        }
        var state = DoctorReport.Claude(path: path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["auth", "status"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch {
            state.note = "could not run `claude auth status`"
            return state
        }
        let done = DispatchSemaphore(value: 0)
        var data = Data()
        DispatchQueue.global().async { data = out.fileHandleForReading.readDataToEndOfFile(); done.signal() }
        if done.wait(timeout: .now() + 10) == .timedOut {
            process.terminate()
            state.note = "`claude auth status` did not answer within 10 s"
            return state
        }
        process.waitUntilExit()
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            state.loggedIn = obj["loggedIn"] as? Bool
            state.authMethod = obj["authMethod"] as? String
            state.subscription = obj["subscriptionType"] as? String
        } else {
            state.loggedIn = process.terminationStatus == 0
            state.note = "unrecognised `claude auth status` output"
        }
        return state
    }

    static func print(_ r: DoctorReport, out: Output) {
        func row(_ ok: Bool?, _ label: String, _ detail: String) {
            let mark = ok == true ? out.green("✓") : ok == false ? out.red("✗") : out.yellow("–")
            out.write("\(mark) \(label.padding(toLength: 18, withPad: " ", startingAt: 0)) \(detail)")
        }
        row(r.appRunning, "App", r.appRunning ? "running (version \(r.appVersion ?? "?"), pid \(r.appPID.map(String.init) ?? "?"))"
            : "not running — start it with `skyclaude app start`")
        row(r.appBinary != nil, "App binary", r.appBinary ?? "not found next to the CLI (build with scripts/build-app.sh or set SKYCLAUDE_APP)")
        row(r.appRunning ? true : nil, "Socket", r.socket)
        if let path = r.claude.path {
            var detail = path
            switch r.claude.loggedIn {
            case true?: detail += " — signed in" + (r.claude.authMethod.map { " via \($0)" } ?? "") + (r.claude.subscription.map { " (\($0) plan)" } ?? "")
            case false?: detail += " — not signed in; run `claude` and log in"
            case nil: detail += " — login state unknown"
            }
            if let note = r.claude.note { detail += " [\(note)]" }
            row(r.claude.loggedIn, "Claude CLI", detail)
        } else {
            row(false, "Claude CLI", r.claude.note ?? "not found")
        }
        if let d = r.diagnostics {
            let hint = " — grant it in System Settings › Privacy & Security to the app that started SkyClaude"
            func permission(_ value: Bool?, _ name: String) {
                row(value, name, value == true ? "granted" : value == false ? "missing" + hint : "not checked (\(d.platform) platform)")
            }
            permission(d.accessibility, "Accessibility")
            permission(d.screenRecording, "Screen Recording")
            permission(d.postEvent, "Input control")
            row(d.hotkeyRegistered, "Hotkey", KeyDisplay.symbols(d.hotkey) + (d.hotkeyRegistered ? " registered" : " not registered (in use by another app, or disabled)"))
            if let v = d.voice {
                if !v.enabled {
                    row(nil, "Voice", "turned off in settings")
                } else if v.available {
                    let mic = v.microphone == "not determined" ? "microphone not asked yet (macOS asks on first use)"
                        : v.microphone == "authorized" ? "microphone allowed" : "microphone \(v.microphone)"
                    row(["denied", "restricted"].contains(v.microphone) ? false : true, "Voice",
                        "\(v.binary ?? "whisper") · \((v.model as NSString).lastPathComponent) · \(mic)")
                } else {
                    row(false, "Voice", v.reason)
                }
            }
        } else {
            for name in ["Accessibility", "Screen Recording", "Input control", "Hotkey", "Voice"] { row(nil, name, "unknown while the app is not running") }
        }
        row(FileManager.default.fileExists(atPath: r.configPath) ? true : nil, "Config", r.configPath)
        row(FileManager.default.fileExists(atPath: r.logPath) ? true : nil, "Log", r.logPath)
    }
}
