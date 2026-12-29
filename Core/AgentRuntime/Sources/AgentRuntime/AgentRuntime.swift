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

    public init(directory: URL, tools additionalTools: [any AgentTool] = [], includeBuiltInTools: Bool = true) throws {
        let memoryStore = try AgentMemoryStore(fileURL: directory.appendingPathComponent("memory.json"))
        let taskScheduler = try AgentTaskScheduler(fileURL: directory.appendingPathComponent("schedules.json"))
        var allTools: [any AgentTool] = additionalTools
        if includeBuiltInTools {
            let builtIns: [any AgentTool] = [
                ClockTool(),
                MemoryTool(memory: memoryStore),
                SchedulerTool(scheduler: taskScheduler),
            ]
            allTools.append(contentsOf: builtIns)
        }
        self.memory = memoryStore
        self.scheduler = taskScheduler
        self.tools = ToolRegistry(tools: allTools)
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
