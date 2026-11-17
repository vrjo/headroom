import XCTest
@testable import Headroom

final class RunCountTests: XCTestCase {
    private let codexRun = SubagentInfo(id: "run", type: "codex", description: "run",
                                       model: ModelInfo(model: "Sol", effort: "medium"), tool: .codex)

    private func chat(_ id: String = "chat", kind: AgentChat.Kind = .chat(.claude),
                      status: AgentStatus? = .idle, activity: AgentActivity? = nil,
                      agents: Int = 0, runs: Int = 0, subagents: [SubagentInfo] = []) -> AgentChat {
        AgentChat(id: id, kind: kind, project: nil, title: "Synthetic",
                  status: status, rootPID: 4242, rootStartMicroseconds: 1,
                  memberPIDs: [4242], footprint: 0, cpuPercent: 0,
                  activity: activity, runningAgents: agents, subagents: subagents, runCount: runs)
    }

    private func header(_ chats: [AgentChat], remote: [RemoteAgentRow] = []) -> AgentsCount {
        AgentsCounting.header(local: chats,
            groups: Dictionary(uniqueKeysWithValues: chats.map { ($0.id, AgentsLayout.signal($0)) }),
            remote: remote)
    }

    func testWaitingChatWithRunsStaysWaiting() {
        XCTAssertEqual(AgentsLayout.signal(chat(activity: .waitingForUser, runs: 1)), .waiting)
        XCTAssertEqual(AgentsLayout.signal(chat(status: .busy, activity: .waitingForUser, runs: 1)), .working)
        XCTAssertEqual(AgentsLayout.signal(chat(status: nil, activity: .waitingForUser, runs: 1)), .working)
        XCTAssertEqual(AgentsLayout.signal(chat(kind: .leftRunning, status: .busy,
                                              activity: .waitingForUser, agents: 1, runs: 1)), .leftRunning)
    }

    func testAskingChatWithRunsStaysWaiting() {
        XCTAssertEqual(AgentsLayout.signal(chat(activity: .asking, runs: 1)), .waiting)
        XCTAssertEqual(AgentsLayout.signal(chat(status: .busy, activity: .asking, runs: 1)), .working)
        XCTAssertEqual(AgentsLayout.signal(chat(status: nil, activity: .asking, runs: 1)), .working)
    }

    func testIdleChatWithRunsIsWorking() {
        XCTAssertEqual(AgentsLayout.signal(chat(runs: 1)), .working)
        XCTAssertEqual(AgentsLayout.signal(chat()), .idle)
        XCTAssertEqual(AgentsLayout.signal(chat(status: nil, runs: 1)), .working)
        XCTAssertEqual(AgentsLayout.signal(chat(status: nil)), .idle)
    }

    func testClaudeSubagentsStillBeforeWaiting() {
        for activity in [AgentActivity.waitingForUser, .asking] {
            XCTAssertEqual(AgentsLayout.signal(chat(activity: activity, agents: 1, runs: 1)), .working)
            XCTAssertEqual(AgentsLayout.signal(chat(activity: activity, agents: 1)), .working)
            XCTAssertEqual(AgentsLayout.signal(chat(activity: activity, runs: 1)), .waiting)
        }
    }

    func testDetailCountsRunsAsAgents() {
        XCTAssertEqual(AgentsLayout.detail(chat(agents: 1, runs: 1), cores: 1), "2 agents working")
        XCTAssertEqual(AgentsLayout.detail(chat(runs: 1), cores: 1), "1 agent working")
        XCTAssertEqual(AgentsLayout.detail(chat(agents: 1), cores: 1), "1 agent working")
        XCTAssertEqual(AgentsLayout.detail(chat(), cores: 1), "")
    }

