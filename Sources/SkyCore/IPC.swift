import Foundation

// JSON-lines protocol between the `skyclaude` CLI and SkyClaude.app over a Unix domain socket.
// Requests are `{id, op, …}`, responses `{id, ok, …}`, and streamed agent events `{id, event, …}`.

public enum SkyClaudeInfo {
    public static let version = "0.1.0"
    public static let bundleID = "app.skyclaude.SkyClaude"
    /// Wire protocol generation. Raised when a request or response changes meaning; a CLI talks to an app of
    /// another install only when this matches.
    public static let protocolVersion = 2
}

// MARK: - Paths

public enum IPCPaths {
    /// `~/Library/Application Support/SkyClaude`
    public static var supportDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SkyClaude", isDirectory: true)
    }
    /// `~/Library/Logs/SkyClaude`
    public static var logDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/SkyClaude", isDirectory: true)
    }
    public static var defaultSocket: String { socket(in: supportDirectory) }
    public static func socket(in directory: URL) -> String { directory.appendingPathComponent("ipc.sock").path }
}

// MARK: - Messages

public enum IPCOp: String, Codable, Sendable, CaseIterable {
    case ping, run, stop, status, history, show, observe, act, prompt, quit
}

public struct IPCRequest: Codable, Sendable {
    public var id: String
    public var op: IPCOp
    /// run: the task.
    public var request: TaskRequest?
    /// run: forward agent events as event lines.
    public var stream: Bool?
    /// run: false = answer immediately with `taskId` instead of waiting for the result.
    public var wait: Bool?
    /// history: number of records.
    public var limit: Int?
    /// show: task id or unique prefix.
    public var taskId: String?
    /// observe: where to write the screenshot JPEG.
    public var imagePath: String?
    /// act: DSL lines.
    public var lines: [String]?
    /// act: apps that must not be operated (e.g. the calling terminal).
    public var protectedBundleIDs: [String]?

    public init(id: String = IPCRequest.newID(), op: IPCOp, request: TaskRequest? = nil, stream: Bool? = nil,
                wait: Bool? = nil, limit: Int? = nil, taskId: String? = nil, imagePath: String? = nil,
                lines: [String]? = nil, protectedBundleIDs: [String]? = nil) {
        self.id = id; self.op = op; self.request = request; self.stream = stream; self.wait = wait
        self.limit = limit; self.taskId = taskId; self.imagePath = imagePath; self.lines = lines
        self.protectedBundleIDs = protectedBundleIDs
    }

    public static func newID() -> String { String(UUID().uuidString.prefix(8)).lowercased() }
}

/// The task the app is working on right now.
public struct IPCTaskStatus: Codable, Equatable, Sendable {
    public var id: String
    public var prompt: String
    public var mode: TaskMode
    public var model: String
    public var turns: Int
    public var seconds: Double
    public init(id: String, prompt: String, mode: TaskMode, model: String, turns: Int, seconds: Double) {
        self.id = id; self.prompt = prompt; self.mode = mode; self.model = model; self.turns = turns; self.seconds = seconds
    }
}

public struct IPCObservation: Codable, Equatable, Sendable {
    public var app: String
    public var bundleID: String
    public var window: String
    public var screen: Point
    public var cursor: Point
    public var secureInput: Bool
    public var elements: [AXElementInfo]
    public var imagePath: String?
    public init(app: String, bundleID: String, window: String, screen: Point, cursor: Point, secureInput: Bool,
                elements: [AXElementInfo], imagePath: String? = nil) {
        self.app = app; self.bundleID = bundleID; self.window = window; self.screen = screen; self.cursor = cursor
        self.secureInput = secureInput; self.elements = elements; self.imagePath = imagePath
    }
    public init(_ o: Observation, imagePath: String? = nil) {
        self.init(app: o.appName, bundleID: o.bundleID, window: o.windowTitle, screen: o.screenSize, cursor: o.cursor,
                  secureInput: o.secureInputActive, elements: o.elements, imagePath: imagePath)
    }
}

