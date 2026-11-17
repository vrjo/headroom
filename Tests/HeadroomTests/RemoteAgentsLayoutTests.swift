import XCTest
import HeadroomQueryCore
@testable import Headroom

final class RemoteAgentsLayoutTests: XCTestCase {
    private func chat(_ id: String, kind: AgentChat.Kind = .chat(.claude), ram: UInt64 = 100) -> AgentChat {
        AgentChat(id: id, kind: kind, project: nil, title: id, status: nil,
                  rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1], footprint: ram, cpuPercent: 0)
    }

    private func remote(_ index: Int, tool: String = "codex", status: String = "busy", ram: UInt64 = 50) -> RemoteAgentRow {
        let agent = RemoteAgent(tool: tool, project: nil, chat: "synthetic", status: status,
                                ram: ram, cpuPct: nil, procs: nil, model: nil, effort: nil, subagents: nil)
        return RemoteAgentRow(id: "remote:mbp:\(index)", host: "mbp", agent: agent)
    }

    func testAllMixesLocalAndRemote() throws {
        let local = (0..<5).map { chat("l\($0)") }
        let remote = (0..<6).map { self.remote($0, status: $0 < 3 ? "busy" : "idle") }
        let snapshot = RemoteSnapshot(host: "synthetic", receivedAt: Date(timeIntervalSince1970: 0),
                                      clockDiffers: false, system: nil, agents: remote.map(\.agent), apps: nil)
        let decodedRows = AgentsLayout.remoteRows(alias: "mbp", snapshot: snapshot)
        _ = try XCTUnwrap(decodedRows.first)
        XCTAssertEqual(decodedRows.map(\.id), (0..<6).map { "remote:mbp:\($0)" })
        XCTAssertEqual(decodedRows.map(\.host), Array(repeating: "mbp", count: 6))
        XCTAssertEqual(decodedRows.map(\.agent), remote.map(\.agent))
        XCTAssertTrue(AgentsLayout.remoteRows(alias: "mbp", snapshot: nil).isEmpty)
        let result = AgentsLayout.allRows(local: local, groups: ["l0": .working], remote: decodedRows, hosts: ["mbp"], frozen: nil)
        XCTAssertEqual(result.rows.count, 11) // +2 Überschriften, +1 Rechner-more
        XCTAssertEqual(result.more, 3)
        XCTAssertEqual(result.rows.map(\.id), ["host:local", "l0", "l1", "l2", "l3", "l4", "host:mbp", "remote:mbp:0", "remote:mbp:1", "remote:mbp:2", "host:mbp/more"])
    }

    func testQuitOnlyLocalLeftRunning() throws {
        let left = chat("left", kind: .leftRunning)
        XCTAssertNil(AgentsLayout.quitTarget(.remote(remote(0)), isLocal: true))
        XCTAssertNil(AgentsLayout.quitTarget(.remote(remote(0)), isLocal: false))
        XCTAssertNil(AgentsLayout.quitTarget(.chat(left), isLocal: false))
        XCTAssertNil(AgentsLayout.quitTarget(.chat(chat("normal")), isLocal: true))
        let target = try XCTUnwrap(AgentsLayout.quitTarget(.chat(left), isLocal: true))
        XCTAssertEqual(target, left)
    }

    func testTabs() throws {
        XCTAssertEqual(AgentsLayout.tabs(enabledHosts: []), [])
        XCTAssertEqual(AgentsLayout.selectedTab(stored: "host:gone", enabledHosts: ["mbp"]), .all)
        let tabs = AgentsLayout.tabs(enabledHosts: ["mbp", "mini"])
        _ = try XCTUnwrap(tabs.first)
        XCTAssertEqual(tabs, [.all, .local, .host("mbp"), .host("mini")])
        XCTAssertEqual(AgentsLayout.selectedTab(stored: "local", enabledHosts: ["mbp"]), .local)
        XCTAssertEqual(AgentsLayout.selectedTab(stored: "", enabledHosts: ["mbp"]), .all)
        XCTAssertEqual(tabs.map { AgentsLayout.storageKey($0) }, ["all", "local", "host:mbp", "host:mini"])
        for tab in tabs {
            XCTAssertEqual(AgentsLayout.selectedTab(stored: AgentsLayout.storageKey(tab), enabledHosts: ["mbp", "mini"]), tab)
        }
    }

    func testReserveNeverShrinksOnTabSwitch() throws {
        let needed = AgentsLayout.needed(visibleRows: 8, appsLine: true)
        _ = try XCTUnwrap(needed.rows == 8 ? needed : nil)
        var reserve = AgentsReserve().grown(to: needed)
        reserve = reserve.grown(to: AgentsLayout.needed(visibleRows: 2, appsLine: false))
        XCTAssertEqual(reserve, AgentsReserve(rows: 8, appsLine: true))
        XCTAssertEqual(AgentsLayout.needed(visibleRows: 2, appsLine: false), AgentsReserve(rows: 2, appsLine: false))
        XCTAssertEqual(AgentsLayout.needed(visibleRows: 0, appsLine: false), AgentsReserve(rows: 1, appsLine: false))
    }

    func testToolCounts() throws {
        let counts = AgentsLayout.toolCounts(local: [chat("c"), chat("x", kind: .chat(.codex)), chat("left", kind: .leftRunning)],
                                             remote: [remote(0), remote(1, tool: "agy"), remote(2, tool: "claude")])
        _ = try XCTUnwrap(counts.first)
        XCTAssertEqual(counts.map(\.tool), [.claude, .codex, .agy])
        XCTAssertEqual(counts.map(\.count), [2, 2, 1])
    }

    func testFrozenOnlyLocal() throws {
        let local = [chat("a", ram: 200), chat("b", ram: 100)]
        let remote = [remote(0, ram: 400), remote(1, ram: 300)]
        let fresh = AgentsLayout.allRows(local: local, groups: [:], remote: remote, hosts: ["mbp"], frozen: nil)
        _ = try XCTUnwrap(fresh.rows.first)
        XCTAssertEqual(fresh.rows.map(\.id), ["host:local", "a", "b", "host:mbp", "remote:mbp:0", "remote:mbp:1"])
        let frozen = AgentsLayout.allRows(local: local, groups: [:], remote: remote, hosts: ["mbp"],
                                          frozen: ["remote:mbp:1", "b", "a"])
        XCTAssertEqual(frozen.rows.map(\.id), ["host:local", "b", "a", "host:mbp", "remote:mbp:0", "remote:mbp:1"])
        XCTAssertEqual(frozen.more, 0)
    }
}
