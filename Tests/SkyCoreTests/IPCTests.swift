import Foundation
import Testing
@testable import SkyCore

/// Short socket path (sun_path is limited to 103 bytes; the default temp dir is long).
private func tempSocket() -> String {
    "/tmp/skc-\(UUID().uuidString.prefix(8)).sock"
}

private func sampleResult(_ id: String = "t1") -> TaskResult {
    TaskResult(id: id, status: .done, summary: "Saved “a/b”", turns: 3, actions: 5, seconds: 4.25,
               usage: BrainUsage(inputTokens: 10, outputTokens: 4, costUSD: 0.01))
}

private func json(_ data: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
}

@Suite struct IPCCodingTests {
    @Test func requestRoundTripsAndOmitsUnusedFields() throws {
        let req = IPCRequest(id: "r1", op: .run, request: TaskRequest(prompt: "Open Safari", mode: .guide, model: "sonnet",
                                                                       protectedBundleIDs: ["com.apple.Terminal"]), stream: true)
        let line = try IPCCodec.line(req)
        #expect(line.last == 0x0A)
        #expect(line.dropLast().firstIndex(of: 0x0A) == nil)
        let obj = json(line)
        #expect(obj["op"] as? String == "run")
        #expect(obj["limit"] == nil)
        let back = try IPCCodec.decodeRequest(line)
        #expect(back.id == "r1" && back.op == .run && back.stream == true)
        #expect(back.request?.prompt == "Open Safari" && back.request?.mode == .guide)
        #expect(back.request?.protectedBundleIDs == ["com.apple.Terminal"])
    }

