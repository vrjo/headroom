import XCTest
@testable import Headroom

final class HistoryRowsTests: XCTestCase {
    private func agents(_ prefix: String, _ count: Int) -> [SubagentInfo] {
        (0..<count).map { SubagentInfo(id: "\(prefix)\($0)", type: "builder", description: "Synthetic task") }
    }

    private func chat(_ id: String = "main", running: Int = 0, past: Int = 0,
                      main: Bool = true, kind: AgentChat.Kind = .chat(.claude)) -> AgentChat {
        var chat = AgentChat(id: id, kind: kind, project: nil, title: id, status: nil,
                             rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1],
                             footprint: 100, cpuPercent: 0)
        chat.role = main ? .main : nil
        chat.runningAgents = running
        chat.subagents = agents("live", running)
        chat.pastAgents = agents("past", past)
        return chat
    }

    private func rows(_ chat: AgentChat, expanded: Bool = true) -> [AgentRow] {
        AgentsLayout.rows([chat], groups: [:], expanded: expanded ? [chat.id] : [], frozen: nil)
    }

    func testMainChatWithoutAgentsCanExpand() {
        let chat = chat()
        XCTAssertTrue(AgentsLayout.canExpand(chat))
        XCTAssertEqual(AgentsLayout.pruneExpanded([chat.id, "gone"], chats: [chat]), [chat.id])
    }

    func testChatWithoutSessionCannotExpand() {
        let chat = chat(main: false)
        XCTAssertFalse(AgentsLayout.canExpand(chat))
        XCTAssertTrue(AgentsLayout.pruneExpanded([chat.id], chats: [chat]).isEmpty)
    }

    /// Ein Hauptchat ohne Agenten klappt wegen seines Verlaufs auf – von selbst aber nur, solange er arbeitet.
    func testKeepExpandedOpensOnlyWorkingMainChat() {
        let chat = chat()
        let result = AgentsLayout.keepExpanded(current: [], chats: [chat],
            groups: [chat.id: .working], collapsed: [:])
        XCTAssertEqual(result.expanded, [chat.id])
        XCTAssertTrue(AgentsLayout.keepExpanded(current: result.expanded, chats: [chat],
            groups: [chat.id: .working], collapsed: [chat.id: .working]).expanded.isEmpty)
        // Wartend: kein automatisches Öffnen, ein schon offener Chat bleibt offen.
        XCTAssertTrue(AgentsLayout.keepExpanded(current: [], chats: [chat],
            groups: [chat.id: .waiting], collapsed: [:]).expanded.isEmpty)
        XCTAssertEqual(AgentsLayout.keepExpanded(current: [chat.id], chats: [chat],
            groups: [chat.id: .waiting], collapsed: [:]).expanded, [chat.id])
        for group in [AgentGroup.idle, .leftRunning] {
            XCTAssertTrue(AgentsLayout.keepExpanded(current: [], chats: [chat],
                groups: [chat.id: group], collapsed: [:]).expanded.isEmpty)
        }
    }

    func testTimelineRowsReservedForMainChat() {
        var main = chat()
        XCTAssertNil(main.history)
        XCTAssertEqual(rows(main), [.chat(main), .timeline(chatID: main.id), .summary(chatID: main.id)])
        XCTAssertEqual(rows(main, expanded: false), [.chat(main)])
        main.history = ChatHistory()
        XCTAssertEqual(rows(main).map(\.id), ["main", "main/timeline", "main/summary"])
        let other = chat(running: 1, main: false)
        XCTAssertTrue(AgentsLayout.canExpand(other))
        XCTAssertEqual(rows(other), [.chat(other), .agent(chatID: other.id, other.subagents[0])])
    }

    func testLegendOnlyWithVisibleStrip() {
        let main = chat(running: 1)
        let other = chat("other", running: 1, main: false, kind: .chat(.codex))
        XCTAssertTrue(AgentsLayout.showsLegend(rows: rows(main)))
        XCTAssertFalse(AgentsLayout.showsLegend(rows: rows(main, expanded: false)))
        XCTAssertFalse(AgentsLayout.showsLegend(rows: rows(other)))
        XCTAssertFalse(AgentsLayout.showsLegend(rows: []))
        // Ein aufgeklappter Hauptchat genügt, auch wenn ein anderer zu bleibt.
        let both = AgentsLayout.rows([main, other], groups: [:], expanded: [main.id], frozen: nil)
        XCTAssertTrue(AgentsLayout.showsLegend(rows: both))
        XCTAssertEqual(AgentsLayout.legendHeight, 14)
    }

    func testRunningWithoutPastRows() {
        let chat = chat(running: 2, past: 2)
        XCTAssertEqual(rows(chat), [.chat(chat), .timeline(chatID: chat.id), .summary(chatID: chat.id)]
            + chat.subagents.map { .agent(chatID: chat.id, $0) })
    }

    func testPastAgentsDoNotConsumeSlots() {
        let chat = chat(running: 2, past: 9)
        let rows = rows(chat)
        XCTAssertEqual(rows.count, 5)
        XCTAssertEqual(Array(rows.dropFirst(3)), chat.subagents.map { .agent(chatID: chat.id, $0) })
        XCTAssertEqual(rows.last, .agent(chatID: chat.id, chat.subagents[1]))
    }

    func testRunningOverflowShowsMore() {
        let chat = chat(running: 10, past: 2)
        XCTAssertEqual(rows(chat).count, 12)
        XCTAssertEqual(Array(rows(chat).dropFirst(3).dropLast()),
                       chat.subagents.prefix(8).map { .agent(chatID: chat.id, $0) })
        XCTAssertEqual(rows(chat).last, .more(chatID: chat.id, count: 2))
    }

    func testVisibleRowsCountHistoryRows() {
        for chat in [chat(), chat(running: 2, past: 9)] {
            let report = AgentReport(chats: [chat], apps: [])
            for tab in [AgentsTab.local, .all] {
                XCTAssertEqual(AgentsLayout.visibleRows(tab: tab, report: report, remoteStates: [],
                    expanded: [chat.id]), rows(chat).count)
                XCTAssertEqual(AgentsLayout.visibleRows(tab: tab, report: report, remoteStates: []), 1)
            }
            XCTAssertEqual(AgentsLayout.needed(for: report, expanded: [chat.id]).rows, rows(chat).count)
            XCTAssertEqual(AgentsLayout.rowHeight, 40)
        }
    }

    func testListHeightIncludesOnlyVisibleTimelineRows() {
        let renderedRows = rows(chat()) + rows(chat("second"))
        XCTAssertEqual(AgentsLayout.listHeight(slots: 6, ceiling: 1000, rows: renderedRows), 254)
        XCTAssertEqual(AgentsLayout.listHeight(slots: 8, ceiling: 1000, rows: renderedRows), 334)
        XCTAssertEqual(AgentsLayout.listHeight(slots: 8, ceiling: 300, rows: renderedRows), 300)
        XCTAssertEqual(AgentsLayout.listHeight(slots: 8, ceiling: 1000), 320)
    }

    func testListHeightUsesEachTimelineRowsOwnLaneCount() {
        let first = chat()
        var second = chat("second")
        let runs = (1...6).map { number in
            AgentRun(agentID: "agent-\(number)", start: 100, end: nil,
                     running: true, model: nil, effort: nil)
        }
        second.history = HistoryBuilder().history(runs: runs, now: 1000)
        let heightWithThreeLanesEach = AgentsLayout.listHeight(slots: 6, ceiling: 1000,
            rows: rows(first) + rows(chat("second")))
        let heightWithSixLanesInSecondRow = AgentsLayout.listHeight(slots: 6, ceiling: 1000,
            rows: rows(first) + rows(second))
        XCTAssertEqual(heightWithSixLanesInSecondRow - heightWithThreeLanesEach,
                       3 * Double(HistoryGeometry.laneHeight + HistoryGeometry.laneGap))
        XCTAssertEqual(AgentsLayout.listHeight(slots: 6, ceiling: 1000,
            rows: rows(first) + rows(second, expanded: false)), 247)
    }

    func testRowIDsUnique() {
        var first = chat("first", running: 2, past: 9)
        // Ein Agent mit demselben Schlüssel im Verlauf belegt nur seine laufende Zeile.
        first.pastAgents[0] = first.subagents[0]
        let second = chat("second", running: 10, past: 2)
        let rows = AgentsLayout.rows([first, second], groups: [:], expanded: [first.id, second.id], frozen: nil)
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        XCTAssertTrue(rows.contains { $0.id == "first/timeline" })
        XCTAssertTrue(rows.contains { $0.id == "first/summary" })
        XCTAssertTrue(rows.contains { $0.id == "first/agent/live0" })
        XCTAssertFalse(rows.contains { $0.id == "first/past/live0" })
        XCTAssertEqual(rows.last?.id, "second/more")
        XCTAssertFalse(rows.contains { $0.id == "first/earlier" })
    }

    func testOpenLaneDetailsUseSuppliedNow() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let agent = SubagentInfo(id: "live", type: "builder", description: "Synthetic task")
        let lane = AgentLane(agentID: agent.id, lane: 1, start: 52_860, end: nil,
                             running: true, model: nil, effort: nil)
        XCTAssertEqual(AgentsLayout.agentDetail(agent, lane: lane, zone: zone, now: 53_520),
                       "since 14:41 (11 min) · Working")
        XCTAssertEqual(AgentsLayout.pastAgentDetail(agent, lane: lane, zone: zone, now: 53_520),
                       "14:41–14:52 (11 min)")
        XCTAssertTrue(AgentsLayout.agentDetail(agent, lane: lane, zone: zone, now: 53_580)
            .contains("(12 min)"))
    }

    func testAgentDetailSince() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let agent = SubagentInfo(id: "live", type: "builder", description: "Synthetic task",
                                 model: ModelInfo(model: "Opus", effort: "high"))
        let lane = AgentLane(agentID: agent.id, lane: 1, start: 52_860, end: 53_520,
                             running: true, model: .opus, effort: .high)
        XCTAssertEqual(AgentsLayout.agentDetail(agent, lane: lane, zone: zone),
                       "Opus · high · since 14:41 (11 min) · Working")
        XCTAssertEqual(AgentsLayout.agentDetail(agent), "Opus · high · Working")
        var plain = agent
        plain.model = nil
        XCTAssertEqual(AgentsLayout.agentDetail(plain), "Working")
        let open = AgentLane(agentID: agent.id, lane: 1, start: Date().timeIntervalSince1970 - 660,
                             end: nil, running: true, model: .opus, effort: .high)
        XCTAssertTrue(AgentsLayout.agentDetail(agent, lane: open, zone: zone).hasSuffix("(11 min) · Working"))
    }

    func testPastAgentDetailSpan() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var agent = SubagentInfo(id: "past", type: "builder", description: "Synthetic task",
                                 model: ModelInfo(model: "Sonnet", effort: "medium"))
        let lane = AgentLane(agentID: agent.id, lane: 1, start: 51_480, end: 52_080,
                             running: false, model: .sonnet, effort: .medium)
        XCTAssertEqual(AgentsLayout.pastAgentDetail(agent, lane: lane, zone: zone),
                       "Sonnet · medium · 14:18–14:28 (10 min)")
        XCTAssertEqual(AgentsLayout.pastAgentDetail(agent, lane: nil), "Sonnet · medium")
        agent.model = nil
        XCTAssertEqual(AgentsLayout.pastAgentDetail(agent, lane: nil), "Finished")
        XCTAssertEqual(AgentsLayout.pastAgentDetail(agent, lane: lane, zone: zone), "14:18–14:28 (10 min)")
    }

    func testCodexRunAgentsStayRunningRows() {
        for kind in [AgentChat.Kind.chat(.codex), .chat(.agy)] {
            var chat = chat(running: 2, main: false, kind: kind)
            chat.runningAgents = 0
            chat.runCount = 2
            XCTAssertTrue(AgentsLayout.canExpand(chat))
            XCTAssertEqual(rows(chat), [.chat(chat)] + chat.subagents.map { .agent(chatID: chat.id, $0) })
        }
    }
}
