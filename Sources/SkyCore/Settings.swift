import Foundation

public enum ConfirmMode: String, Codable, Sendable, CaseIterable { case strict, countdown }

public enum ActionSpeed: String, Codable, Sendable, CaseIterable {
    case deliberate, balanced, fast
    /// Multiplier handed to the actuator (pointer travel and typing cadence).
    public var factor: Double {
        switch self {
        case .deliberate: return 0.5
        case .balanced: return 1.0
        case .fast: return 2.0
        }
    }
}

/// User settings, stored as JSON in `<data dir>/config.json`. Unknown keys are ignored and a key with an
/// unusable value falls back to its default, so a hand-edited file never prevents the app from starting.
public struct AppSettings: Codable, Equatable, Sendable {
    public var hotkey: String = "ctrl+opt+space"
    public var stopHotkey: String = "ctrl+opt+."
    public var defaultMode: TaskMode = .doIt
    public var defaultModel: String = "haiku"
    public var confirmMode: ConfirmMode = .strict
    public var countdownSeconds: Double = 4
    public var speed: ActionSpeed = .balanced
    public var showEdgeGlow: Bool = true
    public var speakReplies: Bool = false
    /// Where the user dragged the status pill (top-centre of the pill, top-left screen coordinates). nil = default spot.
    public var pillPosition: Point?

    public init() {}

    private enum Key: String, CodingKey {
        case hotkey, stopHotkey, defaultMode, defaultModel, confirmMode, countdownSeconds, speed, showEdgeGlow, speakReplies, pillPosition
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func value<T: Decodable>(_ key: Key, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        let d = AppSettings()
        hotkey = value(.hotkey, d.hotkey)
        stopHotkey = value(.stopHotkey, d.stopHotkey)
        defaultMode = value(.defaultMode, d.defaultMode)
        defaultModel = value(.defaultModel, d.defaultModel)
        confirmMode = value(.confirmMode, d.confirmMode)
        countdownSeconds = value(.countdownSeconds, d.countdownSeconds)
        speed = value(.speed, d.speed)
        showEdgeGlow = value(.showEdgeGlow, d.showEdgeGlow)
        speakReplies = value(.speakReplies, d.speakReplies)
        pillPosition = (try? c.decodeIfPresent(Point.self, forKey: .pillPosition)) ?? nil
        normalize()
    }

    /// Clamps values to usable ranges.
    public mutating func normalize() {
        let d = AppSettings()
        if KeyNames.normalize(hotkey) == nil { hotkey = d.hotkey }
        if KeyNames.normalize(stopHotkey) == nil { stopHotkey = d.stopHotkey }
        if defaultModel.trimmingCharacters(in: .whitespaces).isEmpty { defaultModel = d.defaultModel }
        if !countdownSeconds.isFinite { countdownSeconds = d.countdownSeconds }
        countdownSeconds = min(max(countdownSeconds, 1), 30)
    }

    public enum LoadOutcome: Equatable, Sendable { case loaded, created, replacedInvalid }

    /// Reads the file; creates it with defaults when missing. An unreadable file is kept as `config.invalid.json`
    /// and replaced by defaults.
    public static func load(from url: URL) -> (settings: AppSettings, outcome: LoadOutcome) {
        let fm = FileManager.default
        if let data = try? Data(contentsOf: url) {
            if let s = try? JSONDecoder().decode(AppSettings.self, from: data) { return (s, .loaded) }
            let backup = url.deletingLastPathComponent().appendingPathComponent("config.invalid.json")
            try? fm.removeItem(at: backup)
            try? fm.moveItem(at: url, to: backup)
            let s = AppSettings()
            try? s.save(to: url)
            return (s, .replacedInvalid)
        }
        let s = AppSettings()
        try? s.save(to: url)
        return (s, .created)
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try e.encode(self).write(to: url, options: .atomic)
    }
}
