import Foundation

/// Splits a byte stream into newline-terminated lines. Handles lines that arrive in many chunks
/// (a single stream-json line can be megabytes) without rescanning bytes it has already searched.
struct LineSplitter {
    private var buffer = Data()
    private var scanned = 0 // leading bytes of `buffer` known to contain no newline

    var pendingByteCount: Int { buffer.count }

    /// Returns the complete lines (without the newline) made available by `chunk`.
    mutating func append(_ chunk: Data) -> [Data] {
        guard !chunk.isEmpty else { return [] }
        buffer.append(chunk)
        var lines: [Data] = []
        var lineStart = 0
        var searchFrom = scanned
        while let newline = buffer[searchFrom...].firstIndex(of: 0x0A) {
            lines.append(buffer.subdata(in: lineStart..<newline))
            lineStart = newline + 1
            searchFrom = lineStart
        }
        if lineStart > 0 { buffer = buffer.subdata(in: lineStart..<buffer.count) } // rebased to index 0
        scanned = buffer.count
        return lines
    }
}

/// A persistent conversation with Claude through the user's signed-in `claude` CLI
/// (`claude -p` with stream-json in both directions). One instance == one process == one conversation.
/// We never read credentials or call the API ourselves.
///
/// Observed CLI behaviour this class relies on (v2.1.354):
/// - Nothing is printed until the first user line; `system/init` is emitted at the start of *every* turn.
///   `start()` therefore only launches the process (which is what makes the first turn fast).
/// - Every user line is answered by exactly one `result` line.
///
/// Interrupting a turn: when the consumer cancels or drops the stream mid-turn we write
/// `{"type":"control_request","request_id":…,"request":{"subtype":"interrupt"}}` to stdin.
/// Measured: the CLI acknowledges with a `control_response` and closes the turn with a
/// `result` (`is_error`, `terminal_reason: "aborted_streaming"`) within ~10 ms, whether the interrupt
/// lands before the first token or mid-stream, and the session stays usable with its context intact
/// (the history then contains the user message plus "[Request interrupted by user]"). That is far
/// cheaper than relaunching (~0.3 s extra on the next turn and the prompt cache is kept), so the
/// control message is the chosen mechanism. A `send` issued while the interrupted turn is still being
/// closed waits for that `result` instead of failing. Fallback: if no `result` arrives within
/// `interruptGraceSeconds`, the process is killed and all later `send` calls throw
/// `BrainError("session interrupted")` so the caller creates a new session.
public final class ClaudeSession: Brain, @unchecked Sendable {
    public typealias Info = (model: String, apiKeySource: String)
    private typealias Continuation = AsyncThrowingStream<BrainEvent, Error>.Continuation

    private enum Turn {
        case idle
        case active(id: UUID, continuation: Continuation)
        case draining(id: UUID) // interrupted by the consumer; waiting for the CLI's `result`
    }

    private struct PendingTurn {
        var id: UUID
        var message: BrainMessage
        var continuation: Continuation
    }

    private let config: BrainConfig
    /// Serial queue that owns all mutable state below.
    private let queue = DispatchQueue(label: "skyclaude.brain.state")
    /// Serial queue for stdin writes, so a large image never blocks state handling.
    private let writeQueue = DispatchQueue(label: "skyclaude.brain.stdin")

    private var process: Process?
    private var stdinHandle: FileHandle?
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?
    private var splitter = LineSplitter()
    private var parser = ClaudeStreamParser()
    private var stderrTail = Data()
    private var turn: Turn = .idle
    private var queued: PendingTurn?
    private var fatal: BrainError?
    private var exited = false
    private var stdoutClosed = false
    private var stderrClosed = false
    private var finalized = false
    private var exitDescription = ""
    private var shutdownWaiters: [CheckedContinuation<Void, Never>] = []
    private var _info: Info?
    private var _imagesSent = 0
    private var _pid: Int32?

    /// How long to wait for the CLI to close an interrupted turn before killing the process.
    var interruptGraceSeconds: Double = 5
    static let stderrTailLimit = 4096

    public init(config: BrainConfig) {
        self.config = config
    }

