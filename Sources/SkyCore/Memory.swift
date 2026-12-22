import Foundation

/// One thing SkyClaude learned on this Mac and keeps across tasks.
public struct MemoryEntry: Codable, Equatable, Sendable {
    public var id: String            // "m1", "m2", …
    public var text: String
    public var created: Date
    public var lastUsed: Date
    public var uses: Int
    public var source: String        // task id, or "user" when added by hand
    public init(id: String, text: String, created: Date, lastUsed: Date, uses: Int = 0, source: String = "") {
        self.id = id; self.text = text; self.created = created; self.lastUsed = lastUsed; self.uses = uses; self.source = source
    }
}

public struct MemoryError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// Long-term memory: a small, human-readable JSON file (`memory.json`) that the model writes with
/// `remember "…"` and that is shown to it at the start of every task.
///
/// The file is re-read on every call, so the user can edit or delete it at any time.
public final class MemoryStore: @unchecked Sendable {
    public static let maxTextLength = 300
    public static let maxEntries = 400

    public let fileURL: URL
    private var counterURL: URL { fileURL.deletingLastPathComponent().appendingPathComponent(".last-id") }
    private let lock = NSLock()
    private let now: @Sendable () -> Date

    public init(directory: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.fileURL = directory.appendingPathComponent("memory.json")
        self.now = now
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: reading

    public func all() -> [MemoryEntry] {
        lock.lock(); defer { lock.unlock() }
        return load()
    }

    /// Entries worth showing for a task: those sharing words with it first, then the most recently used,
    /// within a count and size budget. Marks the returned entries as used.
    public func relevant(to task: String, limit: Int = 30, maxCharacters: Int = 3500) -> [MemoryEntry] {
        lock.lock(); defer { lock.unlock() }
        var entries = load()
        let wanted = MemoryStore.keywords(task)
        func overlap(_ e: MemoryEntry) -> Int { MemoryStore.keywords(e.text).intersection(wanted).count }
        let ranked = entries.sorted { a, b in
            let (oa, ob) = (overlap(a), overlap(b))
            return oa != ob ? oa > ob : a.lastUsed > b.lastUsed
        }
        var picked: [MemoryEntry] = []
        var size = 0
        for e in ranked where picked.count < limit {
            if size + e.text.count > maxCharacters { continue }
            picked.append(e); size += e.text.count
        }
        let ids = Set(picked.map(\.id))
        let stamp = now()
        for i in entries.indices where ids.contains(entries[i].id) {
            entries[i].uses += 1; entries[i].lastUsed = stamp
        }
        save(entries)
        return picked
    }

    // MARK: writing

    /// Saves a fact. An entry that says (almost) the same thing is updated instead of duplicated.
    /// - Returns: the stored entry and whether it is new.
    @discardableResult
    public func remember(_ rawText: String, source: String) throws -> (entry: MemoryEntry, isNew: Bool) {
        let text = MemoryStore.clean(rawText)
        guard text.count >= 4 else { throw MemoryError("nothing to remember") }
        if MemoryStore.looksLikeSecret(text) {
            throw MemoryError("that looks like a password or key; secrets are never stored in memory")
        }
        lock.lock(); defer { lock.unlock() }
        var entries = load()
        let stamp = now()
        let words = MemoryStore.keywords(text)
        if let i = entries.firstIndex(where: { MemoryStore.similar(words, MemoryStore.keywords($0.text)) }) {
            entries[i].text = text
            entries[i].lastUsed = stamp
            save(entries)
            return (entries[i], false)
        }
        // Ids are never reused, even after `forget`: an old reference must not point at a different fact.
        let highest = entries.compactMap { Int($0.id.dropFirst()) }.max() ?? 0
        let issued = (try? String(contentsOf: counterURL, encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
        let next = max(highest, issued) + 1
        try? String(next).write(to: counterURL, atomically: true, encoding: .utf8)
        let entry = MemoryEntry(id: "m\(next)", text: text, created: stamp, lastUsed: stamp, uses: 0, source: source)
        entries.append(entry)
        if entries.count > MemoryStore.maxEntries {           // drop what has not been useful for the longest time
            entries.sort { $0.lastUsed > $1.lastUsed }
            entries = Array(entries.prefix(MemoryStore.maxEntries))
        }
        save(entries)
        return (entry, true)
    }

    /// Removes the entry with this id ("m12"), or every entry whose text contains the given words.
    @discardableResult
    public func forget(_ idOrText: String) -> [MemoryEntry] {
        let key = idOrText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return [] }
        lock.lock(); defer { lock.unlock() }
        var entries = load()
        let bare = key.trimmingCharacters(in: CharacterSet(charactersIn: "[]#")).lowercased()
        let removed: [MemoryEntry]
        if entries.contains(where: { $0.id == bare }) {
            removed = entries.filter { $0.id == bare }
        } else {
            removed = key.count >= 4 ? entries.filter { $0.text.lowercased().contains(key.lowercased()) } : []
        }
        guard !removed.isEmpty else { return [] }
        let ids = Set(removed.map(\.id))
        entries.removeAll { ids.contains($0.id) }
        save(entries)
        return removed
    }

    // MARK: file

    private func load() -> [MemoryEntry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([MemoryEntry].self, from: data)) ?? []
    }

    private func save(_ entries: [MemoryEntry]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: text helpers

    /// One line, no control characters, bounded length.
    static func clean(_ s: String) -> String {
        let flat = String(s.unicodeScalars.map { u -> Character in
            (CharacterSet.newlines.contains(u) || CharacterSet.controlCharacters.contains(u)) ? " " : Character(u)
        })
        let collapsed = flat.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return collapsed.count > maxTextLength ? String(collapsed.prefix(maxTextLength - 1)) + "…" : collapsed
    }

    static let stopwords: Set<String> = [
        "the", "and", "for", "with", "that", "this", "from", "into", "are", "was", "has", "have", "not", "you", "your",
        "der", "die", "das", "den", "dem", "des", "und", "für", "mit", "von", "auf", "ist", "sind", "ein", "eine", "einen",
        "einem", "einer", "im", "in", "zu", "zum", "zur", "bei", "nach", "wie", "wo", "was", "ich", "mir", "mein", "meine",
        "liegt", "liegen", "bitte", "öffne", "open", "show", "zeig", "file", "datei", "ordner", "folder",
    ]

    /// Lower-cased content words of a text (letters and digits, at least 3 characters, no stopwords).
    static func keywords(_ s: String) -> Set<String> {
        Set(s.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
            .filter { $0.count >= 3 && !stopwords.contains($0) })
    }

    /// Two notes say the same thing when their content words overlap almost completely.
    static func similar(_ a: Set<String>, _ b: Set<String>) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        let common = Double(a.intersection(b).count)
        return common / Double(a.union(b).count) >= 0.8
    }

    /// "Password: hunter2", "PIN = 4711", "API key sk-…": a credential word followed by a value.
    static func looksLikeSecret(_ s: String) -> Bool {
        let pattern = #"(?i)\b(passw[oö]r[dt]e?|kennwort|passcode|pin|tan|token|secret|api[ -]?key|schlüssel|cvv|cvc)\b[^.!?]{0,24}?(:|=|\bist\b|\bis\b|\blautet\b)\s*\S{3,}"#
        return s.range(of: pattern, options: .regularExpression) != nil
    }
}
