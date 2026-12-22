import Foundation
import Testing
@testable import SkyCore

private func tempSocket() -> String { "/tmp/skc-\(UUID().uuidString.prefix(8)).sock" }

private func rawConnect(_ path: String) -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
    _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    return fd
}

private func until(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline { if condition() { return true }; try? await Task.sleep(nanoseconds: 10_000_000) }
    return condition()
}

@Suite struct IPCRobustnessTests {
    /// Finding 4: a waiting request is cancelled when its client goes away.
    @Test func disconnectCancelsTheWaitingRequest() async throws {
        let path = tempSocket()
        let cancelled = Locked(false), entered = Locked(false)
        let server = IPCServer(path: path) { _, _ in
            entered.set(true)
            await withTaskCancellationHandler {
                while !Task.isCancelled { try? await Task.sleep(nanoseconds: 5_000_000) }
            } onCancel: { cancelled.set(true) }
            return IPCResponse()
        }
        try server.start()
        defer { server.stop() }
        let client = IPCClient(path: path)
        try client.connect()
        try client.send(IPCRequest(op: .run, request: TaskRequest(prompt: "x")))
        #expect(await until(2) { entered.get() })
        #expect(!cancelled.get())
        client.close()                                   // SIGKILLed CLI
        #expect(await until(2) { cancelled.get() })
    }

    /// Finding 10: a client that never reads cannot block the emitter; it is dropped once its backlog is full.
    @Test func aClientThatStopsReadingNeverBlocksTheHandler() async throws {
        let path = tempSocket()
        let finished = Locked(false)
        let server = IPCServer(path: path) { request, emit in
            guard request.op == .run else { return IPCResponse() }
            let chunk = String(repeating: "x", count: 4000)
            for _ in 0..<1500 { emit(.modelText(chunk)) }        // ~6 MB, far beyond any socket buffer
            finished.set(true)
            return IPCResponse()
        }
        try server.start()
        defer { server.stop() }
        let fd = rawConnect(path)
        defer { Darwin.close(fd) }
        let line = try IPCCodec.line(IPCRequest(op: .run, request: TaskRequest(prompt: "x"), stream: true))
        _ = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        #expect(await until(5) { finished.get() })                // … and never reads a byte
        #expect(IPCClient.ping(path: path, timeout: 2) != nil)     // the server still serves others
    }

    /// Finding 11: a response that cannot be encoded is answered with an error, not with silence.
    @Test func unencodableResponseBecomesAnError() throws {
        let path = tempSocket()
        let server = IPCServer(path: path) { _, _ in
            var r = IPCResponse()
            r.observation = IPCObservation(app: "a", bundleID: "b", window: "", screen: Point(x: 1, y: 1),
                                           cursor: Point(x: .infinity, y: 0), secureInput: false, elements: [])
            return r
        }
        try server.start()
        defer { server.stop() }
        let r = try IPCClient.call(path: path, IPCRequest(id: "o1", op: .observe), timeout: 2)
        #expect(!r.ok && r.id == "o1")
        #expect(r.error?.contains("could not be encoded") == true)
    }

