// skyprobe — developer probe for SkyMac: observe the screen, run DSL lines, measure capture and input.
import AppKit
import Foundation
import ImageIO
import SkyCore
import SkyMac

// MARK: - Arguments

var args = Array(CommandLine.arguments.dropFirst())
func takeFlag(_ name: String) -> Bool {
    if let i = args.firstIndex(of: name) { args.remove(at: i); return true }
    return false
}
func takeOption(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}
func out(_ s: String) { print(s); fflush(stdout) }
func err(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }
func jsonString(_ object: Any) -> String {
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    return String(data: data, encoding: .utf8) ?? "{}"
}
func now() -> Double { ProcessInfo.processInfo.systemUptime }
func ms(_ seconds: Double) -> Double { (seconds * 10000).rounded() / 10 }

// MARK: - DSL lines (parsed by SkyCore's Command.parse; skyprobe runs actions and waits only)

enum ProbeCommand {
    case action(Command)
    case wait(Double)
    case waitChange(Double)
}

struct ProbeParseError: Error, CustomStringConvertible { var description: String }

func parseLine(_ line: String) throws -> ProbeCommand {
    let command = try Command.parse(line)
    switch command {
    case .wait(let s): return .wait(s)
    case .waitChange(let s): return .waitChange(s)
    default:
        guard command.isAction else { throw ProbeParseError(description: "skyprobe act only runs action and wait commands") }
        return .action(command)
    }
}

// MARK: - Commands

func describe(_ e: AXElementInfo) -> String {
    var s = "#\(e.id) \(e.role) \(quoted(e.title))"
    if let v = e.value { s += " value=\(quoted(v))" }
    s += " @\(Int(e.frame.x)),\(Int(e.frame.y)),\(Int(e.frame.width)),\(Int(e.frame.height))"
    if e.focused { s += " [focused]" }
    if !e.enabled { s += " [disabled]" }
    if e.secure { s += " [secure]" }
    return s
}
func quoted(_ s: String) -> String {
    let data = (try? JSONSerialization.data(withJSONObject: s, options: .fragmentsAllowed)) ?? Data("\"\"".utf8)
    return String(data: data, encoding: .utf8) ?? "\"\""
}

func cmdObserve() async -> Int32 {
    let imagePath = takeOption("--image")
    let asJSON = takeFlag("--json")
    let perceiver = ScreenPerceiver()
    do {
        let t0 = now()
        let obs = try await perceiver.observe(includeImage: imagePath != nil)
        let total = now() - t0
        if let path = imagePath, let frame = obs.frame {
            try frame.jpeg.write(to: URL(fileURLWithPath: path))
        }
        let t = perceiver.lastTimings
        if asJSON {
            let elements = try JSONSerialization.jsonObject(with: JSONEncoder().encode(obs.elements))
            var o: [String: Any] = [
                "app": obs.appName, "bundleID": obs.bundleID, "window": obs.windowTitle,
                "screen": [obs.screenSize.x, obs.screenSize.y], "cursor": [obs.cursor.x, obs.cursor.y],
                "secureInput": obs.secureInputActive, "elements": elements,
                "timings": ["frameMs": ms(t.frameMs / 1000), "jpegMs": ms(t.jpegMs / 1000), "axMs": ms(t.axMs / 1000), "totalMs": ms(total)],
                "truncated": t.axTruncated,
            ]
            if let f = obs.frame { o["image"] = ["path": imagePath ?? "", "width": f.width, "height": f.height, "bytes": f.jpeg.count] }
            out(jsonString(o))
        } else {
            out("app: \(obs.appName) (\(obs.bundleID))")
            out("window: \(obs.windowTitle)")
            out("screen: \(Int(obs.screenSize.x))x\(Int(obs.screenSize.y))")
            out("cursor: \(Int(obs.cursor.x)),\(Int(obs.cursor.y))")
            out("secure_input: \(obs.secureInputActive)")
            if let f = obs.frame { out("image: \(imagePath ?? "") \(f.width)x\(f.height) \(f.jpeg.count) bytes") }
            obs.elements.forEach { out(describe($0)) }
        }
        perceiver.stop()
        return 0
    } catch {
        err("error: \(error)")
        return 1
    }
}

