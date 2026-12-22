import Foundation

/// Identifies one build of the app binary, so the CLI can tell that the running app is not the one on disk
/// (after a rebuild the old process would otherwise keep serving).
public enum BuildInfo {
    public static let plistKey = "SkyClaudeBuildStamp"

    /// Stamp of the app binary at `path`: the value `scripts/build-app.sh` wrote into the bundle's Info.plist
    /// (git describe + build number + build time), else — for a bare SwiftPM build — size and modification time of
    /// the binary itself. nil when the file does not exist.
    public static func stamp(forAppBinary path: String) -> String? {
        let binary = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let plist = binary.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        if let data = try? Data(contentsOf: plist),
           let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let stamp = dict[plistKey] as? String, !stamp.isEmpty {
            return stamp
        }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: binary.path),
              let modified = attributes[.modificationDate] as? Date else { return nil }
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        return "dev-\(Int64(modified.timeIntervalSince1970))-\(size)"
    }
}
