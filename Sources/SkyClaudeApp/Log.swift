import Foundation

/// Append-only log file with size-based rotation (app.log → app.1.log at 5 MB). Thread-safe.
final class Log: @unchecked Sendable {
    enum Level: Int, Comparable {
        case debug, info, warn, error
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
        init?(name: String) {
            switch name.lowercased() {
            case "debug": self = .debug
            case "info": self = .info
            case "warn", "warning": self = .warn
            case "error": self = .error
            default: return nil
            }
        }
        var label: String { ["DEBUG", "INFO ", "WARN ", "ERROR"][rawValue] }
    }

    static var shared = Log(url: nil, level: .info)

    private let url: URL?
    private let level: Level
    private let maxBytes: UInt64
    private let queue = DispatchQueue(label: "skyclaude.log")
    private var handle: FileHandle?
    private var size: UInt64 = 0
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    init(url: URL?, level: Level, maxBytes: UInt64 = 5 * 1024 * 1024) {
        self.url = url; self.level = level; self.maxBytes = maxBytes
        queue.sync { open() }
    }

    private func open() {
        guard let url else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        handle = try? FileHandle(forWritingTo: url)
        size = (try? handle?.seekToEnd()) ?? 0
    }

    private func rotate() {
        guard let url else { return }
        try? handle?.close()
        handle = nil
        let old = url.deletingPathExtension().appendingPathExtension("1.log")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: url, to: old)
        open()
    }

    func write(_ level: Level, _ message: @autoclosure () -> String) {
        guard level >= self.level else { return }
        let text = message()
        let now = Date()
        queue.async { [self] in
            let line = Data("\(formatter.string(from: now)) \(level.label) \(text)\n".utf8)
            if size + UInt64(line.count) > maxBytes { rotate() }
            try? handle?.write(contentsOf: line)
            size += UInt64(line.count)
        }
    }

    /// Blocks until everything logged so far is on disk (used before exit).
    func flush() { queue.sync { try? handle?.synchronize() } }

    static func debug(_ m: @autoclosure () -> String) { shared.write(.debug, m()) }
    static func info(_ m: @autoclosure () -> String) { shared.write(.info, m()) }
    static func warn(_ m: @autoclosure () -> String) { shared.write(.warn, m()) }
    static func error(_ m: @autoclosure () -> String) { shared.write(.error, m()) }
}