    func testHeaderAgentsIncludeRunCount() {
        let remote = RemoteAgentRow(id: "remote:synthetic:0", host: "synthetic", agent: .init(
            tool: "codex", project: nil, chat: "Synthetic", status: "busy",
            ram: nil, cpuPct: nil, procs: 1, model: nil, effort: nil, subagents: 4))
        let local = [chat("busy", status: .busy, agents: 1, runs: 2),
                     chat("waiting", activity: .waitingForUser, runs: 1)]
        XCTAssertEqual(header(local, remote: [remote]), AgentsCount(chats: 2, agents: 8, waiting: 1))
        XCTAssertEqual(header(local), AgentsCount(chats: 1, agents: 4, waiting: 1))
        XCTAssertEqual(header([chat(runs: 1)]), AgentsCount(chats: 0, agents: 1, waiting: 0))
        XCTAssertEqual(header([chat()]), AgentsCount(chats: 0, agents: 0, waiting: 0))
    }

    func testKeepExpandedOpensChatWithOnlyRuns() {
        let withRun = chat(runs: 1, subagents: [codexRun])
        for group in [AgentGroup.waiting, .working] {
            let open = AgentsLayout.keepExpanded(current: [], chats: [withRun],
                groups: ["chat": group], collapsed: [:])
            XCTAssertEqual(open.expanded, ["chat"])
            let empty = AgentsLayout.keepExpanded(current: ["chat"], chats: [chat()],
                groups: ["chat": group], collapsed: [:])
            XCTAssertTrue(empty.expanded.isEmpty)
            let collapsed = AgentsLayout.keepExpanded(current: ["chat"], chats: [withRun],
                groups: ["chat": group], collapsed: ["chat": group])
            XCTAssertTrue(collapsed.expanded.isEmpty)
            XCTAssertEqual(collapsed.collapsed, ["chat": group])
        }
        let idle = AgentsLayout.keepExpanded(current: [], chats: [withRun],
            groups: ["chat": .idle], collapsed: [:])
        XCTAssertTrue(idle.expanded.isEmpty)
        XCTAssertEqual(AgentsLayout.keepExpanded(current: [], chats: [withRun],
            groups: ["chat": .working], collapsed: [:]).expanded, ["chat"])
    }

    func testPruneKeepsChatWithOnlyRuns() {
        let subagent = SubagentInfo(id: "worker", type: "umsetzer", description: "Implement")
        let chats = [chat("runs", runs: 1, subagents: [codexRun]),
                     chat("agents", agents: 1, subagents: [subagent]), chat("empty")]
        XCTAssertEqual(AgentsLayout.pruneExpanded(["runs", "agents", "empty", "gone"], chats: chats),
                       ["runs", "agents"])
        XCTAssertTrue(AgentsLayout.pruneExpanded([], chats: chats).isEmpty)
        XCTAssertEqual(AgentsLayout.pruneExpanded(["runs"], chats: chats), ["runs"])
    }

    func testQuerySubagentsIncludeRuns() {
        let chats = [chat("sum", agents: 1, runs: 2), chat("limit", agents: 9_999, runs: 2),
                     chat("belowLimit", agents: 9_998, runs: 1), chat("negative", runs: -1),
                     chat("zero"), chat("one", runs: 1)]
        let result = QueryState.agents(report: AgentReport(chats: chats, apps: []))
        XCTAssertEqual(result.agents.map(\.subagents), [3, 10_000, 9_999, 0, 0, 1])
    }

    func testUnfoldedRunRowUnchanged() {
        let run = chat("codex-run:/synthetic", kind: .chat(.codex), status: nil, agents: 2)
        XCTAssertEqual(run.runCount, 0)
        XCTAssertEqual(AgentsLayout.signal(run), .working)
        XCTAssertEqual(header([run]), AgentsCount(chats: 0, agents: 2, waiting: 0))
        XCTAssertEqual(AgentsLayout.detail(run, cores: 1), "2 agents working")
        let control = chat("codex:/synthetic", kind: .chat(.codex), status: .busy, agents: 2)
        XCTAssertEqual(header([control]), AgentsCount(chats: 1, agents: 2, waiting: 0))
    }
}
