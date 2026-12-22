import Foundation

/// Keeps credential apps out of what the model and the trace get to see. While an app from `hiddenBundleIDs` is
/// frontmost, the observation carries no screenshot, no elements and no window title — only the fact that such an
/// app is in front. Actions on it are refused separately by `SafetyPolicy`.
public final class RedactingPerceiver: Perceiver, @unchecked Sendable {
    public static let hiddenNote = "(hidden: credential manager in front)"

    private let base: Perceiver
    private let hiddenBundleIDs: Set<String>
    private let liveBundleID: (@Sendable () -> String)?

    /// `liveBundleID` re-reads the frontmost app after the frame was taken, so an app that came forward while the
    /// observation was being assembled is hidden as well.
    public init(_ base: Perceiver, hiddenBundleIDs: Set<String> = SafetyPolicy.defaultForbidden,
                liveBundleID: (@Sendable () -> String)? = nil) {
        self.base = base; self.hiddenBundleIDs = hiddenBundleIDs; self.liveBundleID = liveBundleID
    }

    public func observe(includeImage: Bool) async throws -> Observation {
        // Ask before looking as well: if the credential app is already in front, its screen is never captured.
        let before = liveBundleID?() ?? ""
        var observation = try await base.observe(includeImage: includeImage && !hiddenBundleIDs.contains(before))
        let after = liveBundleID?() ?? observation.bundleID
        guard let hidden = [before, observation.bundleID, after].first(where: { hiddenBundleIDs.contains($0) }) else {
            return observation
        }
        observation.frame = nil
        observation.elements = []
        observation.windowTitle = Self.hiddenNote
        if !hiddenBundleIDs.contains(observation.bundleID) { observation.bundleID = hidden; observation.appName = "" }
        return observation
    }

    /// True when this observation was blanked by `observe`.
    public static func isRedacted(_ observation: Observation) -> Bool { observation.windowTitle == hiddenNote }

    public func waitForSettle(quiet: Double, timeout: Double) async { await base.waitForSettle(quiet: quiet, timeout: timeout) }
    public func waitForChange(timeout: Double) async -> Bool { await base.waitForChange(timeout: timeout) }
}
