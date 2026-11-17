import XCTest
import ProcessCore
@testable import Headroom

final class CodexRunGroupTests: XCTestCase {
    private let project = "/Users/test/Projects/Shooter"
    private let start: Int64 = 1_800_000_000_000_000

    private func process(_ pid: pid_t, tool: String = "codex", cwd: String? = nil,
                         offset: Int64 = 0, parent: pid_t = 99) -> ProcessSnapshot {
        ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: start + offset),
                        ppid: parent, uid: getuid(), name: tool, path: "/usr/local/bin/\(tool)",
                        cwd: cwd, footprint: UInt64(pid) * 1024, cpuPercent: Double(pid) / 10)
    }

    private func classify(_ processes: [ProcessSnapshot]) -> AgentReport {
        AgentClassifier.classify(processes, sessions: [:], projectSlugs: [], resolver: AgentFixtures.resolver())
    }

    private func expectedAgent(_ process: ProcessSnapshot, type: String = "codex") -> SubagentInfo {
        // K1: Lauf-Kennzeichen
        return SubagentInfo(id: "\(process.pid):\(process.identity.startedAtMicroseconds)", type: type,
                            description: "run", tool: type == "agy" ? .agy : .codex)
    }

    func testCodexRootsShareProjectAndSumAllMembers() throws {
        let low = process(10, cwd: project, offset: 60_000_000)
        let early = process(20, cwd: project)
        let child = process(30, tool: "node", parent: 20)
        let report = classify([child, low, early])
        let chat = try XCTUnwrap(report.chats.first)
        XCTAssertEqual(report.chats.count, 1)
        XCTAssertEqual(chat.id, "codex-run:\(project)")
        XCTAssertEqual(chat.kind, .chat(.codex))
        XCTAssertEqual(chat.project, AgentProject(path: project, name: "Shooter"))
        XCTAssertEqual(chat.title, "Shooter")
        XCTAssertNil(chat.status)
        XCTAssertEqual(chat.rootPID, 10)
        XCTAssertEqual(chat.rootStartMicroseconds, low.identity.startedAtMicroseconds)
        XCTAssertEqual(chat.memberPIDs, [10, 20, 30])
        XCTAssertEqual(chat.footprint, 60 * 1024)
        XCTAssertEqual(chat.cpuPercent, 6, accuracy: 1e-9)
        XCTAssertEqual(chat.runningAgents, 2)
        XCTAssertEqual(chat.subagents, [expectedAgent(early), expectedAgent(low)])
        XCTAssertTrue(chat.subagents.allSatisfy { $0.description.count <= 40 && $0.model == nil })
        XCTAssertEqual(report.subagentCount, 2)
    }

    func testEqualStartsSortByPID() throws {
        let first = process(10, cwd: project)
        let second = process(20, cwd: project)
        XCTAssertEqual(try XCTUnwrap(classify([second, first]).chats.first).subagents,
                       [expectedAgent(first), expectedAgent(second)])
    }

    func testDifferentProjectsHaveSingleRunGroups() {
        let report = classify([process(10, cwd: project), process(20, cwd: "/Users/test/Projects/Sprachapp")])
        XCTAssertEqual(Set(report.chats.map(\.id)), ["codex-run:\(project)", "codex-run:/Users/test/Projects/Sprachapp"])
        XCTAssertEqual(report.chats.map(\.runningAgents), [1, 1])
        XCTAssertEqual(report.chats.map { $0.subagents.count }, [1, 1])
    }

    func testMissingProjectKeepsIndividualIdentity() {
        for tool in ["codex", "agy"] {
            let report = classify([process(10, tool: tool), process(20, tool: tool)])
            XCTAssertEqual(Set(report.chats.map(\.id)), ["\(tool):10:\(start)", "\(tool):20:\(start)"])
            XCTAssertTrue(report.chats.allSatisfy { $0.project == nil && $0.runningAgents == 0 && $0.subagents.isEmpty })
        }
    }

    func testServerGroupIsUnchangedAndDoesNotCollide() throws {
        let processes = AgentFixtures.snapshots("codexServer")
        let before = classify(processes)
        let id = "codex:\(project)"
        let server = try XCTUnwrap(before.chats.first { $0.id == id })
        let after = classify(processes + [process(10, cwd: project)])
        XCTAssertEqual(after.chats.first { $0.id == id }, server)
        XCTAssertEqual(server.runningAgents, 0)
        XCTAssertTrue(server.subagents.isEmpty)
        XCTAssertNotNil(after.chats.first { $0.id == "codex-run:\(project)" })
    }

    func testAgyGroupsSeparatelyFromCodex() throws {
        let first = process(10, tool: "agy", cwd: project)
        let second = process(20, tool: "agy", cwd: project, offset: 60_000_000)
        let report = classify([second, process(30, cwd: project), first])
        XCTAssertEqual(report.chats.count, 2)
        let chat = try XCTUnwrap(report.chats.first { $0.id == "agy-run:\(project)" })
        XCTAssertEqual(chat.kind, .chat(.agy))
        XCTAssertEqual(chat.runningAgents, 2)
        XCTAssertEqual(chat.subagents, [expectedAgent(first, type: "agy"), expectedAgent(second, type: "agy")])
        XCTAssertEqual(chat.memberPIDs, [10, 20])
        XCTAssertEqual(chat.footprint, 30 * 1024)
        XCTAssertEqual(chat.cpuPercent, 3, accuracy: 1e-9)
        XCTAssertEqual(chat.rootPID, 10)
    }

    func testSamplerPreservesCodexRunsWhenOpenAndClosed() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CodexRunGroupTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let processes = [process(10, cwd: project), process(20, cwd: project, offset: 60_000_000)]
        let expected = try XCTUnwrap(classify(processes).chats.first)
        let sampler = AgentSampler(sessions: SessionDirectory(url: directory), projectsDirectory: directory,
                                   resolver: AgentFixtures.resolver(), scan: { _ in processes },
                                   currentDirectory: { _ in self.project },
                                   openFiles: { _ in [] }, runHome: directory.path)
        for open in [true, false, true] {
            let result = sampler.run(keepReport: open, remote: true, expanded: [expected.id])
            let chat = try XCTUnwrap(result.remote?.chats.first)
            XCTAssertEqual(chat.runningAgents, 2)
            XCTAssertEqual(chat.subagents, expected.subagents)
            XCTAssertEqual(result.summary.subagentCount, 2)
            XCTAssertEqual(sampler.transcriptAccesses, 0)
            XCTAssertEqual(sampler.subagentAccesses, 0)
        }
    }

    func testExpandedCodexRowsAndFrozenOrder() throws {
        let processes = [process(10, cwd: project), process(20, cwd: project)]
        var report = classify(processes + [process(30, cwd: "/Users/test/Projects/Sprachapp")])
        let index = try XCTUnwrap(report.chats.firstIndex { $0.id == "codex-run:\(project)" })
        let model = ModelInfo(model: "Sol", effort: "medium")
        for agentIndex in report.chats[index].subagents.indices {
            report.chats[index].subagents[agentIndex].model = model
        }
        let chat = report.chats[index]
        let other = try XCTUnwrap(report.chats.first { $0.id != chat.id })
        let agents = processes.map { process in
            var agent = expectedAgent(process)
            agent.model = model
            return AgentRow.agent(chatID: chat.id, agent)
        }
        XCTAssertEqual(AgentsLayout.rows(report.chats, groups: [:], expanded: [chat.id], frozen: nil),
                       [.chat(chat)] + agents + [.chat(other)])
        XCTAssertEqual(AgentsLayout.rows(report.chats, groups: [:], expanded: [chat.id], frozen: [other.id, chat.id]),
                       [.chat(other), .chat(chat)] + agents)
        XCTAssertEqual(AgentsLayout.pruneExpanded([chat.id], chats: report.chats), [chat.id])
        XCTAssertEqual(AgentsLayout.needed(for: report, expanded: [chat.id]).rows, 4)
        XCTAssertNil(AgentsLayout.quitTarget(.chat(chat), isLocal: true))
        for agent in agents { XCTAssertNil(AgentsLayout.quitTarget(agent, isLocal: true)) }
    }
}
