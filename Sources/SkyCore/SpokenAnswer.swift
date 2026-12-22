import Foundation

/// Understands a spoken (or typed) reply to a yes/no question.
public enum SpokenAnswer: Equatable, Sendable {
    case yes(remark: String?)
    case no(remark: String?)
    case unclear

    static let yesWords: [String] = [
        "ja", "jap", "jep", "jo", "joa", "jawohl", "jawoll", "genau", "richtig", "korrekt", "stimmt", "passt", "ok", "okay",
        "klar", "sicher", "gerne", "bitte", "mach", "mach das", "mach es", "tu es", "los", "weiter", "einverstanden",
        "in ordnung", "auf jeden fall", "ja bitte", "ja genau", "das ist richtig", "das stimmt", "die ist richtig", "ist richtig",
        "yes", "yeah", "yep", "yup", "sure", "correct", "right", "exactly", "do it", "go ahead", "go on", "please do",
        "that's right", "thats right", "that is right", "affirmative", "allow", "erlauben", "senden", "send it",
    ]
    static let noWords: [String] = [
        "nein", "nee", "ne", "nö", "nope", "no", "nicht", "falsch", "stimmt nicht", "auf keinen fall", "lieber nicht",
        "abbrechen", "abbruch", "stopp", "stop", "halt", "lass", "lass das", "lass es", "nicht senden", "nicht machen",
        "das ist falsch", "die ist falsch", "ist falsch", "wrong", "incorrect", "cancel", "don't", "dont", "do not",
        "negative", "not that", "nein danke", "no thanks",
    ]

    /// "Ja." → yes; "Nein, nimm die andere Adresse" → no + remark; "vielleicht" → unclear.
    /// The decision comes from the start of the reply; whatever follows is passed on as the remark.
    public static func classify(_ transcript: String) -> SpokenAnswer {
        let words = transcript.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
        guard !words.isEmpty else { return .unclear }

        func leading(_ phrases: [String]) -> Int? {       // number of words of the longest phrase the reply starts with
            phrases.map { $0.split(separator: " ").map(String.init) }
                .filter { $0.count <= words.count && Array(words.prefix($0.count)) == $0 }
                .map(\.count).max()
        }
        let yes = leading(yesWords), no = leading(noWords)
        let decision: (isYes: Bool, length: Int)
        switch (yes, no) {
        case let (y?, n?): decision = n >= y ? (false, n) : (true, y)      // "nicht senden" beats "senden"
        case let (y?, nil): decision = (true, y)
        case let (nil, n?): decision = (false, n)
        default: return .unclear
        }
        // A negation right after a yes word turns it around: "ja … nein", "ok nicht".
        var isYes = decision.isYes
        var consumed = decision.length
        if isYes, words.count > consumed, ["nein", "nicht", "no", "not", "doch nicht"].contains(words[consumed]) {
            isYes = false; consumed += 1
        }
        // What follows the decision is the remark — unless it only repeats the decision ("ja, genau", "ok, mach das").
        var rest = Array(words.dropFirst(consumed))
        while let first = rest.first, isRepeat(first, isYes: isYes) { rest.removeFirst() }
        let same = isYes ? yesWords : noWords
        if same.contains(rest.joined(separator: " ")) { rest = [] }
        let remark = rest.isEmpty ? nil : remarkText(from: transcript, wordsToSkip: words.count - rest.count)
        return isYes ? .yes(remark: remark) : .no(remark: remark)
    }

    private static func isRepeat(_ word: String, isYes: Bool) -> Bool {
        ["bitte", "danke", "please", "thanks"].contains(word) || (isYes ? ["ja", "yes", "genau"] : ["nein", "no"]).contains(word)
    }

    /// The original wording (case, punctuation, addresses) after the first `wordsToSkip` words.
    private static func remarkText(from transcript: String, wordsToSkip: Int) -> String? {
        var skipped = 0
        var inWord = false
        var index = transcript.startIndex
        while index < transcript.endIndex, skipped < wordsToSkip || inWord {
            let c = transcript[index]
            let isWordChar = c.isLetter || c.isNumber || c == "'" || c == "’"
            if isWordChar { inWord = true } else if inWord { inWord = false; skipped += 1 }
            if skipped >= wordsToSkip && !inWord { break }
            index = transcript.index(after: index)
        }
        let rest = transcript[index...].trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:!?-–—\n\t"))
        return rest.isEmpty ? nil : rest
    }
}