    /// Finding 16: event kinds from a newer app are skipped; the build stamp travels in the ping answer.
    @Test func unknownEventsAreSkippedAndBuildStampRoundTrips() throws {
        guard case .unknownEvent(let id, let name) = try IPCCodec.decodeMessage(Data(#"{"id":"r1","event":"hologram","x":1}"#.utf8)) else {
            Issue.record("not skipped"); return
        }
        #expect(id == "r1" && name == "hologram")
        var pong = IPCResponse(id: "p")
        pong.build = "v1-3-gabc.42.20261222T100000Z"
        guard case .response(let back) = try IPCCodec.decodeMessage(try IPCCodec.line(pong)) else { Issue.record("no response"); return }
        #expect(back.build == pong.build)
        guard case .response(let old) = try IPCCodec.decodeMessage(Data(#"{"id":"p","ok":true,"version":"0.1.0"}"#.utf8)) else { return }
        #expect(old.build == nil)
    }

    /// Finding 19: losing the bind race is reported as "already running", never as a server without a socket.
    @Test func secondServerOnALiveSocketIsAlreadyRunning() throws {
        let path = tempSocket()
        let first = IPCServer(path: path) { _, _ in IPCResponse() }
        try first.start()
        defer { first.stop() }
        let second = IPCServer(path: path) { _, _ in IPCResponse() }
        #expect(throws: IPCError.alreadyRunning) { try second.start() }
        #expect(!second.isRunning)
        #expect(IPCClient.ping(path: path, timeout: 2) != nil)
    }
}

@Suite struct BuildInfoTests {
    @Test func stampComesFromTheBundlePlistElseFromTheBinary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skc-build-\(UUID().uuidString.prefix(8))")
        let macos = root.appendingPathComponent("X.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let binary = macos.appendingPathComponent("SkyClaudeApp")
        try Data("one".utf8).write(to: binary)

        let bare = try #require(BuildInfo.stamp(forAppBinary: binary.path))
        #expect(bare.hasPrefix("dev-") && bare.hasSuffix("-3"))
        try Data("longer".utf8).write(to: binary)
        #expect(BuildInfo.stamp(forAppBinary: binary.path) != bare)           // a rebuild changes the stamp

        let plist = try PropertyListSerialization.data(fromPropertyList: [BuildInfo.plistKey: "abc.7.20261222T000000Z"], format: .xml, options: 0)
        try plist.write(to: root.appendingPathComponent("X.app/Contents/Info.plist"))
        #expect(BuildInfo.stamp(forAppBinary: binary.path) == "abc.7.20261222T000000Z")
        #expect(BuildInfo.stamp(forAppBinary: root.appendingPathComponent("missing").path) == nil)
    }
}

@Suite struct HotkeySettingsTests {
    /// Finding 22.
    @Test func stopHotkeyNeverEqualsTheLauncherHotkey() {
        var s = AppSettings()
        s.hotkey = "ctrl+opt+k"; s.stopHotkey = "opt+ctrl+K"
        s.normalize()
        #expect(s.hotkey == "ctrl+opt+k" && s.stopHotkey == AppSettings().stopHotkey)

        s = AppSettings()
        s.hotkey = AppSettings().stopHotkey; s.stopHotkey = AppSettings().stopHotkey
        s.normalize()
        #expect(s.stopHotkey == AppSettings.alternateStopHotkey)
        #expect(KeyNames.normalize(s.stopHotkey) != nil && KeyNames.normalize(s.stopHotkey) != KeyNames.normalize(s.hotkey))

        s = AppSettings()
        s.normalize()
        #expect(s == AppSettings())
    }
}

@Suite struct RedactingPerceiverTests {
    private func observation(bundle: String) -> Observation {
        Observation(frame: Frame(jpeg: Data([1, 2, 3]), width: 10, height: 10, timestamp: Date()), screenSize: Point(x: 100, y: 100),
                    appName: "App", bundleID: bundle, windowTitle: "Vault — Bank login",
                    elements: [AXElementInfo(id: 1, role: "textfield", title: "Password", value: "hunter2",
                                             frame: Rect(x: 1, y: 1, width: 10, height: 10))],
                    secureInputActive: false, cursor: Point(x: 5, y: 5))
    }

    /// Finding 15.
    @Test func credentialAppInFrontIsBlanked() async throws {
        let hidden = SafetyPolicy.defaultForbidden.first!
        let p = RedactingPerceiver(FakePerceiver(observation(bundle: hidden)))
        let o = try await p.observe(includeImage: true)
        #expect(o.frame == nil && o.elements.isEmpty)
        #expect(o.windowTitle == "(hidden: credential manager in front)")
        #expect(o.bundleID == hidden && RedactingPerceiver.isRedacted(o))
        let message = Prompts.turnMessage(task: "t", results: [], notes: [], observation: o)
        #expect(!message.contains("hunter2") && !message.contains("Bank login"))
    }

    @Test func otherAppsPassThroughUntouched() async throws {
        let p = RedactingPerceiver(FakePerceiver(observation(bundle: "com.apple.TextEdit")), liveBundleID: { "com.apple.TextEdit" })
        let o = try await p.observe(includeImage: true)
        #expect(o.frame != nil && o.elements.count == 1 && o.windowTitle == "Vault — Bank login")
        #expect(!RedactingPerceiver.isRedacted(o))
    }

    @Test func appThatCameForwardDuringTheObservationIsHiddenToo() async throws {
        let hidden = SafetyPolicy.defaultForbidden.first!
        let p = RedactingPerceiver(FakePerceiver(observation(bundle: "com.apple.TextEdit")), liveBundleID: { hidden })
        let o = try await p.observe(includeImage: true)
        #expect(o.frame == nil && o.elements.isEmpty && o.bundleID == hidden)
    }
}
