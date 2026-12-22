import Foundation
import SkyCore
import SkyMac

/// The voice side of one confirm/ask prompt: reads the question aloud, listens, shows what was understood and
/// answers — while the panel stays usable. All decisions come from `VoiceDialogue` (SkyCore); this is the glue to
/// the synthesizer, the recorder and the pill's model.
@MainActor
final class PromptVoiceSession {
    enum Resolution {
        case yesNo(YesNoAnswer, heard: String)
        case text(String)
    }

    private let model: PillModel
    private let voice: VoiceService
    private let speaker: Speaker
    private let kind: VoiceDialogue.Kind
    private let question: String
    private let resolve: (Resolution) -> Void
    /// The voice path gave up or was cancelled by the user; the panel waits on (its timeout starts again).
    private let onFallBack: () -> Void

    private var dialogue: VoiceDialogue?
    private var task: Task<Void, Never>?
    private var stopListening: CheckedContinuation<Bool, Never>?
    private var pendingSignal: Bool?
    private var listenError: String?
    private var peakLevel: Float = 0
    private var ended = false
    /// How long the recognised text stays visible before it is used.
    static let showHeardSeconds = 0.8
    /// Pause between the end of our own speech and the start of the recording, so the microphone does not hear us.
    static let afterSpeechSeconds = 0.15

    init(model: PillModel, voice: VoiceService, speaker: Speaker, kind: VoiceDialogue.Kind, question: String,
         resolve: @escaping (Resolution) -> Void, onFallBack: @escaping () -> Void) {
        self.model = model; self.voice = voice; self.speaker = speaker; self.kind = kind; self.question = question
        self.resolve = resolve; self.onFallBack = onFallBack
    }

    /// True while something is being spoken, recorded, transcribed or shown.
    var isRunning: Bool { task != nil }
    var isListening: Bool { model.promptVoice == .listening }

    /// Starts the dialogue. `speaks`: read the question first (hands-free); otherwise listen at once (mic button, push-to-talk).
    func start(speaks: Bool) {
        guard !ended else { return }
        stopRun()
        let lang = SpeechText.language(of: question, fallback: Strings.lang)
        var d = VoiceDialogue(kind: kind, question: question, lang: lang, speaks: speaks)
        let first = d.start()
        dialogue = d
        task = Task { [weak self] in await self?.run(first) }
    }

    /// The microphone button: stop and use what was said, or start listening.
    func toggleMic() {
        if isListening { finishListening() } else { start(speaks: false) }
    }

    /// Ends the recording now and transcribes it (push-to-talk released, Return, mic button).
    func finishListening() {
        guard isListening else { return }
        signal(true)
    }

    /// Stops the voice path but keeps the prompt: the user took over with Esc or the keyboard.
    func stopByUser(hint: String?) {
        guard isRunning else { return }
        Log.info("voice: prompt voice path stopped by the user")
        stopRun()
        model.promptVoice = hint.map { .hint($0) } ?? .off
        onFallBack()
    }

    /// The prompt is gone (answered, timed out, task stopped): everything stops at once, nothing stays open.
    func end() {
        guard !ended else { return }
        ended = true
        stopRun()
        model.promptVoice = .off
    }

    private func stopRun() {
        let wasRunning = task != nil
        task?.cancel()
        task = nil
        signal(false)
        pendingSignal = nil
        guard wasRunning else { return }
        speaker.stop()
        voice.cancel()                 // closes the microphone if it was open
    }

    // MARK: Dialogue

