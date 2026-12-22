import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import SkyCore

/// Synthesizes pointer/keyboard input (CGEvent) and accessibility actions for the `Command` DSL.
/// Every posted event carries `eventSourceUserData == skySyntheticEventTag`.
public final class MacActuator: Actuator, @unchecked Sendable {
    /// Scales pointer animation and typing delays. 1.0 = default, 0 = as fast as is still reliable
    /// (a few milliseconds of button hold / inter-click gap are always kept so apps register the input).
    public var speed: Double = 1.0

    private let perceiver: ScreenPerceiver
    private let activity: UserActivitySource?
    private let source: CGEventSource?
    private let lock = Gate()
    private var held = HeldInput()
    /// systemUptime at which the running command started; physical input after it means the user took over.
    private var commandStart = 0.0

    public init(perceiver: ScreenPerceiver, activity: UserActivitySource? = nil) {
        self.perceiver = perceiver
        self.activity = activity
        source = CGEventSource(stateID: .hidSystemState)
        source?.userData = skySyntheticEventTag
        source?.localEventsSuppressionInterval = 0   // never swallow the human's input after ours
    }

    // MARK: Actuator

    public func perform(_ command: Command) async throws {
        lock.lock(); commandStart = ProcessInfo.processInfo.systemUptime; lock.unlock()
        do {
            try await run(command)
            perceiver.noteAction()
        } catch {
            perceiver.noteAction()
            await releaseAll()
            if error is CancellationError { throw ActionError("cancelled") }
            throw error
        }
    }

    public func releaseAll() async { releaseHeldInput() }

