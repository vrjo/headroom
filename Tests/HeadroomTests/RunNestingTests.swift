import XCTest
@testable import Headroom

final class RunNestingTests: XCTestCase {
    private func parent(id: String = "parent", waiting: Bool = false, idle: Bool = false) -> AgentChat {
        AgentChat(id: id, kind: .chat(.claude), project: nil, title: "Test chat",
                  status: waiting || idle ? .idle : .busy, rootPID: 100, rootStartMicroseconds: 1,
                  memberPIDs: [100, 110], footprint: 1000, cpuPercent: 10,
                  activity: idle ? nil : (waiting ? .waitingForUser : .testing), role: .main,
                  model: ModelInfo(model: "Opus", effort: "high"), childCPUPercent: 2)
    }

    private func runRow(_ tool: AgentTool = .codex, pid: pid_t = 200, parentID: String? = "parent") -> AgentChat {
        AgentChat(id: "\(tool.rawValue)-run:\(parentID.map { "@\($0)" } ?? "/Users/test/Projects/Test")", kind: .chat(tool), project: nil, title: "Run",
                  status: nil, rootPID: pid, rootStartMicroseconds: 2, memberPIDs: [110, pid],
                  footprint: 300, cpuPercent: 7, runningAgents: 1,
                  subagents: [SubagentInfo(id: "\(pid):2", type: tool == .codex ? "codex" : "agy",
                                           description: "run")], parentID: parentID)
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
        codex.subagents.append(SubagentInfo(id: "201:3", type: "codex", description: "run"))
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

    private func header(_ report: AgentReport) -> AgentsCount {
        let groups = Dictionary(uniqueKeysWithValues: report.chats.map { ($0.id, AgentsLayout.signal($0)) })
        return AgentsCounting.header(local: report.chats, groups: groups, remote: [])
    }

    private func checkHead(idle: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let report = AgentReport(chats: [parent(idle: idle), runRow()], apps: [])
        let nested = RunNesting.nest(report)
        XCTAssertEqual(header(report), header(nested), file: file, line: line)
        XCTAssertEqual(header(nested).waiting, 0, file: file, line: line)
        XCTAssertEqual(header(nested).agents, 1, file: file, line: line)
        XCTAssertEqual(nested.footprint, report.footprint, file: file, line: line)
        XCTAssertEqual(nested.cpuPercent, report.cpuPercent, file: file, line: line)
        XCTAssertEqual(nested.subagentCount, report.subagentCount, file: file, line: line)
    }

    func testHeadUnchangedForIdleParent() { checkHead(idle: true) }

    func testHeadUnchangedForWorkingParent() { checkHead() }

    func testCollapsedMainWaitsForOneOrTwoAssignedWorkers() throws {
        let main = parent(waiting: true)
        XCTAssertNil(main.history)
        for count in 1...2 {
            var run = runRow()
            run.runningAgents = count
            let report = RunNesting.nest(AgentReport(chats: [main, run], apps: []))
            let chat = try XCTUnwrap(report.chats.first)
            XCTAssertEqual(chat.activity, .waitingForAgents)
            XCTAssertTrue(AgentsLayout.detail(chat, cores: 10).contains("Wartet auf Agenten"))
            XCTAssertEqual(header(report), AgentsCount(chats: 0, agents: count, waiting: 0))
        }
    }

    func testEndedTurnWithNativeWorkerHasDelegatedHistory() throws {
        var main = parent(idle: true)
        main.activity = .idle
        main.history = ChatHistory(lastEvent: 100, lastEndedTurn: true)
        main.runningAgents = 1
        let report = RunNesting.nest(AgentReport(chats: [main], apps: []))
        let chat = try XCTUnwrap(report.chats.first)
        XCTAssertEqual(chat.activity, .waitingForAgents)
        XCTAssertEqual(HistoryRules.live(for: chat), .idle)
        let history = try XCTUnwrap(chat.history)
        let phases = HistoryRules.phases(history, live: HistoryRules.live(for: chat),
                                         agentsRunning: chat.workingAgents > 0, now: 110)
        XCTAssertEqual(phases.last?.state, .delegated)
    }

    func testFreshSampleAfterLastWorkerWaitsForUserAgain() throws {
        let main = parent(waiting: true)
        let active = RunNesting.nest(AgentReport(chats: [main, runRow()], apps: []))
        XCTAssertEqual(active.chats.first?.activity, .waitingForAgents)

        var finished = runRow()
        finished.runningAgents = 0
        finished.subagents[0].finishedAt = 100
        let report = RunNesting.nest(AgentReport(chats: [main, finished,
            parent(id: "other"), runRow(.agy, parentID: "other"), runRow(parentID: nil)], apps: []))
        let chat = try XCTUnwrap(report.chats.first { $0.id == main.id })
        XCTAssertEqual(chat.workingAgents, 0)
        XCTAssertEqual(chat.activity, .waitingForUser)
        XCTAssertEqual(HistoryRules.live(for: chat), .waiting)
        XCTAssertEqual(header(report).waiting, 1)
    }

    func testExplicitQuestionAndBusyActivityTakePrecedence() throws {
        var asking = parent(waiting: true)
        asking.activity = .asking
        asking.history = ChatHistory(lastEvent: 100, lastEndedTurn: true)
        var busy = parent()
        busy.history = asking.history
        for main in [asking, busy] {
            let report = RunNesting.nest(AgentReport(chats: [main, runRow()], apps: []))
            let chat = try XCTUnwrap(report.chats.first)
            XCTAssertEqual(chat.activity, main.activity)
            XCTAssertEqual(HistoryRules.live(for: chat), main.status == .busy ? .working : .waiting)
        }
    }

    func testOldRunIDPruned() {
        let nested = RunNesting.nest(AgentReport(chats: [parent(), runRow()], apps: []))
        XCTAssertTrue(AgentsLayout.pruneExpanded(["codex-run:/Users/test/Projects/Test"], chats: nested.chats).isEmpty)
    }
}
