import Foundation
import SkyCore

// Local voice input: push-to-talk recording (VoiceAudio.swift) → whisper.cpp (this file) → text.
// whisper.cpp runs as a subprocess, so the only permission the feature ever needs is Microphone.

// MARK: - Errors, config, result

public struct VoiceError: Error, LocalizedError, CustomStringConvertible, Equatable, Sendable {
    public enum Kind: String, Sendable { case unavailable, microphoneDenied, noInputDevice, recording, transcription, cancelled }
    public let kind: Kind
    public let message: String
    public init(_ kind: Kind, _ message: String) { self.kind = kind; self.message = message }
    public var description: String { message }
    public var errorDescription: String? { message }
}

public struct Transcript: Equatable, Sendable {
    /// Cleaned text; empty when the recording held no speech.
    public var text: String
    /// ISO code of the spoken language ("de", "en", …); empty when nothing was recognised.
    public var language: String
    /// Wall time of the transcription call.
    public var seconds: Double
    /// Length of the recording.
    public var audioSeconds: Double
    /// "server" (warm whisper-server), "cli" (one whisper-cli run) or "none" (silence, whisper not run).
    public var backend: String

    public init(text: String, language: String, seconds: Double, audioSeconds: Double = 0, backend: String = "none") {
        self.text = text; self.language = language; self.seconds = seconds; self.audioSeconds = audioSeconds; self.backend = backend
    }
}

public struct VoiceConfig: Sendable {
    /// Default model file, chosen by measurement (docs/voice.md).
    public static let defaultModelName = "ggml-large-v3-turbo-q5_0.bin"

    /// `~/Library/Application Support/SkyClaude/models`
    public static var modelsDirectory: URL { IPCPaths.supportDirectory.appendingPathComponent("models", isDirectory: true) }

    /// Small model used only to tell the language in "auto" mode (one 65 ms encoder pass instead of a second pass of the
    /// main model, which costs over a second for large-v3-turbo).
    public static let languageModelName = "ggml-base.bin"

    /// Absolute path of the ggml model file.
    public var modelPath: String
    /// Model for language identification in "auto" mode; nil or missing file = the main model detects the language
    /// itself (one more encoder pass).
    public var languageModelPath: String?
    /// Below this confidence the small model's verdict is ignored and the main model decides.
    public var languageConfidence = 0.8
    /// "auto", "de" or "en" (any whisper language code works). "auto" costs one extra encoder pass.
    public var language: String
    /// Explicit whisper-cli binary (or a directory holding the whisper binaries); nil = SKYCLAUDE_WHISPER_PATH, PATH, Homebrew.
    public var whisperPath: String?
    /// Keep a whisper-server child warm (model stays loaded) instead of starting whisper-cli per utterance.
    public var useServer = true
    /// The warm server is stopped after this many idle seconds to give its memory back; 0 = never.
    public var serverIdleSeconds: Double = 600
    public var threads = 4
    /// Beam width; 1 = greedy.
    public var beamSize = 5
    /// Encode only as much audio context as the recording needs (plus a margin) instead of whisper's fixed 30 s.
    /// Faster, but large-v3-turbo then repeats sentences (docs/voice.md), so it is off by default.
    public var shortAudioContext = false
    /// Optional vocabulary hint handed to the decoder (app names, jargon).
    public var prompt: String?
    /// Languages the user speaks, for "auto": a recording detected as anything else is transcribed again in the first
    /// of these that matches the system language (whisper's detector strays on short or noisy clips).
    public var expectedLanguages = ["de", "en"]
    /// Frames quieter than this RMS never count as speech.
    public var silenceRMS: Float = 0.003
    /// A recording with less speech-like audio than this (frames standing out from the background) is answered with
    /// empty text without running whisper, which invents words for silence, hiss and clicks.
    public var minVoicedSeconds = 0.15
    public var timeoutSeconds: Double = 60
    public var environment: [String: String]

