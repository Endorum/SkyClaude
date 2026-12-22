import Foundation

/// When tasks talk: questions are spoken and answered by voice, results are read out.
public enum VoiceReplies: String, Codable, Sendable, CaseIterable {
    /// Only tasks that were started by voice (or with `skyclaude run --voice`).
    case auto
    case always
    case never

    /// Whether a task runs hands-free. `requestVoice` is `TaskRequest.voice`.
    public func handsFree(requestVoice: Bool?) -> Bool {
        switch self {
        case .always: return true
        case .never: return false
        case .auto: return requestVoice == true
        }
    }
}

/// Text preparation for the speech synthesizer.
public enum SpeechText {
    /// Keeps spoken output short: whole sentences up to `limit` characters; a single over-long sentence is cut at a
    /// word boundary. Whitespace is collapsed.
    public static func shorten(_ text: String, limit: Int = 220) -> String {
        let flat = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard flat.count > limit else { return flat }
        var kept = ""
        var sentence = ""
        for ch in flat {
            sentence.append(ch)
            if ".!?…".contains(ch) {
                if (kept + sentence).count > limit { break }
                kept += sentence
                sentence = ""
            }
        }
        let whole = kept.trimmingCharacters(in: .whitespaces)
        if !whole.isEmpty { return whole }
        // No sentence fits: cut at the last word boundary before the limit.
        let head = String(flat.prefix(limit))
        let cut = head.lastIndex(of: " ").map { String(head[..<$0]) } ?? head
        return cut.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:–-")) + "…"
    }

    /// What is read out when a task ends.
    public static func resultAnnouncement(status: TaskStatus, summary: String, lang: Lang) -> String {
        switch status {
        case .stopped: return lang.pick("Stopped.", "Gestoppt.")
        case .done: return summary.isEmpty ? lang.pick("Done.", "Fertig.") : shorten(summary)
        case .failed: return summary.isEmpty ? lang.pick("That did not work.", "Das hat nicht geklappt.") : shorten(summary)
        case .needsInput, .running: return shorten(summary)
        }
    }

    /// German when the text looks German (umlauts or common German words), else `fallback`.
    public static func language(of text: String, fallback: Lang) -> Lang {
        if text.contains(where: { "äöüßÄÖÜ".contains($0) }) { return .de }
        let words = Set(text.lowercased().split { !$0.isLetter }.map(String.init))
        let german: Set<String> = ["der", "die", "das", "und", "ich", "soll", "nicht", "ist", "ein", "eine", "den", "mit", "für", "oder", "welche", "welchen", "möchtest", "du"]
        let english: Set<String> = ["the", "and", "should", "is", "which", "do", "you", "want", "to", "this", "that", "or", "what", "your"]
        let de = words.intersection(german).count, en = words.intersection(english).count
        if de == en { return fallback }
        return de > en ? .de : .en
    }
}

/// One spoken question-and-answer exchange as a state machine: speak → listen → classify → (ask again once) →
/// answer, or give up and leave the question to the panel. Pure: the caller does the speaking and listening and
/// reports back with `spoken()` and `heard(_:)`.
public struct VoiceDialogue: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// `irreversible`: an approval for a step that cannot be undone — only an unambiguous yes approves.
        case yesNo(irreversible: Bool)
        case open
    }

    public enum Action: Equatable, Sendable {
        /// Say this, then call `spoken()`.
        case speak(String)
        /// Record for at most `maxSeconds` (ends earlier on trailing silence), then call `heard(_:)`.
        case listen(maxSeconds: Double)
        /// Show `heard` briefly, then answer the yes/no question.
        case answerYesNo(YesNoAnswer, heard: String)
        /// Show the text briefly, then answer the open question with it.
        case answerText(String)
        /// The voice path is over; the panel keeps waiting for keyboard or click.
        case fallBackToPanel
    }

    public static let yesNoListenSeconds: Double = 12
    public static let openListenSeconds: Double = 25

    public let kind: Kind
    public let question: String
    public let lang: Lang
    /// False = the user reached for the microphone in the panel: nothing is spoken, not even the question.
    public let speaks: Bool
    public private(set) var attempts = 0
    public private(set) var finished = false

    public init(kind: Kind, question: String, lang: Lang, speaks: Bool) {
        self.kind = kind; self.question = question; self.lang = lang; self.speaks = speaks
    }

    private var listenSeconds: Double { kind == .open ? Self.openListenSeconds : Self.yesNoListenSeconds }

    public var reprompt: String { lang.pick("Please say yes or no.", "Bitte sag ja oder nein.") }

    public mutating func start() -> Action {
        speaks ? .speak(SpeechText.shorten(question, limit: 400)) : .listen(maxSeconds: listenSeconds)
    }

    /// The question (or the request to repeat) has been spoken.
    public mutating func spoken() -> Action {
        guard !finished else { return .fallBackToPanel }
        return .listen(maxSeconds: listenSeconds)
    }

    /// A recording was transcribed ("" = nothing was said).
    public mutating func heard(_ transcript: String) -> Action {
        guard !finished else { return .fallBackToPanel }
        attempts += 1
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .open:
            if !text.isEmpty { finished = true; return .answerText(text) }
            if attempts < 2 { return .listen(maxSeconds: listenSeconds) }
        case .yesNo(let irreversible):
            switch SpokenAnswer.classify(text) {
            case .no(let remark):
                finished = true
                return .answerYesNo(YesNoAnswer(yes: false, remark: remark), heard: text)
            case .yes(let remark):
                // "Yes, but …" is not a clear approval of something that cannot be undone.
                if !(irreversible && remark != nil) {
                    finished = true
                    return .answerYesNo(YesNoAnswer(yes: true, remark: remark), heard: text)
                }
            case .unclear:
                break
            }
            if attempts < 2 { return speaks ? .speak(reprompt) : .listen(maxSeconds: listenSeconds) }
        }
        finished = true
        return .fallBackToPanel
    }
}
