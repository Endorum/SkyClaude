import AppKit
import SkyCore

/// Privacy permissions as seen by this process. nil = not applicable (demo platform).
struct PermissionState {
    var accessibility: Bool?
    var screenRecording: Bool?
    var postEvent: Bool?
}

/// Everything the app needs from the machine. `MacPlatform` is the real thing, `DemoPlatform` only logs.
protocol PlatformServices: AnyObject, Sendable {
    var name: String { get }
    var perceiver: Perceiver { get }
    var actuator: Actuator { get }
    var activity: UserActivitySource? { get }
    /// How fast the agent moves and types relative to Balanced (`ActionSpeed.factor`; 2 = twice as fast).
    var speed: Double { get set }
    func liveState() -> LiveState
    /// Registers a global hotkey such as "ctrl+opt+space". False when the combo is invalid or taken.
    func registerHotkey(_ combo: String, handler: @escaping () -> Void) -> Bool
    func unregisterHotkey(_ combo: String)
    /// Called when the user presses Esc twice in quick succession, anywhere.
    var onDoubleEscape: (() -> Void)? { get set }
    func start() async throws
    /// Our windows changed: make sure the perceiver keeps them out of captured frames.
    func refreshWindowExclusion() async
    func permissions() -> PermissionState
    /// Live hit-test: what is under this screen point right now, whichever app owns it. nil = UNKNOWN (nothing
    /// answered in time) — never "nothing there"; a caller must not treat nil as safe.
    func hitTest(_ point: Point) -> HitInfo?
    /// True while the pointer is where synthetic input left it rather than where the human moved it.
    var pointerPlacedByAgent: Bool { get }
    /// Synchronously releases buttons and modifier keys the actuator is holding (for the way out of the process).
    func releaseHeldInput()
}

// MARK: - Demo platform

/// A pretend desktop for UI demos: observations describe a made-up window, actions take a moment and are logged.
final class DemoPlatform: PlatformServices, @unchecked Sendable {
    let name = "demo"
    let demoPerceiver: DemoPerceiver
    let demoActuator = DemoActuator()
    var perceiver: Perceiver { demoPerceiver }
    var actuator: Actuator { demoActuator }
    let activity: UserActivitySource? = nil
    var speed: Double {
        get { demoActuator.speed }
        set { demoActuator.speed = newValue }
    }
    var onDoubleEscape: (() -> Void)?

    init(screenSize: Point) {
        demoPerceiver = DemoPerceiver(screenSize: screenSize)
    }

    func liveState() -> LiveState { LiveState(bundleID: DemoPerceiver.bundleID, secureInputActive: false) }

    private let hotkeys = HotkeyRegistry()

    /// Hotkeys are real even in the demo, so the launcher can be summoned as usual.
    func registerHotkey(_ combo: String, handler: @escaping () -> Void) -> Bool {
        hotkeys.register(combo, handler: handler)
    }

    func unregisterHotkey(_ combo: String) { hotkeys.unregister(combo) }
    func start() async throws {}
    func refreshWindowExclusion() async {}
    func permissions() -> PermissionState { PermissionState() }
    func hitTest(_ point: Point) -> HitInfo? { nil }
    var pointerPlacedByAgent: Bool { false }
    func releaseHeldInput() {}
}

final class DemoPerceiver: Perceiver, @unchecked Sendable {
    static let bundleID = "app.skyclaude.demo-target"
    let screenSize: Point

    init(screenSize: Point) { self.screenSize = screenSize }

    /// Controls of the imaginary window, laid out relative to the screen so demos look right on any display.
    static func elements(screen: Point) -> [AXElementInfo] {
        let w = screen.x, h = screen.y
        func rect(_ fx: Double, _ fy: Double, _ width: Double, _ height: Double) -> Rect {
            Rect(x: (w * fx - width / 2).rounded(), y: (h * fy - height / 2).rounded(), width: width, height: height)
        }
        return [
            AXElementInfo(id: 1, role: "button", title: "New Note", frame: rect(0.30, 0.30, 96, 30)),
            AXElementInfo(id: 2, role: "textfield", title: "Title", frame: rect(0.52, 0.42, 360, 30)),
            AXElementInfo(id: 3, role: "button", title: "Save", frame: rect(0.66, 0.66, 84, 32)),
            AXElementInfo(id: 4, role: "button", title: "Send", frame: rect(0.70, 0.30, 84, 32)),
            AXElementInfo(id: 5, role: "button", title: "Export…", frame: rect(0.36, 0.66, 96, 32)),
            AXElementInfo(id: 6, role: "menuitem", title: "System Settings…", frame: Rect(x: 8, y: 52, width: 220, height: 24)),
        ]
    }

    func observe(includeImage: Bool) async throws -> Observation {
        try? await Task.sleep(nanoseconds: 60_000_000)
        return Observation(frame: nil, screenSize: screenSize, appName: "Demo", bundleID: Self.bundleID,
                           windowTitle: "Demo Window", elements: Self.elements(screen: screenSize),
                           secureInputActive: false, cursor: Point(x: screenSize.x / 2, y: screenSize.y / 2))
    }

    func waitForSettle(quiet: Double, timeout: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(min(max(quiet, 0), 0.4) * 1_000_000_000))
    }

    /// Pretends the user (or the app) changes the screen a few seconds into every wait.
    func waitForChange(timeout: Double) async -> Bool {
        let wait = min(max(timeout, 0), 1.0)
        try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        guard !Task.isCancelled else { return false }
        changeWaited += wait
        if changeWaited >= 3.0 { changeWaited = 0; return true }
        return false
    }
    private var changeWaited = 0.0
}

final class DemoActuator: Actuator, @unchecked Sendable {
    private let lock = NSLock()
    private var _speed = 1.0
    var speed: Double {
        get { lock.lock(); defer { lock.unlock() }; return _speed }
        set { lock.lock(); _speed = max(0.1, newValue); lock.unlock() }
    }

    func perform(_ command: Command) async throws {
        let base: Double
        switch command {
        case .type(let text): base = min(1.6, 0.25 + Double(text.count) * 0.04)
        case .drag: base = 0.7
        case .openApp, .openURL: base = 0.8
        default: base = 0.45
        }
        Log.debug("demo actuator: \(command.rendered)")
        try? await Task.sleep(nanoseconds: UInt64(base / speed * 1_000_000_000))
    }

    func releaseAll() async {}
}
