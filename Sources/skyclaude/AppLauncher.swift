import Foundation
import SkyCore

/// Finds and starts SkyClaude.app's main binary.
enum AppLauncher {
    struct LaunchError: Error, CustomStringConvertible {
        var message: String
        var description: String { message }
    }

    /// Name of the app's main binary, both in the bundle and in a SwiftPM build folder. It is not "SkyClaude":
    /// on a case-insensitive volume that would be the same file as this CLI (`skyclaude`) in Contents/MacOS.
    static let appBinaryName = "SkyClaudeApp"

    /// The app's main executable: `SKYCLAUDE_APP` (an .app bundle or a binary), else the binary next to this
    /// CLI's real location (the CLI lives in SkyClaude.app/Contents/MacOS/skyclaude; `~/.local/bin/skyclaude` is a symlink).
    static func locateAppBinary(environment: [String: String] = ProcessInfo.processInfo.environment) throws -> String {
        if let override = environment["SKYCLAUDE_APP"], !override.isEmpty {
            let candidates = override.hasSuffix(".app")
                ? [override + "/Contents/MacOS/" + appBinaryName]
                : [override, override + "/Contents/MacOS/" + appBinaryName]
            for c in candidates where isExecutableFile(c) { return c }
            throw LaunchError(message: "SKYCLAUDE_APP does not point to SkyClaude.app or its binary: \(override)")
        }
        let own = URL(fileURLWithPath: executablePath()).resolvingSymlinksInPath()
        let candidate = own.deletingLastPathComponent().appendingPathComponent(appBinaryName).path
        if isExecutableFile(candidate) { return candidate }
        throw LaunchError(message: "cannot find SkyClaude.app next to \(own.path). Build it with scripts/build-app.sh "
                          + "or set SKYCLAUDE_APP to the app bundle.")
    }

    private static func isExecutableFile(_ path: String) -> Bool {
        FileManager.default.isExecutableFile(atPath: path) && !FileManager.default.isDirectory(path)
    }

    static func executablePath() -> String {
        var size: UInt32 = 0
        _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return CommandLine.arguments[0] }
        return String(cString: buffer)
    }

    /// Starts the app binary directly as a detached child (own session, stdio on /dev/null). Not via
    /// LaunchServices: as a child of this process, macOS attributes its privacy permissions to the calling terminal.
    @discardableResult
    static func spawn(binary: String, arguments: [String]) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

        let argv: [UnsafeMutablePointer<CChar>?] = ([binary] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, binary, &actions, &attr, argv, environ)
        guard rc == 0 else { throw LaunchError(message: "could not start \(binary): \(String(cString: strerror(rc)))") }
        return pid
    }

    /// Path of the executable of a running process (for apps that do not report it in their ping yet).
    static func executablePath(ofPID pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path
    }

    static func warn(_ message: String) { FileHandle.standardError.write(Data((message + "\n").utf8)) }

    /// Makes sure the app answers on `socket`; starts it when needed and waits up to `timeout` seconds.
    @discardableResult
    static func ensureRunning(socket: String, customSocket: Bool, timeout: Double = 8,
                              environment: [String: String] = ProcessInfo.processInfo.environment) throws -> IPCResponse {
        if let pong = IPCClient.ping(path: socket, timeout: 1) {
            switch Handshake.decide(pong: pong, runningPath: pong.executable ?? pong.pid.flatMap(executablePath(ofPID:)),
                                    ownBinary: (try? locateAppBinary(environment: environment)).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path },
                                    ownStamp: { BuildInfo.stamp(forAppBinary: $0) }) {
            case .use:
                return pong
            case .useWithWarning(let message):
                warn("skyclaude: " + message)
                return pong
            case .refuse(let message):
                throw LaunchError(message: message)
            case .restart(let message):
                warn("skyclaude: " + message)
                _ = try? IPCClient.call(path: socket, IPCRequest(op: .quit), timeout: 5)
                let gone = Date().addingTimeInterval(6)
                while Date() < gone, IPCClient.ping(path: socket, timeout: 0.5) != nil { usleep(100_000) }
                guard IPCClient.ping(path: socket, timeout: 0.5) == nil else {
                    throw LaunchError(message: "the running SkyClaude did not quit; end it and try again")
                }
            }
        }
        let binary = try locateAppBinary(environment: environment)
        var args: [String] = []
        if customSocket { args += ["--socket", socket] }
        if let extra = environment["SKYCLAUDE_APP_ARGS"] { args += extra.split(separator: " ").map(String.init) }
        let pid = try spawn(binary: binary, arguments: args)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let pong = IPCClient.ping(path: socket, timeout: 0.5) { return pong }
            var status: Int32 = 0
            if waitpid(pid, &status, WNOHANG) == pid {
                throw LaunchError(message: "SkyClaude exited right after launch (status \(status >> 8)). See \(IPCPaths.logDirectory.path)/app.log")
            }
            usleep(100_000)
        }
        throw LaunchError(message: "SkyClaude did not answer within \(Int(timeout)) s. See \(IPCPaths.logDirectory.path)/app.log")
    }
}

extension FileManager {
    func isDirectory(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }
}
