import Foundation
import SQLite3

// MARK: - Records

public struct TaskRecord: Codable, Equatable, Sendable {
    public var id: String
    public var prompt: String
    public var mode: TaskMode
    public var model: String
    public var status: TaskStatus
    public var summary: String
    public var turns: Int
    public var actions: Int
    public var seconds: Double
    public var costUSD: Double
    public var startedAt: Date
    public var endedAt: Date?

    public init(id: String, prompt: String, mode: TaskMode, model: String, status: TaskStatus, summary: String,
                turns: Int, actions: Int, seconds: Double, costUSD: Double, startedAt: Date, endedAt: Date?) {
        self.id = id; self.prompt = prompt; self.mode = mode; self.model = model; self.status = status
        self.summary = summary; self.turns = turns; self.actions = actions; self.seconds = seconds
        self.costUSD = costUSD; self.startedAt = startedAt; self.endedAt = endedAt
    }
}

public struct TaskStoreError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

// MARK: - Store

/// Task history in `<directory>/tasks.sqlite3`. All access is serialised by a lock.
public final class TaskStore: @unchecked Sendable {
    private static let schemaVersion: Int32 = 1
    private static let columns = "id, prompt, mode, model, status, summary, turns, actions, seconds, cost_usd, started_at, ended_at"

    private let directory: URL
    private let lock = NSLock()
    private var db: OpaquePointer?

    /// Creates the directory, opens `<directory>/tasks.sqlite3` in WAL mode and migrates the schema.
    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("tasks.sqlite3").path
        let rc = sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard rc == SQLITE_OK else {
            let err = TaskStoreError("cannot open \(path): \(db.map { String(cString: sqlite3_errmsg($0)) } ?? "error \(rc)")")
            sqlite3_close_v2(db)
            db = nil
            throw err
        }
        sqlite3_busy_timeout(db, 3000)
        do {
            try exec("PRAGMA journal_mode=WAL")
            try migrate()
        } catch {
            sqlite3_close_v2(db)
            db = nil
            throw error
        }
    }

    deinit { sqlite3_close_v2(db) }

    public func begin(id: String, request: TaskRequest, startedAt: Date) throws {
        try locked {
            try run("INSERT INTO tasks (\(Self.columns)) VALUES (?, ?, ?, ?, ?, '', 0, 0, 0, 0, ?, NULL)",
                    [.text(id), .text(request.prompt), .text(request.mode.rawValue), .text(request.model),
                     .text(TaskStatus.running.rawValue), .real(startedAt.timeIntervalSinceReferenceDate)])
        }
    }

    public func finish(_ result: TaskResult, endedAt: Date) throws {
        try locked {
            try run("UPDATE tasks SET status = ?, summary = ?, turns = ?, actions = ?, seconds = ?, cost_usd = ?, ended_at = ? WHERE id = ?",
                    [.text(result.status.rawValue), .text(result.summary), .int(result.turns), .int(result.actions),
                     .real(result.seconds), .real(result.usage.costUSD), .real(endedAt.timeIntervalSinceReferenceDate),
                     .text(result.id)])
            guard sqlite3_changes(db) > 0 else { throw TaskStoreError("unknown task: \(result.id)") }
        }
    }

    /// Newest first (by start time; ties broken by insertion order).
    public func recent(limit: Int) throws -> [TaskRecord] {
        guard limit > 0 else { return [] }
        return try locked {
            try query("SELECT \(Self.columns) FROM tasks ORDER BY started_at DESC, rowid DESC LIMIT ?", [.int(limit)])
        }
    }

    /// Looks up a task by exact id, or by an id prefix that matches exactly one task.
    public func get(id: String) throws -> TaskRecord? {
        guard !id.isEmpty else { return nil }
        return try locked {
            if let exact = try query("SELECT \(Self.columns) FROM tasks WHERE id = ?", [.text(id)]).first { return exact }
            let matches = try query("SELECT \(Self.columns) FROM tasks WHERE substr(id, 1, length(?)) = ? LIMIT 2",
                                    [.text(id), .text(id)])
            return matches.count == 1 ? matches[0] : nil
        }
    }

    /// At app start: tasks still marked running belong to a previous process and are marked stopped.
    public func markStaleRunningAsStopped() throws {
        try locked {
            try run("UPDATE tasks SET status = ? WHERE status = ?",
                    [.text(TaskStatus.stopped.rawValue), .text(TaskStatus.running.rawValue)])
        }
    }

    /// `<directory>/tasks/<id>/`, created on demand.
    public func taskDirectory(id: String) -> URL {
        let url = directory.appendingPathComponent("tasks", isDirectory: true).appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: SQLite plumbing

    private enum Bind {
        case text(String), int(Int), real(Double)
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private var lastError: String { db.map { String(cString: sqlite3_errmsg($0)) } ?? "database closed" }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw TaskStoreError("sqlite: \(lastError)") }
    }

    private func prepare(_ sql: String, _ binds: [Bind]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw TaskStoreError("sqlite: \(lastError)")
        }
        for (i, bind) in binds.enumerated() {
            let n = Int32(i + 1)
            let rc: Int32
            switch bind {
            case let .text(s): rc = sqlite3_bind_text(stmt, n, s, -1, Self.transient)
            case let .int(v): rc = sqlite3_bind_int64(stmt, n, Int64(v))
            case let .real(v): rc = sqlite3_bind_double(stmt, n, v)
            }
            guard rc == SQLITE_OK else {
                sqlite3_finalize(stmt)
                throw TaskStoreError("sqlite: \(lastError)")
            }
        }
        return stmt
    }

    private func run(_ sql: String, _ binds: [Bind] = []) throws {
        let stmt = try prepare(sql, binds)
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw TaskStoreError("sqlite: \(lastError)") }
    }

    private func query(_ sql: String, _ binds: [Bind] = []) throws -> [TaskRecord] {
        let stmt = try prepare(sql, binds)
        defer { sqlite3_finalize(stmt) }
        func text(_ col: Int32) -> String { sqlite3_column_text(stmt, col).map { String(cString: $0) } ?? "" }
        var out: [TaskRecord] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw TaskStoreError("sqlite: \(lastError)") }
            out.append(TaskRecord(
                id: text(0), prompt: text(1),
                mode: TaskMode(rawValue: text(2)) ?? .doIt,
                model: text(3),
                status: TaskStatus(rawValue: text(4)) ?? .failed,
                summary: text(5),
                turns: Int(sqlite3_column_int64(stmt, 6)),
                actions: Int(sqlite3_column_int64(stmt, 7)),
                seconds: sqlite3_column_double(stmt, 8),
                costUSD: sqlite3_column_double(stmt, 9),
                startedAt: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(stmt, 10)),
                endedAt: sqlite3_column_type(stmt, 11) == SQLITE_NULL
                    ? nil : Date(timeIntervalSinceReferenceDate: sqlite3_column_double(stmt, 11))))
        }
        return out
    }

    private func userVersion() throws -> Int32 {
        let stmt = try prepare("PRAGMA user_version", [])
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw TaskStoreError("sqlite: \(lastError)") }
        return sqlite3_column_int(stmt, 0)
    }

    private func migrate() throws {
        let version = try userVersion()
        guard version <= Self.schemaVersion else {
            throw TaskStoreError("tasks.sqlite3 has schema version \(version), newer than this build supports (\(Self.schemaVersion))")
        }
        if version < 1 {
            // Timestamps are seconds since the Foundation reference date (2001-01-01 UTC), so Dates round-trip exactly.
            try exec("""
                BEGIN IMMEDIATE;
                CREATE TABLE IF NOT EXISTS tasks (
                    id TEXT PRIMARY KEY NOT NULL,
                    prompt TEXT NOT NULL,
                    mode TEXT NOT NULL,
                    model TEXT NOT NULL,
                    status TEXT NOT NULL,
                    summary TEXT NOT NULL DEFAULT '',
                    turns INTEGER NOT NULL DEFAULT 0,
                    actions INTEGER NOT NULL DEFAULT 0,
                    seconds REAL NOT NULL DEFAULT 0,
                    cost_usd REAL NOT NULL DEFAULT 0,
                    started_at REAL NOT NULL,
                    ended_at REAL
                );
                CREATE INDEX IF NOT EXISTS tasks_started_at ON tasks (started_at);
                PRAGMA user_version = 1;
                COMMIT;
                """)
        }
    }
}

