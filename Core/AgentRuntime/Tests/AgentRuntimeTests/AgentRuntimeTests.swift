import XCTest
@testable import AgentRuntime

private struct EchoTool: AgentTool {
    let descriptor = AgentToolDescriptor(name: "echo", summary: "Echoes text", parameters: ["text": "string"])
    func execute(_ call: AgentToolCall) async throws -> String {
        call.arguments["text"] ?? ""
    }
}

private struct BrokenTool: AgentTool {
    let descriptor = AgentToolDescriptor(name: "broken", summary: "Always fails")
    func execute(_ call: AgentToolCall) async throws -> String {
        throw NSError(domain: "AgentRuntimeTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "boom"])
    }
}

final class AgentRuntimeTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    func testToolRegistryExecutesKnownAndRejectsUnknownTools() async {
        let registry = ToolRegistry(tools: [EchoTool()])
        let found = await registry.descriptor(for: "echo")
        XCTAssertEqual(found?.name, "echo")
        let duplicate = await registry.register(EchoTool())
        XCTAssertFalse(duplicate)

        let ok = await registry.execute(AgentToolCall(id: "1", name: "echo", arguments: ["text": "bonjour"]))
        XCTAssertFalse(ok.isError)
        XCTAssertEqual(ok.output, "bonjour")

        let missing = await registry.execute(AgentToolCall(id: "2", name: "nope"))
        XCTAssertTrue(missing.isError)
        XCTAssertTrue(missing.output.contains("Unknown tool"))
    }

    func testToolRegistryReportsToolErrors() async {
        let registry = ToolRegistry(tools: [BrokenTool()])
        let result = await registry.execute(AgentToolCall(id: "1", name: "broken"))
        XCTAssertTrue(result.isError)
        XCTAssertEqual(result.output, "boom")
    }

    func testMemoryPersistsAndSearches() async throws {
        let url = directory.appendingPathComponent("memory.json")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = try AgentMemoryStore(fileURL: url)
        try await store.remember("Tezz travaille sur PsykoStarsky", tags: ["projet"], at: now)
        try await store.remember("Le rendez-vous est jeudi", tags: ["agenda"], at: now.addingTimeInterval(10))

        let results = await store.search("PsykoStarsky")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.tags, ["projet"])

        let reopened = try AgentMemoryStore(fileURL: url)
        let all = await reopened.all()
        XCTAssertEqual(all.count, 2)

        let firstID = try XCTUnwrap(all.first?.id)
        let forgot = try await reopened.forget(id: firstID)
        XCTAssertTrue(forgot)
        let remaining = await reopened.all()
        XCTAssertEqual(remaining.count, 1)
    }

    func testMemoryRejectsEmptyText() async throws {
        let store = try AgentMemoryStore(fileURL: directory.appendingPathComponent("memory.json"))
        do {
            try await store.remember("   ")
            XCTFail("Expected emptyText")
        } catch AgentMemoryError.emptyText {
            // expected
        }
    }

    func testSchedulerDueAndRecurrence() async throws {
        let url = directory.appendingPathComponent("schedules.json")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let scheduler = try AgentTaskScheduler(fileURL: url)
        let task = try await scheduler.schedule(AgentScheduledTask(title: "Brief", prompt: "Résume", nextRunAt: now.addingTimeInterval(-60), recurrence: .daily))
        let due = await scheduler.due(at: now)
        XCTAssertEqual(due.map { $0.id }, [task.id])

        let advanced = try await scheduler.markRun(id: task.id, at: now)
        let next = try XCTUnwrap(advanced)
        XCTAssertTrue(next.isEnabled)
        XCTAssertGreaterThan(next.nextRunAt, now)

        let once = try await scheduler.schedule(AgentScheduledTask(title: "One shot", prompt: "Maintenant", nextRunAt: now.addingTimeInterval(-1), recurrence: .once))
        let completed = try await scheduler.markRun(id: once.id, at: now)
        let done = try XCTUnwrap(completed)
        XCTAssertFalse(done.isEnabled)

        let reopened = try AgentTaskScheduler(fileURL: url)
        let persisted = await reopened.all()
        XCTAssertEqual(persisted.count, 2)
    }

    func testRuntimeBuildsContext() async throws {
        let runtime = try AgentRuntime(directory: directory, tools: [EchoTool()])
        try await runtime.memory.remember("PsykoStarsky est une app iOS", tags: ["projet"])
        _ = try await runtime.scheduler.schedule(AgentScheduledTask(title: "Brief", prompt: "Résume", nextRunAt: Date(timeIntervalSince1970: 1)))

        let context = await runtime.context(for: "PsykoStarsky", now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(context.tools.map { $0.name }, ["clock.now", "echo", "memory", "scheduler"])
        XCTAssertEqual(context.memories.count, 1)
        XCTAssertEqual(context.dueTasks.count, 1)
    }

    func testBuiltInToolsRememberSearchAndSchedule() async throws {
        let runtime = try AgentRuntime(directory: directory, tools: [EchoTool()])
        let remember = await runtime.execute(AgentToolCall(name: "memory", arguments: [
            "action": "remember", "text": "Tezz utilise PsykoStarsky sur iPhone", "tags": "projet"
        ]))
        XCTAssertFalse(remember.isError)
        let search = await runtime.execute(AgentToolCall(name: "memory", arguments: [
            "action": "search", "query": "PsykoStarsky"
        ]))
        XCTAssertFalse(search.isError)
        XCTAssertTrue(search.output.contains("Tezz utilise PsykoStarsky"))

        let scheduled = await runtime.execute(AgentToolCall(name: "scheduler", arguments: [
            "action": "schedule", "title": "Brief", "prompt": "Résume ma journée", "delay_seconds": "3600"
        ]))
        XCTAssertFalse(scheduled.isError)
        XCTAssertTrue(scheduled.output.hasPrefix("Scheduled "))

        let list = await runtime.execute(AgentToolCall(name: "scheduler", arguments: ["action": "list"]))
        XCTAssertFalse(list.isError)
        XCTAssertTrue(list.output.contains("Brief"))

        let clock = await runtime.execute(AgentToolCall(name: "clock.now"))
        XCTAssertFalse(clock.isError)
        XCTAssertFalse(clock.output.isEmpty)

        let snapshot = await runtime.context(for: "PsykoStarsky")
        let prompt = AgentContextPrompt.text(for: snapshot)
        XCTAssertTrue(prompt.contains("clock.now"))
        XCTAssertTrue(prompt.contains("Tezz utilise PsykoStarsky"))
    }

    func testBuiltInToolsCanBeDisabled() async throws {
        let runtime = try AgentRuntime(directory: directory, tools: [EchoTool()], includeBuiltInTools: false)
        let context = await runtime.context(for: "test")
        XCTAssertEqual(context.tools.map { $0.name }, ["echo"])
    }
}