func cmdAct() async -> Int32 {
    let requireApp = takeOption("--require-app")
    let speed = takeOption("--speed").flatMap(Double.init)
    let asJSON = takeFlag("--json")
    let timed = takeFlag("--time")
    guard !args.isEmpty else { err("usage: skyprobe act [--require-app NAME] [--speed X] [--time] [--json] \"<dsl line>\" …"); return 2 }
    let perceiver = ScreenPerceiver()
    let actuator = MacActuator(perceiver: perceiver)
    if let speed { actuator.speed = speed }
    var parsed: [(String, ProbeCommand)] = []
    for line in args {
        do { parsed.append((line, try parseLine(line))) } catch { err("error: \(error) in: \(line)"); return 2 }
    }
    var usesIDs = false, usesScreen = false
    for (_, c) in parsed {
        switch c {
        case .action(.press), .action(.set), .action(.focus): usesIDs = true
        case .waitChange: usesScreen = true
        default: break
        }
    }
    if usesScreen { try? await perceiver.start() }
    if usesIDs { _ = try? await perceiver.observe(includeImage: false) }
    var results: [[String: Any]] = []
    var failed = false
    for (line, c) in parsed {
        let t0 = now()
        var outcome = "ok"
        do {
            switch c {
            case .action(let command):
                var isOpen = false
                if case .openApp = command { isOpen = true }
                if let requireApp, !isOpen {
                    let front = frontmostApplication()?.localizedName ?? ""
                    if front != requireApp { throw ActionError("frontmost app is \"\(front)\", expected \"\(requireApp)\" — not sending input") }
                }
                try await actuator.perform(command)
            case .wait(let s):
                try await Task.sleep(nanoseconds: UInt64(s * 1e9))
            case .waitChange(let s):
                outcome = await perceiver.waitForChange(timeout: s) ? "ok changed" : "ok unchanged"
            }
        } catch {
            outcome = "error: \(error)"
            failed = true
        }
        let elapsed = ms(now() - t0)
        results.append(["line": line, "outcome": outcome, "ms": elapsed])
        if !asJSON { out(timed ? "\(outcome)  [\(elapsed) ms]  \(line)" : "\(outcome)  \(line)") }
        if failed { break }
    }
    if failed { await actuator.releaseAll() }
    if asJSON { out(jsonString(results)) }
    perceiver.stop()
    return failed ? 1 : 0
}

func frontmostApplication() -> NSRunningApplication? { FrontApp.current() }

func cmdSettle() async -> Int32 {
    let quiet = takeOption("--quiet").flatMap(Double.init) ?? 0.15
    let timeout = takeOption("--timeout").flatMap(Double.init) ?? 3
    let perceiver = ScreenPerceiver()
    do { try await perceiver.start() } catch { err("error: \(error)"); return 1 }
    let t0 = now()
    await perceiver.waitForSettle(quiet: quiet, timeout: timeout)
    let elapsed = now() - t0
    out(jsonString(["settledMs": ms(elapsed), "timedOut": elapsed >= timeout - 0.001, "frames": perceiver.frameCount]))
    perceiver.stop()
    return 0
}

func cmdWaitChange() async -> Int32 {
    let timeout = takeOption("--timeout").flatMap(Double.init) ?? 3
    let perceiver = ScreenPerceiver()
    do { try await perceiver.start() } catch { err("error: \(error)"); return 1 }
    out("ready")
    let t0 = now()
    let changed = await perceiver.waitForChange(timeout: timeout)
    var result: [String: Any] = ["changed": changed, "ms": ms(now() - t0)]
    if changed, let c = perceiver.lastChange {
        let size = ScreenPerceiver.screenSize
        result["at"] = [Int(c.x * Double(size.width)), Int(c.y * Double(size.height))]
        result["magnitude"] = c.magnitude
    }
    out(jsonString(result))
    perceiver.stop()
    return 0
}