    /// Model and language come from `SKYCLAUDE_WHISPER_MODEL` (a path, or a file name in the models directory) and
    /// `SKYCLAUDE_VOICE_LANG` unless given.
    public init(modelPath: String? = nil, language: String? = nil, whisperPath: String? = nil,
                environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.environment = environment
        self.whisperPath = whisperPath
        self.modelPath = VoiceConfig.resolveModel(modelPath ?? environment["SKYCLAUDE_WHISPER_MODEL"])
        self.languageModelPath = VoiceConfig.resolveModel(VoiceConfig.languageModelName)
        let lang = (language ?? environment["SKYCLAUDE_VOICE_LANG"] ?? "auto").lowercased()
        self.language = lang.isEmpty ? "auto" : lang
    }

    /// A bare file name (or nil) is looked up in the models directory; "~" is expanded.
    public static func resolveModel(_ nameOrPath: String?, modelsDirectory: URL = VoiceConfig.modelsDirectory) -> String {
        guard let value = nameOrPath, !value.isEmpty else { return modelsDirectory.appendingPathComponent(defaultModelName).path }
        if value.contains("/") { return (value as NSString).expandingTildeInPath }
        return modelsDirectory.appendingPathComponent(value).path
    }

    public var cliPath: String? { resolveBinary("whisper-cli") }
    public var serverPath: String? { resolveBinary("whisper-server") }

    public func resolveBinary(_ name: String) -> String? {
        VoiceConfig.resolveBinary(name, override: whisperPath ?? environment["SKYCLAUDE_WHISPER_PATH"], pathVariable: environment["PATH"])
    }

    /// Resolution order: the override (a binary — siblings are found next to it — or a directory), then `PATH`,
    /// then the Homebrew prefixes. A GUI app does not inherit the shell PATH, hence the fixed directories.
    public static func resolveBinary(_ name: String, override: String?, pathVariable: String?,
                                     fallbackDirectories: [String] = ["/opt/homebrew/bin", "/usr/local/bin"],
                                     isExecutable: (String) -> Bool = VoiceConfig.isExecutableFile) -> String? {
        var candidates: [String] = []
        if let raw = override, !raw.isEmpty {
            let o = (raw as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: o, isDirectory: &isDir), isDir.boolValue {
                candidates.append((o as NSString).appendingPathComponent(name))
            } else if (o as NSString).lastPathComponent == name {
                candidates.append(o)
            } else {
                candidates.append(((o as NSString).deletingLastPathComponent as NSString).appendingPathComponent(name))
            }
        }
        let pathDirs = (pathVariable ?? "").split(separator: ":").map(String.init).filter { !$0.isEmpty }
        for dir in pathDirs + fallbackDirectories { candidates.append((dir as NSString).appendingPathComponent(name)) }
        return candidates.first(where: isExecutable)
    }

    public static func isExecutableFile(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }
}

// MARK: - Transcript cleaning

