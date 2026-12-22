import CoreGraphics
import Foundation
import SkyCore

/// What `open_url` and `open_app` may be pointed at. Pure checks, so they can be unit-tested.
public enum LaunchTarget {
    /// Only web links are opened. `file:` would run scripts and apps, and other schemes (`tel:`, `shortcuts:`,
    /// `x-apple.systempreferences:` …) act inside apps without the user seeing a page.
    public static func webURL(_ text: String) throws -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), !scheme.isEmpty else {
            throw ActionError("invalid URL \"\(text)\"; open_url only opens web links (http or https)")
        }
        guard scheme == "http" || scheme == "https" else {
            throw ActionError("open_url only opens web links (http or https); \"\(scheme):\" links are not opened")
        }
        guard let host = url.host, !host.isEmpty else {
            throw ActionError("invalid URL \"\(text)\"; open_url only opens web links (http or https)")
        }
        return url
    }

    /// An app name ("Safari", "Safari.app") or bundle id ("com.apple.Safari") — never a path.
    public static func appName(_ text: String) throws -> String {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw ActionError("empty app name") }
        let pathLike = name.contains("/") || name.contains("..") || name.hasPrefix("~") || name.contains(":")
            || name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        guard !pathLike else {
            throw ActionError("open_app takes the name or bundle id of an installed app, not a path (\"\(text)\")")
        }
        return name
    }

    /// The only folders `open_app` looks in when LaunchServices does not know the name as a bundle id.
    public static var applicationDirectories: [String] {
        ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities",
         NSHomeDirectory() + "/Applications", "/System/Library/CoreServices", "/System/Library/CoreServices/Applications"]
    }
}

/// `press`/`set`/`focus` work through accessibility, which also reaches background apps. The element handle comes
/// from an earlier observation, so the app that observation was read from must still be the one in front now.
/// The comparison uses the pid of the app the outline was read from, not the element's own pid: web content,
/// open/save panels and share sheets are served by helper processes of the frontmost app.
public enum ElementOwnership {
    public static func check(id: Int, snapshotPID: Int32?, snapshotName: String?, frontPID: Int32?) throws {
        guard let snapshotPID, snapshotPID != 0 else { throw ActionError("no element #\(id) in the last observation") }
        guard let frontPID, frontPID == snapshotPID else {
            let owner = (snapshotName?.isEmpty == false) ? snapshotName! : "another app"
            throw ActionError("element #\(id) belongs to \(owner), which is no longer frontmost; look again")
        }
    }

    /// The click that replaces an unsupported AXPress lands on whatever window is on top at that point. It is only
    /// sent when that window belongs to the observed app (`topWindowPID` nil = could not be determined).
    public static func checkClickFallback(id: Int, snapshotPID: Int32, topWindowPID: Int32?, topWindowOwner: String?) throws {
        guard let topWindowPID else { throw ActionError("element #\(id) cannot be pressed and what is at its position is unknown; look again") }
        guard topWindowPID == snapshotPID else {
            let owner = (topWindowOwner?.isEmpty == false) ? topWindowOwner! : "another app"
            throw ActionError("element #\(id) is covered by a window of \(owner); look again")
        }
    }
}

/// Buttons and modifier keys that the actuator itself has put down and not yet released. Only these are ever
/// released on abort — never input the human is holding.
public struct HeldInput: Equatable, Sendable {
    public private(set) var button: MouseButton?
    public private(set) var position = CGPoint.zero
    public private(set) var modifiers: [UInt16] = []
    /// Non-modifier keys whose key-down was posted and whose key-up is still owed.
    public private(set) var keys: [UInt16] = []

    public init() {}

    public var isEmpty: Bool { button == nil && modifiers.isEmpty && keys.isEmpty }

    public mutating func press(_ button: MouseButton, at point: CGPoint) { self.button = button; position = point }
    public mutating func moved(to point: CGPoint) { if button != nil { position = point } }
    public mutating func releaseButton() { button = nil }
    public mutating func press(modifier code: UInt16) { if !modifiers.contains(code) { modifiers.append(code) } }
    public mutating func release(modifier code: UInt16) { modifiers.removeAll { $0 == code } }

    public mutating func press(key code: UInt16) { if !keys.contains(code) { keys.append(code) } }
    public mutating func release(key code: UInt16) { keys.removeAll { $0 == code } }

    /// Everything that has to be released now — keys first, then modifiers, each in reverse order of pressing; the
    /// record is cleared.
    public mutating func drain() -> (button: MouseButton?, position: CGPoint, modifiers: [UInt16], keys: [UInt16]) {
        let out = (button, position, Array(modifiers.reversed()), Array(keys.reversed()))
        button = nil; modifiers = []; keys = []
        return out
    }
}

/// Converts a frame's presentation time (host clock) to wall-clock time.
public enum FrameClock {
    /// `presentation` and `hostNow` are seconds on the host clock. A stamp that cannot be used (missing, not
    /// finite, implausibly old, or further in the future than `futureSlack`) yields `.distantPast`: such a frame
    /// never counts as newer than an action, so the fence falls back to a one-shot capture. A stamp slightly ahead
    /// of the clock (the frame's display time) is clamped to `now`.
    public static func wallTime(presentation: Double?, hostNow: Double, now: Date, maxAge: Double = 2,
                                futureSlack: Double = 0.02) -> Date {
        guard let presentation, presentation.isFinite, hostNow.isFinite else { return .distantPast }
        let age = hostNow - presentation
        guard age >= -futureSlack, age <= maxAge else { return .distantPast }
        return now.addingTimeInterval(-max(0, age))
    }

    /// A frame replaces the stored one only if it is not older (a late stream frame must not overwrite a newer
    /// one-shot capture).
    public static func shouldReplace(stored: Date, incoming: Date) -> Bool { incoming >= stored }
}

/// On-screen text for one-line output: every newline, line/paragraph separator and control character becomes a
/// space, so a title can never start what reads as a new line.
public func flattenedForDisplay(_ text: String) -> String {
    let flat = String(String.UnicodeScalarView(text.unicodeScalars.map { scalar -> Unicode.Scalar in
        CharacterSet.newlines.contains(scalar) || CharacterSet.controlCharacters.contains(scalar)
            || scalar.value == 0x2028 || scalar.value == 0x2029 ? " " : scalar
    }))
    return flat.trimmingCharacters(in: .whitespaces)
}

extension CGRect {
    /// False for `CGRect.null`, infinite rects and rects with NaN components — none of which may reach `Int(…)`.
    var isUsable: Bool {
        !isNull && !isInfinite && origin.x.isFinite && origin.y.isFinite && size.width.isFinite && size.height.isFinite
    }
}
