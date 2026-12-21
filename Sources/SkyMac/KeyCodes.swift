import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Marker carried by every CGEvent SkyClaude posts ("SKYC"), so synthetic input can be told from physical input.
public let skySyntheticEventTag: Int64 = 0x534B5943

/// Plain mutual-exclusion lock. Critical sections are short and never span a suspension point,
/// so it is safe to take from async code as well.
public final class Gate: @unchecked Sendable {
    private let nsLock = NSLock()
    public init() {}
    public func lock() { nsLock.lock() }
    public func unlock() { nsLock.unlock() }
}

/// A parsed key combination such as "shift+cmd+t".
public struct KeyCombo: Equatable, Sendable {
    public var modifiers: [String]   // canonical names, in canonical order: ctrl, opt, shift, cmd, fn
    public var key: String           // named key ("return", "f5") or a single lower-case character

    public static let canonicalModifiers = ["ctrl", "opt", "shift", "cmd", "fn"]
    static let modifierAliases: [String: String] = [
        "ctrl": "ctrl", "control": "ctrl", "opt": "opt", "option": "opt", "alt": "opt",
        "shift": "shift", "cmd": "cmd", "command": "cmd", "meta": "cmd", "super": "cmd", "fn": "fn",
    ]
    static let keyAliases: [String: String] = [
        "enter": "return", "escape": "esc", "backspace": "delete", "del": "forwarddelete",
        "pgup": "pageup", "pgdn": "pagedown", "plus": "+", "minus": "-", "comma": ",", "period": ".", "slash": "/",
    ]
    /// Named keys have fixed virtual keycodes on every layout.
    public static let namedKeyCodes: [String: CGKeyCode] = [
        "return": 36, "tab": 48, "space": 49, "delete": 51, "forwarddelete": 117, "esc": 53,
        "up": 126, "down": 125, "left": 123, "right": 124, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111,
    ]
    /// US-ANSI positions; only a fallback for characters the active layout cannot produce.
    static let ansiFallback: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
        "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
    ]

    /// Parses "cmd+shift+t", "return", "ctrl+opt+space", "cmd++". Returns nil for malformed combos.
    public static func parse(_ combo: String) -> KeyCombo? {
        var s = combo.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        var key: String
        if s == "+" { return KeyCombo(modifiers: [], key: "+") }
        if s.hasSuffix("++") { key = "+"; s.removeLast(2) }
        else if let i = s.lastIndex(of: "+") { key = String(s[s.index(after: i)...]); s = String(s[..<i]) }
        else { key = s; s = "" }
        key = key.trimmingCharacters(in: .whitespaces).lowercased()
        key = keyAliases[key] ?? key
        guard !key.isEmpty, key.count == 1 || namedKeyCodes[key] != nil else { return nil }
        var mods = Set<String>()
        if !s.isEmpty {
            for part in s.split(separator: "+", omittingEmptySubsequences: false) {
                guard let m = modifierAliases[part.trimmingCharacters(in: .whitespaces).lowercased()] else { return nil }
                mods.insert(m)
            }
        }
        return KeyCombo(modifiers: canonicalModifiers.filter { mods.contains($0) }, key: key)
    }
}

/// Character → virtual keycode map of the CURRENT keyboard layout (so `cmd+z` is Undo on QWERTZ too).
public final class KeyboardLayout: @unchecked Sendable {
    public struct Stroke: Equatable, Sendable {
        public var keyCode: CGKeyCode
        public var shift: Bool
        public var option: Bool
    }
    public static let shared = KeyboardLayout()

    private let lock = Gate()
    private var map: [String: Stroke] = [:]
    private var produced: [Int: String] = [:]     // keyCode | shift << 8 | option << 9 → characters
    private var id = ""
    private var builtAt = 0.0
    private var dirty = true
    private var observer: NSObjectProtocol?

    private init() {
        observer = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.lock.lock(); self.dirty = true; self.lock.unlock()
        }
    }

    /// Input source id of the active layout, e.g. "com.apple.keylayout.German".
    public var layoutID: String { refreshIfNeeded(); lock.lock(); defer { lock.unlock() }; return id }

    /// Key (plus Shift/Option if the layout needs them) producing `character` on the active layout.
    public func stroke(for character: String) -> Stroke? {
        refreshIfNeeded()
        lock.lock(); defer { lock.unlock() }
        if let s = map[character] { return s }
        if let code = KeyCombo.ansiFallback[character] { return Stroke(keyCode: code, shift: false, option: false) }
        return nil
    }

    /// Characters the key produces with the given Shift/Option state on the active layout.
    public func characters(keyCode: CGKeyCode, shift: Bool, option: Bool) -> String? {
        refreshIfNeeded()
        lock.lock(); defer { lock.unlock() }
        return produced[Int(keyCode) | (shift ? 256 : 0) | (option ? 512 : 0)]
    }

    private func refreshIfNeeded() {
        lock.lock()
        let stale = dirty || map.isEmpty || ProcessInfo.processInfo.systemUptime - builtAt > 3
        lock.unlock()
        guard stale else { return }
        // Text Input Sources must be used on the main thread.
        if Thread.isMainThread { rebuild(); return }
        let sem = DispatchSemaphore(value: 0)
        DispatchQueue.main.async { self.rebuild(); sem.signal() }
        _ = sem.wait(timeout: .now() + 0.3)   // main thread busy: keep the previous map / ANSI fallback
    }

    private func rebuild() {
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return }
        var newID = ""
        if let p = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) {
            newID = Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
        }
        lock.lock()
        let same = newID == id && !map.isEmpty
        if same { builtAt = ProcessInfo.processInfo.systemUptime; dirty = false }
        lock.unlock()
        if same { return }
        guard let p = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var newMap: [String: Stroke] = [:]
        var newProduced: [Int: String] = [:]
        let keypad: Set<Int> = [65, 67, 69, 71, 75, 76, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92]
        let kbdType = UInt32(LMGetKbdType())
        data.withUnsafeBytes { raw in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            // Main keys before keypad keys; within those prefer no modifier, then Shift, then Option, then both.
            for pass in 0..<2 {
                for (shift, option) in [(false, false), (true, false), (false, true), (true, true)] {
                    let modState = (UInt32((shift ? shiftKey : 0) | (option ? optionKey : 0)) >> 8) & 0xFF
                    for code in 0..<127 where keypad.contains(code) == (pass == 1) {
                        var dead: UInt32 = 0
                        var len = 0
                        var chars = [UniChar](repeating: 0, count: 4)
                        let err = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), modState, kbdType,
                                                 OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &len, &chars)
                        guard err == noErr, len == 1, chars[0] > 0x20, chars[0] != 0x7F else { continue }
                        let ch = String(utf16CodeUnits: chars, count: 1)
                        newProduced[code | (shift ? 256 : 0) | (option ? 512 : 0)] = ch
                        if newMap[ch] == nil { newMap[ch] = Stroke(keyCode: CGKeyCode(code), shift: shift, option: option) }
                    }
                }
            }
        }
        guard !newMap.isEmpty else { return }
        lock.lock()
        map = newMap; produced = newProduced; id = newID; builtAt = ProcessInfo.processInfo.systemUptime; dirty = false
        lock.unlock()
    }
}