func cmdScreenshot() async -> Int32 {
    guard let path = args.first else { err("usage: skyprobe screenshot out.jpg"); return 2 }
    do {
        let t0 = now()
        // --hide BUNDLE_ID[,…]: leave those apps' windows out of the capture (what the app does for credential managers).
        let hidden = Set((takeOption("--hide") ?? "").split(separator: ",").map(String.init))
        let frame = try await ScreenPerceiver(hiddenBundleIDs: hidden).screenshot()
        try frame.jpeg.write(to: URL(fileURLWithPath: path))
        out(jsonString(["width": frame.width, "height": frame.height, "bytes": frame.jpeg.count, "ms": ms(now() - t0)]))
        return 0
    } catch { err("error: \(error)"); return 1 }
}

/// Posts Esc twice WITHOUT the synthetic tag, i.e. indistinguishable from the human for the monitor
/// (unless `noted`, where `noteSyntheticInput()` precedes each event). Test hook for the monitor.
func injectUntaggedEscapes(monitor: PhysicalInputMonitor, noted: Bool) async {
    for _ in 0..<2 {
        for down in [true, false] {
            if noted { monitor.noteSyntheticInput() }
            CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap)
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
    }
}

func cmdMonitor() async -> Int32 {
    let seconds = takeOption("--seconds").flatMap(Double.init) ?? 5
    let quietOutput = takeFlag("--quiet")
    let inject = takeOption("--inject-esc")       // "raw" | "noted"
    let requireApp = takeOption("--require-app")
    let monitor = PhysicalInputMonitor()
    let lock = Gate()
    var doubleEscapes = 0
    var kinds: [String: Int] = [:]
    monitor.onEvent = { kind, physical in
        lock.lock()
        let key = (physical ? "physical." : "synthetic.") + kind.rawValue
        kinds[key, default: 0] += 1
        let n = kinds[key]!
        lock.unlock()
        if !quietOutput, kind != .mouseMove || n == 1 { out("\(physical ? "physical" : "synthetic") \(kind.rawValue)") }
    }
    monitor.onDoubleEscape = { lock.lock(); doubleEscapes += 1; lock.unlock(); out("double-escape") }
    guard monitor.start() else { err("error: could not create the event tap (Input Monitoring / Accessibility not granted)"); return 1 }
    out("ready")
    if let inject {
        try? await Task.sleep(nanoseconds: 300_000_000)
        if let requireApp, (frontmostApplication()?.localizedName ?? "") != requireApp {
            err("error: frontmost app is not \(requireApp) — not sending input"); return 3
        }
        await injectUntaggedEscapes(monitor: monitor, noted: inject == "noted")
    }
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
    monitor.stop()
    let c = monitor.counts
    lock.lock()
    out(jsonString(["physical": c.physical, "synthetic": c.synthetic, "doubleEscape": doubleEscapes, "kinds": kinds,
                    "secondsSinceUserInput": min(monitor.secondsSinceUserInput(), 1e6)]))
    lock.unlock()
    return 0
}

func cmdFPS() async -> Int32 {
    let seconds = takeOption("--seconds").flatMap(Double.init) ?? 3
    let wiggle = takeFlag("--wiggle")
    let perceiver = ScreenPerceiver()
    let actuator = MacActuator(perceiver: perceiver)
    actuator.speed = 0
    let tStart = now()
    do { try await perceiver.start() } catch { err("error: \(error)"); return 1 }
    let startMs = ms(now() - tStart)
    let f0 = perceiver.frameCount
    let t0 = now()
    let origin = CGEvent(source: nil)?.location ?? .zero
    var i = 0.0
    while now() - t0 < seconds {
        if wiggle {
            // Keep the screen changing (the stream only delivers frames when something changes).
            let size = ScreenPerceiver.screenSize
            let p = Point(x: min(max(Double(origin.x) + 6 * cos(i), 1), Double(size.width) - 2),
                          y: min(max(Double(origin.y) + 6 * sin(i), 1), Double(size.height) - 2))
            try? await actuator.perform(.move(p))
            i += 0.5
        }
        try? await Task.sleep(nanoseconds: 16_000_000)
    }
    let fps = Double(perceiver.frameCount - f0) / (now() - t0)
    let latency = perceiver.lastFrameLatency          // capture (presentation time) → arrival, last stream frame
    if wiggle { try? await actuator.perform(.move(Point(x: Double(origin.x), y: Double(origin.y)))) }
    var frame = 0.0, jpeg = 0.0, ax = 0.0, total = 0.0, bytes = 0, elements = 0
    let n = 10
    for _ in 0..<n {
        let t = now()
        guard let obs = try? await perceiver.observe(includeImage: true) else { err("error: observe failed"); return 1 }
        total += now() - t
        let s = perceiver.lastTimings
        frame += s.frameMs; jpeg += s.jpegMs; ax += s.axMs
        bytes = obs.frame?.jpeg.count ?? 0; elements = obs.elements.count
    }
    let d = Double(n)
    out(jsonString([
        "fps": (fps * 10).rounded() / 10, "streamStartMs": startMs, "wiggle": wiggle,
        "observeMs": ["frame": ms(frame / d / 1000), "jpeg": ms(jpeg / d / 1000), "ax": ms(ax / d / 1000), "total": ms(total / d)],
        "jpegBytes": bytes, "elements": elements, "frameLatencyMs": ms(latency),
        "frameStamps": ["usable": perceiver.frameStampCounts.usable, "unusable": perceiver.frameStampCounts.unusable],
    ]))
    perceiver.stop()
    return 0
}