public struct IPCActOutcome: Codable, Equatable, Sendable {
    public var line: String
    public var outcome: String          // "ok" | "error: …" | "skipped: …"
    public init(line: String, outcome: String) { self.line = line; self.outcome = outcome }
    public var isOK: Bool { outcome == "ok" || outcome.hasPrefix("ok:") }
}

/// Voice input as the app sees it (status only; reading it never asks for the microphone).
public struct IPCVoiceDiagnostics: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var available: Bool
    public var reason: String
    public var binary: String?
    public var model: String
    public var modelPresent: Bool
    public var microphone: String           // "authorized" | "denied" | "restricted" | "not determined" | "simulated"
    public var language: String
    public init(enabled: Bool, available: Bool, reason: String, binary: String?, model: String, modelPresent: Bool,
                microphone: String, language: String) {
        self.enabled = enabled; self.available = available; self.reason = reason; self.binary = binary
        self.model = model; self.modelPresent = modelPresent; self.microphone = microphone; self.language = language
    }
}

/// State of the app process, for `skyclaude doctor`.
public struct IPCDiagnostics: Codable, Equatable, Sendable {
    public var platform: String                 // "mac" | "demo"
    public var accessibility: Bool?             // nil = not applicable / unknown
    public var screenRecording: Bool?
    public var postEvent: Bool?
    public var hotkey: String
    public var hotkeyRegistered: Bool
    public var configPath: String
    public var logPath: String
    public var dataDirectory: String
    public var voice: IPCVoiceDiagnostics?
    public init(platform: String, accessibility: Bool?, screenRecording: Bool?, postEvent: Bool?, hotkey: String,
                hotkeyRegistered: Bool, configPath: String, logPath: String, dataDirectory: String) {
        self.platform = platform; self.accessibility = accessibility; self.screenRecording = screenRecording
        self.postEvent = postEvent; self.hotkey = hotkey; self.hotkeyRegistered = hotkeyRegistered
        self.configPath = configPath; self.logPath = logPath; self.dataDirectory = dataDirectory
    }
}

public struct IPCResponse: Codable, Sendable {
    public var id: String
    public var ok: Bool
    public var error: String?
    // ping
    public var version: String?
    public var pid: Int32?
    public var phase: AgentPhase?
    public var diagnostics: IPCDiagnostics?
    /// ping: which build of the app is answering (see `BuildInfo`); nil from apps older than the handshake.
    public var build: String?
    /// ping: `SkyClaudeInfo.protocolVersion` of the app.
    public var protocolVersion: Int?
    /// ping: resolved path of the app's executable (which install is answering).
    public var executable: String?
    /// ping: the app is occupied even though no task runs (direct actions, an open launcher or prompt).
    public var busy: Bool?
    // run
    public var taskId: String?
    public var result: TaskResult?
    // status
    public var current: IPCTaskStatus?
    // history / show
    public var tasks: [TaskRecord]?
    public var task: TaskRecord?
    public var tracePath: String?
    // observe / act
    public var observation: IPCObservation?
    public var outcomes: [IPCActOutcome]?

    public init(id: String = "", ok: Bool = true, error: String? = nil) {
        self.id = id; self.ok = ok; self.error = error
    }

    public static func failure(_ message: String) -> IPCResponse { IPCResponse(ok: false, error: message) }
}

/// One line received by a client.
public enum IPCMessage: Sendable {
    case event(requestID: String, AgentEvent)
    case response(IPCResponse)
    /// An event kind this client does not know (a newer app). Skipped, never an error.
    case unknownEvent(requestID: String, name: String)
}

public struct IPCError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
    public static let alreadyRunning = IPCError("another SkyClaude instance is already serving this socket")
}

// MARK: - AgentEvent JSON

/// Stable wire format: `{"event": "<name>", …fields}`. `observed` is sent without the image
/// (turn, app, window, element count); decoding it yields an observation without frame or elements.
extension AgentEvent: Codable {
    private enum Key: String, CodingKey {
        case event, taskId, request, turn, text, raw, outcome, seconds, usage, result
        case app, bundleID, window, elements
    }

    /// Every event name this build can decode.
    public static let knownNames: Set<String> = ["taskStarted", "turnStarted", "observed", "modelText", "command",
                                                 "userInterrupted", "turnEnded", "taskEnded"]