    private func run(_ first: VoiceDialogue.Action) async {
        var action = first
        while !Task.isCancelled {
            switch action {
            case .speak(let text):
                model.promptVoice = .speaking
                Log.info("voice: speaking \"\(CommandDescriber.truncate(text, 80))\"")
                await speaker.interrupt()                        // a `say` still being read gives way to the question
                if Task.isCancelled { return }
                await speaker.speakAndWait(text)
                if Task.isCancelled { return }
                Log.info("voice: speech finished")
                try? await Task.sleep(nanoseconds: UInt64(Self.afterSpeechSeconds * 1_000_000_000))
                if Task.isCancelled { return }
                guard let next = dialogue?.spoken() else { return }
                action = next
            case .listen(let maxSeconds):
                let text = await listen(maxSeconds: maxSeconds)
                if Task.isCancelled { return }
                guard let text else { giveUp(hint: listenError ?? Strings.voiceFallBack); return }
                Log.info("voice: heard \"\(CommandDescriber.truncate(text, 80))\"")
                guard let next = dialogue?.heard(text) else { return }
                action = next
            case .answerYesNo(let answer, let heard):
                model.promptVoice = .heard(heard)
                try? await Task.sleep(nanoseconds: UInt64(Self.showHeardSeconds * 1_000_000_000))
                if Task.isCancelled { return }
                Log.info("voice: answer \(answer.yes ? "yes" : "no")\(answer.remark.map { " (remark: \(CommandDescriber.truncate($0, 60)))" } ?? "")")
                task = nil
                resolve(.yesNo(answer, heard: heard))
                return
            case .answerText(let text):
                model.promptVoice = .heard(text)
                try? await Task.sleep(nanoseconds: UInt64(Self.showHeardSeconds * 1_000_000_000))
                if Task.isCancelled { return }                   // Esc in this window discards it
                Log.info("voice: answer text (\(text.count) chars)")
                task = nil
                resolve(.text(text))
                return
            case .fallBackToPanel:
                giveUp(hint: Strings.voiceFallBack)
                return
            }
        }
    }

    private func giveUp(hint: String) {
        Log.info("voice: falling back to the panel (\(hint))")
        task = nil
        model.promptVoice = .hint(hint)
        onFallBack()
    }

    /// Records until trailing silence, `maxSeconds`, or `finishListening()`. nil = cancelled or failed.
    private func listen(maxSeconds: Double) async -> String? {
        listenError = nil
        pendingSignal = nil
        model.promptLevels = Array(repeating: 0, count: PillModel.levelCount)
        voice.onState = { [weak self] state in
            guard let self else { return }
            if case .error(let message) = state {
                self.listenError = message
                self.signal(false)
            }
        }
        voice.onLevel = { [weak self] level in
            guard let self, self.model.promptVoice == .listening else { return }
            self.peakLevel = max(self.peakLevel, level)
            self.model.promptLevels.removeFirst()
            self.model.promptLevels.append(level)
        }
        voice.onAutoStop = { [weak self] in self?.signal(true) }
        model.promptVoice = .listening
        Log.info("voice: listening (max \(Int(maxSeconds)) s)")
        peakLevel = 0
        voice.startListening(shortAnswers: kind != .open)

        let cap = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(maxSeconds * 1_000_000_000))
            if !Task.isCancelled { self?.signal(true) }
        }
        let proceed: Bool
        if let early = pendingSignal {
            pendingSignal = nil
            proceed = early
        } else {
            proceed = await withCheckedContinuation { stopListening = $0 }
        }
        cap.cancel()
        guard proceed, !Task.isCancelled else {
            if !Task.isCancelled { voice.cancel() }
            return nil
        }
        model.promptVoice = .transcribing
        do {
            // The reply is expected in the user's own language, whatever language the question was put in.
            let text = try await voice.finish(language: Strings.lang.rawValue)
            Log.info("voice: recording ended (peak level \(String(format: "%.2f", peakLevel)))")
            return Task.isCancelled ? nil : text
        } catch {
            if listenError == nil, !Task.isCancelled { listenError = (error as? VoiceError)?.message ?? error.localizedDescription }
            return nil
        }
    }

    private func signal(_ proceed: Bool) {
        if let continuation = stopListening {
            stopListening = nil
            continuation.resume(returning: proceed)
        } else {
            pendingSignal = proceed        // arrived before the wait began (a start failure reported synchronously)
        }
    }
}

extension Speaker {
    /// Stops what is being said and returns once the synthesizer is really quiet. An utterance queued right after
    /// `stop()` would be cancelled along with the old one, so callers wait here before speaking again.
    func interrupt() async {
        guard isSpeaking else { return }
        stop()
        let deadline = Date().addingTimeInterval(1)
        while isSpeaking, Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        try? await Task.sleep(nanoseconds: 40_000_000)
    }
}
