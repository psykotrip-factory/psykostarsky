import Foundation

public enum AgentToolError: Error, LocalizedError {
    case invalidArguments(String)

    public var errorDescription: String? {
        switch self {
        case .invalidArguments(let message):
            return message
        }
    }
}

/// Returns the current date. Useful for relative dates, reminders and scheduled tasks.
public struct ClockTool: AgentTool {
    public let descriptor = AgentToolDescriptor(
        name: "clock.now",
        summary: "Returns the current date and time in ISO 8601."
    )
    private let provider: @Sendable () -> Date

    public init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.provider = now
    }

    public func execute(_ call: AgentToolCall) async throws -> String {
        let formatter = ISO8601DateFormatter()
        return formatter.string(from: provider())
    }
}

/// Lets the model save, search and forget durable user memories.
public struct MemoryTool: AgentTool {
    public let descriptor = AgentToolDescriptor(
        name: "memory",
        summary: "Save, search or forget long-term memories.",
        parameters: [
            "action": "remember | search | forget",
            "text": "text to remember",
            "query": "search query",
            "id": "memory id to forget",
            "tags": "optional comma-separated tags",
        ]
    )
    private let memory: AgentMemoryStore

    public init(memory: AgentMemoryStore) {
        self.memory = memory
    }

    public func execute(_ call: AgentToolCall) async throws -> String {
        switch (call.arguments["action"] ?? "").lowercased() {
        case "remember":
            let text = call.arguments["text"] ?? ""
            let tags = (call.arguments["tags"] ?? "").split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            let entry = try await memory.remember(text, tags: tags)
            return "Saved memory " + entry.id
        case "search":
            let query = call.arguments["query"] ?? ""
            let results = await memory.search(query)
            if results.isEmpty { return "No memory found." }
            return results.map { "[" + $0.id + "] " + $0.text }.joined(separator: "\n")
        case "forget":
            guard let id = call.arguments["id"], !id.isEmpty else {
                throw AgentToolError.invalidArguments("memory forget needs an id")
            }
            let removed = try await memory.forget(id: id)
            return removed ? "Forgot memory " + id : "Memory not found: " + id
        default:
            throw AgentToolError.invalidArguments("memory action must be remember, search or forget")
        }
    }
}

/// Lets the model schedule, list and cancel persistent tasks.
public struct SchedulerTool: AgentTool {
    public let descriptor = AgentToolDescriptor(
        name: "scheduler",
        summary: "Schedule, list or cancel reusable tasks.",
        parameters: [
            "action": "schedule | list | cancel | due",
            "title": "task title",
            "prompt": "instruction to run later",
            "delay_seconds": "seconds before first run (default 0)",
            "recurrence": "once | hourly | daily | weekly",
            "task_id": "task id to cancel",
        ]
    )
    private let scheduler: AgentTaskScheduler

    public init(scheduler: AgentTaskScheduler) {
        self.scheduler = scheduler
    }

    public func execute(_ call: AgentToolCall) async throws -> String {
        switch (call.arguments["action"] ?? "").lowercased() {
        case "schedule":
            let title = (call.arguments["title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let prompt = (call.arguments["prompt"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !prompt.isEmpty else {
                throw AgentToolError.invalidArguments("scheduler schedule needs title and prompt")
            }
            let delay = Double(call.arguments["delay_seconds"] ?? "0") ?? 0
            let recurrence = AgentRecurrence(rawValue: (call.arguments["recurrence"] ?? "once").lowercased()) ?? .once
            let task = AgentScheduledTask(title: title, prompt: prompt, nextRunAt: Date().addingTimeInterval(max(0, delay)), recurrence: recurrence)
            let saved = try await scheduler.schedule(task)
            return "Scheduled " + saved.id
        case "list":
            let tasks = await scheduler.all()
            if tasks.isEmpty { return "No scheduled task." }
            let formatter = ISO8601DateFormatter()
            return tasks.map { "[" + $0.id + "] " + $0.title + " at " + formatter.string(from: $0.nextRunAt) + " (" + $0.recurrence.rawValue + ")" }.joined(separator: "\n")
        case "due":
            let tasks = await scheduler.due(at: Date())
            if tasks.isEmpty { return "No due task." }
            return tasks.map { "[" + $0.id + "] " + $0.title + ": " + $0.prompt }.joined(separator: "\n")
        case "cancel":
            guard let id = call.arguments["task_id"], !id.isEmpty else {
                throw AgentToolError.invalidArguments("scheduler cancel needs task_id")
            }
            let removed = try await scheduler.cancel(id: id)
            return removed ? "Cancelled task " + id : "Task not found: " + id
        default:
            throw AgentToolError.invalidArguments("scheduler action must be schedule, list, due or cancel")
        }
    }
}