    public var name: String {
        switch self {
        case .taskStarted: return "taskStarted"
        case .turnStarted: return "turnStarted"
        case .observed: return "observed"
        case .modelText: return "modelText"
        case .command: return "command"
        case .userInterrupted: return "userInterrupted"
        case .turnEnded: return "turnEnded"
        case .taskEnded: return "taskEnded"
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(name, forKey: .event)
        switch self {
        case let .taskStarted(id, request):
            try c.encode(id, forKey: .taskId); try c.encode(request, forKey: .request)
        case let .turnStarted(turn):
            try c.encode(turn, forKey: .turn)
        case let .observed(turn, observation, _):
            try c.encode(turn, forKey: .turn)
            try c.encode(observation.appName, forKey: .app)
            try c.encode(observation.bundleID, forKey: .bundleID)
            try c.encode(observation.windowTitle, forKey: .window)
            try c.encode(observation.elements.count, forKey: .elements)
        case let .modelText(text):
            try c.encode(text, forKey: .text)
        case let .command(raw, outcome):
            try c.encode(raw, forKey: .raw); try c.encode(outcome, forKey: .outcome)
        case .userInterrupted:
            break
        case let .turnEnded(turn, seconds, usage):
            try c.encode(turn, forKey: .turn); try c.encode(seconds, forKey: .seconds); try c.encode(usage, forKey: .usage)
        case let .taskEnded(result):
            try c.encode(result, forKey: .result)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let name = try c.decode(String.self, forKey: .event)
        switch name {
        case "taskStarted":
            self = .taskStarted(id: try c.decode(String.self, forKey: .taskId), request: try c.decode(TaskRequest.self, forKey: .request))
        case "turnStarted":
            self = .turnStarted(turn: try c.decode(Int.self, forKey: .turn))
        case "observed":
            let obs = Observation(frame: nil, screenSize: Point(x: 0, y: 0),
                                  appName: try c.decodeIfPresent(String.self, forKey: .app) ?? "",
                                  bundleID: try c.decodeIfPresent(String.self, forKey: .bundleID) ?? "",
                                  windowTitle: try c.decodeIfPresent(String.self, forKey: .window) ?? "",
                                  elements: [], secureInputActive: false, cursor: Point(x: 0, y: 0))
            self = .observed(turn: try c.decode(Int.self, forKey: .turn), observation: obs, message: "")
        case "modelText":
            self = .modelText(try c.decode(String.self, forKey: .text))
        case "command":
            self = .command(raw: try c.decode(String.self, forKey: .raw), outcome: try c.decode(String.self, forKey: .outcome))
        case "userInterrupted":
            self = .userInterrupted
        case "turnEnded":
            self = .turnEnded(turn: try c.decode(Int.self, forKey: .turn), seconds: try c.decode(Double.self, forKey: .seconds),
                              usage: try c.decode(BrainUsage.self, forKey: .usage))
        case "taskEnded":
            self = .taskEnded(try c.decode(TaskResult.self, forKey: .result))
        default:
            throw DecodingError.dataCorruptedError(forKey: .event, in: c, debugDescription: "unknown event: \(name)")
        }
    }
}

// MARK: - Codec

public enum IPCCodec {
    public static func encoder(pretty: Bool = false) -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted] : [.sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private struct EventLine: Encodable {
        var id: String
        var event: AgentEvent
        private enum Key: String, CodingKey { case id }
        func encode(to encoder: Encoder) throws {
            try event.encode(to: encoder)
            var c = encoder.container(keyedBy: Key.self)
            try c.encode(id, forKey: .id)
        }
    }

    private struct Probe: Decodable { var id: String?; var event: String?; var ok: Bool? }

    /// One JSON object followed by a newline.
    public static func line<T: Encodable>(_ value: T) throws -> Data {
        var data = try encoder().encode(value)
        data.append(0x0A)
        return data
    }

    public static func eventLine(requestID: String, _ event: AgentEvent) throws -> Data {
        try line(EventLine(id: requestID, event: event))
    }

    public static func decodeRequest(_ line: Data) throws -> IPCRequest {
        try decoder().decode(IPCRequest.self, from: line)
    }

    /// Decodes a line sent by the server.
    public static func decodeMessage(_ line: Data) throws -> IPCMessage {
        let d = decoder()
        let probe = try d.decode(Probe.self, from: line)
        if let name = probe.event {
            guard AgentEvent.knownNames.contains(name) else { return .unknownEvent(requestID: probe.id ?? "", name: name) }
            return .event(requestID: probe.id ?? "", try d.decode(AgentEvent.self, from: line))
        }
        guard probe.ok != nil else { throw IPCError("unexpected line from the app: \(String(decoding: line.prefix(200), as: UTF8.self))") }
        return .response(try d.decode(IPCResponse.self, from: line))
    }
}

// MARK: - Socket plumbing

private enum Sock {
    static func address(_ path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            throw IPCError("socket path is too long (\(bytes.count) bytes, max \(MemoryLayout.size(ofValue: addr.sun_path) - 1)): \(path)")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }
        return addr
    }

    static func open() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw IPCError("socket(): \(String(cString: strerror(errno)))") }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        return fd
    }

    static func connect(_ fd: Int32, _ path: String) throws -> Bool {
        var addr = try address(path)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        return rc == 0
    }

    static func bind(_ fd: Int32, _ path: String) throws -> Bool {
        var addr = try address(path)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        return rc == 0
    }

    /// Writes everything or returns false.
    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
                if n < 0 { if errno == EINTR { continue }; return false }
                if n == 0 { return false }
                offset += n
            }
            return true
        }
    }

    /// Waits until `fd` is readable. nil timeout = forever. False on timeout.
    static func waitReadable(_ fd: Int32, timeout: Double?) -> Bool {
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while true {
            let rc = poll(&p, 1, timeout.map { Int32(max(0, $0) * 1000) } ?? -1)
            if rc < 0 && errno == EINTR { continue }
            return rc > 0
        }
    }
}

