import Foundation
import SkyCore

enum DemoScenario: String, CaseIterable {
    case doIt = "do", guide, confirm, ask, fail
}

/// Command line of the app binary.
struct LaunchOptions {
    var demo = false
    var scenario: DemoScenario?
    var noHotkey = false
    var socketPath: String?
    var dataDirectory: URL?
    var logLevel: Log.Level = .info
    /// Hidden: force the UI appearance ("light" / "dark") without touching the system setting.
    var appearance: String?
    /// Hidden: make the demo voice service fail ("denied" = microphone denied, "missing" = whisper not installed).
    var demoVoice: String?
    /// Hidden: what the demo voice "hears", one answer per recording, separated by ";" (e.g. "ja;nein, nimm die andere").
    /// With answers given, demo scenarios run hands-free.
    var demoVoiceAnswers: [String] = []

    struct UsageError: Error, CustomStringConvertible {
        var description: String
    }

    static let usage = """
    SkyClaude [--demo] [--demo-scenario do|guide|confirm|ask|fail] [--no-hotkey] [--socket PATH] [--data-dir PATH]
              [--log-level debug|info|warn|error]
    """

    static func parse(_ arguments: [String]) throws -> LaunchOptions {
        var o = LaunchOptions()
        var args = arguments[...]
        func value(_ name: String) throws -> String {
            guard let v = args.popFirst() else { throw UsageError(description: "\(name) needs a value") }
            return v
        }
        while let a = args.popFirst() {
            switch a {
            case "--demo": o.demo = true
            case "--demo-scenario":
                let v = try value(a)
                guard let s = DemoScenario(rawValue: v) else { throw UsageError(description: "unknown demo scenario: \(v)") }
                o.scenario = s; o.demo = true
            case "--no-hotkey": o.noHotkey = true
            case "--socket": o.socketPath = try value(a)
            case "--data-dir": o.dataDirectory = URL(fileURLWithPath: try value(a), isDirectory: true)
            case "--appearance":
                let v = try value(a)
                guard ["light", "dark"].contains(v) else { throw UsageError(description: "--appearance must be light or dark") }
                o.appearance = v
            case "--demo-voice":
                let v = try value(a)
                guard ["ok", "denied", "missing"].contains(v) else { throw UsageError(description: "--demo-voice must be ok, denied or missing") }
                o.demoVoice = v
            case "--demo-voice-answers":
                o.demoVoiceAnswers = try value(a).split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                o.demo = true
            case "--log-level":
                let v = try value(a)
                guard let l = Log.Level(name: v) else { throw UsageError(description: "unknown log level: \(v)") }
                o.logLevel = l
            default:
                if a.hasPrefix("-psn_") || a == "-NSDocumentRevisionsDebugMode" { continue }   // LaunchServices / debugger noise
                throw UsageError(description: "unknown argument: \(a)")
            }
        }
        return o
    }

    var dataDir: URL { dataDirectory ?? IPCPaths.supportDirectory }
    var socket: String { socketPath ?? IPCPaths.socket(in: dataDir) }
    var configURL: URL { dataDir.appendingPathComponent("config.json") }
    /// Logs go to ~/Library/Logs/SkyClaude unless a private data directory was requested (tests).
    var logURL: URL {
        (dataDirectory.map { $0.appendingPathComponent("logs", isDirectory: true) } ?? IPCPaths.logDirectory).appendingPathComponent("app.log")
    }
}