public enum TranscriptCleaner {
    /// Sentences whisper invents on silence or noise (subtitle credits from its training data).
    static let hallucinatedSentence: [NSRegularExpression] = [
        #"^untertitel(ung)?\b.*\b(amara|zdf|ard|wdr|ndr|swr|funk|community|auftrag|geiges)\b.*$"#,
        #"^untertitel(ung)? (der|des|von|im|aufgrund)\b.*$"#,
        #"^.*\bamara\.?org\b.*$"#,
        #"^(subtitles?|captions?|transcription|transcribed) (by|from)\b.*$"#,
        #"^(copyright|©).*$"#,
        #"^(swr|wdr|ndr|zdf|ard)( \d{4})?$"#,
        #"^(vielen dank|danke)( euch)? (fürs|für das|für's|für s) (zuschauen|zuhören|einschalten).*$"#,
        #"^(bis zum nächsten mal|das wars für heute|bis bald|tschüss und bis zum nächsten mal)$"#,
        #"^(thanks|thank you)( so much| very much)? for (watching|listening).*$"#,
        #"^(please )?(dont forget to )?(like and )?subscribe( to (my|our|the) channel.*)?$"#,
        #"^(see you (next time|in the next video)|ill see you (next time|in the next video))$"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    /// Fillers whisper emits for a click or a breath. Dropped only when they are the whole text and the recording
    /// held almost no voiced audio.
    static let weakFillers: Set<String> = ["you", "thank you", "thanks", "bye", "bye bye", "danke", "tschüss", "so", "okay", "ok", "oh",
                                           "hm", "hmm", "mhm", "äh", "ähm", "uh", "um", "ja", "the", "i"]

    private static let annotation = try! NSRegularExpression(pattern: #"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*|<\|[^|]*\|>|[♪♫🎵🎶][^♪♫🎵🎶]*[♪♫🎵🎶]|[♪♫🎵🎶]+"#)
    private static let whitespace = try! NSRegularExpression(pattern: #"\s+"#)

    /// Lowercased, punctuation removed, single spaces: the form the hallucination patterns match against.
    static func normalized(_ s: String) -> String {
        let lowered = s.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        let kept = lowered.unicodeScalars.map { scalar -> Character in
            (CharacterSet.alphanumerics.contains(scalar) || scalar == ".") ? Character(scalar) : " "
        }
        var out = String(kept).replacingOccurrences(of: ".", with: " ")
        // keep "amara.org" recognisable
        if lowered.contains("amara.org") { out = out.replacingOccurrences(of: "amara org", with: "amara.org") }
        return out.split(separator: " ").joined(separator: " ")
    }

    private static func matches(_ regexes: [NSRegularExpression], _ s: String) -> Bool {
        let range = NSRange(s.startIndex..., in: s)
        return regexes.contains { $0.firstMatch(in: s, range: range) != nil }
    }

    /// Splits after ".", "!" or "?" followed by a space; numbers such as "3.5" stay whole.
    static func sentences(_ s: String) -> [String] {
        var parts: [String] = []
        var current = ""
        let chars = Array(s)
        for (i, c) in chars.enumerated() {
            current.append(c)
            if ".!?…".contains(c), i + 1 < chars.count, chars[i + 1] == " " {
                parts.append(current.trimmingCharacters(in: .whitespaces)); current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { parts.append(rest) }
        return parts
    }

    /// Removes whisper artefacts: "[BLANK_AUDIO]", "(Musik)", "*lacht*", music notes, special tokens, invented subtitle
    /// credits, surrounding whitespace. Returns "" when nothing that was actually said remains.
    /// - Parameter voicedSeconds: voiced audio in the recording, when known; lets lone fillers ("you", "Danke") be
    ///   dropped for recordings that held next to no speech.
    public static func clean(_ raw: String, voicedSeconds: Double? = nil) -> String {
        var s = raw.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        s = annotation.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
        s = whitespace.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
        s = s.trimmingCharacters(in: .whitespaces)
        let kept = sentences(s).filter { sentence in
            let n = normalized(sentence)
            return !n.isEmpty && !matches(hallucinatedSentence, n)
        }
        s = kept.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -–—"))
        let n = normalized(s)
        if n.isEmpty { return "" }
        if let voiced = voicedSeconds, voiced < 0.25, weakFillers.contains(n) { return "" }
        return s
    }
}

// MARK: - Transcriber

/// Speech-to-text with whisper.cpp. A warm `whisper-server` child (model loaded once, unix socket, no TCP port) answers
/// when it is running; otherwise each call runs `whisper-cli`.
public final class WhisperTranscriber: @unchecked Sendable {
    public let config: VoiceConfig
    private let lock = NSLock()
    private var server: WhisperServer?
    private var serverStart: Task<WhisperServer?, Never>?
    private var idleTimer: DispatchWorkItem?
    private var lastServerError: String?

    public init(config: VoiceConfig = VoiceConfig()) { self.config = config }
    deinit { shutdown() }

    public func isAvailable() -> (ok: Bool, reason: String) {
        guard config.cliPath != nil || config.serverPath != nil else {
            return (false, "whisper.cpp is not installed (run scripts/setup-voice.sh, or `brew install whisper-cpp`; "
                    + "looked in SKYCLAUDE_WHISPER_PATH, PATH, /opt/homebrew/bin)")
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: config.modelPath)
        guard let size = (attrs?[.size] as? NSNumber)?.int64Value else {
            return (false, "speech model not found at \(config.modelPath) (run scripts/setup-voice.sh)")
        }
        guard size > 1_000_000 else { return (false, "speech model at \(config.modelPath) is incomplete (\(size) bytes)") }
        return (true, "ready")
    }

    /// True while a warm server is loaded.
    public var isWarm: Bool { lock.lock(); defer { lock.unlock() }; return server?.isRunning == true }

    /// Starts the warm server in the background (no-op when it is up, starting, or disabled). Safe to call on every
    /// key-down: the model then loads while the user is still speaking.
    public func prewarm() { _ = startServerIfNeeded() }

    /// Waits until the warm server is ready. Returns false when it could not be started (the CLI is used then).
    @discardableResult
    public func prewarmAndWait() async -> Bool {
        guard let task = startServerIfNeeded() else { return isWarm }
        return await task.value != nil
    }

    /// Stops the warm server.
    public func shutdown() {
        lock.lock()
        let s = server; server = nil
        let pending = serverStart; serverStart = nil
        idleTimer?.cancel(); idleTimer = nil
        lock.unlock()
        s?.stop()
        if let pending { Task { await pending.value?.stop() } }
    }

    private func startServerIfNeeded() -> Task<WhisperServer?, Never>? {
        lock.lock(); defer { lock.unlock() }
        guard config.useServer, let binary = config.serverPath, isAvailable().ok else { return nil }
        if server?.isRunning == true { return nil }
        server = nil
        if let pending = serverStart { return pending }
        let config = self.config
        let task = Task.detached(priority: .userInitiated) { [weak self] () -> WhisperServer? in
            let started: WhisperServer?
            do {
                started = try await WhisperServer.launch(binary: binary, config: config)
            } catch {
                started = nil
                self?.setServerError("\(error)")
            }
            guard let self else { started?.stop(); return nil }
            let stillWanted = self.lock.withLock { () -> Bool in
                let wanted = self.serverStart != nil
                if wanted { self.server = started }
                self.serverStart = nil
                return wanted
            }
            if !stillWanted { started?.stop(); return nil }
            self.touchIdleTimer()
            return started
        }
        serverStart = task
        return task
    }

    private func setServerError(_ s: String) { lock.lock(); lastServerError = s; lock.unlock() }
    /// Why the warm server is not in use, if it failed.
    public var serverError: String? { lock.lock(); defer { lock.unlock() }; return lastServerError }

    private func touchIdleTimer() {
        guard config.serverIdleSeconds > 0 else { return }
        let item = DispatchWorkItem { [weak self] in self?.shutdown() }
        lock.lock()
        idleTimer?.cancel(); idleTimer = item
        lock.unlock()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + config.serverIdleSeconds, execute: item)
    }

    private func readyServer() async -> WhisperServer? {
        let (running, pending) = lock.withLock { (server?.isRunning == true ? server : nil, serverStart) }
        if let running { return running }
        if let pending { return await pending.value }
        return nil
    }

    /// Transcribes a WAV file. Silence yields a transcript with empty text rather than an error.
    /// `language` overrides the configured language for this call (e.g. the language of the question being
    /// answered: no detection pass, and a short "Ja" is not taken for English).
    public func transcribe(wavURL: URL, language override: String? = nil) async throws -> Transcript {
        let t0 = ProcessInfo.processInfo.systemUptime
        func elapsed() -> Double { ProcessInfo.processInfo.systemUptime - t0 }
        let availability = isAvailable()
        guard availability.ok else { throw VoiceError(.unavailable, availability.reason) }
        guard FileManager.default.fileExists(atPath: wavURL.path) else {
            throw VoiceError(.transcription, "audio file not found: \(wavURL.path)")
        }

        // Gate on energy first: whisper invents text for silent input.
        let stats = (try? WAVFile.read(wavURL)).map { AudioStats.measure(samples: $0.mono, sampleRate: $0.sampleRate, minRMS: config.silenceRMS) }
        if let stats, stats.voicedSeconds < config.minVoicedSeconds {
            return Transcript(text: "", language: "", seconds: elapsed(), audioSeconds: stats.duration, backend: "none")
        }
        let audioContext = config.shortAudioContext ? stats.map { WhisperTranscriber.audioContext(forSeconds: $0.duration) } : nil

        let configured = override ?? config.language
        var language = configured
        if language == "auto", let detected = await detectLanguage(wavURL: wavURL),
           detected.probability >= config.languageConfidence,
           config.expectedLanguages.isEmpty || config.expectedLanguages.contains(detected.language) {
            language = detected.language
        }
        var (raw, backend) = try await infer(wavURL: wavURL, language: language, audioContext: audioContext)
        if configured == "auto", !config.expectedLanguages.isEmpty, !config.expectedLanguages.contains(raw.language),
           !TranscriptCleaner.normalized(raw.text).isEmpty {
            (raw, backend) = try await infer(wavURL: wavURL, language: WhisperTranscriber.fallbackLanguage(config.expectedLanguages),
                                             audioContext: audioContext)
        }
        let text = TranscriptCleaner.clean(raw.text, voicedSeconds: stats?.voicedSeconds)
        return Transcript(text: text, language: text.isEmpty ? "" : raw.language, seconds: elapsed(),
                          audioSeconds: stats?.duration ?? 0, backend: backend)
    }

    /// Language identification with the small model (`whisper-cli --detect-language`, ~0.2 s). nil when the model or
    /// binary is missing, when it is the main model anyway, or when detection fails.
    func detectLanguage(wavURL: URL) async -> (language: String, probability: Double)? {
        guard let model = config.languageModelPath, model != config.modelPath, let cli = config.cliPath,
              FileManager.default.fileExists(atPath: model) else { return nil }
        guard let result = try? await Subprocess.run(cli, ["-m", model, "-l", "auto", "-dl", "-t", String(config.threads), "-f", wavURL.path],
                                                     timeout: 10), result.status == 0 else { return nil }
        return WhisperCLI.parseDetectedLanguage(result.stderr + "\n" + result.stdout)
    }

    /// The expected language that matches the system's preferred languages best; the first one otherwise.
    static func fallbackLanguage(_ expected: [String], preferred: [String] = Locale.preferredLanguages) -> String {
        for p in preferred {
            if let hit = expected.first(where: { p.lowercased().hasPrefix($0) }) { return hit }
        }
        return expected.first ?? "en"
    }

    private func infer(wavURL: URL, language: String, audioContext: Int?) async throws -> (raw: (text: String, language: String), backend: String) {
        if config.useServer, let server = await readyServer() {
            do {
                let raw = try await server.infer(wavURL: wavURL, language: language, audioContext: audioContext)
                touchIdleTimer()
                return (raw, "server")
            } catch {
                setServerError("\(error)")   // fall through to the CLI
                if !server.isRunning { lock.withLock { if self.server === server { self.server = nil } } }
            }
        }
        guard let cli = config.cliPath else {
            throw VoiceError(.unavailable, "whisper-cli not found and the warm server failed: \(serverError ?? "unknown error")")
        }
        return (try await WhisperCLI.run(binary: cli, config: config, language: language, wavURL: wavURL, audioContext: audioContext), "cli")
    }

    /// Encoder positions for a recording: whisper uses 1500 for its fixed 30 s window (50 per second). Short commands
    /// need a fraction of that; the margin keeps accuracy (measured in docs/voice.md).
    static func audioContext(forSeconds seconds: Double) -> Int {
        let needed = Int((seconds * 50).rounded(.up)) + 128
        let rounded = ((needed + 63) / 64) * 64
        return min(1500, max(384, rounded))
    }

    static let languageCodes: [String: String] = [
        "german": "de", "english": "en", "french": "fr", "spanish": "es", "italian": "it", "dutch": "nl", "portuguese": "pt",
        "polish": "pl", "turkish": "tr", "russian": "ru", "swedish": "sv", "danish": "da", "norwegian": "no", "japanese": "ja",
        "chinese": "zh", "korean": "ko", "luxembourgish": "lb", "nynorsk": "nn", "afrikaans": "af", "yiddish": "yi",
    ]
    static func languageCode(_ name: String) -> String {
        let n = name.lowercased().trimmingCharacters(in: .whitespaces)
        return languageCodes[n] ?? n
    }
}

// MARK: - whisper-cli (one process per utterance)

enum WhisperCLI {
    static func arguments(config: VoiceConfig, language: String, wavPath: String, outputBase: String, audioContext: Int?) -> [String] {
        var a = ["-m", config.modelPath, "-l", language, "-t", String(config.threads), "-np", "-nt",
                 "-bs", String(max(1, config.beamSize)), "-bo", String(max(1, config.beamSize)), "-sns",
                 "-oj", "-of", outputBase]
        if let ctx = audioContext, ctx < 1500 { a += ["-ac", String(ctx)] }
        if let p = config.prompt, !p.isEmpty { a += ["--prompt", p] }
        return a + ["-f", wavPath]
    }

    static func run(binary: String, config: VoiceConfig, language: String, wavURL: URL, audioContext: Int?) async throws -> (text: String, language: String) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("skyclaude-whisper-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: base + ".json") }
        let result = try await Subprocess.run(binary, arguments(config: config, language: language, wavPath: wavURL.path, outputBase: base, audioContext: audioContext),
                                              timeout: config.timeoutSeconds)
        guard result.status == 0 else {
            let tail = result.stderr.split(separator: "\n").suffix(3).joined(separator: " | ")
            throw VoiceError(.transcription, "whisper-cli failed (exit \(result.status)): \(tail)")
        }
        if let data = FileManager.default.contents(atPath: base + ".json"), let parsed = parse(json: data) { return parsed }
        return (result.stdout, language == "auto" ? "" : language)
    }

    /// "whisper_full_with_state: auto-detected language: de (p = 0.997690)"
    static func parseDetectedLanguage(_ output: String) -> (language: String, probability: Double)? {
        guard let regex = try? NSRegularExpression(pattern: #"auto-detected language: ([a-z]{2,3}) \(p = ([0-9.]+)\)"#),
              let m = regex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
              let l = Range(m.range(at: 1), in: output), let p = Range(m.range(at: 2), in: output),
              let probability = Double(output[p]) else { return nil }
        return (String(output[l]), probability)
    }

    /// `{"result":{"language":"de"},"transcription":[{"text":" …"}]}`
    static func parse(json data: Data) -> (text: String, language: String)? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let segments = o["transcription"] as? [[String: Any]] else { return nil }
        let text = segments.compactMap { $0["text"] as? String }.joined()
        let language = ((o["result"] as? [String: Any])?["language"] as? String) ?? ""
        return (text, WhisperTranscriber.languageCode(language))
    }
}

// MARK: - whisper-server (warm model)

/// One `whisper-server` child listening on a unix socket in a private temp directory. A small `sh` wrapper holds a pipe
/// from us and kills the server when the pipe closes, so the server never outlives this process — even after a crash.
final class WhisperServer: @unchecked Sendable {
    let socketPath: String
    private let process: Process
    private let lifeline: Pipe
    private let directory: URL
    private let config: VoiceConfig

    private init(socketPath: String, process: Process, lifeline: Pipe, directory: URL, config: VoiceConfig) {
        self.socketPath = socketPath; self.process = process; self.lifeline = lifeline; self.directory = directory; self.config = config
    }

    var isRunning: Bool { process.isRunning }

    static func launch(binary: String, config: VoiceConfig) async throws -> WhisperServer {
        removeStaleDirectories()
        // sun_path holds 104 bytes; /tmp keeps the path short whatever the user name is.
        let dir = URL(fileURLWithPath: "/tmp/skyclaude-whisper-\(getuid())-\(getpid())-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let socket = dir.appendingPathComponent("w.sock").path
        // -nlp: otherwise every request pays one more full encoder pass just to list language probabilities.
        var serverArgs = ["-m", config.modelPath, "-l", config.language, "-t", String(config.threads), "--host", socket, "-sns", "-nlp"]
        if let p = config.prompt, !p.isEmpty { serverArgs += ["--prompt", p] }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // $0 = server binary, "$@" = its arguments. `read` returns when our end of the pipe closes (we stop or die).
        process.arguments = ["-c", #""$0" "$@" </dev/null >/dev/null 2>&1 & c=$!; stop() { kill $c 2>/dev/null; sleep 0.3; kill -9 $c 2>/dev/null; }; trap 'stop; exit 0' TERM INT HUP; read _; stop; wait $c 2>/dev/null"#,
                             binary] + serverArgs
        let lifeline = Pipe()
        process.standardInput = lifeline
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.currentDirectoryURL = dir
        do { try process.run() } catch {
            try? FileManager.default.removeItem(at: dir)
            throw VoiceError(.unavailable, "could not start whisper-server: \(error.localizedDescription)")
        }
        let server = WhisperServer(socketPath: socket, process: process, lifeline: lifeline, directory: dir, config: config)

        // The server binds the socket after the model is loaded. The very first start after installing compiles
        // Metal kernels (several seconds), hence the generous limit.
        let deadline = ProcessInfo.processInfo.systemUptime + 90
        while !UnixHTTP.canConnect(socketPath: socket) {
            if !process.isRunning || ProcessInfo.processInfo.systemUptime > deadline {
                server.stop()
                throw VoiceError(.unavailable, "whisper-server did not come up (model \(config.modelPath))")
            }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        // First inference allocates the compute buffers; do it now with half a second of faint noise.
        let warm = dir.appendingPathComponent("warm.wav")
        var seed: UInt32 = 12345
        let noise = (0..<8000).map { _ -> Float in seed = seed &* 1664525 &+ 1013904223; return (Float(seed >> 16) / 65535 - 0.5) * 0.002 }
        if (try? WAVFile.write(samples: noise, sampleRate: 16000, to: warm)) != nil {
            _ = try? await server.infer(wavURL: warm, language: config.language, audioContext: nil, beamSize: 1)
            try? FileManager.default.removeItem(at: warm)
        }
        return server
    }

    /// Socket directories of earlier processes that were killed before they could clean up.
    static func removeStaleDirectories() {
        let prefix = "skyclaude-whisper-\(getuid())-"
        for name in (try? FileManager.default.contentsOfDirectory(atPath: "/tmp")) ?? [] where name.hasPrefix(prefix) {
            let parts = name.dropFirst(prefix.count).split(separator: "-")
            guard parts.count == 2, let pid = Int32(parts[0]), pid != getpid(), kill(pid, 0) != 0, errno == ESRCH else { continue }
            try? FileManager.default.removeItem(atPath: "/tmp/" + name)
        }
    }

    func stop() {
        try? lifeline.fileHandleForWriting.close()   // wrapper's `read` returns → it kills the server
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: directory)
    }

    func infer(wavURL: URL, language: String, audioContext: Int?, beamSize: Int? = nil) async throws -> (text: String, language: String) {
        let audio = try Data(contentsOf: wavURL)
        let beam = max(1, beamSize ?? config.beamSize)
        var fields: [(String, String)] = [
            ("response_format", "verbose_json"), ("language", language), ("temperature", "0.0"), ("temperature_inc", "0.2"),
            ("beam_size", String(beam)), ("best_of", String(beam)), ("no_timestamps", "true"),
        ]
        if let ctx = audioContext, ctx < 1500 { fields.append(("audio_ctx", String(ctx))) }
        if let p = config.prompt, !p.isEmpty { fields.append(("prompt", p)) }
        let boundary = "skyclaude-\(UUID().uuidString)"
        var body = Data()
        for (name, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(audio)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        let socketPath = self.socketPath
        let timeout = config.timeoutSeconds
        let response: (status: Int, body: Data) = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try UnixHTTP.post(socketPath: socketPath, path: "/inference",
                                                                     contentType: "multipart/form-data; boundary=\(boundary)",
                                                                     body: body, timeout: timeout))
                } catch { continuation.resume(throwing: error) }
            }
        }
        guard response.status == 200, let parsed = WhisperServer.parse(json: response.body) else {
            let snippet = String(data: response.body.prefix(200), encoding: .utf8) ?? ""
            throw VoiceError(.transcription, "whisper-server answered \(response.status): \(snippet)")
        }
        return parsed
    }

    /// `{"language":"german","text":" …"}`; an `{"error": …}` body is a failure.
    static func parse(json data: Data) -> (text: String, language: String)? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], o["error"] == nil,
              let text = o["text"] as? String else { return nil }
        let language = (o["detected_language"] as? String) ?? (o["language"] as? String) ?? ""
        return (text, WhisperTranscriber.languageCode(language))
    }
}