/// Accumulates bytes and hands out complete lines.
struct LineBuffer {
    private var buffer = Data()
    mutating func append(_ data: Data) { buffer.append(data) }
    mutating func nextLine() -> Data? {
        guard let nl = buffer.firstIndex(of: 0x0A) else { return nil }
        let line = buffer.subdata(in: buffer.startIndex..<nl)
        buffer.removeSubrange(buffer.startIndex...nl)
        return line
    }
}

// MARK: - Client

/// Small blocking client. Not thread-safe; use one per thread.
public final class IPCClient {
    public let path: String
    private var fd: Int32 = -1
    private var lines = LineBuffer()

    public init(path: String = IPCPaths.defaultSocket) { self.path = path }

    deinit { close() }

    public var isConnected: Bool { fd >= 0 }

    public func connect() throws {
        close()
        let s = try Sock.open()
        guard try Sock.connect(s, path) else {
            let reason = String(cString: strerror(errno))
            Darwin.close(s)
            throw IPCError("cannot connect to \(path): \(reason)")
        }
        fd = s
        lines = LineBuffer()
    }

    public func close() {
        if fd >= 0 { Darwin.close(fd); fd = -1 }
    }

    public func send(_ request: IPCRequest) throws {
        guard fd >= 0 else { throw IPCError("not connected") }
        guard Sock.writeAll(fd, try IPCCodec.line(request)) else { throw IPCError("connection to the app was lost") }
    }

    /// Next line from the server. nil when the server closed the connection. Throws on timeout.
    public func next(timeout: Double? = nil) throws -> IPCMessage? {
        guard fd >= 0 else { throw IPCError("not connected") }
        let deadline = timeout.map { Date().addingTimeInterval($0) }
        while true {
            if let line = lines.nextLine() {
                if line.isEmpty { continue }
                return try IPCCodec.decodeMessage(line)
            }
            if let deadline {
                guard Sock.waitReadable(fd, timeout: deadline.timeIntervalSinceNow) else { throw IPCError("timed out waiting for the app") }
            }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let n = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n < 0 { if errno == EINTR { continue }; throw IPCError("read failed: \(String(cString: strerror(errno)))") }
            if n == 0 { return nil }
            lines.append(Data(chunk[0..<n]))
        }
    }

