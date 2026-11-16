import XCTest
import HeadroomQueryCore
@testable import Headroom

final class AgentsVisibleRowsTests: XCTestCase {
    private func report(_ count: Int) -> AgentReport {
        AgentReport(chats: (0..<count).map {
            AgentChat(id: "local:\($0)", kind: .chat(.claude), project: nil, title: "Local chat",
                      status: nil, rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1],
                      footprint: 100, cpuPercent: 0)
        }, apps: [])
    }

    private func state(_ count: Int, status: RemoteStatus = .ok) -> RemoteHostState {
        let agents = (0..<count).map { _ in
            RemoteAgent(tool: "codex", project: nil, chat: "Remote chat", status: "busy",
                        ram: 50, cpuPct: nil, procs: nil, model: nil, effort: nil, subagents: nil)
        }
        return RemoteHostState(alias: "mbp", status: status, snapshot: RemoteSnapshot(
            host: "synthetic", receivedAt: Date(timeIntervalSince1970: 0), clockDiffers: false,
            system: nil, agents: agents, apps: nil))
    }

    func testLocalTabAndNoHosts() {
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .local, report: report(3), remoteStates: [state(6)]), 3)
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: report(10), remoteStates: []), 10)
    }

    func testRemoteTabAndNotices() {
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .host("mbp"), report: report(3), remoteStates: [state(6)]), 6)
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .host("mbp"), report: report(3), remoteStates: []), 1)
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .host("mbp"), report: nil, remoteStates: [state(10)]), 10)
        for status in [RemoteStatus.unknown, .offline] {
            XCTAssertEqual(AgentsLayout.visibleRows(tab: .host("mbp"), report: report(3),
                                                  remoteStates: [state(6, status: status)]), 1)
        }
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .host("mbp"), report: nil,
                                              remoteStates: [state(2, status: .stale)]), 2)
    }

    func testAllAndMore() {
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: report(3), remoteStates: [state(3)]), 6)
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: report(5), remoteStates: [state(3)]), 8)
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: report(5), remoteStates: [state(4)]), 9)
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: report(2),
                                              remoteStates: [state(6, status: .offline)]), 2)
    }

    func testEmptyReservesOneRow() {
        for tab in [AgentsTab.local, .all, .host("mbp")] {
            XCTAssertEqual(AgentsLayout.visibleRows(tab: tab, report: nil, remoteStates: [state(0)]), 1)
            XCTAssertEqual(AgentsLayout.visibleRows(tab: tab, report: report(0), remoteStates: []), 1)
        }
    }

    func testOpeningCountDoesNotDependOnAppearanceOrder() {
        // Die Öffnungsrechnung braucht weder Ansicht noch Modell-Singleton oder Defaults.
        let report = report(3)
        let states = [state(3)]
        func opened() -> Int {
            AgentsLayout.visibleRows(tab: .all, report: report, remoteStates: states)
        }
        func appeared(_ reserve: AgentsReserve) -> AgentsReserve {
            reserve.grown(to: AgentsLayout.needed(visibleRows: opened(), appsLine: false))
        }
        let openedWithoutAppearance = opened()
        XCTAssertEqual(openedWithoutAppearance, 6)
        let appearanceFirst = appeared(AgentsReserve())
        XCTAssertEqual(opened(), openedWithoutAppearance)
        let openingFirst = appeared(AgentsReserve())
        XCTAssertEqual(appearanceFirst, openingFirst)
        XCTAssertEqual(AgentsLayout.slots(reserve: openingFirst, used: opened()), 6)
        XCTAssertEqual(AgentsLayout.slots(reserve: appearanceFirst, used: 0), 6)
    }
    func testAllRowsLimitDefaultIsEight() {
        let result = AgentsLayout.allRows(local: report(10).chats, groups: [:], remote: [], frozen: nil)
        XCTAssertEqual(result.rows.count, 8)
        XCTAssertEqual(result.more, 2)
    }

    func testAllRowsBoardLimitForty() {
        XCTAssertEqual(AgentsLayout.maxAllRowsBoard, 40)
        let result = AgentsLayout.allRows(local: report(25).chats, groups: [:],
            remote: AgentsLayout.remoteRows(alias: "mbp", snapshot: state(20).snapshot),
            frozen: nil, limit: AgentsLayout.maxAllRowsBoard)
        XCTAssertEqual(result.rows.count, 40)
        XCTAssertEqual(result.more, 5)
    }

    func testVisibleRowsUsesLimit() {
        let local = report(25)
        let remote = [state(20)]
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: local, remoteStates: remote), 9)
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: local, remoteStates: remote,
                                               limit: AgentsLayout.maxAllRowsBoard), 41)
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: report(3), remoteStates: [state(3)],
                                               limit: AgentsLayout.maxAllRowsBoard), 6)
    }

}
