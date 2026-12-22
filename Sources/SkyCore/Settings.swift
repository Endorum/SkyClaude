import Foundation

public enum ConfirmMode: String, Codable, Sendable, CaseIterable { case strict, countdown }

public enum ActionSpeed: String, Codable, Sendable, CaseIterable {
    case deliberate, balanced, fast
    /// Factor by which the actuator's delays (pointer travel time, typing cadence) are multiplied: the inverse of
    /// `factor`, so Fast really is faster than Balanced, and Deliberate slower.
    public var delayScale: Double { 1 / factor }

    /// How fast things move relative to Balanced (2 = twice as fast). Rate, not delay.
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
    public var hotkey: String = "ctrl+space"
    public var stopHotkey: String = "ctrl+opt+."
    public var defaultMode: TaskMode = .doIt
    public var defaultModel: String = "haiku"
    public var confirmMode: ConfirmMode = .strict
    public var countdownSeconds: Double = 4
    public var speed: ActionSpeed = .balanced
    public var showEdgeGlow: Bool = true
    public var speakReplies: Bool = false
    /// Local voice input in the launcher (microphone button, hold right Option to talk).
    public var voiceEnabled: Bool = true
    /// Submit the task right away when push-to-talk is released and something was understood.
    public var voiceAutoSubmit: Bool = true
    /// "auto", "de" or "en".
    public var voiceLanguage: String = "auto"
    /// When questions are spoken and answered by voice: "auto" (tasks started by voice), "always", "never".
    public var voiceReplies: VoiceReplies = .auto
    /// Where the user dragged the status pill (top-centre of the pill, top-left screen coordinates). nil = default spot.
    public var pillPosition: Point?

    /// Stop hotkey used when the launcher hotkey has been set to the default stop hotkey.
    public static let alternateStopHotkey = "ctrl+opt+shift+."
    public static let voiceLanguages = ["auto", "de", "en"]

    public init() {}

    private enum Key: String, CodingKey {
        case hotkey, stopHotkey, defaultMode, defaultModel, confirmMode, countdownSeconds, speed, showEdgeGlow, speakReplies, pillPosition
        case voiceEnabled, voiceAutoSubmit, voiceLanguage, voiceReplies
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
        voiceEnabled = value(.voiceEnabled, d.voiceEnabled)
        voiceAutoSubmit = value(.voiceAutoSubmit, d.voiceAutoSubmit)
        voiceLanguage = value(.voiceLanguage, d.voiceLanguage)
        voiceReplies = value(.voiceReplies, d.voiceReplies)
        pillPosition = (try? c.decodeIfPresent(Point.self, forKey: .pillPosition)) ?? nil
        normalize()
    }

    /// Clamps values to usable ranges.
    public mutating func normalize() {
        let d = AppSettings()
        if KeyNames.normalize(hotkey) == nil { hotkey = d.hotkey }
        if KeyNames.normalize(stopHotkey) == nil { stopHotkey = d.stopHotkey }
        // One combo cannot be both: registering the stop hotkey would replace the launcher hotkey and unregistering
        // it at task end would remove the key altogether.
        if KeyNames.normalize(stopHotkey) == KeyNames.normalize(hotkey) {
            stopHotkey = KeyNames.normalize(d.stopHotkey) != KeyNames.normalize(hotkey) ? d.stopHotkey : AppSettings.alternateStopHotkey
        }
        if defaultModel.trimmingCharacters(in: .whitespaces).isEmpty { defaultModel = d.defaultModel }
        if !countdownSeconds.isFinite { countdownSeconds = d.countdownSeconds }
        countdownSeconds = min(max(countdownSeconds, 1), 30)
        voiceLanguage = voiceLanguage.lowercased()
        if !AppSettings.voiceLanguages.contains(voiceLanguage) { voiceLanguage = d.voiceLanguage }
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

// MARK: - Voice trigger

/// Decides what the launcher's voice controls do. Two ways to talk: hold a key (push-to-talk: listening starts once
/// the key has been down for `holdThreshold`, releasing finishes and may submit) or click the microphone (toggle:
/// the transcript is left in the field for editing).
public struct VoiceTrigger: Equatable, Sendable {
    public enum Source: Equatable, Sendable { case hold, toggle }
    public enum Action: Equatable, Sendable {
        case none
        case start
        /// Stop recording and transcribe. `submit`: run the task without further input if text came back.
        case finish(submit: Bool)
        case cancel
    }

    public var holdThreshold: Double
    /// How the current recording was started; nil when not recording.
    public private(set) var active: Source?
    private var keyDownAt: Double?

    public init(holdThreshold: Double = 0.25) { self.holdThreshold = holdThreshold }

    /// The push-to-talk key went down. The caller checks back with `holdElapsed` after `holdThreshold`.
    public mutating func keyDown(at time: Double) {
        if keyDownAt == nil { keyDownAt = time }
    }

    /// Called `holdThreshold` after `keyDown`: starts listening if the key is still held and nothing is recording.
    public mutating func holdElapsed(at time: Double) -> Action {
        guard let down = keyDownAt, time - down >= holdThreshold - 0.001, active == nil else { return .none }
        active = .hold
        return .start
    }

    /// The key was released: a short tap does nothing, a hold finishes the recording.
    public mutating func keyUp(at time: Double, autoSubmit: Bool) -> Action {
        keyDownAt = nil
        guard active == .hold else { return .none }
        active = nil
        return .finish(submit: autoSubmit)
    }

    /// Another key was pressed while the push-to-talk key is down: the user is typing a character with Option
    /// (⌥L = @ on a German keyboard), not talking. Abandons a pending hold and cancels a recording it started.
    public mutating func otherKeyPressed() -> Action {
        guard keyDownAt != nil else { return .none }
        keyDownAt = nil
        guard active == .hold else { return .none }
        active = nil
        return .cancel
    }

    /// The microphone button was clicked.
    public mutating func toggle() -> Action {
        if active != nil { active = nil; keyDownAt = nil; return .finish(submit: false) }
        active = .toggle
        return .start
    }

    /// The recorder heard the end of the utterance (or hit its time limit).
    public mutating func autoStop(autoSubmit: Bool) -> Action {
        guard let source = active else { return .none }
        active = nil
        return .finish(submit: source == .hold && autoSubmit)
    }

    /// Esc, an error, or the launcher closing.
    public mutating func cancel() -> Action {
        keyDownAt = nil
        guard active != nil else { return .none }
        active = nil
        return .cancel
    }
}