/// Shows a magenta window owned by this process and checks that it does NOT appear in captured frames.
@MainActor func makeOverlayWindow() -> NSWindow {
    let h = NSScreen.screens[0].frame.height
    let w = NSWindow(contentRect: NSRect(x: 620, y: h - 420 - 160, width: 160, height: 160), styleMask: .borderless,
                     backing: .buffered, defer: false)
    w.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
    w.level = .screenSaver
    w.ignoresMouseEvents = true
    w.orderFrontRegardless()
    return w
}

func pixel(inJPEG data: Data, x: Int, y: Int) -> (Int, Int, Int)? {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    var px = [UInt8](repeating: 0, count: 4)
    guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(img, in: CGRect(x: -x, y: -(img.height - 1 - y), width: img.width, height: img.height))
    return (Int(px[0]), Int(px[1]), Int(px[2]))
}

func cmdOverlayTest() async -> Int32 {
    let perceiver = ScreenPerceiver()
    do {
        _ = try await perceiver.observe(includeImage: true)       // stream starts before the window exists
        let window = await MainActor.run { makeOverlayWindow() }
        try await Task.sleep(nanoseconds: 400_000_000)
        await perceiver.refreshExclusion()
        try await Task.sleep(nanoseconds: 600_000_000)
        let obs = try await perceiver.observe(includeImage: true)
        let visible = await MainActor.run { window.isVisible && window.occlusionState.contains(.visible) }
        guard let jpeg = obs.frame?.jpeg, let (r, g, b) = pixel(inJPEG: jpeg, x: 700, y: 500) else { err("error: no frame"); return 1 }
        let magenta = r > 200 && g < 80 && b > 200
        out(jsonString(["windowOnScreen": visible, "excluded": !magenta, "pixel": [r, g, b],
                        "excludingOwnApp": perceiver.isExcludingOwnWindows]))
        await MainActor.run { window.orderOut(nil) }
        perceiver.stop()
        return visible && !magenta ? 0 : 1
    } catch { err("error: \(error)"); return 1 }
}

