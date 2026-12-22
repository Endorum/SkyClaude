@preconcurrency import AVFoundation
import Foundation
import NaturalLanguage

// MARK: - Voice input glue for the launcher

/// Push-to-talk voice input: `startListening()` on key-down, `finish()` on key-up.
///
/// All callbacks arrive on the main queue. Methods may be called from any thread.
public final class VoiceInput: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case idle, listening, transcribing
        case error(String)
    }

    public let recorder: MicrophoneRecorder
    public let transcriber: WhisperTranscriber

    /// State changes, for the launcher UI.
    public var onState: ((State) -> Void)?
    /// Input level as 0…1 meter value, ~20 Hz while listening.
    public var onLevel: ((Float) -> Void)?
    /// The speaker stopped talking (1.2 s of silence after speech) or the 60 s limit was hit: call `finish()`.
    public var onAutoStop: (() -> Void)?

    /// Debugging aid: when set, each recording is also copied here before it is transcribed.
    public var recordingCopyURL: URL?

    private let lock = NSLock()
    private var currentState: State = .idle
    private var startTask: Task<Void, Error>?
    private var generation = 0

    public init(config: VoiceConfig = VoiceConfig(), recorder: MicrophoneRecorder = MicrophoneRecorder()) {
        self.recorder = recorder
        self.transcriber = WhisperTranscriber(config: config)
        recorder.onLevel = { [weak self] rms in self?.onLevel?(MicrophoneRecorder.meter(rms)) }
        recorder.onAutoStop = { [weak self] _ in
            guard let self, self.state == .listening else { return }
            self.onAutoStop?()
        }
    }

    public var state: State { lock.lock(); defer { lock.unlock() }; return currentState }
    /// Current input level as 0…1 meter value.
    public var level: Float { MicrophoneRecorder.meter(recorder.level) }

    private func setState(_ new: State) {
        lock.lock()
        let changed = currentState != new
        currentState = new
        lock.unlock()
        guard changed else { return }
        if Thread.isMainThread { onState?(new) } else { DispatchQueue.main.async { self.onState?(new) } }
    }

    /// "authorized", "denied", "restricted" or "not determined". Never prompts.
    public static func microphoneStatus() -> String {
        switch MicrophoneRecorder.microphoneStatus() {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not determined"
        @unknown default: return "unknown"
        }
    }

    /// Whether whisper and its model are installed; the reason says what is missing.
    public func availability() -> (ok: Bool, reason: String) { transcriber.isAvailable() }

    /// Loads the speech model in the background (≈3 s) so the first utterance is not slowed down by it. Call when the
    /// launcher opens; `startListening()` does it too. Touches neither the microphone nor any permission.
    public func prewarm() { transcriber.prewarm() }

    /// Starts recording (the first call ever shows the macOS microphone prompt) and loads the speech model meanwhile.
    /// Returns at once; a failure arrives as `.error` state and is thrown by `finish()`.
    public func startListening() {
        lock.lock()
        if currentState == .listening || currentState == .transcribing { lock.unlock(); return }
        generation += 1
        lock.unlock()
        let availability = transcriber.isAvailable()
        guard availability.ok else {
            lock.lock(); startTask = Task { throw VoiceError(.unavailable, availability.reason) }; lock.unlock()
            setState(.error(availability.reason))
            return
        }
        setState(.listening)
        transcriber.prewarm()
        let recorder = self.recorder
        let task = Task { [weak self] in
            do { try await recorder.start() } catch {
                self?.fail(error)
                throw error
            }
        }
        lock.lock(); startTask = task; lock.unlock()
    }

    private func fail(_ error: Error) {
        setState(.error((error as? VoiceError)?.message ?? error.localizedDescription))
    }

    /// Stops recording and returns what was said. Empty text means nothing was said.
    /// `language` overrides the configured language for this utterance.
    public func finish(language: String? = nil) async throws -> Transcript {
        let (task, mine) = lock.withLock { () -> (Task<Void, Error>?, Int) in
            let t = startTask; startTask = nil
            return (t, generation)
        }
        guard let task else { throw VoiceError(.recording, "Not listening.") }
        try await task.value   // start failures (permission, device) surface here; state is already .error
        func cancelled() -> Bool { lock.withLock { generation != mine } }
        if cancelled() { throw VoiceError(.cancelled, "Cancelled.") }
        do {
            let url = try recorder.stop()
            defer { try? FileManager.default.removeItem(at: url) }
            if let copy = recordingCopyURL {
                try? FileManager.default.removeItem(at: copy)
                try? FileManager.default.copyItem(at: url, to: copy)
            }
            setState(.transcribing)
            let transcript = try await transcriber.transcribe(wavURL: url, language: language)
            if cancelled() { throw VoiceError(.cancelled, "Cancelled.") }
            setState(.idle)
            return transcript
        } catch let e as VoiceError where e.kind == .cancelled {
            throw e
        } catch {
            if !cancelled() { fail(error) }
            throw error
        }
    }

    /// Stops recording and drops the audio; a `finish()` in flight throws `.cancelled`.
    public func cancel() {
        lock.lock()
        generation += 1
        startTask = nil
        lock.unlock()
        recorder.cancel()
        setState(.idle)
    }

    /// Stops the warm speech model process (call when the app quits; it also stops by itself when the app dies).
    public func shutdown() {
        cancel()
        transcriber.shutdown()
    }
}