    /// Sends a request and returns its final response; event lines for it go to `onEvent`.
    public func call(_ request: IPCRequest, timeout: Double? = nil, onEvent: (AgentEvent) -> Void = { _ in }) throws -> IPCResponse {
        try send(request)
        while let message = try next(timeout: timeout) {
            switch message {
            case .event(let id, let event):
                if id == request.id { onEvent(event) }
            case .response(let response):
                if response.id == request.id || response.id.isEmpty { return response }
            case .unknownEvent:
                continue
            }
        }
        throw IPCError("the app closed the connection before answering")
    }

    /// Convenience: connect, call, close.
    public static func call(path: String = IPCPaths.defaultSocket, _ request: IPCRequest, timeout: Double? = nil,
                            onEvent: (AgentEvent) -> Void = { _ in }) throws -> IPCResponse {
        let client = IPCClient(path: path)
        try client.connect()
        defer { client.close() }
        return try client.call(request, timeout: timeout, onEvent: onEvent)
    }

    /// The ping response if a live server answers on `path` within `timeout`, else nil.
    public static func ping(path: String = IPCPaths.defaultSocket, timeout: Double = 1) -> IPCResponse? {
        guard let r = try? call(path: path, IPCRequest(op: .ping), timeout: timeout), r.ok else { return nil }
        return r
    }
}

// MARK: - Server

/// Accepts connections on a background thread. Every request line is handled in its own task, so a
/// connection can carry several requests and many clients can be connected at once.
public final class IPCServer: @unchecked Sendable {
    public typealias Emit = @Sendable (AgentEvent) -> Void
    /// Returns the final response (its `id` is filled in by the server). `emit` sends event lines to the caller.
    public typealias Handler = @Sendable (IPCRequest, @escaping Emit) async -> IPCResponse

    public let path: String
    private let handler: Handler
    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var connections: [ObjectIdentifier: Connection] = [:]

    public init(path: String = IPCPaths.defaultSocket, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
    }

    deinit { stop() }

