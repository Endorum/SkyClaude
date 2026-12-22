import Foundation
import SkyCore
import SkyMac

enum VoiceState: Equatable {
    case idle, listening, transcribing
    case error(String)
}

/// Voice input as the launcher uses it. Callbacks arrive on the main queue.
@MainActor
protocol VoiceService: AnyObject {
    var onState: ((VoiceState) -> Void)? { get set }
    /// 0…1 meter value, about 20 times per second while listening.
    var onLevel: ((Float) -> Void)? { get set }
    /// The speaker stopped talking: call `finish()`.
    var onAutoStop: (() -> Void)? { get set }
    func availability() -> (ok: Bool, reason: String)
    /// Loads the speech model. Touches neither the microphone nor any permission.
    func prewarm()
    /// Starts recording. The first call ever shows the macOS microphone prompt.
    func startListening()
    /// Stops recording and returns what was said ("" = nothing).
    func finish() async throws -> String
    func cancel()
    func shutdown()
    func diagnostics(enabled: Bool) -> IPCVoiceDiagnostics
}

/// whisper.cpp behind `VoiceInput` (SkyMac).
@MainActor
final class WhisperVoiceService: VoiceService {
    var onState: ((VoiceState) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onAutoStop: (() -> Void)?
    private let config: VoiceConfig
    private let voice: VoiceInput

    init(language: String) {
        config = VoiceConfig(language: language)
        voice = VoiceInput(config: config)
        voice.onState = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .idle: self?.onState?(.idle)
                case .listening: self?.onState?(.listening)
                case .transcribing: self?.onState?(.transcribing)
                case .error(let message): self?.onState?(.error(message))
                }
            }
        }
        voice.onLevel = { [weak self] level in MainActor.assumeIsolated { self?.onLevel?(level) } }
        voice.onAutoStop = { [weak self] in MainActor.assumeIsolated { self?.onAutoStop?() } }
    }

    func availability() -> (ok: Bool, reason: String) { voice.availability() }
    func prewarm() { voice.prewarm() }
    func startListening() { voice.startListening() }
    func finish() async throws -> String { try await voice.finish().text }
    func cancel() { voice.cancel() }
    func shutdown() { voice.shutdown() }

    func diagnostics(enabled: Bool) -> IPCVoiceDiagnostics {
        let a = voice.availability()
        return IPCVoiceDiagnostics(enabled: enabled, available: a.ok, reason: a.reason,
                                   binary: config.serverPath ?? config.cliPath, model: config.modelPath,
                                   modelPresent: FileManager.default.fileExists(atPath: config.modelPath),
                                   microphone: VoiceInput.microphoneStatus(), language: config.language)
    }
}

/// Voice input without a microphone, for `--demo`: an animated level, then a canned transcript.
@MainActor
final class DemoVoiceService: VoiceService {
    var onState: ((VoiceState) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onAutoStop: (() -> Void)?
    /// Pretend the microphone is denied: `startListening()` ends in an error.
    var failsToStart = false
    /// Pretend whisper is not installed.
    var unavailable = false
    var transcript = Lang.current.pick("Create a note that says Buy milk", "Erstelle eine Notiz „Milch kaufen“")
    private var timer: Timer?
    private var startedAt = Date()
    private var generation = 0
    private var listening = false
    static let deniedMessage = Lang.current.pick(
        "Microphone access is off. Allow it in System Settings › Privacy & Security › Microphone.",
        "Kein Zugriff auf das Mikrofon. Erlaube ihn in Systemeinstellungen › Datenschutz & Sicherheit › Mikrofon.")

    func availability() -> (ok: Bool, reason: String) {
        unavailable ? (false, "whisper.cpp is not installed (run scripts/setup-voice.sh)") : (true, "ready")
    }

    func prewarm() {}

    func startListening() {
        guard !listening else { return }
        generation += 1
        if failsToStart || unavailable {
            onState?(.error(unavailable ? availability().reason : Self.deniedMessage))
            return
        }
        listening = true
        startedAt = Date()
        onState?(.listening)
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Speech-like level: syllable bumps on a slow phrase envelope, quiet at the start and end.
    private func tick() {
        let t = Date().timeIntervalSince(startedAt)
        let phrase = t < 0.35 || t > 5.2 ? 0.04 : 0.55 + 0.35 * sin(t * 1.7)
        let syllable = 0.5 + 0.5 * sin(t * 13) * sin(t * 4.3)
        onLevel?(Float(max(0.03, min(1, phrase * syllable + Double.random(in: -0.05...0.05)))))
        if t > 6.5 { onAutoStop?() }                         // "silence after speech"
    }

    func finish() async throws -> String {
        guard listening else { throw VoiceError(.recording, "Not listening.") }
        stopTimer()
        let mine = generation
        onState?(.transcribing)
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        guard mine == generation else { throw VoiceError(.cancelled, "Cancelled.") }
        onState?(.idle)
        return transcript
    }

    func cancel() {
        generation += 1
        stopTimer()
        onState?(.idle)
    }

    func shutdown() { cancel() }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        listening = false
    }

    func diagnostics(enabled: Bool) -> IPCVoiceDiagnostics {
        IPCVoiceDiagnostics(enabled: enabled, available: !unavailable, reason: availability().reason, binary: nil,
                            model: "demo", modelPresent: true, microphone: "simulated", language: "auto")
    }
}
