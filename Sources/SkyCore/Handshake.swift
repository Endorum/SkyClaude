import Foundation

/// What the CLI does about an app that already answers on the socket.
public enum Handshake {
    public enum Decision: Equatable, Sendable {
        /// Same build, or nothing to compare against.
        case use
        /// Another install is running and speaks our protocol: talk to it, but say so (one line).
        case useWithWarning(String)
        /// Our own install, rebuilt since the app started, and the app is free: quit and relaunch it.
        case restart(String)
        /// Cannot be used and must not be replaced.
        case refuse(String)
    }

    /// - Parameters:
    ///   - runningPath: resolved executable path of the answering app, nil when unknown.
    ///   - ownBinary: resolved path of the app binary this CLI would launch, nil when it cannot be located.
    ///   - ownStamp: build stamp of a binary on disk.
    ///
    /// The running app is replaced only when it was launched from this CLI's own bundle. An app from another
    /// checkout or install is never quit on the user's behalf: that would swap one install for another, drop its
    /// launch arguments and move its privacy permissions to the calling terminal.
    public static func decide(pong: IPCResponse, runningPath: String?, ownBinary: String?,
                              ownStamp: (String) -> String?) -> Decision {
        guard let ownBinary, let expected = ownStamp(ownBinary) else { return .use }
        let running = pong.build ?? "a build without a stamp"
        let sameInstall = runningPath == ownBinary
        if sameInstall {
            if pong.build == expected { return .use }
            let occupied = (pong.phase != nil && pong.phase != .idle) || pong.busy == true
            if occupied {
                return .refuse("the running SkyClaude (\(running)) is older than this CLI (\(expected)) and it is in use "
                               + "(a task, direct actions or an open prompt). Wait or `skyclaude stop`, then `skyclaude app restart`.")
            }
            return .restart("the running app is \(running), this CLI belongs to \(expected) — restarting the app")
        }
        let location = runningPath ?? "an unknown location"
        guard pong.protocolVersion == SkyClaudeInfo.protocolVersion else {
            return .refuse("another SkyClaude install is running (\(location), \(running)) and speaks a different protocol than this "
                           + "CLI (\(expected)). Use that install's own `skyclaude`, or quit it and start again.")
        }
        if pong.build == expected { return .use }
        return .useWithWarning("using the running SkyClaude from another install (\(location), \(running)); "
                               + "this CLI belongs to \(expected). It is left running.")
    }
}
