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
        XCTAssertEqual(expanded(.waiting).expanded, ["a"])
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
        XCTAssertEqual(result.expanded, ["a"])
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
        let result = AgentsLayout.allRows(local: [chat()], groups: ["a": .working], remote: remoteRows,
            frozen: nil, expanded: ["a"])
        XCTAssertEqual(result.rows.map(\.id), ["a", "a/agent/0", "a/agent/1", "remote:mbp:0"])
        XCTAssertEqual(AgentsLayout.allRows(local: [chat()], groups: [:], remote: [],
            frozen: nil).rows.count, 1)
        let many = AgentsLayout.allRows(local: [chat(count: 12)], groups: [:], remote: [],
            frozen: nil, expanded: ["a"])
        XCTAssertEqual(many.rows.last, .more(chatID: "a", count: 4))
    }

    func testAllRowsLimitCountsOnlyChats() {
        let chats = [chat()] + (1..<8).map { chat("\($0)", count: 0) }
        let result = AgentsLayout.allRows(local: chats, groups: [:], remote: [], frozen: nil, expanded: ["a"])
        XCTAssertEqual(result.rows.count, 10)
        XCTAssertEqual(result.more, 0)
        let limited = AgentsLayout.allRows(local: chats, groups: ["a": .working], remote: [],
            frozen: nil, expanded: ["a"], limit: 1)
        XCTAssertEqual(limited.rows.count, 3)
        XCTAssertEqual(limited.more, 7)
    }

    func testVisibleRowsAllCountsExpanded() {
        let report = AgentReport(chats: [chat()], apps: [])
        for states in [[RemoteHostState](), [remote]] {
            let base = states.isEmpty ? 1 : 2
            XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: report, remoteStates: states), base)
            XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: report, remoteStates: states,
                expanded: ["a"]), base + 2)
        }
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .local, report: report, remoteStates: [remote],
            expanded: ["a"]), 3)
    }

    func testRemoteRowsNeverExpand() {
        let rows = AgentsLayout.remoteRows(alias: "mbp", snapshot: remote.snapshot)
        let result = AgentsLayout.allRows(local: [chat()], groups: ["a": .working], remote: rows,
            frozen: nil, expanded: ["a", rows[0].id])
        XCTAssertEqual(result.rows.count, 4)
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
        XCTAssertEqual(result.visibleRows, 4)
        XCTAssertEqual(result.reserve.rows, 4)
        let closed = AgentsLayout.expansionState(current: [], chats: report.chats, groups: ["a": .working],
            collapsed: [:], keepExpanded: false, tab: .all, report: report, remoteStates: [remote],
            reserve: AgentsReserve(rows: 2), limit: 8)
        XCTAssertTrue(closed.expanded.isEmpty)
        XCTAssertEqual(closed.reserve.rows, 2)
        let switchedOff = AgentsLayout.expansionState(current: ["a"], chats: report.chats,
            groups: ["a": .working], collapsed: ["a": .working], keepExpanded: false,
            tab: .all, report: report, remoteStates: [remote], reserve: result.reserve, limit: 8)
        XCTAssertEqual(switchedOff.expanded, ["a"])
        XCTAssertTrue(switchedOff.collapsed.isEmpty)
        XCTAssertEqual(switchedOff.reserve, result.reserve)

        // Bei begrenzter Liste muss die Höhenrechnung denselben Chat auswählen wie die Ansicht.
        let crowded = AgentReport(chats: report.chats + (1...8).map { chat("\($0)", count: 0) }, apps: [])
        let limited = AgentsLayout.expansionState(current: [], chats: crowded.chats, groups: ["a": .working],
            collapsed: [:], keepExpanded: true, tab: .all, report: crowded, remoteStates: [remote],
            reserve: AgentsReserve(), limit: 1)
        XCTAssertEqual(limited.visibleRows, 4)
        XCTAssertEqual(limited.reserve.rows, 4)
    }
}