    deinit {
        stdoutHandle?.readabilityHandler = nil
        stderrHandle?.readabilityHandler = nil
        let released = BrainError("session released")
        if case .active(_, let continuation) = turn { continuation.finish(throwing: released) }
        queued?.continuation.finish(throwing: released)
        guard let process, process.isRunning else { return }
        let stdin = stdinHandle
        writeQueue.async { try? stdin?.close() }
        process.terminate()
        DispatchQueue.global().async {
            let deadline = Date().addingTimeInterval(1)
            while process.isRunning && Date() < deadline { usleep(20_000) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit() // reaps the child
        }
    }

    // MARK: - Live children

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var liveChildren: [Process] = []

    private static func register(_ process: Process) {
        registryLock.lock()
        liveChildren.removeAll { !$0.isRunning }
        liveChildren.append(process)
        registryLock.unlock()
    }

    /// Synchronously ends every `claude` child of this process (SIGTERM, SIGKILL after `grace` seconds). For the
    /// way out of the app, where no async shutdown gets to run.
    public static func terminateAll(grace: Double = 0.5) {
        registryLock.lock()
        let children = liveChildren.filter(\.isRunning)
        liveChildren.removeAll()
        registryLock.unlock()
        guard !children.isEmpty else { return }
        children.forEach { kill($0.processIdentifier, SIGTERM) }
        let deadline = Date().addingTimeInterval(grace)
        while Date() < deadline, children.contains(where: \.isRunning) { usleep(20_000) }
        for child in children where child.isRunning { kill(child.processIdentifier, SIGKILL) }
    }

    // MARK: - Diagnostics

    /// Model and auth source reported by the CLI; nil until the first turn has started.
    public var info: Info? { queue.sync { _info } }
    /// Number of image blocks sent in this conversation (the agent loop uses it to roll over).
    public var imagesSent: Int { queue.sync { _imagesSent } }
    /// pid of the `claude` child, nil before launch.
    public var processIdentifier: Int32? { queue.sync { _pid } }

    // MARK: - Brain

    /// Launches the CLI (idempotent). The CLI prints nothing before the first user message,
    /// so "started" means "process running", which is all that pre-warming needs.
    public func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                continuation.resume(with: Result { try self.launchIfNeeded() })
            }
        }
    }

    public func send(_ message: BrainMessage) -> AsyncThrowingStream<BrainEvent, Error> {
        AsyncThrowingStream(BrainEvent.self, bufferingPolicy: .unbounded) { continuation in
            let id = UUID()
            // Fires with `.cancelled` when the consuming task is cancelled or the stream is dropped.
            continuation.onTermination = { [weak self] reason in
                guard case .cancelled = reason, let self else { return }
                self.queue.async { [weak self] in self?.cancelTurn(id) }
            }
            queue.async {
                self.beginTurn(PendingTurn(id: id, message: message, continuation: continuation))
            }
        }
    }

    /// Closes stdin and terminates the process (SIGTERM, SIGKILL after 1 s). Returns once it is gone.
    public func shutdown() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                let error = BrainError("session shut down")
                if self.fatal == nil { self.fatal = error }
                self.failTurns(with: error)
                guard self.process != nil, !self.finalized else {
                    continuation.resume()
                    return
                }
                self.shutdownWaiters.append(continuation)
                self.terminateProcess()
            }
        }
    }

    // MARK: - Pure helpers (unit-tested)

    static func encodeUserLine(_ message: BrainMessage) -> Data {
        var content: [[String: Any]] = [["type": "text", "text": message.text]]
        if let jpeg = message.imageJPEG {
            content.append(["type": "image",
                            "source": ["type": "base64", "media_type": "image/jpeg",
                                       "data": jpeg.base64EncodedString()]])
        }
        let object: [String: Any] = ["type": "user", "message": ["role": "user", "content": content]]
        var data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        data.append(0x0A)
        return data
    }

    /// We are often launched from inside a Claude Code session; its nested-session variables must go.
    static func childEnvironment(from environment: [String: String]) -> [String: String] {
        // Nested Claude Code session variables must go. Exceptions select the user's own sign-in:
        // CLAUDE_CONFIG_DIR (account/config location) and CLAUDE_CODE_OAUTH_TOKEN (subscription token set by the user).
        // ANTHROPIC_* (API keys, base URLs) are dropped so that the subscription is used, unless the user opts in
        // with SKYCLAUDE_ALLOW_API_KEY=1.
        let keep: Set<String> = ["CLAUDE_CONFIG_DIR", "CLAUDE_CODE_OAUTH_TOKEN"]
        let allowAPI = environment["SKYCLAUDE_ALLOW_API_KEY"] == "1"
        return environment.filter { key, _ in
            if keep.contains(key) { return true }
            if key.hasPrefix("CLAUDE") { return false }
            if key.hasPrefix("ANTHROPIC") { return allowAPI }
            return true
        }
    }

    static func arguments(for config: BrainConfig) -> [String] {
        var args = ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
                    "--include-partial-messages", "--verbose", "--model", config.model, "--safe-mode",
                    "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence",
                    "--tools", "", "--system-prompt", config.systemPrompt]
        if let effort = config.effort, !effort.isEmpty { args += ["--effort", effort] }
        return args
    }

    static func resolveClaudePath(configured: String?, environment: [String: String], home: String,
                                  isExecutable: (String) -> Bool) throws -> String {
        if let configured, !configured.isEmpty {
            guard isExecutable(configured) else {
                throw BrainError("claude CLI not found at configured path \(configured)")
            }
            return configured
        }
        var candidates: [String] = []
        if let override = environment["SKYCLAUDE_CLAUDE_PATH"], !override.isEmpty { candidates.append(override) }
        for directory in (environment["PATH"] ?? "").split(separator: ":") {
            candidates.append(String(directory) + "/claude")
        }
        candidates += [home + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        if let found = candidates.first(where: isExecutable) { return found }
        throw BrainError("claude CLI not found (looked in SKYCLAUDE_CLAUDE_PATH, PATH, ~/.local/bin, "
                         + "/opt/homebrew/bin, /usr/local/bin). Install Claude Code and sign in with `claude`.")
    }

    // MARK: - Launch (on `queue`)

    private func launchIfNeeded() throws {
        if let fatal { throw fatal }
        if process != nil { return }

        let environment = ProcessInfo.processInfo.environment
        let fileManager = FileManager.default
        let path = try Self.resolveClaudePath(configured: config.claudePath, environment: environment,
                                              home: fileManager.homeDirectoryForCurrentUser.path) {
            var isDirectory: ObjCBool = false
            return fileManager.fileExists(atPath: $0, isDirectory: &isDirectory) && !isDirectory.boolValue
                && fileManager.isExecutableFile(atPath: $0)
        }
        // A neutral, empty working directory: no project files, CLAUDE.md or settings to pick up.
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let cwd = support.appendingPathComponent("SkyClaude/brain-cwd", isDirectory: true)
        do {
            try fileManager.createDirectory(at: cwd, withIntermediateDirectories: true)
        } catch {
            throw BrainError("could not create \(cwd.path): \(error.localizedDescription)")
        }

        let child = Process()
        child.executableURL = URL(fileURLWithPath: path)
        child.arguments = Self.arguments(for: config)
        child.environment = Self.childEnvironment(from: environment)
        child.currentDirectoryURL = cwd
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = stderr
        child.terminationHandler = { [weak self] finished in
            let description = finished.terminationReason == .uncaughtSignal
                ? "signal \(finished.terminationStatus)" : "status \(finished.terminationStatus)"
            self?.queue.async { [weak self] in self?.processExited(description) }
        }
        do {
            try child.run()
        } catch {
            throw BrainError("could not launch claude at \(path): \(error.localizedDescription)")
        }
        // Our copies of the child's pipe ends must be closed, otherwise we never see EOF.
        try? stdin.fileHandleForReading.close()
        try? stdout.fileHandleForWriting.close()
        try? stderr.fileHandleForWriting.close()
        // Writing to a dead child must fail with EPIPE instead of killing us with SIGPIPE.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } // EOF
            self?.queue.async { [weak self] in self?.ingestStdout(data) }
        }
        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            self?.queue.async { [weak self] in self?.ingestStderr(data) }
        }
        process = child
        _pid = child.processIdentifier
        ClaudeSession.register(child)
        stdinHandle = stdin.fileHandleForWriting
        stdoutHandle = stdout.fileHandleForReading
        stderrHandle = stderr.fileHandleForReading
    }

    // MARK: - Turns (on `queue`)

    private func beginTurn(_ pending: PendingTurn) {
        if let fatal {
            pending.continuation.finish(throwing: fatal)
            return
        }
        switch turn {
        case .active:
            pending.continuation.finish(throwing: BrainError("a turn is already in flight"))
        case .draining:
            // The previous turn was interrupted and the CLI is about to close it; run right after.
            if queued != nil {
                pending.continuation.finish(throwing: BrainError("a turn is already in flight"))
            } else {
                queued = pending
            }
        case .idle:
            startTurn(pending)
        }
    }

    private func startTurn(_ pending: PendingTurn) {
        do {
            try launchIfNeeded()
        } catch {
            pending.continuation.finish(throwing: error)
            return
        }
        turn = .active(id: pending.id, continuation: pending.continuation)
        if pending.message.imageJPEG != nil { _imagesSent += 1 }
        write(Self.encodeUserLine(pending.message))
    }

    private func cancelTurn(_ id: UUID) {
        if let waiting = queued, waiting.id == id {
            queued = nil // never written to the CLI, nothing to interrupt
            return
        }
        guard case .active(let activeID, _) = turn, activeID == id else { return }
        turn = .draining(id: id)
        let request: [String: Any] = ["type": "control_request", "request_id": UUID().uuidString,
                                      "request": ["subtype": "interrupt"]]
        var line = (try? JSONSerialization.data(withJSONObject: request)) ?? Data()
        line.append(0x0A)
        write(line)
        queue.asyncAfter(deadline: .now() + interruptGraceSeconds) { [weak self] in
            guard let self, case .draining(let drainingID) = self.turn, drainingID == id else { return }
            // The CLI did not close the turn: give up on this process.
            self.die(BrainError("session interrupted"))
        }
    }

    private func handle(_ event: ClaudeStreamEvent) {
        switch event {
        case .initInfo(let model, let apiKeySource):
            _info = (model: model, apiKeySource: apiKeySource)
        case .textDelta(let text):
            if case .active(_, let continuation) = turn { continuation.yield(.textDelta(text)) }
        case .controlResponse:
            break // the `result` that follows is what closes an interrupted turn
        case .restarted:
            // A retried reply would replay commands that were already executed: give up on this process so the
            // agent loop starts a fresh session from a fresh screenshot.
            die(BrainError("the reply was restarted by a retry; discarded to avoid repeating actions"))
        case .turnEnd, .interrupted, .error:
            switch turn {
            case .idle:
                break // e.g. the result of an interrupt that raced with a natural turn end
            case .draining:
                turn = .idle
                if let next = queued {
                    queued = nil
                    startTurn(next)
                }
            case .active(_, let continuation):
                turn = .idle
                switch event {
                case .turnEnd(let usage):
                    continuation.yield(.turnEnd(usage))
                    continuation.finish()
                case .error(let error):
                    continuation.finish(throwing: error)
                default:
                    continuation.finish(throwing: BrainError("turn interrupted"))
                }
            }
        }
    }

    private func failTurns(with error: BrainError) {
        if case .active(_, let continuation) = turn { continuation.finish(throwing: error) }
        turn = .idle
        if let waiting = queued {
            queued = nil
            waiting.continuation.finish(throwing: error)
        }
    }

    /// Puts the session into its terminal state and gets rid of the process.
    private func die(_ error: BrainError) {
        if fatal == nil { fatal = error }
        failTurns(with: error)
        terminateProcess()
    }

    // MARK: - Process plumbing (on `queue`)

    private func write(_ data: Data) {
        guard let handle = stdinHandle else { return }
        writeQueue.async { [weak self] in
            do {
                try handle.write(contentsOf: data)
            } catch {
                let description = error.localizedDescription
                self?.queue.async { [weak self] in
                    // If the child died, its exit (with the stderr tail) is the better error.
                    guard let self, let process = self.process, process.isRunning else { return }
                    self.die(BrainError("could not write to claude: \(description)"))
                }
            }
        }
    }

    private func terminateProcess() {
        if let handle = stdinHandle {
            stdinHandle = nil
            writeQueue.async { try? handle.close() } // after pending writes, never concurrently with one
        }
        guard let process, process.isRunning else { return }
        process.terminate()
        queue.asyncAfter(deadline: .now() + 1) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    private func ingestStdout(_ data: Data) {
        if data.isEmpty {
            stdoutClosed = true
            finalizeIfComplete()
            return
        }
        for line in splitter.append(data) {
            for event in parser.parse(line: line) { handle(event) }
        }
    }

    private func ingestStderr(_ data: Data) {
        if data.isEmpty {
            stderrClosed = true
            finalizeIfComplete()
            return
        }
        stderrTail.append(data)
        if stderrTail.count > Self.stderrTailLimit {
            stderrTail = stderrTail.subdata(in: (stderrTail.count - Self.stderrTailLimit)..<stderrTail.count)
        }
    }

    private func processExited(_ description: String) {
        exited = true
        exitDescription = description
        finalizeIfComplete()
        // A grandchild may hold the pipes open; do not wait for EOF forever.
        queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.finalize() }
    }

    private func finalizeIfComplete() {
        if exited && stdoutClosed && stderrClosed { finalize() }
    }

    /// The process is gone and its output has been consumed.
    private func finalize() {
        guard !finalized else { return }
        finalized = true
        stdoutHandle?.readabilityHandler = nil
        stderrHandle?.readabilityHandler = nil
        try? stdoutHandle?.close()
        try? stderrHandle?.close()
        stdoutHandle = nil
        stderrHandle = nil
        if let handle = stdinHandle {
            stdinHandle = nil
            writeQueue.async { try? handle.close() }
        }
        var message = "claude process exited (\(exitDescription))"
        let tail = String(decoding: stderrTail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { message += ": " + tail }
        let error = BrainError(message)
        if fatal == nil { fatal = error }
        failTurns(with: error)
        let waiters = shutdownWaiters
        shutdownWaiters = []
        waiters.forEach { $0.resume() }
    }
}
