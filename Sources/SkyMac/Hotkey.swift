import AppKit
import Carbon.HIToolbox
import Foundation

/// System-wide hotkey via Carbon `RegisterEventHotKey` (needs no Accessibility grant).
/// The handler runs on the main thread; the process must run the main event loop.
public final class GlobalHotkey {
    public let keyCode: UInt32
    public let modifiers: UInt32     // Carbon masks: cmdKey, optionKey, controlKey, shiftKey
    private let handler: () -> Void
    private var ref: EventHotKeyRef?
    private var id: UInt32 = 0

    private static var registry: [UInt32: GlobalHotkey] = [:]
    private static var nextID: UInt32 = 1
    private static var handlerInstalled = false
    private static let signature: OSType = 0x534B5943   // "SKYC"

    public init(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) {
        self.keyCode = keyCode; self.modifiers = modifiers; self.handler = handler
    }

    /// Convenience: `GlobalHotkey(combo: "ctrl+opt+space") { … }`; nil if the combo cannot be parsed.
    public convenience init?(combo: String, handler: @escaping () -> Void) {
        guard let (code, mods) = GlobalHotkey.parse(combo) else { return nil }
        self.init(keyCode: code, modifiers: mods, handler: handler)
    }

    deinit { unregister() }

    /// Parses "ctrl+opt+space" into a virtual keycode and Carbon modifier mask.
    /// Characters are resolved on the current keyboard layout; `fn` is not supported for hotkeys.
    public static func parse(_ combo: String) -> (keyCode: UInt32, modifiers: UInt32)? {
        guard let c = KeyCombo.parse(combo) else { return nil }
        var mods: UInt32 = 0
        for m in c.modifiers {
            switch m {
            case "cmd": mods |= UInt32(cmdKey)
            case "opt": mods |= UInt32(optionKey)
            case "ctrl": mods |= UInt32(controlKey)
            case "shift": mods |= UInt32(shiftKey)
            default: return nil
            }
        }
        if let named = KeyCombo.namedKeyCodes[c.key] { return (UInt32(named), mods) }
        guard let stroke = KeyboardLayout.shared.stroke(for: c.key) else { return nil }
        if stroke.shift { mods |= UInt32(shiftKey) }
        if stroke.option { mods |= UInt32(optionKey) }
        return (UInt32(stroke.keyCode), mods)
    }

    /// Returns false if the system refuses the registration (e.g. the combo is taken).
    @discardableResult
    public func register() -> Bool {
        if ref != nil { return true }
        GlobalHotkey.installHandlerIfNeeded()
        id = GlobalHotkey.nextID
        GlobalHotkey.nextID += 1
        var r: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: GlobalHotkey.signature, id: id),
                                         GetEventDispatcherTarget(), 0, &r)
        guard status == noErr, let r else { return false }
        ref = r
        GlobalHotkey.registry[id] = self
        return true
    }

    public func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        GlobalHotkey.registry[id] = nil
    }

    private static func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            if status == noErr, hk.signature == GlobalHotkey.signature, let hotkey = GlobalHotkey.registry[hk.id] {
                hotkey.handler()
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
