import Foundation

/// Everything the model needs before a turn: available tools, relevant memories and due tasks.
public struct AgentContextSnapshot: Codable, Equatable, Sendable {
    public var query: String
    public var tools: [AgentToolDescriptor]
    public var memories: [AgentMemoryEntry]
    public var dueTasks: [AgentScheduledTask]

    public init(query: String, tools: [AgentToolDescriptor], memories: [AgentMemoryEntry], dueTasks: [AgentScheduledTask]) {
        self.query = query
        self.tools = tools
        self.memories = memories
        self.dueTasks = dueTasks
    }
}

/// Foundation of the assistant layer: tool registry, durable memory and scheduled tasks.
public actor AgentRuntime {
    public let tools: ToolRegistry
    public let memory: AgentMemoryStore
    public let scheduler: AgentTaskScheduler

    public init(directory: URL, tools: [any AgentTool] = []) throws {
        self.tools = ToolRegistry(tools: tools)
        self.memory = try AgentMemoryStore(fileURL: directory.appendingPathComponent("memory.json"))
        self.scheduler = try AgentTaskScheduler(fileURL: directory.appendingPathComponent("schedules.json"))
    }

    public func context(for query: String, now: Date = Date()) async -> AgentContextSnapshot {
        let descriptors = await tools.descriptors()
        let memories = await memory.search(query)
        let due = await scheduler.due(at: now)
        return AgentContextSnapshot(query: query, tools: descriptors, memories: memories, dueTasks: due)
    }

    public func execute(_ call: AgentToolCall) async -> AgentToolResult {
        await tools.execute(call)
    }
}
