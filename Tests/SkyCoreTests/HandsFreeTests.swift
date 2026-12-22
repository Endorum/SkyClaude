import Foundation
import Testing
@testable import SkyCore

@Suite struct VoiceRepliesTests {
    @Test func resolution() {
        #expect(VoiceReplies.auto.handsFree(requestVoice: true))
        #expect(!VoiceReplies.auto.handsFree(requestVoice: false))
        #expect(!VoiceReplies.auto.handsFree(requestVoice: nil))
        #expect(VoiceReplies.always.handsFree(requestVoice: nil))
        #expect(VoiceReplies.always.handsFree(requestVoice: false))
        #expect(!VoiceReplies.never.handsFree(requestVoice: true))
    }

    @Test func settingDefaultsRoundTripAndTolerance() throws {
        #expect(AppSettings().voiceReplies == .auto)
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"voiceReplies": "always"}"#.utf8))
        #expect(s.voiceReplies == .always)
        let bad = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"voiceReplies": "sometimes", "voiceLanguage": "de"}"#.utf8))
        #expect(bad.voiceReplies == .auto && bad.voiceLanguage == "de")
        var w = AppSettings(); w.voiceReplies = .never
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(w))
        #expect(back == w)
    }

    @Test func cliVoiceFlag() throws {
        guard case .run(let o) = try CLIParser.parse(["run", "--voice", "Frag mich etwas"]).command else { Issue.record("not run"); return }
        #expect(o.voice && o.prompt == "Frag mich etwas")
        #expect(o.taskRequest(environment: [:]).voice == true)
        guard case .run(let plain) = try CLIParser.parse(["run", "x"]).command else { Issue.record("not run"); return }
        #expect(!plain.voice && plain.taskRequest(environment: [:]).voice == nil)
        #expect(CLIHelp.text.contains("--voice"))
    }
}

@Suite struct SpeechTextTests {
    @Test func shortTextIsKeptAndWhitespaceCollapsed() {
        #expect(SpeechText.shorten("  Die Notiz\n wurde   angelegt. ") == "Die Notiz wurde angelegt.")
    }

    @Test func longTextIsCutAtASentenceBoundary() {
        let first = "Ich habe die Datei geöffnet und den ersten Absatz ersetzt."
        let second = "Danach habe ich das Dokument gespeichert und das Fenster geschlossen."
        let third = String(repeating: "Außerdem gab es noch viele weitere Schritte, die hier aufgezählt werden. ", count: 4)
        let out = SpeechText.shorten([first, second, third].joined(separator: " "), limit: 220)
        #expect(out.hasPrefix(first + " " + second))
        #expect(out.count <= 220 && out.hasSuffix("."))
        #expect(SpeechText.shorten(first + " " + String(repeating: "x", count: 300) + ".", limit: 100) == first)
    }

    @Test func oneOverlongSentenceIsCutAtAWordBoundary() {
        let long = String(repeating: "wort ", count: 80) + "ende"
        let out = SpeechText.shorten(long, limit: 100)
        #expect(out.count <= 101 && out.hasSuffix("…") && !out.contains("wor…"))
        #expect(out.hasPrefix("wort wort"))
    }

    @Test func announcements() {
        #expect(SpeechText.resultAnnouncement(status: .stopped, summary: "Stopped by the user.", lang: .de) == "Gestoppt.")
        #expect(SpeechText.resultAnnouncement(status: .stopped, summary: "x", lang: .en) == "Stopped.")
        #expect(SpeechText.resultAnnouncement(status: .done, summary: "Banana wurde geklickt.", lang: .de) == "Banana wurde geklickt.")
        #expect(SpeechText.resultAnnouncement(status: .done, summary: "", lang: .de) == "Fertig.")
        #expect(SpeechText.resultAnnouncement(status: .failed, summary: "Kein Export möglich.", lang: .en) == "Kein Export möglich.")
    }

    @Test func languageGuess() {
        #expect(SpeechText.language(of: "Möchtest du Banana?", fallback: .en) == .de)
        #expect(SpeechText.language(of: "Soll ich das senden", fallback: .en) == .de)
        #expect(SpeechText.language(of: "Do you want the Banana button?", fallback: .de) == .en)
        #expect(SpeechText.language(of: "Banana?", fallback: .de) == .de)
    }
}

