import XCTest
import HeadroomQueryCore
@testable import Headroom

final class KeepExpandedTests: XCTestCase {
    private func chat(_ id: String = "a", count: Int = 2, kind: AgentChat.Kind = .chat(.claude)) -> AgentChat {
        AgentChat(id: id, kind: kind, project: nil, title: id, status: .busy,
                  rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1], footprint: 100, cpuPercent: 0,
                  runningAgents: count, subagents: (0..<count).map {
                      SubagentInfo(id: "\($0)", type: "umsetzer", description: "synthetic")
                  })
    }

    private func expanded(_ group: AgentGroup, chat: AgentChat? = nil,
                          current: Set<String> = [], collapsed: [String: AgentGroup] = [:])
        -> (expanded: Set<String>, collapsed: [String: AgentGroup]) {
        AgentsLayout.keepExpanded(current: current, chats: [chat ?? self.chat()],
                                  groups: ["a": group], collapsed: collapsed)
    }

    private var remote: RemoteHostState {
        RemoteHostState(alias: "mbp", status: .ok, snapshot: RemoteSnapshot(
            host: "synthetic", receivedAt: Date(timeIntervalSince1970: 0), clockDiffers: false,
            system: nil, agents: [RemoteAgent(tool: "codex", project: nil, chat: "Remote",
                status: "busy", ram: 50, cpuPct: nil, procs: nil, model: nil, effort: nil, subagents: 2)],
            apps: nil))
    }

    func testWorkingWithAgentsExpands() {
        XCTAssertEqual(expanded(.working).expanded, ["a"])
        XCTAssertEqual(expanded(.waiting).expanded, [])
    }

    func testManuallyOpenedWaitingChatStaysOpen() {
        XCTAssertEqual(expanded(.waiting, current: ["a"]).expanded, ["a"])
    }

    func testIdleStaysCollapsed() {
        XCTAssertEqual(expanded(.idle).expanded, [])
        XCTAssertEqual(expanded(.working).expanded, ["a"])
    }

    func testLeftRunningNeverExpands() {
        XCTAssertEqual(expanded(.leftRunning, chat: chat(kind: .leftRunning)).expanded, [])
        XCTAssertEqual(expanded(.working).expanded, ["a"])
    }

    func testManualCollapseHolds() {
        let result = expanded(.working, current: ["a"], collapsed: ["a": .working])
        XCTAssertEqual(result.expanded, [])
        XCTAssertEqual(result.collapsed, ["a": .working])
        XCTAssertEqual(expanded(.working).expanded, ["a"])
    }

    func testCollapseEndsOnGroupChange() {
        let result = expanded(.waiting, collapsed: ["a": .working, "gone": .idle])
        XCTAssertEqual(result.expanded, [])
        XCTAssertTrue(result.collapsed.isEmpty)
        XCTAssertEqual(expanded(.working, collapsed: ["a": .working]).expanded, [])
    }

    func testWithoutRunningAgentsNotExpanded() {
        XCTAssertEqual(expanded(.working, chat: chat(count: 0), current: ["a"]).expanded, [])
        XCTAssertEqual(expanded(.working).expanded, ["a"])
    }

    @MainActor
    func testSettingPersists() throws {
        let name = "KeepExpandedTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(MonitorModel.keepExpandedSetting(defaults: defaults))
        MonitorModel.saveKeepExpanded(true, defaults: defaults)
        XCTAssertTrue(MonitorModel.keepExpandedSetting(defaults: try XCTUnwrap(UserDefaults(suiteName: name))))
        MonitorModel.saveKeepExpanded(false, defaults: defaults)
        XCTAssertFalse(MonitorModel.keepExpandedSetting(defaults: defaults))
    }

    func testAllRowsIncludeExpandedAgents() {
        let remoteRows = AgentsLayout.remoteRows(alias: "mbp", snapshot: remote.snapshot)
        let result = AgentsLayout.allRows(local: [chat()], groups: ["a": .working], remote: remoteRows, hosts: ["mbp"],
            frozen: nil, expanded: ["a"])
        XCTAssertEqual(result.rows.map(\.id), ["host:local", "a", "a/agent/0", "a/agent/1", "host:mbp", "remote:mbp:0"])
        XCTAssertEqual(AgentsLayout.allRows(local: [chat()], groups: [:], remote: [], hosts: [],
            frozen: nil).rows.count, 2) // +1 lokale Überschrift
        let many = AgentsLayout.allRows(local: [chat(count: 12)], groups: [:], remote: [], hosts: [],
            frozen: nil, expanded: ["a"])
        XCTAssertEqual(many.rows.last, .more(chatID: "a", count: 4))
    }

    func testAllRowsLimitCountsOnlyChats() {
        let chats = [chat()] + (1..<8).map { chat("\($0)", count: 0) }
        let result = AgentsLayout.allRows(local: chats, groups: [:], remote: [], hosts: [], frozen: nil, expanded: ["a"])
        XCTAssertEqual(result.rows.count, 11) // +1 lokale Überschrift
        XCTAssertEqual(result.more, 0)
        let limited = AgentsLayout.allRows(local: chats, groups: ["a": .working], remote: [], hosts: [],
            frozen: nil, expanded: ["a"], limit: 1)
        XCTAssertEqual(limited.rows.count, 5) // +1 Überschrift, +1 Rechner-more
        XCTAssertEqual(limited.more, 7)
    }

    func testVisibleRowsAllCountsExpanded() {
        let report = AgentReport(chats: [chat()], apps: [])
        for states in [[RemoteHostState](), [remote]] {
            let base = states.isEmpty ? 1 : 4 // +2 Überschriften mit Fernrechner
            XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: report, remoteStates: states), base)
            XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: report, remoteStates: states,
                expanded: ["a"]), base + 2)
        }
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .local, report: report, remoteStates: [remote],
            expanded: ["a"]), 3)
    }

    func testRemoteRowsNeverExpand() {
        let rows = AgentsLayout.remoteRows(alias: "mbp", snapshot: remote.snapshot)
        let result = AgentsLayout.allRows(local: [chat()], groups: ["a": .working], remote: rows, hosts: ["mbp"],
            frozen: nil, expanded: ["a", rows[0].id])
        XCTAssertEqual(result.rows.count, 6) // +2 Überschriften
        XCTAssertEqual(result.rows.last, .remote(rows[0]))
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .host("mbp"), report: nil, remoteStates: [remote],
            expanded: [rows[0].id]), 1)
        XCTAssertEqual(result.rows.filter { if case .agent = $0 { return true }; return false }.count, 2)
    }

    func testReserveGrowsInSameApplyAsKeepExpanded() {
        let report = AgentReport(chats: [chat()], apps: [])
        let result = AgentsLayout.expansionState(current: [], chats: report.chats, groups: ["a": .working],
            collapsed: [:], keepExpanded: true, tab: .all, report: report, remoteStates: [remote],
            reserve: AgentsReserve(rows: 2), limit: 8)
        XCTAssertEqual(result.expanded, ["a"])
        XCTAssertEqual(result.visibleRows, 6) // +2 Überschriften
        XCTAssertEqual(result.reserve.rows, 6) // +2 Überschriften
        let closed = AgentsLayout.expansionState(current: [], chats: report.chats, groups: ["a": .working],
            collapsed: [:], keepExpanded: false, tab: .all, report: report, remoteStates: [remote],
            reserve: AgentsReserve(rows: 2), limit: 8)
        XCTAssertTrue(closed.expanded.isEmpty)
        XCTAssertEqual(closed.reserve.rows, 4) // +2 Überschriften
        let switchedOff = AgentsLayout.expansionState(current: ["a"], chats: report.chats,
            groups: ["a": .working], collapsed: ["a": .working], keepExpanded: false,
            tab: .all, report: report, remoteStates: [remote], reserve: result.reserve, limit: 8)
        XCTAssertTrue(switchedOff.expanded.isEmpty)
        XCTAssertTrue(switchedOff.collapsed.isEmpty)
        XCTAssertEqual(switchedOff.reserve, result.reserve)

        // Bei begrenzter Liste muss die Höhenrechnung denselben Chat auswählen wie die Ansicht.
        let crowded = AgentReport(chats: report.chats + (1...8).map { chat("\($0)", count: 0) }, apps: [])
        let limited = AgentsLayout.expansionState(current: [], chats: crowded.chats, groups: ["a": .working],
            collapsed: [:], keepExpanded: true, tab: .all, report: crowded, remoteStates: [remote],
            reserve: AgentsReserve(), limit: 1)
        XCTAssertEqual(limited.visibleRows, 7) // +2 Überschriften, +1 separate Fernrechner-more
        XCTAssertEqual(limited.reserve.rows, 7) // +2 Überschriften, +1 separate Fernrechner-more
    }

    func testWaitingChatStaysOpenBeforeDelay() {
        let now = Date(timeIntervalSince1970: 1_000)
        let start = now.addingTimeInterval(-299)
        let result = AgentsLayout.keepExpanded(current: ["a"], chats: [chat()],
            groups: ["a": .waiting], collapsed: [:], since: ["a": start], now: now)

        XCTAssertEqual(result.expanded, ["a"])
        XCTAssertEqual(result.pending["a"], start)
    }

    @MainActor
    func testRecentMainExpansionUsesSampleTimeAcrossReopenAndTimelineChanges() {
        let model = MonitorModel.shared
        let shown = model.showAIItem
        let keep = model.agentsKeepExpanded
        let defaults = UserDefaults.standard
        let key = "agentsHistoryMinutes"
        let original = defaults.object(forKey: key)
        model.showAIItem = false
        model.agentsKeepExpanded = false
        defer {
            model.agentsDashboardClosed()
            model.testSetDashboardOpen(false, board: false)
            model.agentsKeepExpanded = keep
            model.showAIItem = shown
            defaults.set(original, forKey: key)
        }
        let worked = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) - 600)
        var main = chat(count: 0)
        main.role = .main
        let report = AgentReport(chats: [main], apps: [], lastWorkByChat: [main.id: worked.timeIntervalSince1970])
        for minutes in [5, 60] {
            model.testSetDashboardOpen(true, board: false)
            defaults.set(minutes, forKey: key)
            model.testApplyAgents(summary: nil, report: report, now: worked.addingTimeInterval(899))
            XCTAssertEqual(model.expandedAgentChats, [main.id])
            model.agentsDashboardClosed()
            XCTAssertTrue(model.expandedAgentChats.isEmpty)
        }
        model.testSetDashboardOpen(true, board: false)
        model.testApplyAgents(summary: nil, report: report, now: worked.addingTimeInterval(600))
        model.toggleAgentChat(main.id)
        model.testApplyAgents(summary: nil, report: report, now: worked.addingTimeInterval(700))
        XCTAssertTrue(model.expandedAgentChats.isEmpty)
        model.toggleAgentChat(main.id)
        model.testApplyAgents(summary: nil, report: report, now: worked.addingTimeInterval(900))
        XCTAssertEqual(model.expandedAgentChats, [main.id])
        model.agentsDashboardClosed()
        model.testSetDashboardOpen(true, board: false)
        model.testApplyAgents(summary: nil, report: report, now: worked.addingTimeInterval(900))
        XCTAssertTrue(model.expandedAgentChats.isEmpty)
    }

    func testWaitingChatCollapsesAfterDelay() {
        let now = Date(timeIntervalSince1970: 1_000)
        let result = AgentsLayout.keepExpanded(current: ["a"], chats: [chat()],
            groups: ["a": .waiting], collapsed: [:], since: ["a": now.addingTimeInterval(-300)], now: now)

        XCTAssertTrue(result.expanded.isEmpty)
        XCTAssertTrue(result.pending.isEmpty)
    }

    func testClockStartsNowWithoutSince() {
        let now = Date(timeIntervalSince1970: 1_000)
        let initial = AgentsLayout.keepExpanded(current: ["a"], chats: [chat()],
            groups: ["a": .waiting], collapsed: [:], now: now)

        XCTAssertEqual(initial.expanded, ["a"])
        XCTAssertEqual(initial.pending["a"], now)

        let later = AgentsLayout.keepExpanded(current: initial.expanded, chats: [chat()],
            groups: ["a": .waiting], collapsed: [:], pending: initial.pending, now: now.addingTimeInterval(300))

        XCTAssertTrue(later.expanded.isEmpty)
        XCTAssertTrue(later.pending.isEmpty)
    }

    func testBackToWorkingKeepsOpenAndClearsClock() {
        let now = Date(timeIntervalSince1970: 1_000)
        let result = AgentsLayout.keepExpanded(current: ["a"], chats: [chat()],
            groups: ["a": .working], collapsed: [:], pending: ["a": now.addingTimeInterval(-300)], now: now)

        XCTAssertEqual(result.expanded, ["a"])
        XCTAssertTrue(result.pending.isEmpty)
    }

    func testUserOpenedChatNeverAutoCollapses() {
        let now = Date(timeIntervalSince1970: 1_000)
        let result = AgentsLayout.keepExpanded(current: ["a"], chats: [chat()], groups: ["a": .waiting],
            collapsed: [:], openedByUser: ["a"], since: ["a": now.addingTimeInterval(-600)], now: now)

        XCTAssertEqual(result.expanded, ["a"])
        XCTAssertEqual(result.openedByUser, ["a"])
        XCTAssertTrue(result.pending.isEmpty)
    }

    func testUserOpenedSurvivesWorking() {
        let now = Date(timeIntervalSince1970: 1_000)
        let result = AgentsLayout.keepExpanded(current: ["a"], chats: [chat()],
            groups: ["a": .working], collapsed: [:], openedByUser: ["a"], now: now)

        XCTAssertEqual(result.expanded, ["a"])
        XCTAssertEqual(result.openedByUser, ["a"])
    }

    func testIdleAndLeftRunningAlsoCollapse() {
        let now = Date(timeIntervalSince1970: 1_000)
        let start = now.addingTimeInterval(-300)
        let chats: [(AgentGroup, AgentChat)] = [(.idle, chat()), (.leftRunning, chat(kind: .leftRunning))]
        for (group, agentChat) in chats {
            let result = AgentsLayout.keepExpanded(current: ["a"], chats: [agentChat],
                groups: ["a": group], collapsed: [:], since: ["a": start], now: now)

            XCTAssertTrue(result.expanded.isEmpty, "\(group)")
            XCTAssertTrue(result.pending.isEmpty, "\(group)")
        }
    }
}