// MARK: - Plumbing

/// Minimal HTTP/1.1 client over a unix domain socket (URLSession cannot reach one).
enum UnixHTTP {
    private static func connectSocket(_ path: String, timeout: Double) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw VoiceError(.transcription, "socket() failed") }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else { close(fd); throw VoiceError(.transcription, "socket path too long") }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let result = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard result == 0 else { close(fd); throw VoiceError(.transcription, "cannot connect to whisper-server") }
        return fd
    }

    static func canConnect(socketPath: String) -> Bool {
        guard let fd = try? connectSocket(socketPath, timeout: 2) else { return false }
        close(fd)
        return true
    }

    static func post(socketPath: String, path: String, contentType: String, body: Data, timeout: Double) throws -> (status: Int, body: Data) {
        let fd = try connectSocket(socketPath, timeout: timeout)
        defer { close(fd) }
        var request = Data("POST \(path) HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\n\r\n".utf8)
        request.append(body)
        try request.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var sent = 0
            while sent < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + sent, raw.count - sent)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw VoiceError(.transcription, "sending audio to whisper-server failed") }
                sent += n
            }
        }
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 16384)
        while true {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n < 0 && errno == EINTR { continue }
            if n < 0 { throw VoiceError(.transcription, "whisper-server did not answer in time") }
            if n == 0 { break }
            response.append(buffer, count: n)
            if let parsed = parse(response), parsed.complete { return (parsed.status, parsed.body) }
        }
        guard let parsed = parse(response) else { throw VoiceError(.transcription, "malformed answer from whisper-server") }
        return (parsed.status, parsed.body)
    }

    /// Splits a raw response; `complete` is true once Content-Length bytes of body have arrived.
    static func parse(_ data: Data) -> (status: Int, body: Data, complete: Bool)? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: data[data.startIndex..<split.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let statusParts = lines[0].split(separator: " ")
        guard statusParts.count >= 2, let status = Int(statusParts[1]) else { return nil }
        let body = Data(data[split.upperBound...])
        var length: Int?
        for line in lines.dropFirst() {
            let kv = line.split(separator: ":", maxSplits: 1)
            if kv.count == 2, kv[0].lowercased() == "content-length" { length = Int(kv[1].trimmingCharacters(in: .whitespaces)) }
        }
        if let length { return (status, Data(body.prefix(length)), body.count >= length) }
        return (status, body, false)
    }
}

enum Subprocess {
    struct Result { var status: Int32; var stdout: String; var stderr: String }

    static func run(_ binary: String, _ arguments: [String], timeout: Double) async throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = errPipe
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { try process.run() } catch {
                    continuation.resume(throwing: VoiceError(.unavailable, "could not run \(binary): \(error.localizedDescription)"))
                    return
                }
                let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
                var errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async { errData = errPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                process.waitUntilExit()
                killer.cancel()
                continuation.resume(returning: Result(status: process.terminationStatus,
                                                      stdout: String(data: outData, encoding: .utf8) ?? "",
                                                      stderr: String(data: errData, encoding: .utf8) ?? ""))
            }
        }
    }
}
