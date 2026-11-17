import XCTest
import ProcessCore
import HeadroomQueryCore
@testable import Headroom

/// Gemeinsame Datenschutzprüfung, auch für die späteren Vorschau-Tests.
func strings(in value: Any) -> [String] {
    if let string = value as? String { return [string] }
    return Mirror(reflecting: value).children.flatMap { strings(in: $0.value) }
}

final class HistorySamplerTests: XCTestCase {
    private final class Clock {
        var date = Date(timeIntervalSince1970: 1_794_890_010)
    }

    private struct Setup {
        let sampler: AgentSampler
        let clock: Clock
        let files: [URL]
        let agents: [URL]
        let sessions: URL
    }

    private func line(_ time: TimeInterval, effort: String = "high", user: Bool = false,
                      sidechain: Bool = false) -> String {
        let timestamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: time))
        return "{\"type\":\"\(user ? "user" : "assistant")\",\"timestamp\":\"\(timestamp)\",\"isSidechain\":\(sidechain),\"effort\":\"\(effort)\",\"message\":{\"model\":\"claude-opus-4-6\",\"content\":\"Plane die Karten für K3\"}}\n"
    }

    private func setup(count: Int = 1, large: Bool = false, tool: String = "claude") throws -> Setup {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let sessions = base.appendingPathComponent("sessions")
        let projects = base.appendingPathComponent("projects")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let clock = Clock()
        let procStart = "Sat Nov 14 20:49:20 2026"
        let start = try XCTUnwrap(SessionFile.procStartSeconds(procStart)) * 1_000_000
        var processes: [ProcessSnapshot] = []
        var files: [URL] = [], agents: [URL] = []
        for index in 0..<count {
            let pid = pid_t(7000 + index)
            processes.append(ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: start),
                ppid: 1, uid: getuid(), name: tool, path: "/usr/local/bin/\(tool)",
                cwd: "/Users/test/History", footprint: 10, cpuPercent: 1))
            let json = "{\"pid\":\(pid),\"procStart\":\"\(procStart)\",\"status\":\"busy\",\"sessionId\":\"s-\(index)\"}"
            try Data(json.utf8).write(to: sessions.appendingPathComponent("\(pid).json"))
            let folder = projects.appendingPathComponent("-Users-test-History")
            let sub = folder.appendingPathComponent("s-\(index)/subagents")
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("s-\(index).jsonl")
            let text = line(clock.date.timeIntervalSince1970 - 100, user: true)
                + line(clock.date.timeIntervalSince1970 - 80)
                + line(clock.date.timeIntervalSince1970 - 60)
            let content = large ? String(repeating: text, count: 3_145_728 / text.utf8.count + 1) : text
            try Data(content.utf8).write(to: file)
            files.append(file)
            agents.append(sub)
        }
        let sampler = AgentSampler(sessions: SessionDirectory(url: sessions), projectsDirectory: projects,
            resolver: ProjectResolver(uid: getuid(), fileExists: { _ in false }),
            scan: { _ in processes }, currentDirectory: { _ in "/Users/test/History" },
            launchEnvironment: { _ in nil }, now: { clock.date })
        return Setup(sampler: sampler, clock: clock, files: files, agents: agents, sessions: sessions)
    }

    private func report(_ s: Setup, expanded: Set<String> = []) throws -> AgentReport {
        try XCTUnwrap(s.sampler.run(keepReport: true, expanded: expanded).report)
    }

    private func ids(_ s: Setup) throws -> Set<String> { Set(try report(s).chats.map(\.id)) }

    private func opened(_ s: Setup) throws -> AgentChat {
        let expanded = try ids(s)
        return try XCTUnwrap(report(s, expanded: expanded).chats.first)
    }

    private func append(_ text: String, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func agent(_ s: Setup, id: String = "a1", finished: Bool = false, age: Double = 1,
                       model: Bool = true, index: Int = 0) throws {
        let meta: [String: Any] = ["agentType": "umsetzer", "description": "synthetic task", "finished": finished,
            "pickedEffortModel": "x"]
        var object = meta
        if model { object["model"] = "sonnet"; object["effort"] = "medium" }
        try JSONSerialization.data(withJSONObject: object).write(to: s.agents[index].appendingPathComponent("agent-\(id).meta.json"))
        let file = s.agents[index].appendingPathComponent("agent-\(id).jsonl")
        let now = s.clock.date.timeIntervalSince1970
        try Data((line(now - 120, user: true, sidechain: true) + line(now - 20, sidechain: true)).utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: s.clock.date.addingTimeInterval(-age)], ofItemAtPath: file.path)
    }

    func testHistoryOnlyForExpandedClaudeChat() throws {
        let s = try setup()
        XCTAssertNil(try report(s).chats.first?.history)
        XCTAssertEqual(s.sampler.historyBuilds, 0)
        XCTAssertNotNil(try opened(s).history)
        XCTAssertEqual(s.sampler.historyBuilds, 1)
        // Sitzung passt nicht mehr zur Prozessidentität.
        let file = s.sessions.appendingPathComponent("7000.json")
        try Data("{\"pid\":7000,\"procStart\":\"Sat Nov 14 20:49:30 2026\",\"sessionId\":\"s-0\"}".utf8).write(to: file)
        XCTAssertNil(try opened(s).history)
        let codex = try setup(tool: "codex")
        let other = try opened(codex)
        XCTAssertEqual(other.kind, .chat(.codex))
        XCTAssertNil(other.history)
        XCTAssertEqual(codex.sampler.historyBuilds, 0)
        XCTAssertEqual(codex.sampler.historyBytesThisRun, 0)
        let linked = try setup()
        let project = linked.files[0].deletingLastPathComponent()
        let moved = project.deletingLastPathComponent().appendingPathComponent("moved")
        try FileManager.default.moveItem(at: project, to: moved)
        try FileManager.default.createSymbolicLink(at: project, withDestinationURL: moved)
        XCTAssertNil(try opened(linked).history)
        XCTAssertEqual(linked.sampler.historyBuilds, 0)
    }

    func testClosedReadsNothing() throws {
        let s = try setup()
        _ = s.sampler.run(keepReport: false)
        XCTAssertEqual(s.sampler.historyBuilds, 0)
        XCTAssertEqual(s.sampler.historyAdvances, 0)
        XCTAssertEqual(s.sampler.historyBytesThisRun, 0)
        XCTAssertNotNil(try opened(s).history)
        XCTAssertGreaterThan(s.sampler.historyBytesThisRun, 0)
    }

    func testByteBudgetPerRun() throws {
        let s = try setup(count: 3, large: true)
        let expanded = try ids(s)
        var complete = false
        for _ in 0..<30 {
            let r = try report(s, expanded: expanded)
            XCTAssertLessThanOrEqual(s.sampler.historyBytesThisRun, AgentSampler.historyBytesPerRun + 262_144)
            for chat in r.chats where s.sampler.historyCache[chat.id]?.cursor.loaded != true {
                XCTAssertNil(chat.history)
            }
            complete = r.chats.allSatisfy { $0.history != nil }
            if complete { break }
        }
        XCTAssertTrue(complete)
        XCTAssertEqual(AgentSampler.historyBytesPerRun, 2_097_152)
    }

    func testLoadingChatsShareBudgetRoundRobin() throws {
        let s = try setup(count: 3, large: true)
        let expanded = try ids(s)
        // Je einen großen Aufbau beginnen; die anderen Chats bleiben dabei zugeklappt.
        let text = String(repeating: line(s.clock.date.timeIntervalSince1970 - 30), count: 160_000)
        for file in s.files { try Data(text.utf8).write(to: file) }
        for id in expanded.sorted() { _ = try report(s, expanded: [id]) }
        XCTAssertEqual(s.sampler.historyCache.count, 3)
        let before = s.sampler.historyCache.mapValues(\.cursor)
        for _ in 0..<3 { _ = try report(s, expanded: expanded) }
        for id in expanded {
            XCTAssertNotEqual(before[id], s.sampler.historyCache[id]?.cursor)
        }
    }

    func testLoadedAdvanceBeforeBuilds() throws {
        let s = try setup(count: 2)
        let all = try ids(s).sorted()
        let first = try XCTUnwrap(report(s, expanded: [all[0]]).chats.first { $0.id == all[0] })
        let index = first.rootPID == 7000 ? 0 : 1
        try append(line(s.clock.date.timeIntervalSince1970 - 10, effort: "max"), to: s.files[index])
        let other = 1 - index
        try Data(String(repeating: line(s.clock.date.timeIntervalSince1970 - 20), count: 30_000).utf8).write(to: s.files[other])
        let result = try report(s, expanded: Set(all))
        XCTAssertEqual(s.sampler.historyAdvances, 1)
        XCTAssertNotEqual(result.chats.first { $0.id == first.id }?.history, first.history)
        XCTAssertNil(result.chats.first { $0.id != first.id }?.history)
    }

    func testIncrementAfterAppend() throws {
        let s = try setup()
        let first = try opened(s)
        try append(line(s.clock.date.timeIntervalSince1970 - 10, effort: "max"), to: s.files[0])
        XCTAssertNotEqual(try report(s, expanded: [first.id]).chats.first?.history, first.history)
        XCTAssertEqual(s.sampler.historyBuilds, 1)
        XCTAssertEqual(s.sampler.historyAdvances, 1)
    }

    func testHistoryStableWithinStep() throws {
        let s = try setup()
        try agent(s)
        let first = try opened(s)
        XCTAssertNotNil(first.history)
        XCTAssertNil(first.history?.lanes.first?.end)
        s.clock.date.addTimeInterval(2)
        try append(line(s.clock.date.timeIntervalSince1970 - 5), to: s.files[0])
        try append(line(s.clock.date.timeIntervalSince1970 - 1, sidechain: true),
                   to: s.agents[0].appendingPathComponent("agent-a1.jsonl"))
        try FileManager.default.setAttributes([.modificationDate: s.clock.date],
            ofItemAtPath: s.agents[0].appendingPathComponent("agent-a1.jsonl").path)
        XCTAssertEqual(try report(s, expanded: [first.id]).chats.first, first)
        s.clock.date.addTimeInterval(15)
        XCTAssertNotEqual(try report(s, expanded: [first.id]).chats.first?.history, first.history)
    }

    func testNewPhaseRefreshesWithinStep() throws {
        let s = try setup()
        let first = try opened(s)
        try append(line(s.clock.date.timeIntervalSince1970 - 10, effort: "max"), to: s.files[0])
        XCTAssertNotNil(first.history)
        XCTAssertNotEqual(try report(s, expanded: [first.id]).chats.first?.history, first.history)
    }

    func testCollapsedWhileOpenGetsClosedAt() throws {
        let s = try setup()
        let first = try opened(s)
        let advances = s.sampler.historyAdvances
        XCTAssertNil(s.sampler.historyCache[first.id]?.closedAt)
        XCTAssertNil(try report(s).chats.first?.history)
        XCTAssertEqual(s.sampler.historyCache[first.id]?.closedAt, s.clock.date)
        XCTAssertEqual(s.sampler.historyAdvances, advances)
        XCTAssertEqual(s.sampler.historyBytesThisRun, 0)
        s.clock.date.addTimeInterval(660)
        _ = try report(s)
        XCTAssertNil(s.sampler.historyCache[first.id])
    }

    func testReopenWithinTenMinutesNoRebuild() throws {
        let s = try setup()
        let first = try opened(s)
        s.sampler.dropTranscripts()
        s.clock.date.addTimeInterval(540)
        XCTAssertNotNil(try report(s, expanded: [first.id]).chats.first?.history)
        XCTAssertEqual(s.sampler.historyBuilds, 1)
        XCTAssertNil(s.sampler.historyCache[first.id]?.closedAt)
    }

    func testExpiresAfterTenMinutes() throws {
        let s = try setup()
        let first = try opened(s)
        XCTAssertNotNil(s.sampler.historyCache[first.id])
        s.sampler.dropTranscripts()
        s.clock.date.addTimeInterval(660)
        _ = s.sampler.run(keepReport: false)
        XCTAssertNil(s.sampler.historyCache[first.id])
        XCTAssertNotNil(try report(s, expanded: [first.id]).chats.first?.history)
        XCTAssertEqual(s.sampler.historyBuilds, 2)
    }

    func testAgentHeadReadOnce() throws {
        let s = try setup()
        try agent(s)
        let first = try opened(s)
        for _ in 0..<2 {
            try append(line(s.clock.date.timeIntervalSince1970 - 1, sidechain: true), to: s.agents[0].appendingPathComponent("agent-a1.jsonl"))
            try FileManager.default.setAttributes([.modificationDate: s.clock.date],
                ofItemAtPath: s.agents[0].appendingPathComponent("agent-a1.jsonl").path)
            _ = try report(s, expanded: [first.id])
        }
        XCTAssertEqual(s.sampler.historyAgentHeads, 1)
        XCTAssertEqual(s.sampler.historyAgentReads, 0)
        try agent(s, finished: true)
        _ = try report(s, expanded: [first.id])
        XCTAssertEqual(s.sampler.historyAgentHeads, 1)
        XCTAssertEqual(s.sampler.historyAgentReads, 1)
    }

    func testDropClearsNames() throws {
        let s = try setup()
        try agent(s, finished: true)
        let first = try opened(s)
        XCTAssertFalse(s.sampler.historyNames.isEmpty)
        s.sampler.dropTranscripts()
        XCTAssertTrue(s.sampler.historyNames.isEmpty)
        XCTAssertNotNil(s.sampler.historyCache[first.id]?.cursor)
        s.sampler.stop()
        XCTAssertTrue(s.sampler.historyCache.isEmpty)
    }

    func testPastAgentsFromFinishedMeta() throws {
        let s = try setup()
        try agent(s, id: "done", finished: true)
        try agent(s, id: "live")
        let chat = try opened(s)
        XCTAssertEqual(chat.pastAgents.map(\.id), ["done"])
        XCTAssertEqual(chat.pastAgents.first?.type, "umsetzer")
        XCTAssertEqual(chat.pastAgents.first?.description, "synthetic task")
        XCTAssertEqual(chat.subagents.map(\.id), ["live"])
        XCTAssertNotNil(chat.history)
        XCTAssertEqual(chat.pastAgents.first?.model, ModelInfo(model: "Sonnet", effort: "medium"))
        XCTAssertEqual(chat.history?.lanes.first { $0.agentID == "done" }?.model, .sonnet)
    }

    func testMetaReadsShareThirtyTwo() throws {
        let s = try setup()
        for index in 0..<40 { try agent(s, id: "a\(index)", finished: true) }
        let first = try opened(s)
        XCTAssertEqual(s.sampler.metaReadsThisRun, 32)
        XCTAssertLessThanOrEqual(first.pastAgents.count, 32)
        for _ in 0..<4 {
            _ = try report(s, expanded: [first.id])
            XCTAssertLessThanOrEqual(s.sampler.metaReadsThisRun, 32)
        }
        XCTAssertEqual(s.sampler.historyNames[first.id]?.count, 40)
        let shared = try setup(count: 2)
        for index in 0..<2 {
            for number in 0..<24 { try agent(shared, id: "a\(number)", finished: true, index: index) }
        }
        let expanded = try ids(shared)
        XCTAssertEqual(shared.sampler.metaReadsThisRun, 32)
        for _ in 0..<5 {
            _ = try report(shared, expanded: expanded)
            XCTAssertLessThanOrEqual(shared.sampler.metaReadsThisRun, 32)
        }
        XCTAssertEqual(shared.sampler.historyNames.values.reduce(0) { $0 + $1.count }, 48)
    }

    func testFortyNewestAgents() throws {
        let s = try setup()
        for index in 0..<45 { try agent(s, id: String(format: "a%02d", index), finished: true, age: Double(index + 1)) }
        try agent(s, id: "ancient", finished: true, age: 3601)
        let first = try opened(s)
        for _ in 0..<4 { _ = try report(s, expanded: [first.id]) }
        let entry = try XCTUnwrap(s.sampler.historyCache[first.id])
        XCTAssertEqual(entry.agents.count, 40)
        XCTAssertEqual(entry.agentStamps.count, 40)
        XCTAssertNotNil(entry.agents["a00"])
        XCTAssertNil(entry.agents["a44"])
        XCTAssertNil(entry.agents["ancient"])
    }

    func testQueryAgentsUnchangedByHistory() throws {
        let s = try setup()
        try agent(s, finished: true)
        let chat = try opened(s)
        var r = try report(s, expanded: [chat.id])
        XCTAssertNotNil(r.chats.first?.history)
        XCTAssertFalse(r.chats[0].pastAgents.isEmpty)
        func encoded(_ report: AgentReport) -> Data {
            let result = QueryState.agents(report: report)
            return QueryResponse(host: "test", at: 0, system: nil, agents: result.agents, apps: result.apps).encoded()
        }
        let before = encoded(r)
        for index in r.chats.indices { r.chats[index].history = nil; r.chats[index].pastAgents = [] }
        XCTAssertEqual(before, encoded(r))
    }

    func testHistoryHoldsNoText() throws {
        struct Control { let text = "Plane die Karten für K3" }
        XCTAssertEqual(strings(in: Control()), ["Plane die Karten für K3"])
        let s = try setup()
        try agent(s)
        let chat = try opened(s)
        let history = try XCTUnwrap(chat.history)
        let entry = try XCTUnwrap(s.sampler.historyCache[chat.id])
        XCTAssertFalse(strings(in: history).contains("Plane die Karten für K3"))
        XCTAssertFalse(strings(in: entry).contains("Plane die Karten für K3"))
        XCTAssertEqual(Set(strings(in: history)), ["a1"])
        XCTAssertTrue(Set(strings(in: entry)).isSubset(of: ["a1", "-Users-test-History", "s-0"]))
    }

    func testPastAgentModelFromTail() throws {
        let s = try setup()
        try agent(s, finished: true, model: false)
        let chat = try opened(s)
        XCTAssertEqual(chat.pastAgents.first?.model, ModelInfo(model: "Opus", effort: "high"))
        XCTAssertEqual(chat.history?.lanes.first?.model, .opus)
        XCTAssertEqual(chat.history?.lanes.first?.effort, .high)
        XCTAssertNotEqual(chat.pastAgents.first?.model?.model, "x")
    }
}
