import AppKit
import SkyCore
import SkyMac

/// Carbon hotkeys by combo string. Main thread only (registration and callbacks).
final class HotkeyRegistry {
    private var hotkeys: [String: GlobalHotkey] = [:]

    func register(_ combo: String, handler: @escaping () -> Void) -> Bool {
        hotkeys.removeValue(forKey: combo)?.unregister()
        guard let hotkey = GlobalHotkey(combo: combo, handler: handler), hotkey.register() else { return false }
        hotkeys[combo] = hotkey
        return true
    }

    func unregister(_ combo: String) {
        hotkeys.removeValue(forKey: combo)?.unregister()
    }
}

/// The real desktop: ScreenCaptureKit + Accessibility perception, CGEvent input, Carbon hotkeys.
final class MacPlatform: PlatformServices, @unchecked Sendable {
    let name = "mac"
    /// Windows of credential managers are left out of every capture, frontmost or not.
    private let screen = ScreenPerceiver(hiddenBundleIDs: SafetyPolicy.defaultForbidden)
    private var rate = 1.0
    private let monitor = PhysicalInputMonitor()
    private let mac: MacActuator
    private let hotkeys = HotkeyRegistry()

    /// The model, the trace and `skyclaude observe` never get to see a credential app: SkyMac stays policy-free,
    /// the forbidden list is applied here.
    private let guarded: RedactingPerceiver
    var perceiver: Perceiver { guarded }
    var actuator: Actuator { mac }
    var activity: UserActivitySource? { monitor }
    /// A rate (2 = twice as fast). The actuator scales its delays, so it gets the inverse.
    var speed: Double {
        get { rate }
        set { rate = max(0.1, newValue); mac.speed = 1 / rate }
    }
    /// Arrives on the event-tap thread.
    var onDoubleEscape: (() -> Void)? {
        get { monitor.onDoubleEscape }
        set { monitor.onDoubleEscape = newValue }
    }

    init() {
        mac = MacActuator(perceiver: screen, activity: monitor)
        guarded = RedactingPerceiver(screen, hiddenBundleIDs: SafetyPolicy.defaultForbidden, liveBundleID: { FrontApp.bundleID })
    }

    func start() async throws {
        if monitor.start() {
            Log.info("input monitor running")
        } else {
            Log.warn("input monitor could not start (Accessibility / Input Monitoring missing): user takeover and Esc Esc are unavailable")
        }
        try await screen.start()
        await screen.refreshExclusion()
        Log.info("screen capture running (own windows excluded: \(screen.isExcludingOwnWindows))")
    }

    func refreshWindowExclusion() async {
        await screen.refreshExclusion()
    }

    func liveState() -> LiveState {
        LiveState(bundleID: FrontApp.bundleID, secureInputActive: SecureInput.isActive())
    }

    func registerHotkey(_ combo: String, handler: @escaping () -> Void) -> Bool {
        hotkeys.register(combo, handler: handler)
    }

    func unregisterHotkey(_ combo: String) {
        hotkeys.unregister(combo)
    }

    func hitTest(_ point: Point) -> HitInfo? {
        screen.elementInfo(at: point).map { HitInfo(bundleID: $0.bundleID, role: $0.role, title: $0.title) }
    }

    var pointerPlacedByAgent: Bool { monitor.pointerPlacedSynthetically }

    func releaseHeldInput() { mac.releaseHeldInput() }

    func permissions() -> PermissionState {
        PermissionState(accessibility: AXIsProcessTrusted(), screenRecording: CGPreflightScreenCaptureAccess(),
                        postEvent: CGPreflightPostEventAccess())
    }
}