func cmdHotkey() async -> Int32 {
    let seconds = takeOption("--seconds").flatMap(Double.init) ?? 3
    let trigger = takeFlag("--trigger")
    guard let combo = args.first else { err("usage: skyprobe hotkey COMBO [--seconds N] [--trigger]"); return 2 }
    let lock = Gate()
    final class Counter: @unchecked Sendable { var value = 0 }
    let counter = Counter()
    let registered: Bool = await MainActor.run {
        guard let hk = GlobalHotkey(combo: combo, handler: { lock.lock(); counter.value += 1; lock.unlock() }) else { return false }
        keptHotkey = hk
        return hk.register()
    }
    guard registered else { out(jsonString(["registered": false, "fired": 0])); return 1 }
    if trigger {
        try? await Task.sleep(nanoseconds: 200_000_000)
        try? await MacActuator(perceiver: ScreenPerceiver()).perform(.key(combo))
    }
    let t0 = now()
    while now() - t0 < seconds {
        lock.lock(); let f = counter.value; lock.unlock()
        if f > 0 && trigger { break }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    await MainActor.run { keptHotkey?.unregister() }
    lock.lock(); let f = counter.value; lock.unlock()
    out(jsonString(["registered": true, "fired": f]))
    return f > 0 ? 0 : 1
}
var keptHotkey: GlobalHotkey?

/// Raw accessibility tree of the frontmost app (roles only), for debugging the outline.
func cmdAXDump() -> Int32 {
    let maxDepth = takeOption("--depth").flatMap(Int.init) ?? 4
    guard let running = frontmostApplication() else { return 1 }
    let app = AXUIElementCreateApplication(running.processIdentifier)
    func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }
    func line(_ el: AXUIElement, _ depth: Int, _ tag: String = "") {
        let role = attr(el, kAXRoleAttribute) as? String ?? "?"
        let sub = attr(el, kAXSubroleAttribute) as? String ?? ""
        let title = attr(el, kAXTitleAttribute) as? String ?? ""
        out(String(repeating: "  ", count: depth) + "\(tag)\(role) \(sub) \(quoted(title))")
        guard depth < maxDepth, let kids = attr(el, kAXChildrenAttribute) as? [AXUIElement] else { return }
        for k in kids.prefix(12) { line(k, depth + 1) }
    }
    line(app, 0)
    if let f = attr(app, kAXFocusedUIElementAttribute) { line(f as! AXUIElement, 0, "focused: ") }
    return 0
}

func cmdLayout() -> Int32 {
    var strokes: [String: Any] = [:]
    for ch in ["a", "z", "y", "c", "v", "k", "-", "/", "+", "7", "ü"] + args {
        if let s = KeyboardLayout.shared.stroke(for: ch) {
            strokes[ch] = ["keyCode": Int(s.keyCode), "shift": s.shift, "option": s.option]
        }
    }
    out(jsonString(["layout": KeyboardLayout.shared.layoutID, "strokes": strokes]))
    return 0
}

func cmdRelease() async -> Int32 {
    let left = CGEventSource.buttonState(.combinedSessionState, button: .left)
    let right = CGEventSource.buttonState(.combinedSessionState, button: .right)
    let flags = CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
    MacActuator(perceiver: ScreenPerceiver()).releaseEverything()
    out(jsonString(["leftWasDown": left, "rightWasDown": right, "modifiersWereDown": !flags.isEmpty]))
    return 0
}

// MARK: - Voice

func voiceConfig() -> VoiceConfig {
    var config = VoiceConfig(modelPath: takeOption("--model"), language: takeOption("--lang"))
    if let beam = takeOption("--beam").flatMap(Int.init) { config.beamSize = beam }
    if takeFlag("--short-ctx") { config.shortAudioContext = true }
    if let prompt = takeOption("--prompt") { config.prompt = prompt }
    if takeFlag("--no-langid") { config.languageModelPath = nil }
    return config
}

