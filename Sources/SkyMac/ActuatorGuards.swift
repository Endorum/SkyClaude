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
/// from an earlier observation, so it must still belong to the app that is in front now.
public enum ElementOwnership {
    public static func check(id: Int, ownerPID: Int32?, ownerName: String?, frontPID: Int32?) throws {
        guard let ownerPID else { throw ActionError("element #\(id) is gone") }
        guard let frontPID, frontPID == ownerPID else {
            let owner = (ownerName?.isEmpty == false) ? ownerName! : "another app"
            throw ActionError("element #\(id) belongs to \(owner), which is no longer frontmost; look again")
        }
    }
}

/// Buttons and modifier keys that the actuator itself has put down and not yet released. Only these are ever
/// released on abort — never input the human is holding.
public struct HeldInput: Equatable, Sendable {
    public private(set) var button: MouseButton?
    public private(set) var position = CGPoint.zero
    public private(set) var modifiers: [UInt16] = []

    public init() {}

    public var isEmpty: Bool { button == nil && modifiers.isEmpty }

    public mutating func press(_ button: MouseButton, at point: CGPoint) { self.button = button; position = point }
    public mutating func moved(to point: CGPoint) { if button != nil { position = point } }
    public mutating func releaseButton() { button = nil }
    public mutating func press(modifier code: UInt16) { if !modifiers.contains(code) { modifiers.append(code) } }
    public mutating func release(modifier code: UInt16) { modifiers.removeAll { $0 == code } }

    /// Everything that has to be released now, modifiers in reverse order of pressing; the record is cleared.
    public mutating func drain() -> (button: MouseButton?, position: CGPoint, modifiers: [UInt16]) {
        let out = (button, position, Array(modifiers.reversed()))
        button = nil; modifiers = []
        return out
    }
}

/// Converts a frame's presentation time (host clock) to wall-clock time.
public enum FrameClock {
    /// `presentation` and `hostNow` are seconds on the host clock. Unknown, future or implausibly old stamps fall
    /// back to `now` (arrival time).
    public static func wallTime(presentation: Double?, hostNow: Double, now: Date, maxAge: Double = 2) -> Date {
        guard let presentation, presentation.isFinite, hostNow.isFinite else { return now }
        let age = hostNow - presentation
        guard age >= 0, age <= maxAge else { return now }
        return now.addingTimeInterval(-age)
    }
}

extension CGRect {
    /// False for `CGRect.null`, infinite rects and rects with NaN components — none of which may reach `Int(…)`.
    var isUsable: Bool {
        !isNull && !isInfinite && origin.x.isFinite && origin.y.isFinite && size.width.isFinite && size.height.isFinite
    }
}
