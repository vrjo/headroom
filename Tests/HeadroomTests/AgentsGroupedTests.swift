import XCTest
import HeadroomQueryCore
@testable import Headroom

final class AgentsGroupedTests: XCTestCase {
    private func chat(_ id: String, ram: UInt64 = 100, main: Bool = false,
                      kind: AgentChat.Kind = .chat(.claude)) -> AgentChat {
        var chat = AgentChat(id: id, kind: kind, project: nil, title: id, status: .busy,
            rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1], footprint: ram, cpuPercent: 0)
        if main { chat.role = .main }
        return chat
    }

    private func remote(_ host: String, _ id: String = "r", status: String = "busy",
                        model: String? = nil, effort: String? = nil, subagents: Int = 0) -> RemoteAgentRow {
        RemoteAgentRow(id: "remote:\(host):\(id)", host: host, agent: RemoteAgent(
            tool: "codex", project: nil, chat: id, status: status, ram: 50, cpuPct: nil,
            procs: nil, model: model, effort: effort, subagents: subagents))
    }

    func testAllGroupsByHostInOrder() {
        let mbp = remote("mbp"), studio = remote("studio")
        let result = AgentsLayout.allRows(local: [chat("a"), chat("b")], groups: [:],
            remote: [mbp, studio], hosts: ["studio", "mbp"], frozen: nil)
        XCTAssertEqual(result.rows, [.host("local"), .chat(chat("a")), .chat(chat("b")),
            .host("studio"), .remote(studio), .host("mbp"), .remote(mbp)])
        XCTAssertEqual(result.more, 0)
    }

    func testOrderInsideHostUnchanged() {
        let result = AgentsLayout.allRows(local: [chat("left", ram: 999, kind: .leftRunning),
            chat("idle", ram: 500), chat("waiting", ram: 300), chat("busy", ram: 1)],
            groups: ["busy": .working, "waiting": .waiting], remote: [], hosts: [], frozen: nil)
        XCTAssertEqual(result.rows.map(\.id), ["host:local", "busy", "waiting", "idle", "left"])
        let remotes = [remote("mbp", "idle", status: "idle"), remote("mbp", "waiting", status: "waiting"), remote("mbp", "busy")]
        XCTAssertEqual(AgentsLayout.allRows(local: [], groups: [:], remote: remotes,
            hosts: ["mbp"], frozen: nil).rows.map(\.id),
            ["host:local", "host:mbp", "remote:mbp:busy", "remote:mbp:waiting", "remote:mbp:idle"])
    }

    func testLimitCountsChatRowsOnly() {
        let remotes = (0..<3).map { remote("mbp", "\($0)") }
        let result = AgentsLayout.allRows(local: (0..<10).map { chat("l\($0)") }, groups: [:],
            remote: remotes, hosts: ["mbp"], frozen: nil, limit: 8)
        XCTAssertEqual(result.rows.filter { if case .chat = $0 { return true }; return false }.count, 5)
        XCTAssertEqual(result.rows.filter { if case .remote = $0 { return true }; return false }, remotes.map { .remote($0) })
        XCTAssertEqual(result.rows[6], .more(chatID: "host:local", count: 5))
        XCTAssertEqual(result.more, 5)
    }

    func testMorePerHost() {
        let result = AgentsLayout.allRows(local: [chat("a"), chat("b")], groups: ["a": .working],
            remote: [remote("mbp", "a"), remote("mbp", "b")], hosts: ["mbp"], frozen: nil, limit: 1)
        XCTAssertEqual(result.rows, [.host("local"), .chat(chat("a")), .more(chatID: "host:local", count: 1),
            .host("mbp"), .more(chatID: "host:mbp", count: 2)])
        XCTAssertEqual(result.more, 3)
    }

    func testEmptyHostOnlyHeader() {
        XCTAssertEqual(AgentsLayout.allRows(local: [], groups: [:], remote: [], hosts: ["studio"],
            frozen: nil).rows, [.host("local"), .host("studio")])
    }

    func testUnknownRemoteHostAppended() {
        let remotes = [remote("extra", "a"), remote("other"), remote("extra", "b")]
        XCTAssertEqual(AgentsLayout.allRows(local: [], groups: [:], remote: remotes,
            hosts: ["studio"], frozen: nil).rows, [.host("local"), .host("studio"),
            .host("extra"), .remote(remotes[0]), .remote(remotes[2]), .host("other"), .remote(remotes[1])])
    }

    func testExpandedChildrenStayUnderChat() {
        let main = chat("a", main: true)
        XCTAssertEqual(AgentsLayout.allRows(local: [main], groups: [:], remote: [remote("mbp")],
            hosts: ["mbp"], frozen: nil, expanded: ["a"]).rows,
            [.host("local"), .chat(main), .timeline(chatID: "a"), .summary(chatID: "a"),
             .host("mbp"), .remote(remote("mbp"))])
    }

    func testFrozenOrderInsideGroups() {
        let result = AgentsLayout.allRows(local: [chat("a", ram: 300), chat("b"), chat("new")], groups: [:],
            remote: [remote("mbp")], hosts: ["mbp"], frozen: ["remote:mbp:r", "b", "a", "b"])
        XCTAssertEqual(result.rows.map(\.id), ["host:local", "b", "a", "new", "host:mbp", "remote:mbp:r"])
    }

    /// Review S3 Welle 1: Festhalten darf die Zeilenzahl nicht ändern (sonst wächst die Liste beim Hover).
    func testFrozenOrderKeepsRowCount() {
        let local = [chat("a"), chat("b"), chat("c")]
        let fresh = AgentsLayout.allRows(local: local, groups: [:], remote: [remote("mbp")], hosts: ["mbp"],
                                         frozen: nil, limit: 2)
        let pinned = AgentsLayout.allRows(local: local, groups: [:], remote: [remote("mbp")], hosts: ["mbp"],
                                          frozen: ["c", "b", "a"], limit: 2)
        XCTAssertEqual(fresh.rows.count, pinned.rows.count)
        XCTAssertEqual(fresh.more, pinned.more)
        XCTAssertEqual(pinned.rows.map(\.id), ["host:local", "a", "host:local/more", "host:mbp", "remote:mbp:r"])
    }

    func testVisibleRowsAllCountsHeaders() {
        let row = remote("mbp")
        let snapshot = RemoteSnapshot(host: "synthetic", receivedAt: Date(timeIntervalSince1970: 0),
            clockDiffers: false, system: nil, agents: [row.agent], apps: nil)
        let states = [RemoteHostState(alias: "mbp", status: .ok, snapshot: snapshot),
                      RemoteHostState(alias: "studio", status: .offline, snapshot: snapshot)]
        let report = AgentReport(chats: [chat("a")], apps: [])
        let expected = AgentsLayout.allRows(local: report.chats, groups: [:],
            remote: AgentsLayout.remoteRows(alias: "mbp", snapshot: snapshot), hosts: states.map(\.alias), frozen: nil)
        XCTAssertEqual(expected.rows.count, 5)
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: report, remoteStates: states), expected.rows.count)
        var unknown = states
        unknown[1].status = .unknown
        XCTAssertEqual(AgentsLayout.visibleRows(tab: .all, report: report, remoteStates: unknown), expected.rows.count)
    }

    func testHostWorking() {
        var local = chat("a")
        local.runningAgents = 2
        XCTAssertEqual(AgentsLayout.hostWorking(local: [local], remote: []), 3)
        XCTAssertEqual(AgentsLayout.hostWorking(local: [], remote: [remote("mbp", subagents: 1)]), 2)
        XCTAssertEqual(AgentsLayout.hostWorking(local: [], remote: []), 0)
        XCTAssertEqual(AgentsLayout.hostWorking(local: [], remote: [remote("mbp", status: "idle")]), 0)
    }

    func testRemoteDetailText() {
        XCTAssertEqual(AgentsLayout.remoteDetail(remote("mbp", model: "opus", effort: "high", subagents: 2).agent), "Opus · high · 2 agents working")
        XCTAssertEqual(AgentsLayout.remoteDetail(remote("mbp").agent), "")
        // K1: gpt-Namen
        XCTAssertEqual(AgentsLayout.remoteDetail(remote("mbp", model: "gpt-6.1-sol", effort: "xhigh", subagents: 1).agent), "Sol · xhigh · 1 agent working")
        XCTAssertEqual(AgentsLayout.remoteDetail(remote("mbp", effort: "ultra").agent), "")
    }

    func testBlockParts() {
        let main = chat("a", main: true), other = chat("b")
        let agent = SubagentInfo(id: "1", type: "worker", description: "synthetic")
        let second = SubagentInfo(id: "2", type: "worker", description: "synthetic")
        XCTAssertEqual(AgentsLayout.blockParts([.chat(main)]), [ChatBlock(part: .single, dashed: true)])
        let expanded: [AgentRow] = [.chat(main), .timeline(chatID: "a"), .summary(chatID: "a"),
            .agent(chatID: "a", agent), .agent(chatID: "a", second), .earlier(chatID: "a", count: 1)]
        XCTAssertEqual(AgentsLayout.blockParts(expanded), [.top, .middle, .middle, .middle, .middle, .bottom].map { ChatBlock(part: $0, dashed: true) })
        XCTAssertEqual(AgentsLayout.blockParts([.chat(other), .agent(chatID: "b", agent), .remote(remote("mbp")),
            .host("local"), .more(chatID: "host:local", count: 2)]),
            [.top, .bottom, .single, .none, .none].map { ChatBlock(part: $0, dashed: false) })
        XCTAssertEqual(AgentsLayout.blockParts([.chat(main), .pastAgent(chatID: "a", agent), .more(chatID: "a", count: 1)]),
            [.top, .middle, .bottom].map { ChatBlock(part: $0, dashed: true) })
        XCTAssertEqual(AgentsLayout.blockParts([.chat(main), .agent(chatID: "b", agent), .summary(chatID: "a")]),
            [ChatBlock(part: .single, dashed: true), ChatBlock(part: .none, dashed: false), ChatBlock(part: .none, dashed: false)])
    }
}
