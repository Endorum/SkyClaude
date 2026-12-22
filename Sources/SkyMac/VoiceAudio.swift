import AVFoundation
import Foundation

// MARK: - WAV files (16-bit PCM)

public enum WAVFile {
    public struct Contents: Equatable {
        public var sampleRate: Int
        public var channels: Int
        public var bitsPerSample: Int
        /// Interleaved samples as stored.
        public var samples: [Int16]
        public var duration: Double { sampleRate > 0 && channels > 0 ? Double(samples.count / channels) / Double(sampleRate) : 0 }
        /// Channels averaged, scaled to -1…1.
        public var mono: [Float] {
            guard channels > 1 else { return samples.map { Float($0) / 32768 } }
            return stride(from: 0, to: samples.count - channels + 1, by: channels).map { i in
                (0..<channels).reduce(Float(0)) { $0 + Float(samples[i + $1]) } / Float(channels) / 32768
            }
        }
    }

    public static func pcm16(_ samples: [Float]) -> [Int16] {
        samples.map { Int16((max(-1, min(1, $0.isFinite ? $0 : 0)) * 32767).rounded()) }
    }

    /// A complete RIFF/WAVE file: 44-byte header + little-endian PCM16.
    public static func data(pcm16 samples: [Int16], sampleRate: Int, channels: Int = 1) -> Data {
        var d = Data(capacity: 44 + samples.count * 2)
        func u32(_ v: Int) { var x = UInt32(truncatingIfNeeded: v).littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { var x = UInt16(truncatingIfNeeded: v).littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        let dataBytes = samples.count * 2
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(channels); u32(sampleRate)
        u32(sampleRate * channels * 2); u16(channels * 2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        samples.withUnsafeBufferPointer { buffer in
            // PCM16 WAV is little-endian, as are all Macs this runs on.
            d.append(UnsafeBufferPointer(start: UnsafeRawPointer(buffer.baseAddress)?.assumingMemoryBound(to: UInt8.self), count: dataBytes))
        }
        return d
    }

    public static func write(pcm16 samples: [Int16], sampleRate: Int, to url: URL) throws {
        try data(pcm16: samples, sampleRate: sampleRate).write(to: url, options: .atomic)
    }

    public static func write(samples: [Float], sampleRate: Int, to url: URL) throws {
        try write(pcm16: pcm16(samples), sampleRate: sampleRate, to: url)
    }

    /// Reads a PCM16 WAV file (chunks other than `fmt ` and `data` are skipped).
    public static func read(_ url: URL) throws -> Contents { try parse(Data(contentsOf: url)) }

    public static func parse(_ data: Data) throws -> Contents {
        let bytes = [UInt8](data)
        func u16(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        func tag(_ o: Int) -> String { String(bytes: bytes[o..<o + 4], encoding: .ascii) ?? "" }
        guard bytes.count >= 12, tag(0) == "RIFF", tag(8) == "WAVE" else { throw VoiceError(.transcription, "not a WAV file") }
        var offset = 12
        var format: (rate: Int, channels: Int, bits: Int, code: Int)?
        while offset + 8 <= bytes.count {
            let id = tag(offset), size = u32(offset + 4), start = offset + 8
            if id == "fmt ", start + 16 <= bytes.count {
                format = (u32(start + 4), u16(start + 2), u16(start + 14), u16(start))
            } else if id == "data" {
                guard let f = format, (f.code == 1 || f.code == 0xFFFE), f.bits == 16, f.channels > 0 else {
                    throw VoiceError(.transcription, "unsupported WAV encoding (need 16-bit PCM)")
                }
                let end = min(bytes.count, start + size)
                let count = max(0, end - start) / 2
                var samples = [Int16](repeating: 0, count: count)
                for i in 0..<count { samples[i] = Int16(bitPattern: UInt16(bytes[start + 2 * i]) | UInt16(bytes[start + 2 * i + 1]) << 8) }
                return Contents(sampleRate: f.rate, channels: f.channels, bitsPerSample: f.bits, samples: samples)
            }
            offset = start + size + (size & 1)
        }
        throw VoiceError(.transcription, "WAV file has no audio data")
    }
}

// MARK: - Energy measures

public struct AudioStats: Equatable, Sendable {
    public var duration: Double
    /// RMS of the loudest 50 ms frame.
    public var peakFrameRMS: Float
    /// Background level: the RMS that 10 % of the 50 ms frames stay below.
    public var noiseFloor: Float
    /// Seconds of frames that stand out from the background (≥ 2.5 × noise floor) and are not just quiet (≥ `minRMS`).
    /// Steady noise — however loud — has none; speech always does.
    public var voicedSeconds: Double

    public static func rms(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }

    public static func measure(samples: [Float], sampleRate: Int, minRMS: Float = 0.003, noiseFactor: Float = 2.5) -> AudioStats {
        guard sampleRate > 0, !samples.isEmpty else { return AudioStats(duration: 0, peakFrameRMS: 0, noiseFloor: 0, voicedSeconds: 0) }
        let frame = max(1, sampleRate / 20)
        var levels: [Float] = []
        var i = 0
        while i < samples.count {
            let end = min(samples.count, i + frame)
            if end - i >= frame / 2 || levels.isEmpty { levels.append(rms(samples[i..<end])) }
            i = end
        }
        let sorted = levels.sorted()
        let floor = sorted[min(sorted.count - 1, sorted.count / 10)]
        let threshold = max(minRMS, floor * noiseFactor)
        let voiced = levels.filter { $0 >= threshold }.count
        return AudioStats(duration: Double(samples.count) / Double(sampleRate), peakFrameRMS: sorted.last ?? 0, noiseFloor: floor,
                          voicedSeconds: Double(voiced) * Double(frame) / Double(sampleRate))
    }
}

/// Energy-based end-of-speech detector. Feed it the RMS of consecutive frames; it reports once when speech was heard
/// and then `trailingSilence` seconds of quiet followed.
public struct EnergyVAD: Sendable {
    public struct Config: Sendable {
        /// A frame counts as speech above this RMS …
        public var speechRMS: Float = 0.012
        /// … and above this multiple of the measured background noise.
        public var noiseFactor: Float = 3
        /// Speech must add up to this long before it counts (ignores clicks and key noise).
        public var minSpeech: Double = 0.2
        /// Quiet time after speech that ends the utterance.
        public var trailingSilence: Double = 1.2
        public init() {}
    }

    public var config: Config
    public private(set) var speechDetected = false
    public private(set) var triggered = false
    /// Seconds of quiet since the last speech frame.
    public private(set) var silenceRun: Double = 0
    /// Background level: follows the quietest recent frames (drops at once, rises slowly).
    public private(set) var noiseFloor: Float = 0
    private var speechRun: Double = 0
    private var frames = 0
    // Loud audio from the very first frame is either steady noise or someone who was already talking at key-down.
    // It cannot be told apart until the level drops; if it drops sharply, what came before was speech.
    private var loudFromStart = false
    private var loudRun: Double = 0
    private var loudLevel: Float = 0

    public init(config: Config = Config()) { self.config = config }

    public var threshold: Float { max(config.speechRMS, noiseFloor * config.noiseFactor) }

    /// Returns true exactly once: on the frame that completes the trailing silence.
    public mutating func process(rms: Float, duration: Double) -> Bool {
        frames += 1
        let isSpeech = frames > 2 && rms >= threshold
        if frames <= 2 {
            noiseFloor = frames == 1 ? rms : min(noiseFloor, rms)
            if frames == 2 { loudFromStart = noiseFloor >= config.speechRMS }
        } else if rms < noiseFloor {
            noiseFloor = rms
        } else {
            noiseFloor = min(rms, max(noiseFloor * 1.02, noiseFloor + 0.00001))
        }

        if isSpeech {
            speechRun += duration
            silenceRun = 0
            if speechRun >= config.minSpeech { speechDetected = true }
        } else {
            silenceRun += duration
            // A blip shorter than minSpeech is forgotten after a short pause; real speech keeps its count across pauses.
            if !speechDetected && silenceRun > 0.3 { speechRun = 0 }
            if loudFromStart {
                if rms * config.noiseFactor <= loudLevel {
                    if loudRun >= config.minSpeech { speechDetected = true; silenceRun = duration }
                    loudFromStart = false
                } else {
                    loudRun += duration
                    loudLevel = max(loudLevel, rms)
                }
            }
        }
        if speechDetected && !triggered && silenceRun >= config.trailingSilence {
            triggered = true
            return true
        }
        return false
    }
}

// MARK: - Recorder

/// Push-to-talk microphone capture: AVAudioEngine → 16 kHz mono PCM16 → WAV file in the temp directory.
///
/// `start()` is the only place a microphone permission prompt can originate.
public final class MicrophoneRecorder: @unchecked Sendable {
    public enum AutoStopReason: String, Sendable { case silence, maxDuration }

    public static let sampleRate = 16000
    /// Samples per level/VAD frame: 50 ms → 20 Hz.
    static let frameSamples = 800

    /// Recording stops being extended after this many seconds; `onAutoStop(.maxDuration)` fires.
    public var maxDuration: Double = 60
    public var vadConfig = EnergyVAD.Config()
    /// Fire `onAutoStop(.silence)` after trailing silence. Off = pure push-to-talk.
    public var autoStopOnSilence = true
    /// Called on the main queue, once per recording, when the utterance ended by itself. The recorder keeps the audio;
    /// call `stop()` to get the file.
    public var onAutoStop: ((AutoStopReason) -> Void)?
    /// Called on the main queue ~20 times per second with the current RMS level.
    public var onLevel: ((Float) -> Void)?

    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private var samples: [Int16] = []
    private var pending: [Float] = []
    private var vad = EnergyVAD()
    private var currentLevel: Float = 0
    private var recording = false
    private var autoStopFired = false

    public init() {}

    /// RMS (0…1) of the most recent 50 ms; 0 while not recording.
    public var level: Float { lock.lock(); defer { lock.unlock() }; return currentLevel }
    public var isRecording: Bool { lock.lock(); defer { lock.unlock() }; return recording }
    /// Seconds captured so far.
    public var duration: Double { lock.lock(); defer { lock.unlock() }; return Double(samples.count) / Double(Self.sampleRate) }
    /// True once the VAD has heard speech in the current recording.
    public var speechDetected: Bool { lock.lock(); defer { lock.unlock() }; return vad.speechDetected }

    /// Maps an RMS level to 0…1 for a meter (−60 dBFS … −10 dBFS).
    public static func meter(_ rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        return max(0, min(1, (20 * log10(rms) + 60) / 50))
    }

    public static func microphoneStatus() -> AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    /// Begins capturing. Asks for microphone access when it was never decided; throws a `VoiceError` when access is
    /// denied or no input device exists.
    public func start() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            let granted = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                AVCaptureDevice.requestAccess(for: .audio) { c.resume(returning: $0) }
            }
            if !granted { throw MicrophoneRecorder.deniedError }
        default: throw MicrophoneRecorder.deniedError
        }
        try startEngine()
    }

    static let deniedError = VoiceError(.microphoneDenied, "Microphone access is off. Enable it in System Settings › Privacy & Security › "
        + "Microphone for SkyClaude (or for Terminal when started from there), then try again.")

    private func startEngine() throws {
        lock.lock()
        if recording { lock.unlock(); return }
        lock.unlock()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw VoiceError(.noInputDevice, "No microphone found. Connect or select an input device in System Settings › Sound.")
        }
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Self.sampleRate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inputFormat, to: target) else {
            throw VoiceError(.recording, "Cannot convert the microphone format (\(inputFormat)) to 16 kHz mono.")
        }
        reset()
        lock.lock()
        self.converter = converter
        recording = true
        lock.unlock()
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(inputFormat.sampleRate / 20), format: inputFormat) { [weak self] buffer, _ in
            self?.convertAndIngest(buffer, target: target)
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            lock.lock(); recording = false; self.converter = nil; lock.unlock()
            throw VoiceError(.recording, "Could not start the microphone: \(error.localizedDescription)")
        }
        lock.lock(); self.engine = engine; lock.unlock()
    }

    private func convertAndIngest(_ buffer: AVAudioPCMBuffer, target: AVAudioFormat) {
        lock.lock(); let converter = self.converter; lock.unlock()
        guard let converter, buffer.frameLength > 0 else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, outStatus in
            if supplied { outStatus.pointee = .noDataNow; return nil }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, out.frameLength > 0, let channel = out.floatChannelData?[0] else { return }
        ingest(Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength))))
    }

    /// Clears captured audio and detector state.
    func reset() {
        lock.lock()
        samples.removeAll(keepingCapacity: true); pending.removeAll(keepingCapacity: true)
        vad = EnergyVAD(config: vadConfig)
        currentLevel = 0; autoStopFired = false
        lock.unlock()
    }

    /// Takes 16 kHz mono samples (from the audio tap; tests call it directly). Appends them to the recording, updates the
    /// level every 50 ms and runs the end-of-speech detector.
    func ingest(_ chunk: [Float]) {
        var levels: [Float] = []
        var reason: AutoStopReason?
        lock.lock()
        let limit = Int(maxDuration * Double(Self.sampleRate))
        let room = max(0, limit - samples.count)
        if room > 0 { samples.append(contentsOf: WAVFile.pcm16(Array(chunk.prefix(room)))) }
        pending.append(contentsOf: chunk)
        var consumed = 0
        while pending.count - consumed >= Self.frameSamples {
            let rms = AudioStats.rms(pending[consumed..<consumed + Self.frameSamples])
            consumed += Self.frameSamples
            currentLevel = rms
            levels.append(rms)
            if vad.process(rms: rms, duration: Double(Self.frameSamples) / Double(Self.sampleRate)), autoStopOnSilence, !autoStopFired {
                autoStopFired = true; reason = .silence
            }
        }
        if consumed > 0 { pending.removeFirst(consumed) }
        if samples.count >= limit && !autoStopFired { autoStopFired = true; reason = .maxDuration }
        let levelCallback = onLevel, stopCallback = onAutoStop
        lock.unlock()
        if let levelCallback, !levels.isEmpty { DispatchQueue.main.async { levels.forEach(levelCallback) } }
        if let reason, let stopCallback { DispatchQueue.main.async { stopCallback(reason) } }
    }

    private func stopEngine() {
        lock.lock()
        let engine = self.engine
        self.engine = nil; converter = nil; recording = false; currentLevel = 0
        lock.unlock()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
    }

    /// The audio captured so far as 16 kHz mono PCM16.
    func capturedSamples() -> [Int16] { lock.lock(); defer { lock.unlock() }; return samples }

    /// Ends capturing and returns the recording as a WAV file in the temp directory (the caller deletes it).
    @discardableResult
    public func stop() throws -> URL {
        stopEngine()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("skyclaude-voice-\(UUID().uuidString).wav")
        do { try WAVFile.write(pcm16: capturedSamples(), sampleRate: Self.sampleRate, to: url) } catch {
            throw VoiceError(.recording, "Could not save the recording: \(error.localizedDescription)")
        }
        return url
    }

    /// Ends capturing and discards the audio.
    public func cancel() {
        stopEngine()
        reset()
    }
}