func cmdTranscribe() async -> Int32 {
    let asJSON = takeFlag("--json")
    let warm = takeFlag("--server")
    let langByFile = takeFlag("--lang-by-file")
    let repeats = max(1, takeOption("--repeat").flatMap(Int.init) ?? 1)
    var config = voiceConfig()
    config.useServer = warm
    let files = args
    guard !files.isEmpty else { err("usage: skyprobe transcribe FILE.wav… [--lang de|en|auto] [--json] [--server] [--model M]"); return 2 }
    // --lang-by-file (test aid): "de-….wav" is transcribed as German, "en-….wav" as English, the rest with --lang.
    var groups: [(language: String, files: [String])] = [(config.language, files)]
    if langByFile {
        func language(_ file: String) -> String {
            let name = (file as NSString).lastPathComponent
            return name.hasPrefix("de-") ? "de" : name.hasPrefix("en-") ? "en" : config.language
        }
        groups = []
        for l in ["de", "en", config.language] where !groups.contains(where: { $0.language == l }) {
            let members = files.filter { language($0) == l }
            if !members.isEmpty { groups.append((l, members)) }
        }
    }
    var failed = false
    for group in groups {
        var groupConfig = config
        groupConfig.language = group.language
        let transcriber = WhisperTranscriber(config: groupConfig)
        defer { transcriber.shutdown() }
        if warm {
            let t0 = now()
            let ok = await transcriber.prewarmAndWait()
            if !asJSON || !ok { err("warm server: \(ok ? "ready" : "failed (\(transcriber.serverError ?? "not available")); using whisper-cli") after \(ms(now() - t0)) ms") }
        }
        for file in group.files {
            for _ in 0..<repeats {
                do {
                    let t = try await transcriber.transcribe(wavURL: URL(fileURLWithPath: file))
                    if asJSON {
                        out(jsonString(["file": file, "text": t.text, "language": t.language, "seconds": (t.seconds * 1000).rounded() / 1000,
                                        "audioSeconds": (t.audioSeconds * 100).rounded() / 100, "backend": t.backend,
                                        "model": (config.modelPath as NSString).lastPathComponent]))
                    } else {
                        out(t.text)
                        err("[\(t.language.isEmpty ? "-" : t.language)] \(ms(t.seconds)) ms for \(String(format: "%.1f", t.audioSeconds)) s of audio (\(t.backend))")
                    }
                } catch {
                    failed = true
                    if asJSON { out(jsonString(["file": file, "error": "\(error)"])) } else { err("error: \(error)") }
                }
            }
        }
        transcriber.shutdown()
    }
    return failed ? 1 : 0
}

func cmdVoiceStatus() -> Int32 {
    let asJSON = takeFlag("--json")
    let config = voiceConfig()
    let transcriber = WhisperTranscriber(config: config)
    let availability = transcriber.isAvailable()
    let modelSize = ((try? FileManager.default.attributesOfItem(atPath: config.modelPath))?[.size] as? NSNumber)?.int64Value
    let mic = VoiceInput.microphoneStatus()
    if asJSON {
        out(jsonString(["ok": availability.ok, "reason": availability.reason, "cli": config.cliPath ?? "", "server": config.serverPath ?? "",
                        "model": config.modelPath, "modelBytes": modelSize ?? 0, "language": config.language, "microphone": mic]))
    } else {
        out("whisper-cli:    \(config.cliPath ?? "not found")")
        out("whisper-server: \(config.serverPath ?? "not found (each utterance starts whisper-cli)")")
        out("model:          \(config.modelPath) \(modelSize.map { "(\($0 / 1_000_000) MB)" } ?? "— missing")")
        out("language:       \(config.language)")
        out("microphone:     \(mic)" + (mic == "not determined" ? " (macOS asks on first use)" : ""))
        out("voice input:    \(availability.ok ? "ready" : "NOT ready — \(availability.reason)")")
    }
    return availability.ok ? 0 : 1
}

func cmdSay() async -> Int32 {
    let language = takeOption("--lang").map { $0 == "de" ? "de-DE" : $0 == "en" ? "en-US" : $0 }
    let outPath = takeOption("--out")
    let volume = takeOption("--volume").flatMap(Float.init)
    let text = args.joined(separator: " ")
    guard !text.isEmpty else { err("usage: skyprobe say \"text\" [--lang de|en] [--volume 0…1] [--out FILE.wav]"); return 2 }
    let speaker = Speaker()
    if let volume { speaker.volume = volume }
    let t0 = now()
    if let outPath {
        do { try await speaker.render(text, language: language, to: URL(fileURLWithPath: outPath)) } catch { err("error: \(error)"); return 1 }
        out("wrote \(outPath) (\(language ?? Speaker.language(for: text)), \(ms(now() - t0)) ms)")
    } else {
        await speaker.speakAndWait(text, language: language)
        out("spoke \(text.count) characters (\(language ?? Speaker.language(for: text)), \(ms(now() - t0)) ms)")
    }
    return 0
}

