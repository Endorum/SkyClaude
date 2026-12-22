// skyagent — headless runner for the SkyClaude agent loop (no app UI).
// Used by the end-to-end evaluation harness and for debugging; the app uses the same loop.
//
//   skyagent run "task" [--model haiku] [--mode do|guide] [--confirm allow|deny] [--max-turns N]
//                       [--max-seconds S] [--trace-dir DIR] [--json] [--speed X] [--no-ax] [--protect BUNDLE_ID] [--memory-dir DIR]

import AppKit
import Foundation
import SkyCore
import SkyMac

setvbuf(stdout, nil, _IOLBF, 0)

func usage() -> Never {
    FileHandle.standardError.write(Data("""
    usage: skyagent run "task" [--model haiku|sonnet|opus] [--mode do|guide] [--confirm allow|deny]
                    [--max-turns N] [--max-seconds S] [--trace-dir DIR] [--json] [--speed X] [--no-ax]
                    [--protect BUNDLE_ID]...

    """.utf8))
    exit(64)
}

var args = Array(CommandLine.arguments.dropFirst())
if args.first == "prompt" {      // print the system prompt (for prompt experiments)
    print(Prompts.system(mode: args.dropFirst().first == "guide" ? .guide : .doIt)); exit(0)
}
guard args.first == "run", args.count >= 2 else { usage() }
args.removeFirst()
let prompt = args.removeFirst()
var model = "haiku", mode = TaskMode.doIt, confirm = ConfirmPolicy.deny
var maxTurns = 40, maxSeconds = 240.0, traceDir: String?, json = false, speed = 1.0, noAX = false
var protected: [String] = []
var guideWait: Double?
var contextBudget: Int?
var memoryDir: String?
while !args.isEmpty {
    let flag = args.removeFirst()
    func value() -> String { guard !args.isEmpty else { usage() }; return args.removeFirst() }
    switch flag {
    case "--model": model = value()
    case "--mode": guard let m = TaskMode(rawValue: value()) else { usage() }; mode = m
    case "--confirm": guard let c = ConfirmPolicy(rawValue: value()), c != .ask else { usage() }; confirm = c
    case "--max-turns": maxTurns = Int(value()) ?? maxTurns
    case "--max-seconds": maxSeconds = Double(value()) ?? maxSeconds
    case "--trace-dir": traceDir = value()
    case "--json": json = true
    case "--speed": speed = Double(value()) ?? speed
    case "--no-ax": noAX = true
    case "--protect": protected.append(value())
    case "--guide-wait": guideWait = Double(value())
    case "--context-budget": contextBudget = Int(value())
    case "--memory-dir": memoryDir = value()
    default: usage()
    }
}

@Sendable func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

/// Console stand-in for the app UI: prints what the app would show.
final class ConsoleUI: AgentUI, @unchecked Sendable {
    func phaseChanged(_ phase: AgentPhase) async {}
    func overlay(_ command: Command) async { log("  [overlay] \(command.rendered)") }
    func willAct(_ command: Command, at point: Point?) async {}
    func say(_ text: String) async { log("  [say] \(text)") }
    func confirm(_ question: String) async -> Bool { log("  [confirm] \(question)"); return false }
    func ask(_ question: String) async -> String? { log("  [ask] \(question)"); return nil }
}