// MARK: - Spoken replies

/// Speaks short replies with the system synthesizer, in the language of the text.
public final class Speaker: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let synthesizer = AVSpeechSynthesizer()
    private let lock = NSLock()
    private var pendingCount = 0
    /// 0…1
    public var volume: Float = 1
    /// Multiplier on the default speaking rate.
    public var rate: Float = 1.05
    /// Called on the main queue when the queue of utterances has been spoken or stopped.
    public var onFinish: (() -> Void)?

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// BCP-47 voice language for a text: German or English, whichever the text is; the system language decides for
    /// texts too short to tell.
    public static func language(for text: String, preferred: [String] = Locale.preferredLanguages) -> String {
        let fallback = preferred.first.map { $0.lowercased().hasPrefix("de") } == true ? "de-DE" : "en-US"
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.german, .english]
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 2)
        let de = hypotheses[.german] ?? 0, en = hypotheses[.english] ?? 0
        if text.unicodeScalars.contains(where: { "äöüßÄÖÜ".unicodeScalars.contains($0) }) { return "de-DE" }
        if max(de, en) < 0.6 || text.split(separator: " ").count < 2 { return fallback }
        return de > en ? "de-DE" : "en-US"
    }

    private func utterance(_ text: String, language: String?) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: language ?? Speaker.language(for: text))
        u.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * rate)
        u.volume = max(0, min(1, volume))
        return u
    }

    public var isSpeaking: Bool { lock.lock(); defer { lock.unlock() }; return pendingCount > 0 }

    /// Queues the text; returns at once.
    public func speak(_ text: String, language: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock(); pendingCount += 1; lock.unlock()
        let u = utterance(trimmed, language: language)
        if Thread.isMainThread { synthesizer.speak(u) } else { DispatchQueue.main.async { self.synthesizer.speak(u) } }
    }

    /// Speaks and returns when the text has been spoken (or `stop()` was called).
    public func speakAndWait(_ text: String, language: String? = nil) async {
        speak(text, language: language)
        while isSpeaking { try? await Task.sleep(nanoseconds: 30_000_000) }
    }

    public func stop() {
        let work = { _ = self.synthesizer.stopSpeaking(at: .immediate) }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    private func finishedOne() {
        lock.lock()
        pendingCount = max(0, pendingCount - 1)
        let done = pendingCount == 0
        lock.unlock()
        if done { DispatchQueue.main.async { self.onFinish?() } }
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { finished(utterance) }
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { finished(utterance) }

    private var renders: [ObjectIdentifier: () -> Void] = [:]
    private func finished(_ utterance: AVSpeechUtterance) {
        lock.lock()
        let render = renders.removeValue(forKey: ObjectIdentifier(utterance))
        lock.unlock()
        if let render { render() } else { finishedOne() }
    }

    /// Renders the text to a 16-bit WAV file instead of the speakers.
    public func render(_ text: String, language: String? = nil, to url: URL) async throws {
        let u = utterance(text, language: language)
        let collector = RenderCollector()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let done = { collector.finish { c.resume() } }
            lock.lock(); renders[ObjectIdentifier(u)] = done; lock.unlock()
            DispatchQueue.main.async {
                self.synthesizer.write(u) { buffer in
                    guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                    if pcm.frameLength == 0 { done() } else { collector.append(pcm) }
                }
            }
        }
        guard collector.sampleRate > 0, !collector.samples.isEmpty else { throw VoiceError(.recording, "The synthesizer produced no audio.") }
        try WAVFile.write(samples: collector.samples, sampleRate: collector.sampleRate, to: url)
    }
}

private final class RenderCollector: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var samples: [Float] = []
    private(set) var sampleRate = 0
    private var finished = false

    func append(_ pcm: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        sampleRate = Int(pcm.format.sampleRate)
        let n = Int(pcm.frameLength)
        if let f = pcm.floatChannelData?[0] {
            samples.append(contentsOf: UnsafeBufferPointer(start: f, count: n))
        } else if let i = pcm.int16ChannelData?[0] {
            samples.append(contentsOf: UnsafeBufferPointer(start: i, count: n).map { Float($0) / 32768 })
        } else if let i = pcm.int32ChannelData?[0] {
            samples.append(contentsOf: UnsafeBufferPointer(start: i, count: n).map { Float($0) / 2_147_483_648 })
        }
    }

    func finish(_ body: () -> Void) {
        lock.lock()
        let first = !finished
        finished = true
        lock.unlock()
        if first { body() }
    }
}