/// Records from the microphone, then transcribes. This is the one probe command that can trigger the microphone prompt.
func cmdListen() async -> Int32 {
    let seconds = takeOption("--seconds").flatMap(Double.init)
    let asJSON = takeFlag("--json")
    let keep = takeOption("--keep")
    let voice = VoiceInput(config: voiceConfig())
    voice.recordingCopyURL = keep.map { URL(fileURLWithPath: $0) }
    defer { voice.shutdown() }
    let done = AsyncStream<Void>.makeStream()
    voice.onState = { state in if !asJSON { err("state: \(state)") } }
    voice.onAutoStop = { done.continuation.yield() }
    voice.startListening()
    if case .error(let message) = voice.state { err("error: \(message)"); return 1 }
    if !asJSON { err(seconds.map { "listening for \($0) s…" } ?? "listening — speak; stops after 1.2 s of silence (max 60 s)…") }
    let meter = Task {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if !asJSON, voice.state == .listening {
                err("level " + String(repeating: "#", count: Int(voice.level * 30)))
            }
        }
    }
    if let seconds {
        voice.recorder.autoStopOnSilence = false
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    } else {
        for await _ in done.stream { break }
    }
    meter.cancel()
    do {
        let t = try await voice.finish()
        if asJSON {
            out(jsonString(["text": t.text, "language": t.language, "seconds": t.seconds, "audioSeconds": t.audioSeconds, "backend": t.backend]))
        } else {
            out(t.text.isEmpty ? "(nothing heard)" : t.text)
            err("[\(t.language.isEmpty ? "-" : t.language)] \(ms(t.seconds)) ms for \(String(format: "%.1f", t.audioSeconds)) s of audio (\(t.backend))")
        }
        return 0
    } catch {
        err("error: \(error)")
        return 1
    }
}

// MARK: - Main

let usage = """
usage: skyprobe <command>
  observe [--image out.jpg] [--json]     frontmost app, window, cursor and AX outline (+ screenshot)
  act [--require-app NAME] [--speed X] [--time] [--json] "<dsl line>" …
  settle [--quiet S] [--timeout S]       wait until the screen is quiet
  waitchange [--timeout S]               wait until the screen changes
  monitor --seconds N [--quiet]          physical vs. synthetic input events, double-escape
          [--inject-esc raw|noted --require-app NAME]   (test hook: post two untagged Esc presses)
  screenshot out.jpg                     one-shot capture (the stream's fallback path)
  fps --seconds N [--wiggle]             capture frame rate and observe latency split
  overlaytest                            verify that our own windows are excluded from capture
  hotkey COMBO [--seconds N] [--trigger] register a global hotkey (and optionally press it)
  axdump [--depth N]                     raw accessibility tree of the frontmost app
  layout [CHAR…]                         active keyboard layout and key strokes for characters
  release                                lift any held mouse button / modifier
  transcribe FILE.wav… [--lang de|en|auto] [--json] [--server] [--model NAME|PATH] [--beam N] [--short-ctx] [--no-langid] [--prompt P] [--repeat N]
                                         speech to text with whisper.cpp (--server: keep the model warm across files)
  voice-status [--json]                  whisper binary, model and microphone permission (never prompts)
  say "text" [--lang de|en] [--volume V] [--out FILE.wav]   speak with the system voice (or render to a file)
  listen [--seconds N] [--lang L] [--json] [--keep FILE.wav]
                                         record from the microphone, then transcribe (asks for microphone access)
"""

guard let command = args.first else { print(usage); exit(2) }
args.removeFirst()

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task.detached {
    let code: Int32
    switch command {
    case "observe": code = await cmdObserve()
    case "act": code = await cmdAct()
    case "settle": code = await cmdSettle()
    case "waitchange": code = await cmdWaitChange()
    case "monitor": code = await cmdMonitor()
    case "screenshot": code = await cmdScreenshot()
    case "fps": code = await cmdFPS()
    case "overlaytest": code = await cmdOverlayTest()
    case "hotkey": code = await cmdHotkey()
    case "layout": code = cmdLayout()
    case "axdump": code = cmdAXDump()
    case "release": code = await cmdRelease()
    case "transcribe": code = await cmdTranscribe()
    case "voice-status": code = cmdVoiceStatus()
    case "say": code = await cmdSay()
    case "listen": code = await cmdListen()
    default: print(usage); code = 2
    }
    exit(code)
}
app.run()
