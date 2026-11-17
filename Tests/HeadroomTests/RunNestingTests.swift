import XCTest
@testable import Headroom

final class RunNestingTests: XCTestCase {
    private func parent(waiting: Bool = false, idle: Bool = false) -> AgentChat {
        AgentChat(id: "parent", kind: .chat(.claude), project: nil, title: "Test chat",
                  status: waiting || idle ? .idle : .busy, rootPID: 100, rootStartMicroseconds: 1,
                  memberPIDs: [100, 110], footprint: 1000, cpuPercent: 10,
                  activity: idle ? nil : (waiting ? .waitingForUser : .testing), role: .main,
                  model: ModelInfo(model: "Opus", effort: "high"), childCPUPercent: 2)
    }

    private func runRow(_ tool: AgentTool = .codex, pid: pid_t = 200, parentID: String? = "parent") -> AgentChat {
        AgentChat(id: "\(tool.rawValue)-run:\(parentID.map { "@\($0)" } ?? "/Users/test/Projects/Test")", kind: .chat(tool), project: nil, title: "Run",
                  status: nil, rootPID: pid, rootStartMicroseconds: 2, memberPIDs: [110, pid],
                  footprint: 300, cpuPercent: 7, runningAgents: 1,
                  subagents: [SubagentInfo(id: "\(pid):2", type: tool == .codex ? "codex exec" : "agy",
                                           description: "since 23:33")], parentID: parentID)
    }

    func testFoldsRunIntoParent() throws {
        let result = RunNesting.nest(AgentReport(chats: [runRow(), parent()], apps: []))
        let chat = try XCTUnwrap(result.chats.first)
        XCTAssertEqual(result.chats.count, 1)
        XCTAssertEqual(chat.footprint, 1300)
        XCTAssertEqual(chat.cpuPercent, 17)
        XCTAssertEqual(chat.childCPUPercent, 9)
        XCTAssertEqual(chat.memberPIDs, [100, 110, 200])
        XCTAssertEqual(chat.runCount, 1)
        XCTAssertEqual(chat.subagents, runRow().subagents)
    }

    func testDuplicateChatIDKeepsFirstParent() throws {
        let first = parent()
        var second = first
        second.footprint = 500
        // Der eindeutige Fall dient als Positivkontrolle für dieselbe Zuordnung.
        for parents in [[first], [first, second]] {
            let result = RunNesting.nest(AgentReport(chats: parents + [runRow()], apps: []))
            let folded = try XCTUnwrap(result.chats.first)
            XCTAssertEqual(folded.footprint, first.footprint + runRow().footprint)
            XCTAssertEqual(folded.runCount, 1)
            XCTAssertEqual(result.chats.count, parents.count)
            if parents.count == 2 {
                XCTAssertEqual(result.chats.last, second)
            }
        }
    }

    func testParentFieldsKept() throws {
        var original = parent()
        original.runningAgents = 2
        let chat = try XCTUnwrap(RunNesting.nest(AgentReport(chats: [original, runRow()], apps: [])).chats.first)
        var expected = original
        expected.footprint = 1300
        expected.cpuPercent = 17
        expected.childCPUPercent = 9
        expected.memberPIDs = [100, 110, 200]
        expected.runCount = 1
        expected.subagents = runRow().subagents
        XCTAssertEqual(chat, expected)
    }

    func testClaudeAgentsThenCodexThenAgy() throws {
        var chat = parent()
        chat.runningAgents = 1
        chat.subagents = [SubagentInfo(id: "claude-agent", type: "Explore", description: "Test")]
        var codex = runRow()
        codex.runningAgents = 2
        codex.subagents.append(SubagentInfo(id: "201:3", type: "codex exec", description: "since 23:34"))
        let agy = runRow(.agy, pid: 300)
        let nested = try XCTUnwrap(RunNesting.nest(AgentReport(chats: [agy, chat, codex], apps: [])).chats.first)
        XCTAssertEqual(nested.subagents, chat.subagents + codex.subagents + agy.subagents)
        XCTAssertEqual(nested.runCount, 3)
        XCTAssertEqual(nested.runningAgents, 1)
    }

    func testMissingParentKeepsRow() {
        let report = AgentReport(chats: [runRow(parentID: "missing")], apps: [])
        XCTAssertEqual(RunNesting.nest(report), report)
    }

    func testRowsWithoutParentUntouched() {
        let report = AgentReport(chats: [parent(), runRow(parentID: nil)], apps: [], cpuMeasured: false)
        XCTAssertEqual(RunNesting.nest(report), report)
    }

    func testTotalsUnchanged() {
        let report = AgentReport(chats: [parent(), runRow(), runRow(.agy, pid: 300)],
                                 apps: [AgentApp(name: "Test", memberPIDs: [400], footprint: 99, cpuPercent: 3)],
                                 cpuMeasured: false, load: AgentLoad(claudeCPU: 12, chatsCPU: 20, system: 40))
        let nested = RunNesting.nest(report)
        XCTAssertEqual(nested.footprint, report.footprint)
        XCTAssertEqual(nested.cpuPercent, report.cpuPercent)
        XCTAssertEqual(nested.subagentCount, report.subagentCount)
        XCTAssertEqual(nested.apps, report.apps)
        XCTAssertEqual(nested.load, report.load)
        XCTAssertEqual(nested.cpuMeasured, report.cpuMeasured)
    }

    func testSortedLikeClassify() {
        var large = runRow(.agy, pid: 300, parentID: nil)
        large.footprint = 1300
        var small = runRow(parentID: nil)
        small.footprint = 5
        let nested = RunNesting.nest(AgentReport(chats: [small, parent(), runRow(), large], apps: []))
        XCTAssertEqual(nested.chats.map(\.id), [large.id, "parent", small.id])
    }

    private func checkHead(waiting: Bool, idle: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let report = AgentReport(chats: [parent(waiting: waiting, idle: idle), runRow()], apps: [])
        let nested = RunNesting.nest(report)
        func header(_ report: AgentReport) -> AgentsCount {
            let groups = Dictionary(uniqueKeysWithValues: report.chats.map { ($0.id, AgentsLayout.signal($0)) })
            return AgentsCounting.header(local: report.chats, groups: groups, remote: [])
        }
        XCTAssertEqual(header(report), header(nested), file: file, line: line)
        XCTAssertEqual(header(nested).waiting, waiting ? 1 : 0, file: file, line: line)
        XCTAssertEqual(header(nested).agents, 1, file: file, line: line)
        XCTAssertEqual(nested.footprint, report.footprint, file: file, line: line)
        XCTAssertEqual(nested.cpuPercent, report.cpuPercent, file: file, line: line)
        XCTAssertEqual(nested.subagentCount, report.subagentCount, file: file, line: line)
    }

    func testHeadUnchangedForIdleParent() { checkHead(waiting: false, idle: true) }

    func testHeadUnchangedForWorkingParent() { checkHead(waiting: false) }
    func testHeadUnchangedForWaitingParent() { checkHead(waiting: true) }

    func testOldRunIDPruned() {
        let nested = RunNesting.nest(AgentReport(chats: [parent(), runRow()], apps: []))
        XCTAssertTrue(AgentsLayout.pruneExpanded(["codex-run:/Users/test/Projects/Test"], chats: nested.chats).isEmpty)
    }
}
