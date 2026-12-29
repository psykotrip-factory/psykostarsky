import Foundation

public struct AgentMemoryEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var tags: [String]
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String = UUID().uuidString, text: String, tags: [String] = [], createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.text = text
        self.tags = tags
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum AgentMemoryError: Error, LocalizedError {
    case emptyText
    case unreadableFile(URL)

    public var errorDescription: String? {
        switch self {
        case .emptyText:
            return "Memory text cannot be empty."
        case .unreadableFile(let url):
            return "Could not read memory file at " + url.path
        }
    }
}

/// Persistent, file-backed memory with lightweight lexical search.
/// It is deliberately independent of the LLM provider and can be upgraded to embeddings later.
public actor AgentMemoryStore {
    private let fileURL: URL
    private var entries: [AgentMemoryEntry]

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        self.entries = []
        if FileManager.default.fileExists(atPath: fileURL.path) {
            guard let data = try? Data(contentsOf: fileURL) else {
                throw AgentMemoryError.unreadableFile(fileURL)
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            self.entries = try decoder.decode([AgentMemoryEntry].self, from: data)
        } else {
            self.entries = []
        }
    }

    /// Creates or updates a memory. Passing an existing id updates it in place.
    @discardableResult
    public func remember(_ text: String, tags: [String] = [], id: String? = nil, at now: Date = Date()) throws -> AgentMemoryEntry {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw AgentMemoryError.emptyText }
        let cleanTags = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if let id, let index = entries.firstIndex(where: { $0.id == id }) {
            var entry = entries[index]
            entry.text = clean
            entry.tags = cleanTags
            entry.updatedAt = now
            entries[index] = entry
            try save()
            return entry
        }
        let entry = AgentMemoryEntry(id: id ?? UUID().uuidString, text: clean, tags: cleanTags, createdAt: now, updatedAt: now)
        entries.append(entry)
        try save()
        return entry
    }

    @discardableResult
    public func forget(id: String) throws -> Bool {
        let before = entries.count
        entries.removeAll { $0.id == id }
        guard entries.count != before else { return false }
        try save()
        return true
    }

    public func all() -> [AgentMemoryEntry] {
        entries
    }

    /// Returns entries sharing query words, best match first. This is lexical recall, not semantic search.
    public func search(_ query: String, limit: Int = 5) -> [AgentMemoryEntry] {
        guard limit > 0 else { return [] }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        let words = needle.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let scored: [(entry: AgentMemoryEntry, score: Int)] = entries.compactMap { entry in
            let haystack = (entry.text + " " + entry.tags.joined(separator: " ")).lowercased()
            var score = 0
            if haystack.contains(needle) { score += 2 }
            for word in words where haystack.contains(word) { score += 1 }
            return score > 0 ? (entry, score) : nil
        }
        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.entry.updatedAt > rhs.entry.updatedAt
            }
            .prefix(limit)
            .map { $0.entry }
    }

    private func save() throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(entries)
        try data.write(to: fileURL, options: .atomic)
    }
}
