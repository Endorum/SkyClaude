import Foundation
import SkyCore

/// File search through the Spotlight index (`mdfind`), without touching the UI.
public final class SpotlightSearch: FileSearcher, @unchecked Sendable {
    /// Path fragments that are never interesting (caches, build output, app internals).
    static let noise = ["/Library/", "/node_modules/", "/.build/", "/.git/", "/DerivedData/", "/.Trash/", ".app/Contents/",
                        "/Caches/", "/.cache/", "/__pycache__/", "/.venv/", "/venv/", "/Pods/", "/buildtrees/", "/vcpkg/",
                        "/build/", "/dist/", "/target/", "/.gradle/", "/.npm/", "/.cargo/", "/site-packages/"]

    static let documentExtensions: Set<String> = [
        "pdf", "txt", "md", "rtf", "rtfd", "doc", "docx", "odt", "pages", "xls", "xlsx", "ods", "numbers", "csv",
        "ppt", "pptx", "odp", "key", "eml", "emlx", "msg", "epub", "tex", "html", "htm", "note", "mindnode", "drawio",
    ]

    static func isDocument(_ path: String) -> Bool {
        documentExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    public init() {}

    public func search(_ query: String, limit: Int) async -> [FileHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let home = NSHomeDirectory()
        // File and folder names first, then full-text; each bounded in time and size.
        let byName = await SpotlightSearch.mdfind(["-onlyin", home, "-name", q])
        var paths = SpotlightSearch.rank(byName, query: q)
        if paths.count < limit {
            // Full-text matches only count for things a person would call a document (not code, logs or images).
            let byContent = await SpotlightSearch.mdfind(["-onlyin", home, q])
            for p in SpotlightSearch.rank(byContent.filter(SpotlightSearch.isDocument), query: q) where !paths.contains(p) {
                paths.append(p)
            }
        }
        return paths.prefix(limit).map { path in
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
            return FileHit(path: path, isFolder: isDirectory.boolValue, modified: modified)
        }
    }

    /// Drops noise and orders by how well the file name matches, then by depth (shallower first).
    static func rank(_ paths: [String], query: String) -> [String] {
        let words = query.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
        func score(_ path: String) -> (Int, Int) {
            let name = (path as NSString).lastPathComponent.lowercased()
            let hits = words.filter { name.contains($0) }.count
            return (-hits, path.components(separatedBy: "/").count)
        }
        // iCloud Drive lives under ~/Library/Mobile Documents and is the one part of Library that holds documents.
        func isNoise(_ p: String) -> Bool {
            let checked = p.replacingOccurrences(of: "/Library/Mobile Documents/", with: "/iCloud/")
            return noise.contains { checked.contains($0) }
        }
        return paths.filter { p in !isNoise(p) && !(p as NSString).lastPathComponent.hasPrefix(".") }
            .sorted { score($0) < score($1) }
    }

    static func mdfind(_ arguments: [String], timeout: Double = 3, maxResults: Int = 400) async -> [String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
                process.arguments = arguments
                let out = Pipe()
                process.standardOutput = out
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch { continuation.resume(returning: []); return }
                let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
                let data = out.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                killer.cancel()
                let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").prefix(maxResults).map(String.init)
                continuation.resume(returning: lines)
            }
        }
    }
}
