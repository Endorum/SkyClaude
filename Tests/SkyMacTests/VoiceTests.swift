import Foundation
import Testing
@testable import SkyMac

// None of these tests touches the microphone, a window or a permission prompt: audio is synthetic and fed straight in.

private func sine(_ seconds: Double, amplitude: Float = 0.3, frequency: Double = 220, rate: Int = 16000) -> [Float] {
    (0..<Int(seconds * Double(rate))).map { amplitude * Float(sin(2 * Double.pi * frequency * Double($0) / Double(rate))) }
}
private func silence(_ seconds: Double, rate: Int = 16000) -> [Float] { [Float](repeating: 0, count: Int(seconds * Double(rate))) }
private func noise(_ seconds: Double, amplitude: Float, rate: Int = 16000) -> [Float] {
    var seed: UInt32 = 42
    return (0..<Int(seconds * Double(rate))).map { _ in
        seed = seed &* 1664525 &+ 1013904223
        return (Float(seed >> 16) / 65535 - 0.5) * 2 * amplitude
    }
}
private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("skymac-voice-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

@Suite struct TranscriptCleanerTests {
    @Test func keepsOrdinaryText() {
        #expect(TranscriptCleaner.clean("  Öffne den Rechner und rechne 17 mal 23.\n") == "Öffne den Rechner und rechne 17 mal 23.")
        #expect(TranscriptCleaner.clean(" Open Safari.  Then scroll\ndown. ") == "Open Safari. Then scroll down.")
        #expect(TranscriptCleaner.clean("Setze die Lautstärke auf 3.5 Prozent") == "Setze die Lautstärke auf 3.5 Prozent")
    }

    @Test func removesAnnotations() {
        for raw in ["[BLANK_AUDIO]", " [BLANK_AUDIO]\n", "(Musik)", "[Musik]", "*Musik*", "(silence)", "[ Silence ]", "♪♪", "♪ Musik ♪",
                    "[BLANK_AUDIO] [BLANK_AUDIO]", "(keyboard clicking)", "<|nospeech|>", " . ", "...", "", "   \n"] {
            #expect(TranscriptCleaner.clean(raw) == "", "\(raw)")
        }
        #expect(TranscriptCleaner.clean("[BLANK_AUDIO] Scroll down. (Musik)") == "Scroll down.")
        #expect(TranscriptCleaner.clean("(lacht) Schließe das Fenster") == "Schließe das Fenster")
    }

    @Test func removesHallucinatedCredits() {
        for raw in ["Untertitel der Amara.org-Community", "Untertitel im Auftrag des ZDF, 2020", "Untertitelung des ZDF für funk, 2017",
                    "Untertitel von Stephanie Geiges", "Vielen Dank fürs Zuschauen!", "Vielen Dank für's Zuschauen.", "Danke fürs Zuhören.",
                    "Bis zum nächsten Mal.", "Thanks for watching!", "Thank you for watching.", "Thank you so much for watching!",
                    "Subtitles by the Amara.org community", "Please subscribe to my channel.", "Copyright WDR 2021", "SWR 2020",
                    "Vielen Dank fürs Zuschauen! Bis zum nächsten Mal."] {
            #expect(TranscriptCleaner.clean(raw) == "", "\(raw)")
        }
        // A credit appended to real speech is cut off; the speech stays.
        #expect(TranscriptCleaner.clean("Öffne Safari. Untertitel der Amara.org-Community") == "Öffne Safari.")
        #expect(TranscriptCleaner.clean("Scroll down. Thanks for watching!") == "Scroll down.")
    }

    @Test func keepsCommandsThatMentionTheSameWords() {
        #expect(TranscriptCleaner.clean("Schalte die Untertitel ein") == "Schalte die Untertitel ein")
        #expect(TranscriptCleaner.clean("Untertitel einschalten") == "Untertitel einschalten")
        #expect(TranscriptCleaner.clean("Subscribe me to the newsletter") == "Subscribe me to the newsletter")
        #expect(TranscriptCleaner.clean("Write thank you for the flowers") == "Write thank you for the flowers")
        #expect(TranscriptCleaner.clean("Öffne die ZDF Mediathek") == "Öffne die ZDF Mediathek")
    }

    @Test func dropsLoneFillersOnlyWithoutVoicedAudio() {
        #expect(TranscriptCleaner.clean("Thank you.", voicedSeconds: 0.05) == "")
        #expect(TranscriptCleaner.clean(" you", voicedSeconds: 0) == "")
        #expect(TranscriptCleaner.clean("So", voicedSeconds: 0.1) == "")
        #expect(TranscriptCleaner.clean("Danke.", voicedSeconds: 0.8) == "Danke.")
        #expect(TranscriptCleaner.clean("Thank you.") == "Thank you.")
        #expect(TranscriptCleaner.clean("Stop", voicedSeconds: 0.05) == "Stop")
    }
}

@Suite struct WAVFileTests {
    @Test func headerOfGeneratedSine() throws {
        let samples = sine(0.5)
        let data = WAVFile.data(pcm16: WAVFile.pcm16(samples), sampleRate: 16000)
        let bytes = [UInt8](data)
        func u16(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        #expect(data.count == 44 + 8000 * 2)
        #expect(String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF" && u32(4) == data.count - 8)
        #expect(String(bytes: bytes[8..<16], encoding: .ascii) == "WAVEfmt ")
        #expect(u32(16) == 16 && u16(20) == 1 && u16(22) == 1)            // fmt size, PCM, mono
        #expect(u32(24) == 16000 && u32(28) == 32000 && u16(32) == 2 && u16(34) == 16)   // rate, byte rate, block align, bits
        #expect(String(bytes: bytes[36..<40], encoding: .ascii) == "data" && u32(40) == 16000)
    }

    @Test func roundTripThroughAFile() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("sine.wav")
        let samples = sine(0.25, amplitude: 0.5)
        try WAVFile.write(samples: samples, sampleRate: 16000, to: url)
        let read = try WAVFile.read(url)
        #expect(read.sampleRate == 16000 && read.channels == 1 && read.bitsPerSample == 16 && read.samples.count == 4000)
        #expect(abs(read.duration - 0.25) < 0.0001)
        #expect(read.samples == WAVFile.pcm16(samples))
        let peak = read.mono.map(abs).max() ?? 0
        #expect(abs(peak - 0.5) < 0.001)
    }

    @Test func clampsAndHandlesOddInput() throws {
        #expect(WAVFile.pcm16([2, -2, .nan, 0, 1, -1]) == [32767, -32767, 0, 0, 32767, -32767])
        #expect(try WAVFile.parse(WAVFile.data(pcm16: [], sampleRate: 16000)).samples.isEmpty)
        #expect(throws: VoiceError.self) { try WAVFile.parse(Data("not a wav file at all".utf8)) }
    }

    @Test func skipsExtraChunksAndReadsStereo() throws {
        // RIFF with a LIST chunk before data, stereo 44.1 kHz
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        d.append(Data("RIFF".utf8)); u32(0); d.append(Data("WAVE".utf8))
        d.append(Data("fmt ".utf8)); u32(16); u16(1); u16(2); u32(44100); u32(176400); u16(4); u16(16)
        d.append(Data("LIST".utf8)); u32(5); d.append(Data("abcde".utf8)); d.append(0)   // odd size + pad byte
        d.append(Data("data".utf8)); u32(8); u16(1000); u16(3000); u16(0xFFFF); u16(1)
        let c = try WAVFile.parse(d)
        #expect(c.sampleRate == 44100 && c.channels == 2 && c.samples == [1000, 3000, -1, 1])
        #expect(c.mono.count == 2 && abs(c.mono[0] - 2000.0 / 32768) < 1e-6 && c.mono[1] == 0)
    }
}

@Suite struct EnergyVADTests {
    /// Runs 50 ms frames through the detector; returns the time at which it fired.
    private func run(_ samples: [Float], config: EnergyVAD.Config = .init()) -> (firedAt: Double?, vad: EnergyVAD) {
        var vad = EnergyVAD(config: config)
        var fired: Double?
        var i = 0
        while i + 800 <= samples.count {
            if vad.process(rms: AudioStats.rms(samples[i..<i + 800]), duration: 0.05), fired == nil { fired = Double(i + 800) / 16000 }
            i += 800
        }
        return (fired, vad)
    }

    @Test func silenceNeverTriggers() {
        let r = run(silence(5))
        #expect(r.firedAt == nil && !r.vad.speechDetected)
        let room = run(noise(5, amplitude: 0.004))
        #expect(room.firedAt == nil && !room.vad.speechDetected)
    }

    @Test func speechThenSilenceTriggersAfterTheTrailingSilence() throws {
        let r = run(silence(0.5) + sine(1.5) + silence(2))
        #expect(r.vad.speechDetected)
        let fired = try #require(r.firedAt)
        #expect(abs(fired - (0.5 + 1.5 + 1.2)) < 0.06)
    }

    @Test func firesOnlyOnceAndNotDuringSpeechPauses() throws {
        var vad = EnergyVAD()
        var count = 0
        let audio = sine(1) + silence(0.8) + sine(1) + silence(3)    // 0.8 s pause is inside the utterance
        var firedAt: Double?
        for i in stride(from: 0, to: audio.count - 799, by: 800) {
            if vad.process(rms: AudioStats.rms(audio[i..<i + 800]), duration: 0.05) { count += 1; firedAt = Double(i + 800) / 16000 }
        }
        #expect(count == 1)
        #expect(abs(try #require(firedAt) - (2.8 + 1.2)) < 0.06)
    }

    @Test func aClickIsNotSpeech() {
        let r = run(silence(0.5) + sine(0.05, amplitude: 0.8) + silence(3))
        #expect(!r.vad.speechDetected && r.firedAt == nil)
    }

    @Test func thresholdFollowsTheNoiseFloor() {
        // Loud steady background (fan): frames of that level are not speech, louder speech on top is.
        let fan = noise(2, amplitude: 0.05)
        let r = run(fan + zip(sine(1, amplitude: 0.5), noise(1, amplitude: 0.05)).map { $0 + $1 } + fan)
        #expect(r.vad.noiseFloor > 0.02 && r.vad.speechDetected)
        #expect(r.firedAt != nil)
        #expect(!run(fan + fan).vad.speechDetected)
    }

    @Test func speechAlreadyRunningAtKeyDownStillCounts() throws {
        // No quiet lead-in to calibrate on: recognised as speech once the level drops.
        let fired = try #require(run(sine(1.5) + silence(2)).firedAt)
        #expect(abs(fired - (1.5 + 1.2)) < 0.11)
        // …but steady loud noise from the start is not speech
        #expect(run(noise(6, amplitude: 0.2)).firedAt == nil)
    }

    @Test func configurableTrailingSilence() throws {
        var config = EnergyVAD.Config()
        config.trailingSilence = 0.5
        let fired = try #require(run(sine(1) + silence(2), config: config).firedAt)
        #expect(abs(fired - 1.5) < 0.06)
    }

    @Test func statsOfARecording() {
        let s = AudioStats.measure(samples: silence(1) + sine(2, amplitude: 0.2) + silence(1), sampleRate: 16000)
        #expect(abs(s.duration - 4) < 0.001 && abs(s.voicedSeconds - 2) < 0.06 && abs(s.peakFrameRMS - 0.2 * 0.7071) < 0.005)
        // steady noise has no voiced frames however loud it is; speech over the same noise does
        let hiss = AudioStats.measure(samples: noise(3, amplitude: 0.1), sampleRate: 16000)
        #expect(hiss.voicedSeconds == 0 && hiss.noiseFloor > 0.04)
        let over = AudioStats.measure(samples: zip(noise(3, amplitude: 0.02), silence(1) + sine(1, amplitude: 0.2) + silence(1)).map { $0 + $1 }, sampleRate: 16000)
        #expect(abs(over.voicedSeconds - 1) < 0.06)
        // two key clicks are not speech
        var clicks = noise(2, amplitude: 0.001)
        for start in [8000, 20000] { for k in 0..<160 { clicks[start + k] += k % 2 == 0 ? 0.3 : -0.3 } }
        #expect(AudioStats.measure(samples: clicks, sampleRate: 16000).voicedSeconds < 0.15)
        #expect(AudioStats.measure(samples: silence(1), sampleRate: 16000).peakFrameRMS == 0)
        #expect(AudioStats.measure(samples: [], sampleRate: 16000).duration == 0)
    }
}

@Suite struct MicrophoneRecorderPipelineTests {
    // `ingest` is what the audio tap calls; the engine itself is never started here.
    @Test func ingestBuildsTheRecordingAndLevel() throws {
        let recorder = MicrophoneRecorder()
        recorder.reset()
        recorder.ingest(silence(0.2))
        for chunk in stride(from: 0, to: 12800, by: 1024) { recorder.ingest(Array(sine(0.8, amplitude: 0.4)[chunk..<min(12800, chunk + 1024)])) }
        #expect(abs(recorder.duration - 1) < 0.001)
        #expect(abs(recorder.level - 0.4 * 0.7071) < 0.01)
        #expect(recorder.speechDetected)
        let url = try recorder.stop(); defer { try? FileManager.default.removeItem(at: url) }
        let wav = try WAVFile.read(url)
        #expect(wav.sampleRate == 16000 && wav.channels == 1 && wav.samples.count == 16000)
        #expect(MicrophoneRecorder.meter(0) == 0 && MicrophoneRecorder.meter(1) == 1 && MicrophoneRecorder.meter(0.01) > 0.3)
    }

    @Test func autoStopFiresOnce() async {
        let recorder = MicrophoneRecorder()
        recorder.reset()
        let counter = Counter()
        recorder.onAutoStop = { _ in counter.increment() }
        recorder.ingest(sine(1))
        recorder.ingest(silence(1.0))
        #expect(recorder.speechDetected)
        recorder.ingest(silence(0.5))     // crosses 1.2 s
        recorder.ingest(silence(2))       // must not fire again
        recorder.ingest(sine(1) + silence(2))
        try? await Task.sleep(nanoseconds: 300_000_000)   // callbacks hop to the main queue
        #expect(counter.value == 1)
    }

    @Test func autoStopCallbackArrivesOnMain() async {
        let recorder = MicrophoneRecorder()
        recorder.reset()
        let reason: MicrophoneRecorder.AutoStopReason = await withCheckedContinuation { c in
            recorder.onAutoStop = { r in
                #expect(Thread.isMainThread)
                c.resume(returning: r)
            }
            recorder.ingest(sine(1) + silence(1.3))
        }
        #expect(reason == .silence)
    }

    @Test func maxDurationCapsTheRecording() async {
        let recorder = MicrophoneRecorder()
        recorder.maxDuration = 2
        recorder.autoStopOnSilence = false
        recorder.reset()
        let reason: MicrophoneRecorder.AutoStopReason = await withCheckedContinuation { c in
            recorder.onAutoStop = { c.resume(returning: $0) }
            for _ in 0..<6 { recorder.ingest(sine(0.5)) }
        }
        #expect(reason == .maxDuration)
        #expect(abs(recorder.duration - 2) < 0.001)
    }

    @Test func silenceAloneNeverAutoStops() async {
        let recorder = MicrophoneRecorder()
        recorder.reset()
        let counter = Counter()
        recorder.onAutoStop = { _ in counter.increment() }
        recorder.ingest(noise(5, amplitude: 0.003))
        try? await Task.sleep(nanoseconds: 100_000_000)
        #expect(counter.value == 0 && !recorder.speechDetected)
    }
}

@Suite struct VoiceConfigTests {
    private func makeExecutable(_ url: URL) {
        FileManager.default.createFile(atPath: url.path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
    }

    @Test func binaryResolutionOrder() {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a"), b = dir.appendingPathComponent("b"), c = dir.appendingPathComponent("c")
        for d in [a, b, c] { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        makeExecutable(b.appendingPathComponent("whisper-cli"))
        makeExecutable(c.appendingPathComponent("whisper-cli"))
        makeExecutable(c.appendingPathComponent("whisper-server"))
        func resolve(_ name: String, override: String?, path: String?) -> String? {
            VoiceConfig.resolveBinary(name, override: override, pathVariable: path, fallbackDirectories: [c.path])
        }
        // PATH before the fallback directories; first hit wins; empty entries ignored
        #expect(resolve("whisper-cli", override: nil, path: "\(a.path)::\(b.path)") == b.appendingPathComponent("whisper-cli").path)
        // fallback directory (Homebrew) when PATH has nothing (GUI apps)
        #expect(resolve("whisper-cli", override: nil, path: nil) == c.appendingPathComponent("whisper-cli").path)
        #expect(resolve("whisper-server", override: nil, path: a.path) == c.appendingPathComponent("whisper-server").path)
        // override: a binary, its sibling, or a directory
        #expect(resolve("whisper-cli", override: c.appendingPathComponent("whisper-cli").path, path: b.path) == c.appendingPathComponent("whisper-cli").path)
        #expect(resolve("whisper-server", override: c.appendingPathComponent("whisper-cli").path, path: nil) == c.appendingPathComponent("whisper-server").path)
        #expect(resolve("whisper-cli", override: c.path, path: b.path) == c.appendingPathComponent("whisper-cli").path)
        // a broken override falls through to PATH
        #expect(resolve("whisper-cli", override: "/nonexistent/whisper-cli", path: b.path) == b.appendingPathComponent("whisper-cli").path)
        // nothing anywhere
        #expect(VoiceConfig.resolveBinary("whisper-cli", override: nil, pathVariable: a.path, fallbackDirectories: [a.path]) == nil)
        // a directory or a non-executable file is not a binary
        try? FileManager.default.createDirectory(at: a.appendingPathComponent("whisper-cli"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: a.appendingPathComponent("whisper-server").path, contents: Data(), attributes: [.posixPermissions: 0o644])
        #expect(VoiceConfig.resolveBinary("whisper-cli", override: nil, pathVariable: a.path, fallbackDirectories: []) == nil)
        #expect(VoiceConfig.resolveBinary("whisper-server", override: nil, pathVariable: a.path, fallbackDirectories: []) == nil)
    }

    @Test func modelAndLanguageResolution() {
        let models = URL(fileURLWithPath: "/tmp/models")
        #expect(VoiceConfig.resolveModel(nil, modelsDirectory: models) == "/tmp/models/\(VoiceConfig.defaultModelName)")
        #expect(VoiceConfig.resolveModel("ggml-base.bin", modelsDirectory: models) == "/tmp/models/ggml-base.bin")
        #expect(VoiceConfig.resolveModel("/x/y.bin", modelsDirectory: models) == "/x/y.bin")
        #expect(VoiceConfig.resolveModel("~/y.bin", modelsDirectory: models) == NSHomeDirectory() + "/y.bin")
        let env = VoiceConfig(environment: ["SKYCLAUDE_WHISPER_MODEL": "/m/custom.bin", "SKYCLAUDE_VOICE_LANG": "DE"])
        #expect(env.modelPath == "/m/custom.bin" && env.language == "de")
        let explicit = VoiceConfig(modelPath: "/m/other.bin", language: "en", environment: ["SKYCLAUDE_WHISPER_MODEL": "/m/custom.bin"])
        #expect(explicit.modelPath == "/m/other.bin" && explicit.language == "en")
        let plain = VoiceConfig(environment: [:])
        #expect(plain.language == "auto" && plain.modelPath.hasSuffix("/SkyClaude/models/\(VoiceConfig.defaultModelName)"))
    }

    @Test func availabilityReasons() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        // no binary
        var config = VoiceConfig(modelPath: dir.appendingPathComponent("m.bin").path, environment: ["PATH": dir.path])
        if config.cliPath == nil {   // only on machines without Homebrew whisper
            #expect(!WhisperTranscriber(config: config).isAvailable().ok)
        }
        // binary present, model missing → names the model path and the setup script
        makeExecutable(dir.appendingPathComponent("whisper-cli"))
        config = VoiceConfig(modelPath: dir.appendingPathComponent("m.bin").path, whisperPath: dir.path, environment: [:])
        var r = WhisperTranscriber(config: config).isAvailable()
        #expect(!r.ok && r.reason.contains("m.bin") && r.reason.contains("setup-voice.sh"))
        // truncated download
        try Data(count: 1000).write(to: dir.appendingPathComponent("m.bin"))
        r = WhisperTranscriber(config: config).isAvailable()
        #expect(!r.ok && r.reason.contains("incomplete"))
        try Data(count: 1_100_000).write(to: dir.appendingPathComponent("m.bin"))
        #expect(WhisperTranscriber(config: config).isAvailable().ok)
    }
}

@Suite struct WhisperPlumbingTests {
    @Test func parsesCLIAndServerOutput() {
        let cli = WhisperCLI.parse(json: Data(#"{"result":{"language":"de"},"transcription":[{"text":" Öffne"},{"text":" Safari."}]}"#.utf8))
        #expect(cli?.text == " Öffne Safari." && cli?.language == "de")
        let server = WhisperServer.parse(json: Data(#"{"task":"transcribe","language":"german","detected_language":"german","text":" Hallo.\n"}"#.utf8))
        #expect(server?.text == " Hallo.\n" && server?.language == "de")
        #expect(WhisperServer.parse(json: Data(#"{"language":"english","text":""}"#.utf8))?.language == "en")
        #expect(WhisperServer.parse(json: Data(#"{"error":"failed to read audio data"}"#.utf8)) == nil)
        #expect(WhisperCLI.parse(json: Data("garbage".utf8)) == nil)
        #expect(WhisperTranscriber.languageCode("German") == "de" && WhisperTranscriber.languageCode("en") == "en")
        let detected = WhisperCLI.parseDetectedLanguage("whisper_init_state: x\nwhisper_full_with_state: auto-detected language: de (p = 0.997690)\n")
        #expect(detected?.language == "de" && abs((detected?.probability ?? 0) - 0.99769) < 1e-6)
        #expect(WhisperCLI.parseDetectedLanguage("no such line") == nil)
        #expect(WhisperTranscriber.fallbackLanguage(["de", "en"], preferred: ["en-GB", "de-DE"]) == "en")
        #expect(WhisperTranscriber.fallbackLanguage(["de", "en"], preferred: ["fr-FR"]) == "de")
    }

    @Test func parsesHTTPResponses() {
        let full = Data("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nContent-Type: application/json\r\n\r\nhello".utf8)
        let r = UnixHTTP.parse(full)
        #expect(r?.status == 200 && r?.body == Data("hello".utf8) && r?.complete == true)
        let partial = UnixHTTP.parse(Data("HTTP/1.1 500 Internal Server Error\r\ncontent-length: 10\r\n\r\nabc".utf8))
        #expect(partial?.status == 500 && partial?.complete == false)
        #expect(UnixHTTP.parse(Data("HTTP/1.1 200 OK\r\nContent-Le".utf8)) == nil)
    }

    @Test func cliArguments() {
        var config = VoiceConfig(modelPath: "/m/model.bin", language: "de", environment: [:])
        config.prompt = "Safari, Finder"
        let a = WhisperCLI.arguments(config: config, language: "de", wavPath: "/t/a.wav", outputBase: "/t/out", audioContext: 512)
        #expect(a.prefix(4) == ["-m", "/m/model.bin", "-l", "de"])
        #expect(a.suffix(2) == ["-f", "/t/a.wav"])
        #expect(a.contains("-oj") && a.contains("-np") && a.joined(separator: " ").contains("-ac 512") && a.joined(separator: " ").contains("--prompt Safari, Finder"))
        #expect(!WhisperCLI.arguments(config: config, language: "auto", wavPath: "a", outputBase: "b", audioContext: nil).contains("-ac"))
    }

    @Test func silentFileIsEmptyWithoutRunningWhisper() async throws {
        // The binary is a stub that fails if it is ever started: silence must be answered before whisper runs.
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        FileManager.default.createFile(atPath: dir.appendingPathComponent("whisper-cli").path, contents: Data("#!/bin/sh\nexit 7\n".utf8),
                                       attributes: [.posixPermissions: 0o755])
        try Data(count: 1_100_000).write(to: dir.appendingPathComponent("m.bin"))
        var config = VoiceConfig(modelPath: dir.appendingPathComponent("m.bin").path, whisperPath: dir.path, environment: [:])
        config.useServer = false
        let transcriber = WhisperTranscriber(config: config)
        let quiet = dir.appendingPathComponent("quiet.wav")
        try WAVFile.write(samples: noise(2, amplitude: 0.001), sampleRate: 16000, to: quiet)
        let t = try await transcriber.transcribe(wavURL: quiet)
        #expect(t.text == "" && t.backend == "none" && abs(t.audioSeconds - 2) < 0.01)
        // …and audible input does reach the binary (whose failure is reported, not swallowed)
        let loud = dir.appendingPathComponent("loud.wav")
        try WAVFile.write(samples: silence(0.3) + sine(1) + silence(0.3), sampleRate: 16000, to: loud)
        await #expect(throws: VoiceError.self) { _ = try await transcriber.transcribe(wavURL: loud) }
        await #expect(throws: VoiceError.self) { _ = try await transcriber.transcribe(wavURL: dir.appendingPathComponent("missing.wav")) }
    }

    @Test func stubCLIOutputIsCleaned() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        // Stub prints what whisper prints for noise.
        FileManager.default.createFile(atPath: dir.appendingPathComponent("whisper-cli").path,
                                       contents: Data("#!/bin/sh\necho ' [BLANK_AUDIO]'\necho ' Untertitel der Amara.org-Community'\n".utf8),
                                       attributes: [.posixPermissions: 0o755])
        try Data(count: 1_100_000).write(to: dir.appendingPathComponent("m.bin"))
        var config = VoiceConfig(modelPath: dir.appendingPathComponent("m.bin").path, language: "de", whisperPath: dir.path, environment: [:])
        config.useServer = false
        let wav = dir.appendingPathComponent("a.wav")
        try WAVFile.write(samples: silence(0.3) + sine(1) + silence(0.3), sampleRate: 16000, to: wav)
        let t = try await WhisperTranscriber(config: config).transcribe(wavURL: wav)
        #expect(t.text == "" && t.language == "" && t.backend == "cli")
    }
}

@Suite struct VoiceInputTests {
    @Test func unavailableEngineGoesToErrorWithoutTouchingTheMicrophone() async {
        let config = VoiceConfig(modelPath: "/nonexistent/model.bin", environment: [:])
        let voice = VoiceInput(config: config)
        #expect(voice.state == .idle)
        voice.startListening()
        guard case .error(let message) = voice.state else { Issue.record("expected error state, got \(voice.state)"); return }
        #expect(message.contains("setup-voice.sh") || message.contains("whisper"))
        #expect(!voice.recorder.isRecording)
        await #expect(throws: VoiceError.self) { _ = try await voice.finish() }
        voice.cancel()
        #expect(voice.state == .idle)
        await #expect(throws: VoiceError.self) { _ = try await voice.finish() }   // not listening
    }

    @Test func microphoneStatusIsAKnownWord() {
        #expect(["authorized", "denied", "restricted", "not determined", "unknown"].contains(VoiceInput.microphoneStatus()))
    }

    @Test func speakerPicksTheLanguageOfTheText() {
        #expect(Speaker.language(for: "Ich habe den Ordner Berichte auf dem Schreibtisch erstellt.") == "de-DE")
        #expect(Speaker.language(for: "I created the folder Reports on your desktop.") == "en-US")
        #expect(Speaker.language(for: "Fertig – geöffnet.") == "de-DE")
        #expect(Speaker.language(for: "OK", preferred: ["de-DE"]) == "de-DE")
        #expect(Speaker.language(for: "OK", preferred: ["en-GB"]) == "en-US")
    }
}