@Suite struct VoiceDialogueTests {
    private func yesNo(irreversible: Bool = false, speaks: Bool = true) -> VoiceDialogue {
        VoiceDialogue(kind: .yesNo(irreversible: irreversible), question: "Möchtest du Banana?", lang: .de, speaks: speaks)
    }

    @Test func speaksThenListensThenAnswersYes() {
        var d = yesNo()
        #expect(d.start() == .speak("Möchtest du Banana?"))
        #expect(d.spoken() == .listen(maxSeconds: 12))
        #expect(d.heard("Ja.") == .answerYesNo(YesNoAnswer(yes: true), heard: "Ja."))
        #expect(d.finished)
    }

    @Test func noWithRemarkIsPassedOn() {
        var d = yesNo()
        _ = d.start(); _ = d.spoken()
        guard case .answerYesNo(let answer, let heard) = d.heard(" Nein, nimm die andere. ") else { Issue.record("no answer"); return }
        #expect(!answer.yes && answer.remark?.hasPrefix("nimm die andere") == true && heard == "Nein, nimm die andere.")
    }

    @Test func unclearAsksOnceMoreThenFallsBack() {
        var d = yesNo()
        _ = d.start(); _ = d.spoken()
        #expect(d.heard("vielleicht") == .speak("Bitte sag ja oder nein."))
        #expect(d.spoken() == .listen(maxSeconds: 12))
        #expect(d.heard("hm") == .fallBackToPanel)
        #expect(d.finished)
        #expect(d.heard("ja") == .fallBackToPanel)                     // nothing counts after giving up
    }

    @Test func unclearThenYes() {
        var d = yesNo()
        _ = d.start(); _ = d.spoken()
        #expect(d.heard("") == .speak("Bitte sag ja oder nein."))
        _ = d.spoken()
        #expect(d.heard("ja bitte") == .answerYesNo(YesNoAnswer(yes: true), heard: "ja bitte"))
    }

    @Test func englishReprompt() {
        var d = VoiceDialogue(kind: .yesNo(irreversible: false), question: "Banana?", lang: .en, speaks: true)
        _ = d.start(); _ = d.spoken()
        #expect(d.heard("maybe") == .speak("Please say yes or no."))
    }

    @Test func irreversibleNeedsAnUnambiguousYes() {
        var d = yesNo(irreversible: true)
        _ = d.start(); _ = d.spoken()
        #expect(d.heard("Ja, aber nimm die andere Adresse") == .speak("Bitte sag ja oder nein."))   // yes with a condition: not approved
        _ = d.spoken()
        #expect(d.heard("Ja") == .answerYesNo(YesNoAnswer(yes: true), heard: "Ja"))

        var e = yesNo(irreversible: true)
        _ = e.start(); _ = e.spoken()
        _ = e.heard("öhm")
        _ = e.spoken()
        #expect(e.heard("na gut") == .fallBackToPanel)                 // never approved on unclear
        var f = yesNo(irreversible: true)
        _ = f.start(); _ = f.spoken()
        guard case .answerYesNo(let no, _) = f.heard("Nein") else { Issue.record("a clear no must answer"); return }
        #expect(!no.yes)
    }

    @Test func silentModeListensAtOnceAndNeverSpeaks() {
        var d = yesNo(speaks: false)
        #expect(d.start() == .listen(maxSeconds: 12))
        #expect(d.heard("hm") == .listen(maxSeconds: 12))
        #expect(d.heard("hm") == .fallBackToPanel)
    }

    @Test func openQuestionTakesTheTranscript() {
        var d = VoiceDialogue(kind: .open, question: "Wie heißt du?", lang: .de, speaks: true)
        #expect(d.start() == .speak("Wie heißt du?"))
        #expect(d.spoken() == .listen(maxSeconds: 25))
        #expect(d.heard("  Felix Steinmann \n") == .answerText("Felix Steinmann"))
    }

    @Test func openQuestionListensAgainOnceWhenNothingWasSaid() {
        var d = VoiceDialogue(kind: .open, question: "Wie heißt du?", lang: .de, speaks: true)
        _ = d.start(); _ = d.spoken()
        #expect(d.heard("") == .listen(maxSeconds: 25))
        #expect(d.heard("   ") == .fallBackToPanel)
    }
}
