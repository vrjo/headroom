import XCTest
@testable import Headroom

final class AgentsCountTests: XCTestCase {
    private func chat(_ id: String = "chat", kind: AgentChat.Kind = .chat(.claude),
                      status: AgentStatus? = nil, activity: AgentActivity? = nil,
                      agents: Int = 0) -> AgentChat {
        AgentChat(id: id, kind: kind, project: nil, title: "Synthetic", status: status,
                  rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1, 2],
                  footprint: 0, cpuPercent: 0, activity: activity, runningAgents: agents)
    }

    private func count(_ chats: [AgentChat], groups: [String: AgentGroup] = [:],
                       remote: [RemoteAgentRow] = []) -> AgentsCount {
        AgentsCounting.header(local: chats, groups: groups, remote: remote)
    }

    private func menu(_ chats: [AgentChat], names: [pid_t: String] = [:]) -> Int {
        AgentsCounting.workingChats(AgentReport(chats: chats, apps: []), names: names)
    }

    func testClaudeBusyCountsAsChat() {
        let busy = chat(status: .busy)
        XCTAssertTrue(AgentsCounting.isWorkingChat(busy))
        XCTAssertEqual(count([busy]).chats, 1)
        XCTAssertEqual(menu([busy]), 1)
        XCTAssertEqual(menu([chat(status: .idle)], names: [2: "swiftc"]), 0)
        XCTAssertFalse(AgentsCounting.isWorkingChat(chat(status: .idle, activity: .building)))
    }

    func testAntigravityDesktopVisibilityUsesActivityAndWaitingWindow() {
        let now: TimeInterval = 1_800_000_000
        var desktop = chat("agy-desktop:synthetic", kind: .chat(.agy), status: .idle)
        desktop.waitingSince = now - AgentsCounting.waitingWindow + 1
        XCTAssertTrue(AgentsCounting.liveChat(desktop, at: now))
        XCTAssertFalse(AgentsCounting.liveChat(desktop, at: now + 1))
        desktop.runningAgents = 1
        XCTAssertTrue(AgentsCounting.liveChat(desktop, at: now + 1))
        desktop.runningAgents = 0
        desktop.status = .busy
        XCTAssertEqual(AgentsCounting.deviceCounts(AgentReport(chats: [desktop], apps: []), now: now).local, 1)
    }

    func testOrchestratorWorkerCountsFollowLocalDevice() throws {
        let now: TimeInterval = 1_800_000_000
        for (location, homeDevice, peerDevice) in [("mac", "Air", "Pro"), ("mbp", "Pro", "Air")] {
            let fields: [String: Any] = [
                "version": 1, "run_id": UUID().uuidString, "worktree": "/Users/example/Headroom",
                "phase": "gate", "location": location, "fallback": false,
                "started_at": now - 60, "updated_at": now - 1
            ]
            let data = try JSONSerialization.data(withJSONObject: fields)
            let worker = try JSONDecoder().decode(OrchestratorWorkerStatus.self, from: data)
            let report = AgentReport(chats: [], apps: [], orchestratorWorkers: [worker])

            let atHome = AgentsCounting.deviceCounts(report, now: now, localDevice: homeDevice)
            XCTAssertEqual(atHome.local, 1, homeDevice)
            XCTAssertEqual(atHome.peer, 0, homeDevice)

            let atPeer = AgentsCounting.deviceCounts(report, now: now, localDevice: peerDevice)
            XCTAssertEqual(atPeer.local, 0, peerDevice)
            XCTAssertEqual(atPeer.peer, 1, peerDevice)
        }
    }

    func testCodexWithBuildProcessCountsInMenuBar() {
        for tool in [AgentTool.codex, .agy] {
            let building = chat(kind: .chat(tool), activity: .building)
            XCTAssertEqual(menu([building], names: [2: "swiftc"]), 1)
            XCTAssertTrue(AgentsCounting.isWorkingChat(building))
            XCTAssertEqual(count([building]).chats, 1)
            XCTAssertEqual(menu([chat(kind: .chat(tool), status: .busy)]), 1)
        }
    }

    func testHeaderCountsLiveOrchestratorWorkerOnceWithOrWithoutParent() throws {
        let fields: [String: Any] = [
            "version": 1, "run_id": UUID().uuidString, "worktree": "/Users/example/Headroom",
            "phase": "build", "provider": "codex", "model": "gpt-6.2-sol", "effort": "medium",
            "location": "mac", "fallback": false, "started_at": 1_000, "updated_at": 1_100
        ]
        let decoder = JSONDecoder()
        let live = try decoder.decode(OrchestratorWorkerStatus.self,
                                      from: JSONSerialization.data(withJSONObject: fields))
        var finishedFields = fields
        finishedFields["run_id"] = UUID().uuidString
        finishedFields["ended_at"] = 1_100
        let finished = try decoder.decode(OrchestratorWorkerStatus.self,
                                          from: JSONSerialization.data(withJSONObject: finishedFields))
        let standalone = AgentsCounting.header(local: [], groups: [:], remote: [],
                                                orchestratorWorkers: [live, finished, live])
        XCTAssertEqual(standalone.text, "1 Agent aktiv")

        var parent = chat("agy-desktop:parent", kind: .chat(.agy), status: .idle, agents: 2)
        parent.subagents = [live.subagent, SubagentInfo(id: "native", type: "Research", description: "")]
        let attached = AgentsCounting.header(local: [parent], groups: [:], remote: [],
                                              orchestratorWorkers: [live, finished])
        XCTAssertEqual(attached, AgentsCount(chats: 0, agents: 2, waiting: 0))
    }

    func testCodexWithoutActivityDoesNotCount() {
        for tool in [AgentTool.codex, .agy] {
            let quiet = chat(kind: .chat(tool))
            XCTAssertFalse(AgentsCounting.isWorkingChat(quiet))
            XCTAssertEqual(count([quiet]).chats, 0)
            XCTAssertEqual(menu([quiet]), 0)
            XCTAssertEqual(menu([quiet], names: [99: "swiftc", 2: "zsh"]), 0)
            XCTAssertEqual(menu([quiet], names: [2: "swiftc"]), 1)
            XCTAssertTrue(AgentsCounting.isWorkingChat(chat(kind: .chat(tool), activity: .building)))
            let idle = chat(kind: .chat(tool), status: .idle, activity: .building)
            XCTAssertEqual(count([idle]).chats, 0)
            XCTAssertEqual(menu([idle], names: [2: "swiftc"]), 0)
        }
    }

    func testLeftRunningNeverCounts() {
        let left = chat(kind: .leftRunning, status: .busy, activity: .building, agents: 2)
        XCTAssertFalse(AgentsCounting.isWorkingChat(left))
        XCTAssertEqual(count([left]).chats, 0)
        XCTAssertEqual(count([left]).agents, 2)
        XCTAssertEqual(menu([left], names: [2: "swiftc"]), 0)
        let control = chat(status: .busy, activity: .building)
        XCTAssertTrue(AgentsCounting.isWorkingChat(control))
        XCTAssertEqual(menu([control], names: [2: "swiftc"]), 1)
    }

    func testRunRowsNeverCountAsChat() {
        for tool in [AgentTool.codex, .agy] {
            for status in [nil, AgentStatus.busy] {
                let run = chat("\(tool.rawValue)-run:/synthetic", kind: .chat(tool),
                               status: status, activity: .building, agents: 3)
                XCTAssertFalse(AgentsCounting.isWorkingChat(run))
                XCTAssertEqual(count([run]).chats, 0)
                XCTAssertEqual(menu([run], names: [2: "swiftc"]), 0)
                XCTAssertEqual(count([run]).agents, 3)
                let control = chat("\(tool.rawValue):/synthetic", kind: .chat(tool),
                                   status: status, activity: .building, agents: 3)
                XCTAssertEqual(count([control]).chats, 1)
                XCTAssertEqual(menu([control], names: [2: "swiftc"]), 1)
            }
        }
    }

    func testClaudeWithoutSessionSameInHeaderAndMenuBar() {
        let unknown = chat(activity: .building)
        XCTAssertFalse(AgentsCounting.isWorkingChat(unknown))
        XCTAssertEqual(count([unknown]).chats, 0)
        XCTAssertEqual(menu([unknown], names: [2: "swiftc"]), 0)
        let control = chat(status: .busy, activity: .building)
        XCTAssertEqual(count([control]).chats, 1)
        XCTAssertEqual(menu([control], names: [2: "swiftc"]), 1)
    }

    func testAgentsSumIncludesRemoteSubagents() {
        let remote = [("busy", Optional(3)), ("idle", Optional(4)), ("idle", nil)].enumerated().map { index, item in
            RemoteAgentRow(id: "remote:\(index)", host: "mbp", agent: .init(
                tool: "codex", project: nil, chat: "Synthetic", status: item.0,
                ram: nil, cpuPct: nil, procs: 1, model: nil, effort: nil, subagents: item.1))
        }
        let local = [chat(status: .busy, agents: 2), chat("left", kind: .leftRunning, agents: 1)]
        XCTAssertEqual(count(local, remote: remote), AgentsCount(chats: 2, agents: 10, waiting: 0))
        XCTAssertEqual(count(local), AgentsCount(chats: 1, agents: 3, waiting: 0))
        XCTAssertEqual(count([], remote: remote), AgentsCount(chats: 1, agents: 7, waiting: 0))
        XCTAssertEqual(count([]), AgentsCount(chats: 0, agents: 0, waiting: 0))
    }

    func testWaitingFromLocalGroups() {
        let waiting = chat("waiting", status: .idle, activity: .waitingForUser)
        let busy = chat("busy", status: .busy)
        XCTAssertEqual(count([waiting, busy], groups: ["waiting": .waiting, "busy": .working]).waiting, 1)
        XCTAssertEqual(count([waiting, busy], groups: ["waiting": .idle, "absent": .waiting]).waiting, 0)
    }

    func testRecentWorkDoesNotExtendClaudeWaitingWindow() {
        var waiting = chat(status: .idle, activity: .waitingForUser)
        waiting.waitingSince = 1_000
        XCTAssertTrue(AgentsCounting.liveChat(waiting, at: 1_299))
        XCTAssertFalse(AgentsCounting.liveChat(waiting, at: 1_300))
    }

    func testTextSingularPlural() {
        XCTAssertEqual(AgentsCount(chats: 1, agents: 1, waiting: 1).text,
                       "1 Chat · 1 Agent aktiv · 1 wartet auf dich")
        XCTAssertEqual(AgentsCount(chats: 4, agents: 4, waiting: 2).text,
                       "4 Chats · 4 Agenten aktiv · 2 warten auf dich")
    }

    func testTextOmitsWaitingAtZero() {
        XCTAssertEqual(AgentsCount(chats: 0, agents: 0, waiting: 0).text, "Keine Agenten aktiv")
        XCTAssertEqual(AgentsCount(chats: 0, agents: 0, waiting: 1).text,
                       "1 wartet auf dich")
    }

    func testHeadlessRemoteCountsAsWorkingChat() {
        let headless = RemoteAgentRow(id: "remote:0", host: "mbp", agent: .init(
            tool: "claude", project: "App", chat: "headless", status: nil,
            ram: 100, cpuPct: 25, procs: 1, model: nil, effort: nil, subagents: 0))
        XCTAssertEqual(count([], remote: [headless]), AgentsCount(chats: 1, agents: 0, waiting: 0))
    }

    func testSummaryDefaultsKeepOldCount() {
        let report = AgentReport(chats: [chat(status: .busy), chat("codex", kind: .chat(.codex),
                                                                activity: .building)], apps: [])
        XCTAssertEqual(AgentSummary(report: report).workingChats, 1)
        XCTAssertEqual(AgentSummary(report: report).busyCount, 1)
        XCTAssertEqual(AgentSummary(report: report, processNames: [2: "swiftc"]).workingChats, 2)
    }
}