    public var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return listenFD >= 0 }

    /// Binds the socket (mode 0600) and starts accepting. Removes a stale socket file; throws
    /// `IPCError.alreadyRunning` when a live server answers on the path.
    public func start() throws {
        lock.lock(); defer { lock.unlock() }
        guard listenFD < 0 else { return }
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: path) || (try? FileManager.default.attributesOfItem(atPath: path)) != nil {
            let probe = try Sock.open()
            let alive = try Sock.connect(probe, path)
            Darwin.close(probe)
            if alive { throw IPCError.alreadyRunning }
            unlink(path)                                    // stale: nobody is listening
        }
        let fd = try Sock.open()
        // No umask games here: umask is process-wide and would race with file creation on other threads.
        // The socket lives in the user's own Library folder and is restricted right after bind.
        let bound = try? Sock.bind(fd, path)
        let bindErrno = errno
        guard bound == true else {
            Darwin.close(fd)
            if bound == nil { _ = try Sock.address(path) }  // rethrows "path too long"
            if bindErrno == EADDRINUSE, let probe = try? Sock.open() {
                // Lost a start-up race: another instance bound the path between our check and our bind.
                let alive = (try? Sock.connect(probe, path)) == true
                Darwin.close(probe)
                if alive { throw IPCError.alreadyRunning }
            }
            throw IPCError("cannot bind \(path): \(String(cString: strerror(bindErrno)))")
        }
        chmod(path, 0o600)
        guard listen(fd, 16) == 0 else {
            let reason = String(cString: strerror(errno))
            Darwin.close(fd); unlink(path)
            throw IPCError("cannot listen on \(path): \(reason)")
        }
        listenFD = fd
        let thread = Thread { [weak self] in self?.acceptLoop(fd) }
        thread.name = "skyclaude.ipc.accept"
        thread.start()
    }

    /// True while any client still waits for an answer or has unsent bytes queued.
    public var hasPendingWork: Bool {
        lock.lock(); let open = Array(connections.values); lock.unlock()
        return open.contains { $0.hasWork }
    }

    /// Writes out what is queued on every connection (bounded by `timeout` overall). Call before `stop()` on the
    /// way out of the process, so a waiting client gets its final response.
    public func flush(timeout: Double = 0.3) {
        lock.lock(); let open = Array(connections.values); lock.unlock()
        let deadline = Date().addingTimeInterval(timeout)
        for c in open { c.flush(timeout: max(0.01, deadline.timeIntervalSinceNow)) }
    }

    public func stop() {
        lock.lock()
        let fd = listenFD
        listenFD = -1
        let open = Array(connections.values)
        connections.removeAll()
        lock.unlock()
        guard fd >= 0 else { return }
        unlink(path)
        shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
        for c in open { c.close() }
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            // After stop() the descriptor number may already belong to someone else: never accept on it again.
            lock.lock(); let listening = listenFD == fd; lock.unlock()
            guard listening else { return }
            let client = accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return                                       // listening socket closed
            }
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            let connection = Connection(fd: client)
            lock.lock()
            let running = listenFD == fd
            if running { connections[ObjectIdentifier(connection)] = connection }
            lock.unlock()
            guard running else { connection.close(); return }
            let thread = Thread { [weak self] in
                self?.serve(connection)
                connection.close()
                guard let self else { return }
                self.lock.lock(); self.connections[ObjectIdentifier(connection)] = nil; self.lock.unlock()
            }
            thread.name = "skyclaude.ipc.client"
            thread.start()
        }
    }

    /// Requests still being handled when the client goes away are cancelled, so a handler can tie work to its
    /// caller (`withTaskCancellationHandler`): a killed `skyclaude run` must not leave the agent running.
    /// A client that only closed its sending side (`shutdown(SHUT_WR)`, `nc -U`) is still there and gets its answers.
    private func serve(_ connection: Connection) {
        let handler = self.handler
        defer { connection.cancelPending() }
        defer { connection.waitWhileHalfOpen() }
        while let line = connection.readLine() {
            if line.isEmpty { continue }
            let request: IPCRequest
            do { request = try IPCCodec.decodeRequest(line) } catch {
                connection.send(IPCResponse(id: Self.requestID(in: line), ok: false, error: "bad request: \(Self.describe(error))"))
                continue
            }
            let token = UUID()
            connection.track(token) {
                Task.detached {
                    var response = await handler(request) { event in
                        if let data = try? IPCCodec.eventLine(requestID: request.id, event) { connection.write(data) }
                    }
                    response.id = request.id
                    connection.send(response)
                    connection.finished(token)
                }
            }
        }
    }

    private static func requestID(in line: Data) -> String {
        struct OnlyID: Decodable { var id: String? }
        return (try? JSONDecoder().decode(OnlyID.self, from: line))?.id ?? ""
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, _): return "missing field \"\(key.stringValue)\""
        case DecodingError.dataCorrupted(let c), DecodingError.typeMismatch(_, let c), DecodingError.valueNotFound(_, let c):
            let path = c.codingPath.map(\.stringValue).joined(separator: ".")
            return path.isEmpty ? "invalid JSON" : "invalid value for \"\(path)\""
        default: return "\(error)"
        }
    }

    /// One accepted client. Writes never block the caller: they are queued (bounded) and written on the
    /// connection's own queue, so a client that stops reading cannot stall the agent loop. A client whose backlog
    /// exceeds the limit is dropped. Nothing is written after `close`.
    private final class Connection: @unchecked Sendable {
        /// Unsent bytes a client may have queued before it is considered stuck.
        static let maxBacklog = 1 << 20

        private let lock = NSLock()
        private let writer = DispatchQueue(label: "skyclaude.ipc.write")
        private var fd: Int32
        private var closed = false
        private var backlog = 0
        private var lines = LineBuffer()
        private var pending: [UUID: Task<Void, Never>] = [:]
        private var disconnected = false

        init(fd: Int32) { self.fd = fd }

        func readLine() -> Data? {
            while true {
                if let line = lines.nextLine() { return line }
                lock.lock(); let current = closed ? -1 : fd; lock.unlock()
                guard current >= 0 else { return nil }
                var chunk = [UInt8](repeating: 0, count: 65536)
                let n = chunk.withUnsafeMutableBytes { Darwin.read(current, $0.baseAddress, $0.count) }
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return nil }
                lines.append(Data(chunk[0..<n]))
            }
        }

        func write(_ data: Data) {
            lock.lock()
            guard !closed else { lock.unlock(); return }
            guard backlog + data.count <= Connection.maxBacklog else {
                closed = true
                shutdown(fd, SHUT_RDWR)                     // stuck client: wakes its reader thread, which cleans up
                lock.unlock()
                return
            }
            backlog += data.count
            let target = fd
            lock.unlock()
            writer.async { [self] in
                lock.lock(); let dead = closed; lock.unlock()
                let ok = dead ? false : Sock.writeAll(target, data)
                lock.lock()
                backlog -= data.count
                if !ok, !closed { closed = true; shutdown(target, SHUT_RDWR) }
                lock.unlock()
            }
        }

        func send(_ response: IPCResponse) {
            if let data = try? IPCCodec.line(response) { write(data); return }
            // E.g. a non-finite number in the payload: the caller must still get an answer.
            let fallback = IPCResponse(id: response.id, ok: false, error: "internal: the response could not be encoded")
            if let data = try? IPCCodec.line(fallback) { write(data) }
        }

        /// Starts the request's task and records it in one step: `finished` takes the same lock, so even a
        /// handler that returns at once is removed after it was inserted (no stale entry).
        func track(_ token: UUID, _ start: () -> Task<Void, Never>) {
            lock.lock()
            let task = start()
            let gone = disconnected
            if !gone { pending[token] = task }
            lock.unlock()
            if gone { task.cancel() }
        }

        /// True while a request is being handled or bytes are waiting to be written.
        var hasWork: Bool { lock.lock(); defer { lock.unlock() }; return !pending.isEmpty || backlog > 0 }

        /// Blocks until everything queued so far has been written (or the timeout passes).
        func flush(timeout: Double) {
            let done = DispatchSemaphore(value: 0)
            writer.async { done.signal() }
            _ = done.wait(timeout: .now() + timeout)
        }

        /// After EOF on our reading side: returns at once when the peer is gone, else (the peer only stopped
        /// sending) once its pending requests are answered or it disconnects for good.
        func waitWhileHalfOpen() {
            while true {
                lock.lock(); let current = closed ? -1 : fd; let busy = !pending.isEmpty || backlog > 0; lock.unlock()
                guard current >= 0, busy, !Connection.peerIsGone(current, wait: 0.1) else { return }
            }
        }

        /// A stream socket whose peer has closed completely reports EOF on the write filter; a peer that only shut
        /// down its sending side does not. Waits up to `wait` seconds for that to happen.
        static func peerIsGone(_ fd: Int32, wait: Double) -> Bool {
            let queue = kqueue()
            guard queue >= 0 else { return true }
            defer { Darwin.close(queue) }
            var change = kevent(ident: UInt(fd), filter: Int16(EVFILT_WRITE), flags: UInt16(EV_ADD | EV_ONESHOT), fflags: 0, data: 0, udata: nil)
            var event = kevent()
            var zero = timespec(tv_sec: 0, tv_nsec: 0)
            let n = kevent(queue, &change, 1, &event, 1, &zero)
            if n < 0 { return true }
            if n > 0, (event.flags & UInt16(EV_EOF)) != 0 || (event.flags & UInt16(EV_ERROR)) != 0 { return true }
            usleep(useconds_t(max(0, wait) * 1_000_000))
            return false
        }

        func finished(_ token: UUID) {
            lock.lock(); pending[token] = nil; lock.unlock()
        }

        /// The client is gone: cancel what it was still waiting for.
        func cancelPending() {
            lock.lock()
            disconnected = true
            let tasks = Array(pending.values)
            pending.removeAll()
            lock.unlock()
            tasks.forEach { $0.cancel() }
        }

        func close() {
            lock.lock()
            let target = fd
            let already = fd < 0
            closed = true
            fd = -1
            lock.unlock()
            guard !already else { return }
            shutdown(target, SHUT_RDWR)                     // unblocks a write in progress
            writer.async { Darwin.close(target) }           // after that write has returned, so the fd is not reused under it
        }
    }
}
