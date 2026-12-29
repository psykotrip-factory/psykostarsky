import Foundation

/// Formats an AgentContextSnapshot as a compact plain-text block the model can read.
public enum AgentContextPrompt {
    public static func text(for snapshot: AgentContextSnapshot) -> String {
        var lines: [String] = []
        if snapshot.tools.isEmpty {
            lines.append("Tools: none")
        } else {
            lines.append("Tools:")
            for tool in snapshot.tools {
                let params = tool.parameters.isEmpty ? "" : " (" + tool.parameters.keys.sorted().joined(separator: ", ") + ")"
                lines.append("- " + tool.name + params + ": " + tool.summary)
            }
        }
        if snapshot.memories.isEmpty {
            lines.append("Memories: none")
        } else {
            lines.append("Memories:")
            for memory in snapshot.memories {
                lines.append("- " + memory.text)
            }
        }
        if !snapshot.dueTasks.isEmpty {
            let formatter = ISO8601DateFormatter()
            lines.append("Due tasks:")
            for task in snapshot.dueTasks {
                lines.append("- [" + task.id + "] " + task.title + " at " + formatter.string(from: task.nextRunAt) + ": " + task.prompt)
            }
        }
        return lines.joined(separator: "\n")
    }
}
