import AppKit
import CoreGraphics
import Foundation
import SkyCore

/// Listen-only event tap that tells the human's physical input apart from SkyClaude's synthetic input.
/// Callbacks (`onUserInput`, `onDoubleEscape`, `onEvent`) run on the monitor's own thread.
public final class PhysicalInputMonitor: UserActivitySource, @unchecked Sendable {
    public enum Kind: String, Sendable { case mouseMove, mouseDown, mouseUp, mouseDrag, scroll, keyDown }

    /// Fires on every physical input event.
    public var onUserInput: (() -> Void)?
    /// Fires when the human presses Esc twice within one second.
    public var onDoubleEscape: (() -> Void)?
    /// Diagnostic hook: every event seen by the tap, with `physical == false` for ignored synthetic ones.
    public var onEvent: ((_ kind: Kind, _ physical: Bool) -> Void)?

    private let lock = Gate()
    private var lastPhysical = 0.0          // systemUptime; 0 = never
    private var lastSynthetic = 0.0
    private var lastEscape = 0.0
    private var lastPhysicalPointer = 0.0
    private var lastSyntheticPointer = 0.0
    private var physicalCount = 0
    private var syntheticCount = 0
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var thread: Thread?

    public init() {}

    /// Events classified as physical / synthetic since `start()`.
    public var counts: (physical: Int, synthetic: Int) {
        lock.lock(); defer { lock.unlock() }; return (physicalCount, syntheticCount)
    }

    public func secondsSinceUserInput() -> Double {
        lock.lock(); defer { lock.unlock() }
        return lastPhysical == 0 ? 1e9 : ProcessInfo.processInfo.systemUptime - lastPhysical
    }

    /// True when the pointer was last moved or clicked by synthetic input, i.e. it is where the agent put it and
    /// not where the human pointed. Our own panels use it to stay click-through for the agent.
    public var pointerPlacedSynthetically: Bool {
        lock.lock(); defer { lock.unlock() }
        return lastSyntheticPointer > lastPhysicalPointer
    }

    /// Earlier physical input no longer counts (the user answered a prompt and has gone quiet).
    public func forgetUserInput() {
        lock.lock(); lastPhysical = 0; lock.unlock()
    }

    public func noteSyntheticInput() {
        lock.lock(); lastSynthetic = ProcessInfo.processInfo.systemUptime; lock.unlock()
    }

    /// Creates the tap and starts its thread. Returns false if the tap cannot be created (no Input Monitoring grant).
    public func start() -> Bool {
        lock.lock(); let running = tap != nil; lock.unlock()
        if running { return true }
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged,
                                    .otherMouseDragged, .scrollWheel, .keyDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon {
                Unmanaged<PhysicalInputMonitor>.fromOpaque(refcon).takeUnretainedValue().handle(type, event)
            }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        lock.lock(); tap = port; lock.unlock()
        let ready = DispatchSemaphore(value: 0)
        let t = Thread { [weak self] in
            let rl = CFRunLoopGetCurrent()
            let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
            CFRunLoopAddSource(rl, src, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            self?.lock.lock(); self?.runLoop = rl; self?.lock.unlock()
            ready.signal()
            CFRunLoopRun()
        }
        t.name = "skyclaude.input-monitor"
        t.qualityOfService = .userInteractive
        thread = t
        t.start()
        ready.wait()
        return true
    }

    public func stop() {
        lock.lock()
        let port = tap, rl = runLoop
        tap = nil; runLoop = nil; thread = nil
        lock.unlock()
        if let port { CGEvent.tapEnable(tap: port, enable: false); CFMachPortInvalidate(port) }
        if let rl { CFRunLoopStop(rl) }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock(); let port = tap; lock.unlock()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return
        }
        let kind: Kind
        switch type {
        case .mouseMoved: kind = .mouseMove
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: kind = .mouseDown
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: kind = .mouseUp
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: kind = .mouseDrag
        case .scrollWheel: kind = .scroll
        case .keyDown: kind = .keyDown
        default: return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let tagged = event.getIntegerValueField(.eventSourceUserData) == skySyntheticEventTag
        // Untagged events posted by a process (not the HID system) right after we announced synthetic input
        // are ours as well (e.g. events the system re-issues on our behalf).
        let fromProcess = event.getIntegerValueField(.eventSourceUnixProcessID) != 0
        lock.lock()
        let synthetic = tagged || (fromProcess && now - lastSynthetic < 0.05)
        var doubleEscape = false
        let pointer = kind != .keyDown && kind != .scroll
        if synthetic {
            syntheticCount += 1
            if pointer { lastSyntheticPointer = now }
        } else {
            physicalCount += 1
            lastPhysical = now
            if pointer { lastPhysicalPointer = now }
            if kind == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == 53,
               event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                if now - lastEscape <= 1.0 { doubleEscape = true; lastEscape = 0 } else { lastEscape = now }
            } else if kind == .keyDown {
                lastEscape = 0
            }
        }
        lock.unlock()
        onEvent?(kind, !synthetic)
        if !synthetic {
            onUserInput?()
            if doubleEscape { onDoubleEscape?() }
        }
    }
}