/// Variant for A/B evaluation: hides the accessibility outline so the model works from pixels only.
final class NoOutlinePerceiver: Perceiver, @unchecked Sendable {
    let base: Perceiver
    init(_ base: Perceiver) { self.base = base }
    func observe(includeImage: Bool) async throws -> Observation {
        var o = try await base.observe(includeImage: includeImage); o.elements = []; return o
    }
    func waitForSettle(quiet: Double, timeout: Double) async { await base.waitForSettle(quiet: quiet, timeout: timeout) }
    func waitForChange(timeout: Double) async -> Bool { await base.waitForChange(timeout: timeout) }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

Task {
    let screen = ScreenPerceiver(hiddenBundleIDs: SafetyPolicy.defaultForbidden)   // credential apps are never captured
    let monitor = PhysicalInputMonitor()
    _ = monitor.start()
    let actuator = MacActuator(perceiver: screen, activity: monitor)
    actuator.speed = speed                    // delay multiplier, as in skyprobe (0.5 = twice as fast)
    do { try await screen.start() } catch { log("capture failed to start: \(error)"); exit(4) }

    let trace: TraceWriter? = traceDir.flatMap { try? TraceWriter(directory: URL(fileURLWithPath: $0)) }
    var config = AgentConfig()
    if let guideWait { config.guideWaitSeconds = guideWait }
    if let contextBudget { config.contextTokenBudget = contextBudget }
    config.liveState = { LiveState(bundleID: FrontApp.bundleID, secureInputActive: SecureInput.isActive()) }
    config.hitTest = { point in
        screen.elementInfo(at: point).map { HitInfo(bundleID: $0.bundleID, role: $0.role, title: $0.title) }
    }
    let started = Date()
    @Sendable func stamp() -> String { String(format: "%6.2fs", Date().timeIntervalSince(started)) }
    // Credential apps are never shown to the model or written to the trace (same wrapper as in the app).
    let guarded = RedactingPerceiver(screen, liveBundleID: { FrontApp.bundleID })
    let perceiver: Perceiver = noAX ? NoOutlinePerceiver(guarded) : guarded

    let loop = AgentLoop(perceiver: perceiver, actuator: actuator, makeBrain: { ClaudeSession(config: $0) },
                         ui: ConsoleUI(), activity: monitor, config: config,
                         memory: memoryDir.map { MemoryStore(directory: URL(fileURLWithPath: $0, isDirectory: true)) },
                         search: SpotlightSearch(), onEvent: { event in
        switch event {
        case .taskStarted(let id, let request):
            trace?.log("task", ["id": id, "prompt": request.prompt, "model": request.model, "mode": request.mode.rawValue])
        case .turnStarted(let turn):
            log("\(stamp()) turn \(turn)")
        case .observed(let turn, let observation, let message):
            if let jpeg = observation.frame?.jpeg { trace?.saveFrame(jpeg, turn: turn) }
            trace?.log("observed", ["turn": "\(turn)", "message": message])
        case .modelText(let text):
            trace?.log("model", ["text": text])
        case .command(let raw, let outcome):
            log("\(stamp())   \(raw) -> \(outcome)")
            trace?.log("command", ["raw": raw, "outcome": outcome])
        case .userInterrupted:
            log("\(stamp())   (user took control)")
            trace?.log("interrupt", [:])
        case .turnEnded(let turn, let seconds, let usage):
            trace?.log("turn", ["turn": "\(turn)", "seconds": String(format: "%.2f", seconds),
                                "in": "\(usage.inputTokens)", "out": "\(usage.outputTokens)",
                                "cacheRead": "\(usage.cacheReadTokens)", "cacheWrite": "\(usage.cacheWriteTokens)"])
        case .taskEnded(let result):
            trace?.log("result", ["status": result.status.rawValue, "summary": result.summary,
                                  "turns": "\(result.turns)", "seconds": String(format: "%.2f", result.seconds)])
        }
    })
    monitor.onDoubleEscape = { loop.stop() }

    let request = TaskRequest(prompt: prompt, mode: mode, model: model, maxTurns: maxTurns, maxSeconds: maxSeconds,
                              confirmPolicy: confirm, protectedBundleIDs: protected)
    let result = await loop.run(request)
    if json {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        print(String(data: try! encoder.encode(result), encoding: .utf8)!)
    } else {
        print("\(result.status.rawValue): \(result.summary)  [\(result.turns) turns, \(result.actions) actions, "
              + String(format: "%.1f s, $%.4f]", result.seconds, result.usage.costUSD))
    }
    monitor.stop()
    screen.stop()
    try? await Task.sleep(nanoseconds: 300_000_000)     // let the retired claude process exit
    exit(result.status == .done ? 0 : result.status == .failed ? 1 : result.status == .stopped ? 2 : 3)
}

app.run()