    /// Releases the buttons and modifier keys this actuator has put down — and nothing else: a button or key the
    /// human is holding stays down. Synchronous, so it can run on the way out of the process.
    public func releaseHeldInput() {
        lock.lock()
        let (button, at, modifiers, keys) = held.drain()
        lock.unlock()
        if let button {
            let cursor = CGEvent(source: nil)?.location ?? at
            if button == .left { postMouse(.leftMouseUp, cursor, .left, clickState: 1) }
            else { postMouse(.rightMouseUp, cursor, .right, clickState: 1) }
        }
        // A command cut between key-down and key-up (the user took over mid-type) still owes the key-up.
        for code in keys + modifiers {
            if let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) {
                e.flags = []
                post(e)
            }
        }
    }

    /// Panic path (`skyprobe release`): releases every button and modifier the session reports as down, whoever
    /// holds it. Never used by the agent loop.
    public func releaseEverything() {
        releaseHeldInput()
        let cursor = CGEvent(source: nil)?.location ?? .zero
        if CGEventSource.buttonState(.combinedSessionState, button: .left) { postMouse(.leftMouseUp, cursor, .left, clickState: 1) }
        if CGEventSource.buttonState(.combinedSessionState, button: .right) { postMouse(.rightMouseUp, cursor, .right, clickState: 1) }
        for code in [kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift, kVK_Option, kVK_RightOption,
                     kVK_Control, kVK_RightControl, kVK_Function] {
            if let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: false) {
                e.flags = []
                post(e)
            }
        }
    }

    private func run(_ command: Command) async throws {
        switch command {
        case .click(let p, let button, let count):
            try validate(p)
            guard (1...3).contains(count) else { throw ActionError("click count must be 1…3") }
            try await click(cg(p), button: button, count: count)
        case .move(let p):
            try validate(p)
            try await glide(to: cg(p))
        case .drag(let a, let b):
            try validate(a); try validate(b)
            try await drag(cg(a), cg(b))
        case .scroll(let at, let dx, let dy):
            try validate(at)
            try await scroll(cg(at), dx: dx, dy: dy)
        case .type(let text):
            try await type(text)
        case .key(let combo):
            try await key(combo)
        case .press(let id):
            try await press(id)
        case .set(let id, let value):
            try await set(id, value)
        case .focus(let id):
            try await focus(id)
        case .openApp(let name):
            try await openApp(name)
        case .openURL(let url):
            try await openURL(url)
        case .openFile(let path):
            try await openFile(path)
        case .reveal(let path):
            try await reveal(path)
        default:
            throw ActionError("not an action command")
        }
    }

    // MARK: plumbing

    private func cg(_ p: Point) -> CGPoint { CGPoint(x: p.x, y: p.y) }

    private func validate(_ p: Point) throws {
        let size = ScreenPerceiver.screenSize
        guard p.x.isFinite, p.y.isFinite, p.x >= 0, p.y >= 0, p.x <= Double(size.width) - 1, p.y <= Double(size.height) - 1 else {
            throw ActionError("point \(fmt(p.x)),\(fmt(p.y)) is outside the screen \(Int(size.width))x\(Int(size.height))")
        }
    }
    private func fmt(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }

    /// Sleeps `seconds × speed`, but never less than `floor`.
    private func pause(_ seconds: Double, floor: Double = 0) async throws {
        let s = max(seconds * max(0, speed), floor)
        if s > 0 { try await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        try Task.checkCancellation()
        // Physical input since this command began: the human has taken over. Stop mid-command (a long `type`, a
        // drag, a scroll) instead of interleaving with what they are doing.
        if let activity {
            lock.lock(); let started = commandStart; lock.unlock()
            if activity.secondsSinceUserInput() < ProcessInfo.processInfo.systemUptime - started {
                throw ActionError(MacActuator.userTookControl)
            }
        }
    }

    /// Exact text of the error raised when the human's input interrupts a command; the agent loop recognises it.
    public static let userTookControl = "the user took control"

    private func post(_ event: CGEvent) {
        activity?.noteSyntheticInput()
        event.setIntegerValueField(.eventSourceUserData, value: skySyntheticEventTag)
        event.post(tap: .cghidEventTap)
    }

    private func postMouse(_ type: CGEventType, _ p: CGPoint, _ button: CGMouseButton, clickState: Int64 = 0) {
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        e.flags = []
        if clickState > 0 { e.setIntegerValueField(.mouseEventClickState, value: clickState) }
        post(e)
    }

    // MARK: pointer

    /// Smooth pointer move (80–150 ms depending on distance, ~8 ms steps, eased).
    private func glide(to target: CGPoint) async throws {
        let start = CGEvent(source: nil)?.location ?? target
        let dist = hypot(target.x - start.x, target.y - start.y)
        if dist >= 2 && speed > 0 {
            let duration = min(0.15, max(0.08, Double(dist) / 4000)) * speed
            let steps = max(1, Int(duration / 0.008))
            for i in 1..<max(2, steps) {
                let t = Double(i) / Double(steps)
                let e = t * t * (3 - 2 * t)
                postMouse(.mouseMoved, CGPoint(x: start.x + (target.x - start.x) * e, y: start.y + (target.y - start.y) * e), .left)
                try await pause(0.008 / max(speed, 0.0001))   // fixed step time, total already scaled
            }
        }
        postMouse(.mouseMoved, target, .left)
        try await pause(0.015, floor: 0.005)
    }

    private func click(_ p: CGPoint, button: MouseButton, count: Int) async throws {
        try await glide(to: p)
        let (down, up, cgButton): (CGEventType, CGEventType, CGMouseButton) =
            button == .left ? (.leftMouseDown, .leftMouseUp, .left) : (.rightMouseDown, .rightMouseUp, .right)
        for i in 1...count {
            setHeld(button, p)
            postMouse(down, p, cgButton, clickState: Int64(i))
            try await pause(0.025, floor: 0.008)
            postMouse(up, p, cgButton, clickState: Int64(i))
            setHeld(nil, p)
            if i < count { try await pause(0.05, floor: 0.02) }
        }
    }

    private func drag(_ a: CGPoint, _ b: CGPoint) async throws {
        try await glide(to: a)
        setHeld(.left, a)
        postMouse(.leftMouseDown, a, .left, clickState: 1)
        try await pause(0.05, floor: 0.02)
        let dist = hypot(b.x - a.x, b.y - a.y)
        let steps = min(60, max(12, Int(dist / 12)))
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            setHeld(.left, p)
            postMouse(.leftMouseDragged, p, .left, clickState: 1)
            try await pause(0.008, floor: 0.002)
        }
        try await pause(0.04, floor: 0.02)
        postMouse(.leftMouseUp, b, .left, clickState: 1)
        setHeld(nil, b)
    }

    private func scroll(_ p: CGPoint, dx: Int, dy: Int) async throws {
        try await glide(to: p)
        try await pause(0.01, floor: 0.005)
        // One line per event. CGEvent wheel deltas: positive = content moves down/right (view goes up/left).
        let n = max(abs(dx), abs(dy))
        for i in 0..<n {
            let v: Int32 = i < abs(dy) ? (dy > 0 ? -1 : 1) : 0
            let h: Int32 = i < abs(dx) ? (dx > 0 ? -1 : 1) : 0
            guard let e = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2, wheel1: v, wheel2: h, wheel3: 0) else {
                throw ActionError("could not create scroll event")
            }
            e.location = p
            e.flags = []
            post(e)
            try await pause(0.004, floor: 0.001)
        }
    }

    private func setHeld(_ button: MouseButton?, _ at: CGPoint) {
        lock.lock()
        if let button { held.press(button, at: at) } else { held.releaseButton() }
        lock.unlock()
    }

    // MARK: keyboard

    private func postKey(_ code: CGKeyCode, down: Bool, flags: CGEventFlags, characters: String? = nil) throws {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else {
            throw ActionError("could not create key event")
        }
        e.flags = flags
        if let characters {
            // The event's text is derived from the modifier state at creation time, which does not yet
            // include the Shift/Option we just posted — state it explicitly (cmd+shift+7 must read "/").
            let utf16 = Array(characters.utf16)
            e.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
        }
        post(e)
        trackKey(code, down: down)
    }

    /// Records non-modifier keys between key-down and key-up (modifiers are tracked by `key`, in pressing order).
    private func trackKey(_ code: CGKeyCode, down: Bool) {
        guard !MacActuator.modifierKeys.values.contains(where: { $0.0 == code }) else { return }
        lock.lock()
        if down { held.press(key: code) } else { held.release(key: code) }
        lock.unlock()
    }

    private func type(_ text: String) async throws {
        var chunk = ""
        var units = 0
        func flush() async throws {
            guard !chunk.isEmpty else { return }
            let utf16 = Array(chunk.utf16)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else {
                    throw ActionError("could not create key event")
                }
                e.flags = []   // never inherit (possibly stuck) modifiers while typing text
                e.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                post(e)
                trackKey(0, down: down)
                try await pause(0.002)
            }
            chunk = ""; units = 0
        }
        func tap(_ code: Int) async throws {
            try postKey(CGKeyCode(code), down: true, flags: [])
            try await pause(0.002)
            try postKey(CGKeyCode(code), down: false, flags: [])
            try await pause(0.002)
        }
        for ch in text {
            if ch == "\n" || ch == "\r\n" || ch == "\r" { try await flush(); try await tap(kVK_Return); continue }
            if ch == "\t" { try await flush(); try await tap(kVK_Tab); continue }
            // Characters that exist on the current keyboard layout are sent as real key strokes (key code +
            // Shift), so apps that read key codes rather than text — Calculator, games, terminals — get the
            // right key. Everything else (emoji, other scripts, Option-layer symbols) is injected as text.
            if let stroke = KeyboardLayout.shared.stroke(for: String(ch)), !stroke.option {
                try await flush()
                let flags: CGEventFlags = stroke.shift ? .maskShift : []
                try postKey(stroke.keyCode, down: true, flags: flags, characters: String(ch))
                try await pause(0.002)
                try postKey(stroke.keyCode, down: false, flags: flags, characters: String(ch))
                try await pause(0.002)
                continue
            }
            let n = String(ch).utf16.count
            if units + n > 20 { try await flush() }
            chunk.append(ch); units += n
        }
        try await flush()
    }

    private static let modifierKeys: [String: (CGKeyCode, CGEventFlags)] = [
        "ctrl": (CGKeyCode(kVK_Control), .maskControl), "opt": (CGKeyCode(kVK_Option), .maskAlternate),
        "shift": (CGKeyCode(kVK_Shift), .maskShift), "cmd": (CGKeyCode(kVK_Command), .maskCommand),
        "fn": (CGKeyCode(kVK_Function), .maskSecondaryFn),
    ]
    private static let fnFlagKeys: Set<String> = ["up", "down", "left", "right", "home", "end", "pageup", "pagedown",
                                                  "forwarddelete", "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9",
                                                  "f10", "f11", "f12"]
    private static let arrowKeys: Set<String> = ["up", "down", "left", "right"]

    private func key(_ comboText: String) async throws {
        guard let combo = KeyCombo.parse(comboText) else { throw ActionError("unknown key combo \"\(comboText)\"") }
        var mods = combo.modifiers
        let code: CGKeyCode
        var extra: CGEventFlags = []
        if let named = KeyCombo.namedKeyCodes[combo.key] {
            code = named
            if MacActuator.fnFlagKeys.contains(combo.key) { extra.insert(.maskSecondaryFn) }
            if MacActuator.arrowKeys.contains(combo.key) { extra.insert(.maskNumericPad) }
        } else {
            // Resolve the character on the ACTIVE keyboard layout (QWERTZ: cmd+z must hit the key that types "z").
            guard let stroke = KeyboardLayout.shared.stroke(for: combo.key) else {
                throw ActionError("no key for \"\(combo.key)\" on the current keyboard layout")
            }
            code = stroke.keyCode
            if stroke.shift, !mods.contains("shift") { mods.append("shift") }
            if stroke.option, !mods.contains("opt") { mods.append("opt") }
            mods = KeyCombo.canonicalModifiers.filter { mods.contains($0) }
        }
        var flags: CGEventFlags = []
        var pressed: [CGKeyCode] = []
        for m in mods where m != "fn" {
            guard let (mcode, mflag) = MacActuator.modifierKeys[m] else { continue }
            flags.insert(mflag)
            pressed.append(mcode)
            lock.lock(); held.press(modifier: mcode); lock.unlock()
            try postKey(mcode, down: true, flags: flags)
            try await pause(0.004, floor: 0.001)
        }
        if mods.contains("fn") { flags.insert(.maskSecondaryFn) }
        var text: String? = nil
        // Shift/Option-only combos type text (shift+7 → "/"); with Cmd/Ctrl the system derives the characters itself.
        if KeyCombo.namedKeyCodes[combo.key] == nil, !mods.contains("ctrl"), !mods.contains("cmd"),
           mods.contains("shift") || mods.contains("opt") {
            text = KeyboardLayout.shared.characters(keyCode: code, shift: mods.contains("shift"), option: mods.contains("opt"))
        }
        try postKey(code, down: true, flags: flags.union(extra), characters: text)
        try await pause(0.012, floor: 0.004)
        try postKey(code, down: false, flags: flags.union(extra), characters: text)
        for mcode in pressed.reversed() {
            try await pause(0.004, floor: 0.001)
            if let (_, mflag) = MacActuator.modifierKeys.values.first(where: { $0.0 == mcode }) { flags.remove(mflag) }
            try postKey(mcode, down: false, flags: flags.subtracting(.maskSecondaryFn))
            lock.lock(); held.release(modifier: mcode); lock.unlock()
        }
        try await pause(0.004)
    }

    // MARK: accessibility actions

    private func element(_ id: Int) throws -> AXUIElement {
        guard let el = perceiver.axHandle(id) else { throw ActionError("no element #\(id) in the last observation") }
        // Accessibility actions reach background apps too: the app the outline was read from must be the app in
        // front NOW. (Not the element's own pid — web content and open/save panels live in helper processes.)
        let owner = perceiver.axSnapshotOwner
        try ElementOwnership.check(id: id, snapshotPID: owner.pid, snapshotName: owner.name,
                                   frontPID: frontmostApplication()?.processIdentifier)
        return el
    }

    private func centre(of el: AXUIElement, id: Int) throws -> CGPoint {
        guard let f = axFrame(el), f.width >= 1, f.height >= 1 else { throw ActionError("element #\(id) is no longer on screen") }
        let screen = CGRect(origin: .zero, size: ScreenPerceiver.screenSize)
        let visible = f.intersection(screen)
        guard !visible.isNull, visible.width >= 1 else { throw ActionError("element #\(id) is outside the screen") }
        return CGPoint(x: visible.midX.rounded(), y: visible.midY.rounded())
    }

    /// Where to click when the accessibility action is not supported — only if the window on top at that point
    /// belongs to the observed app. A floating window of another app (a password manager's quick-access panel)
    /// over that spot must not receive the click; the safety check never saw this point.
    private func clickFallbackPoint(of el: AXUIElement, id: Int) throws -> CGPoint {
        let p = try centre(of: el, id: id)
        let top = ScreenPerceiver.topWindowOwner(at: p)
        try ElementOwnership.checkClickFallback(id: id, snapshotPID: perceiver.axSnapshotOwner.pid,
                                                topWindowPID: top?.pid, topWindowOwner: top?.name)
        return p
    }

    private func press(_ id: Int) async throws {
        let el = try element(id)
        // Pressing something that opens a menu or modal panel only returns when that closes; do not wait for it.
        AXUIElementSetMessagingTimeout(el, 0.6)
        let err = AXUIElementPerformAction(el, kAXPressAction as CFString)
        AXUIElementSetMessagingTimeout(el, 0)
        switch err {
        case .success, .cannotComplete:
            if err == .cannotComplete, axFrame(el) == nil, axAttr(el, kAXRoleAttribute) == nil {
                throw ActionError("element #\(id) is gone")
            }
            return
        case .invalidUIElement:
            throw ActionError("element #\(id) is gone")
        default:
            // AXPress unsupported (rows, static text, custom views): click the centre instead.
            try await click(try clickFallbackPoint(of: el, id: id), button: .left, count: 1)
        }
    }

    private func set(_ id: Int, _ value: String) async throws {
        let el = try element(id)
        if (axString(axAttr(el, kAXSubroleAttribute)) ?? "") == "AXSecureTextField" {
            throw ActionError("element #\(id) is a password field; SkyClaude never fills those in")
        }
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(el, kAXValueAttribute as CFString, &settable) == .success, settable.boolValue else {
            throw ActionError("element #\(id) does not accept a value")
        }
        let current = axAttr(el, kAXValueAttribute)
        var newValue: CFTypeRef = value as CFString
        var numeric = false
        if let current, CFGetTypeID(current) == CFNumberGetTypeID() || CFGetTypeID(current) == CFBooleanGetTypeID() {
            let lower = value.lowercased()
            let number: Double? = ["true", "on", "yes"].contains(lower) ? 1 : ["false", "off", "no"].contains(lower) ? 0 : Double(value)
            guard let number else { throw ActionError("element #\(id) needs a numeric value") }
            newValue = NSNumber(value: number)
            numeric = true
        }
        let err = AXUIElementSetAttributeValue(el, kAXValueAttribute as CFString, newValue)
        guard err == .success else { throw ActionError("could not set value of #\(id) (AX error \(err.rawValue))") }
        try await pause(0.03, floor: 0.01)
        let after = axAttr(el, kAXValueAttribute)
        let ok: Bool
        if numeric, let a = after as? NSNumber, let n = newValue as? NSNumber { ok = abs(a.doubleValue - n.doubleValue) < 1e-6 }
        else { ok = axString(after) == value }
        if !ok { throw ActionError("value of #\(id) did not change (is \"\(String((axString(after) ?? "").prefix(40)))\")") }
    }

    private func focus(_ id: Int) async throws {
        let el = try element(id)
        if AXUIElementSetAttributeValue(el, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success {
            try await pause(0.03, floor: 0.01)
            if axBool(axAttr(el, kAXFocusedAttribute)) == true { return }
        }
        try await click(try clickFallbackPoint(of: el, id: id), button: .left, count: 1)
    }

    // MARK: launch helpers

    private func openApp(_ name: String) async throws {
        let ws = NSWorkspace.shared
        let wanted = try LaunchTarget.appName(name)
        var url: URL? = ws.urlForApplication(withBundleIdentifier: wanted)
        var running = ws.runningApplications.first {
            $0.activationPolicy == .regular &&
                ($0.bundleIdentifier == wanted || $0.localizedName?.caseInsensitiveCompare(wanted) == .orderedSame)
        }
        if url == nil, running == nil {
            let file = wanted.hasSuffix(".app") ? wanted : wanted + ".app"
            outer: for dir in LaunchTarget.applicationDirectories {
                let direct = dir + "/" + file
                if FileManager.default.fileExists(atPath: direct) { url = URL(fileURLWithPath: direct); break }
                for entry in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
                where entry.caseInsensitiveCompare(file) == .orderedSame {
                    url = URL(fileURLWithPath: dir + "/" + entry); break outer
                }
            }
        }
        if url == nil, let bundle = running?.bundleURL, bundle.pathExtension == "app" { url = bundle }
        guard url != nil || running != nil else { throw ActionError("app \"\(name)\" not found") }
        if let running, url == nil || running.isActive {
            // Already running (possibly a bare executable without a bundle): just bring it forward.
            running.activate(options: [.activateAllWindows])
        } else if let url {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            do { running = try await ws.openApplication(at: url, configuration: config) }
            catch { throw ActionError("could not open \"\(name)\": \(error.localizedDescription)") }
        }
        guard let pid = running?.processIdentifier else { throw ActionError("could not open \"\(name)\"") }
        let started = ProcessInfo.processInfo.systemUptime
        var nudged = false
        while ProcessInfo.processInfo.systemUptime - started < 5 {
            if let front = frontmostApplication(), front.processIdentifier == pid { return }
            if !nudged, ProcessInfo.processInfo.systemUptime - started > 0.6 {
                // Cooperative activation can be refused for background callers; ask through accessibility instead.
                nudged = true
                AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw ActionError("\"\(name)\" did not come to the front within 5 s")
    }

    private func openURL(_ text: String) async throws {
        let url = try LaunchTarget.webURL(text)
        guard NSWorkspace.shared.open(url) else { throw ActionError("could not open \(text)") }
    }

    /// Opens a document or folder with its default app. Refuses anything that would run code (the same rule
    /// as `FilePolicy` in SkyCore, enforced here as well).
    private func openFile(_ text: String) async throws {
        let path = FilePolicy.expand(text)
        if let reason = FilePolicy.refusal(forOpening: path) { throw ActionError(reason) }
        guard FileManager.default.fileExists(atPath: path) else { throw ActionError("no such file or folder: \(text)") }
        guard NSWorkspace.shared.open(URL(fileURLWithPath: path)) else { throw ActionError("could not open \(text)") }
        try await pause(0.35)
    }

    private func reveal(_ text: String) async throws {
        let path = FilePolicy.expand(text)
        if let reason = FilePolicy.refusal(forRevealing: path) { throw ActionError(reason) }
        guard FileManager.default.fileExists(atPath: path) else { throw ActionError("no such file or folder: \(text)") }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        try await pause(0.35)
    }
}
