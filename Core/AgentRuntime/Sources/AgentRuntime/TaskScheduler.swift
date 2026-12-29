import Foundation

public enum AgentRecurrence: String, Codable, Equatable, Sendable {
    case once
    case hourly
    case daily
    case weekly
}

public struct AgentScheduledTask: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var prompt: String
    public var nextRunAt: Date
    public var recurrence: AgentRecurrence
    public var isEnabled: Bool

    public init(
        id: String = UUID().uuidString,
        title: String,
        prompt: String,
        nextRunAt: Date,
        recurrence: AgentRecurrence = .once,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.title = title
        self.prompt = prompt
        self.nextRunAt = nextRunAt
        self.recurrence = recurrence
        self.isEnabled = isEnabled
    }
}

/// Persistent queue of user-approved tasks. The host app remains responsible for waking up
/// (for example with BGTaskScheduler) and calling due(at:) before running a task.
public actor AgentTaskScheduler {
    private let fileURL: URL
    private var tasks: [AgentScheduledTask]

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        self.tasks = []
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            self.tasks = try decoder.decode([AgentScheduledTask].self, from: data)
        } else {
            self.tasks = []
        }
    }

    @discardableResult
    public func schedule(_ task: AgentScheduledTask) throws -> AgentScheduledTask {
        var clean = task
        clean.title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.prompt = task.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = tasks.firstIndex(where: { $0.id == clean.id }) {
            tasks[index] = clean
        } else {
            tasks.append(clean)
        }
        try save()
        return clean
    }

    @discardableResult
    public func cancel(id: String) throws -> Bool {
        let before = tasks.count
        tasks.removeAll { $0.id == id }
        guard tasks.count != before else { return false }
        try save()
        return true
    }

    public func all() -> [AgentScheduledTask] {
        tasks
    }

    public func due(at now: Date = Date()) -> [AgentScheduledTask] {
        tasks
            .filter { $0.isEnabled && $0.nextRunAt <= now }
            .sorted { $0.nextRunAt < $1.nextRunAt }
    }

    /// Marks a task as executed: one-shot tasks are disabled, recurring tasks advance past now.
    @discardableResult
    public func markRun(id: String, at now: Date = Date()) throws -> AgentScheduledTask? {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return nil }
        var task = tasks[index]
        if task.recurrence == .once {
            task.isEnabled = false
        } else {
            repeat {
                task.nextRunAt = AgentTaskScheduler.advance(task.nextRunAt, by: task.recurrence)
            } while task.nextRunAt <= now
        }
        tasks[index] = task
        try save()
        return task
    }

    private static func advance(_ date: Date, by recurrence: AgentRecurrence) -> Date {
        switch recurrence {
        case .once:
            return date
        case .hourly:
            return date.addingTimeInterval(3600)
        case .daily:
            return date.addingTimeInterval(86400)
        case .weekly:
            return date.addingTimeInterval(604800)
        }
    }

    private func save() throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(tasks)
        try data.write(to: fileURL, options: .atomic)
    }
}