// MARK: - Trace

/// Appends to `<task directory>/trace.jsonl` and stores frames under `frames/`. Thread-safe; write errors are swallowed
/// (tracing must never break a task).
public final class TraceWriter: @unchecked Sendable {
    private let directory: URL
    private let lock = NSLock()
    private let handle: FileHandle
    private let formatter: ISO8601DateFormatter

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("trace.jsonl")
        if !FileManager.default.fileExists(atPath: file.path) {
            try Data().write(to: file)
        }
        handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    deinit { try? handle.close() }

    /// One JSON object per line: "t" (ISO8601 UTC with ms), "kind", then the fields sorted by name.
    /// Fields named "t" or "kind" are written as "_t" / "_kind".
    public func log(_ kind: String, _ fields: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        var line = "{\"t\":\(jsonQuoted(formatter.string(from: Date()))),\"kind\":\(jsonQuoted(kind))"
        for key in fields.keys.sorted() {
            let name = key == "t" || key == "kind" ? "_" + key : key
            line += ",\(jsonQuoted(name)):\(jsonQuoted(fields[key] ?? ""))"
        }
        line += "}\n"
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(line.utf8))
    }

    /// Writes `frames/turn-003.jpg`.
    public func saveFrame(_ jpeg: Data, turn: Int) {
        lock.lock()
        defer { lock.unlock() }
        let frames = directory.appendingPathComponent("frames", isDirectory: true)
        try? FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        try? jpeg.write(to: frames.appendingPathComponent(String(format: "turn-%03d.jpg", turn)), options: .atomic)
    }
}