    @Test func minimalRequestDecodes() throws {
        let back = try IPCCodec.decodeRequest(Data(#"{"id":"x","op":"ping","future":1}"#.utf8))
        #expect(back.op == .ping && back.request == nil)
        #expect(throws: (any Error).self) { try IPCCodec.decodeRequest(Data(#"{"id":"x","op":"dance"}"#.utf8)) }
    }

    @Test func responseRoundTripsWithDates() throws {
        var resp = IPCResponse(id: "r2")
        resp.result = sampleResult()
        resp.tasks = [TaskRecord(id: "t1", prompt: "p", mode: .doIt, model: "haiku", status: .done, summary: "s", turns: 1,
                                 actions: 2, seconds: 3, costUSD: 0.5, startedAt: Date(timeIntervalSince1970: 1_800_000_000),
                                 endedAt: nil)]
        resp.diagnostics = IPCDiagnostics(platform: "demo", accessibility: nil, screenRecording: true, postEvent: false,
                                          hotkey: "ctrl+opt+space", hotkeyRegistered: true, configPath: "/c", logPath: "/l",
                                          dataDirectory: "/d")
        let line = try IPCCodec.line(resp)
        #expect(String(decoding: line, as: UTF8.self).contains("2027-01-15T08:00:00Z"))
        guard case .response(let back) = try IPCCodec.decodeMessage(line) else { Issue.record("not a response"); return }
        #expect(back.id == "r2" && back.ok)
        #expect(back.result?.summary == "Saved “a/b”")
        #expect(back.tasks == resp.tasks)
        #expect(back.diagnostics == resp.diagnostics)
    }

    @Test func everyAgentEventHasAStableEncoding() throws {
        let obs = Observation(frame: Frame(jpeg: Data(repeating: 7, count: 5000), width: 10, height: 10, timestamp: Date()),
                              screenSize: Point(x: 100, y: 100), appName: "Notes", bundleID: "com.apple.Notes",
                              windowTitle: "All", elements: [AXElementInfo(id: 1, role: "button", title: "OK",
                                                                           frame: Rect(x: 0, y: 0, width: 1, height: 1))],
                              secureInputActive: false, cursor: Point(x: 1, y: 2))
        let cases: [(AgentEvent, String)] = [
            (.taskStarted(id: "t1", request: TaskRequest(prompt: "p")), "taskStarted"),
            (.turnStarted(turn: 2), "turnStarted"),
            (.observed(turn: 2, observation: obs, message: "SCREEN …"), "observed"),
            (.modelText("click 1,2\n"), "modelText"),
            (.command(raw: "click 1,2", outcome: "ok"), "command"),
            (.userInterrupted, "userInterrupted"),
            (.turnEnded(turn: 2, seconds: 1.5, usage: BrainUsage(inputTokens: 3)), "turnEnded"),
            (.taskEnded(sampleResult()), "taskEnded"),
        ]
        for (event, name) in cases {
            let line = try IPCCodec.eventLine(requestID: "r9", event)
            let obj = json(line)
            #expect(obj["event"] as? String == name)
            #expect(obj["id"] as? String == "r9")
            guard case .event(let id, let back) = try IPCCodec.decodeMessage(line) else { Issue.record("not an event"); continue }
            #expect(id == "r9")
            #expect(back.name == name)
        }

        let observed = try IPCCodec.eventLine(requestID: "r", .observed(turn: 2, observation: obs, message: "long text"))
        #expect(observed.count < 300)                       // no image bytes, no outline, no message
        let o = json(observed)
        #expect(o["turn"] as? Int == 2 && o["app"] as? String == "Notes" && o["window"] as? String == "All")
        #expect(o["elements"] as? Int == 1)

        let command = json(try IPCCodec.eventLine(requestID: "r", .command(raw: "say \"hi\"", outcome: "ok")))
        #expect(command["raw"] as? String == "say \"hi\"" && command["outcome"] as? String == "ok")
        guard case .event(_, .taskEnded(let r)) = try IPCCodec.decodeMessage(try IPCCodec.eventLine(requestID: "r", .taskEnded(sampleResult("zz"))))
        else { Issue.record("taskEnded lost"); return }
        #expect(r.id == "zz" && r.turns == 3)
    }

    @Test func garbageLinesAreRejected() {
        #expect(throws: (any Error).self) { try IPCCodec.decodeMessage(Data("{}".utf8)) }
        #expect(throws: (any Error).self) { try IPCCodec.decodeMessage(Data("nope".utf8)) }
        // A known event with missing fields is garbage; an unknown event kind (newer app) is skipped instead.
        #expect(throws: (any Error).self) { try IPCCodec.decodeMessage(Data(#"{"event":"turnStarted"}"#.utf8)) }
    }
}

@Suite struct IPCSocketTests {
    private func echoServer(_ path: String) -> IPCServer {
        IPCServer(path: path) { request, emit in
            switch request.op {
            case .ping:
                var r = IPCResponse(); r.version = "9.9"; r.pid = getpid(); r.phase = .idle
                return r
            case .run:
                if request.stream == true {
                    emit(.taskStarted(id: "t1", request: request.request ?? TaskRequest(prompt: "")))
                    emit(.command(raw: "click 1,2", outcome: "ok"))
                }
                try? await Task.sleep(nanoseconds: 30_000_000)
                var r = IPCResponse(); r.result = sampleResult(request.request?.prompt ?? "")
                if request.stream == true { emit(.taskEnded(r.result!)) }
                return r
            case .history:
                try? await Task.sleep(nanoseconds: UInt64(request.limit ?? 0) * 1_000_000)
                var r = IPCResponse(); r.taskId = "slept-\(request.limit ?? 0)"
                return r
            default:
                return .failure("unsupported: \(request.op.rawValue)")
            }
        }
    }

    @Test func pingRoundTripAndSocketPermissions() throws {
        let path = tempSocket()
        let server = echoServer(path)
        try server.start()
        defer { server.stop() }
        let mode = (try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue
        #expect(mode == 0o600)
        let r = try IPCClient.call(path: path, IPCRequest(id: "abc", op: .ping), timeout: 2)
        #expect(r.ok && r.id == "abc" && r.version == "9.9" && r.pid == getpid() && r.phase == .idle)
        #expect(IPCClient.ping(path: path)?.version == "9.9")
    }

    @Test func streamingRunDeliversEventsThenResponse() throws {
        let path = tempSocket()
        let server = echoServer(path)
        try server.start()
        defer { server.stop() }
        var events: [String] = []
        let r = try IPCClient.call(path: path, IPCRequest(op: .run, request: TaskRequest(prompt: "hello"), stream: true), timeout: 3) {
            events.append($0.name)
        }
        #expect(events == ["taskStarted", "command", "taskEnded"])
        #expect(r.ok && r.result?.id == "hello")

        var quiet: [String] = []
        let r2 = try IPCClient.call(path: path, IPCRequest(op: .run, request: TaskRequest(prompt: "x")), timeout: 3) { quiet.append($0.name) }
        #expect(quiet.isEmpty && r2.result?.id == "x")
    }

    @Test func errorsAndBadRequestsGetAResponse() throws {
        let path = tempSocket()
        let server = echoServer(path)
        try server.start()
        defer { server.stop() }
        let r = try IPCClient.call(path: path, IPCRequest(op: .quit), timeout: 2)
        #expect(!r.ok && r.error == "unsupported: quit")

        // The connection stays usable after an error response.
        let client = IPCClient(path: path)
        try client.connect()
        defer { client.close() }
        #expect(try client.call(IPCRequest(id: "bad", op: .stop), timeout: 2).ok == false)
        try client.send(IPCRequest(id: "ok1", op: .ping))
        guard case .response(let first)? = try client.next(timeout: 2) else { Issue.record("no response"); return }
        #expect(first.id == "ok1")
    }

    @Test func malformedLineIsAnsweredWithAnError() throws {
        let path = tempSocket()
        let server = echoServer(path)
        try server.start()
        defer { server.stop() }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { Darwin.close(fd) }
        var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        #expect(rc == 0)
        let bad = Array(#"{"id":"q7","op":"fly"}"#.utf8) + [0x0A]
        #expect(write(fd, bad, bad.count) == bad.count)
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = read(fd, &buf, buf.count)
        let obj = json(Data(buf[0..<max(0, n)]))
        #expect(obj["ok"] as? Bool == false)
        #expect(obj["id"] as? String == "q7")
        #expect((obj["error"] as? String)?.hasPrefix("bad request") == true)
    }

    @Test func concurrentClientsAreServedIndependently() async throws {
        let path = tempSocket()
        let server = echoServer(path)
        try server.start()
        defer { server.stop() }
        let started = Date()
        let ids = try await withThrowingTaskGroup(of: String.self) { group -> [String] in
            for i in 0..<8 {
                group.addTask {
                    try await withCheckedThrowingContinuation { cont in
                        DispatchQueue.global().async {
                            do {
                                let r = try IPCClient.call(path: path, IPCRequest(op: .history, limit: 150 + i), timeout: 5)
                                cont.resume(returning: r.taskId ?? "")
                            } catch { cont.resume(throwing: error) }
                        }
                    }
                }
            }
            var out: [String] = []
            for try await id in group { out.append(id) }
            return out
        }
        #expect(Set(ids) == Set((0..<8).map { "slept-\(150 + $0)" }))
        #expect(Date().timeIntervalSince(started) < 1.0)     // 8 × 150 ms handled in parallel, not serially
    }

    @Test func oneConnectionCanCarryOverlappingRequests() throws {
        let path = tempSocket()
        let server = echoServer(path)
        try server.start()
        defer { server.stop() }
        let client = IPCClient(path: path)
        try client.connect()
        try client.send(IPCRequest(id: "slow", op: .history, limit: 200))
        try client.send(IPCRequest(id: "fast", op: .ping))
        var order: [String] = []
        while order.count < 2, case .response(let r)? = try client.next(timeout: 3) { order.append(r.id) }
        #expect(order == ["fast", "slow"])
    }

    @Test func staleSocketIsReplacedAndLiveServerIsDetected() throws {
        let path = tempSocket()
        let first = echoServer(path)
        try first.start()
        first.stop()
        #expect(!FileManager.default.fileExists(atPath: path))
        FileManager.default.createFile(atPath: path, contents: nil)          // leftover file nobody listens on
        #expect(IPCClient.ping(path: path, timeout: 0.3) == nil)

        let server = echoServer(path)
        try server.start()
        defer { server.stop() }
        #expect(IPCClient.ping(path: path) != nil)

        let second = echoServer(path)
        #expect(throws: IPCError.alreadyRunning) { try second.start() }
        #expect(IPCClient.ping(path: path) != nil)                           // the live server was left alone
    }

    @Test func stopRemovesTheSocketAndDisconnectsClients() throws {
        let path = tempSocket()
        let server = echoServer(path)
        try server.start()
        let client = IPCClient(path: path)
        try client.connect()
        _ = try client.call(IPCRequest(op: .ping), timeout: 2)
        server.stop()
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(try client.next(timeout: 2) == nil)
        #expect(throws: (any Error).self) { try IPCClient.call(path: path, IPCRequest(op: .ping), timeout: 0.5) }
    }

    @Test func overlongSocketPathIsRejected() {
        let server = IPCServer(path: "/tmp/" + String(repeating: "x", count: 120) + ".sock") { _, _ in IPCResponse() }
        #expect(throws: (any Error).self) { try server.start() }
    }
}
