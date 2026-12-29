import Foundation

/// A capability the assistant can call: mail, calendar, files, HTTP, phone control, and so on.
public struct AgentToolDescriptor: Codable, Equatable, Sendable {
    public var name: String
    public var summary: String
    /// Human-readable parameter names mapped to a short description or JSON type hint.
    public var parameters: [String: String]

    public init(name: String, summary: String, parameters: [String: String] = [:]) {
        self.name = name
        self.summary = summary
        self.parameters = parameters
    }
}

public struct AgentToolCall: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var arguments: [String: String]

    public init(id: String = UUID().uuidString, name: String, arguments: [String: String] = [:]) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

public struct AgentToolResult: Codable, Equatable, Sendable {
    public var callID: String
    public var toolName: String
    public var isError: Bool
    public var output: String

    public init(callID: String, toolName: String, isError: Bool = false, output: String) {
        self.callID = callID
        self.toolName = toolName
        self.isError = isError
        self.output = output
    }

    public static func failure(call: AgentToolCall, message: String) -> AgentToolResult {
        AgentToolResult(callID: call.id, toolName: call.name, isError: true, output: message)
    }
}

/// Implement this protocol to expose a capability to the assistant.
public protocol AgentTool: Sendable {
    var descriptor: AgentToolDescriptor { get }
    /// Returns a plain-text result for the model. Throw to report a controlled failure.
    func execute(_ call: AgentToolCall) async throws -> String
}

/// Thread-safe collection of tools, usable from the app and from background tasks.
public actor ToolRegistry {
    private var tools: [String: any AgentTool] = [:]

    public init(tools initialTools: [any AgentTool] = []) {
        for tool in initialTools {
            self.tools[tool.descriptor.name] = tool
        }
    }

    /// Adds a tool. Returns false for an empty or already registered name.
    @discardableResult
    public func register(_ tool: any AgentTool) -> Bool {
        let name = tool.descriptor.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, tools[name] == nil else { return false }
        tools[name] = tool
        return true
    }

    public func unregister(_ name: String) {
        tools.removeValue(forKey: name)
    }

    public func descriptors() -> [AgentToolDescriptor] {
        tools.values.map { $0.descriptor }.sorted { $0.name < $1.name }
    }

    public func descriptor(for name: String) -> AgentToolDescriptor? {
        tools[name]?.descriptor
    }

    public func execute(_ call: AgentToolCall) async -> AgentToolResult {
        guard let tool = tools[call.name] else {
            return .failure(call: call, message: "Unknown tool: " + call.name)
        }
        do {
            let output = try await tool.execute(call)
            return AgentToolResult(callID: call.id, toolName: call.name, output: output)
        } catch {
            return .failure(call: call, message: error.localizedDescription)
        }
    }

    public func execute(_ calls: [AgentToolCall]) async -> [AgentToolResult] {
        var results: [AgentToolResult] = []
        results.reserveCapacity(calls.count)
        for call in calls {
            results.append(await execute(call))
        }
        return results
    }
}
