import XCTest
@testable import Headroom

final class HistoryHoverTests: XCTestCase {
    private let now: TimeInterval = 7200
    private var phase: Phase {
        Phase(start: 4000, end: 4600, state: .working, model: .opus,
              effort: .high, planning: true, promptOffset: 42)
    }
    private func lane(end: TimeInterval? = 5000) -> AgentLane {
        AgentLane(agentID: "agent-fake", lane: 2, start: 4300, end: end,
                  running: end == nil, model: .sonnet, effort: .medium)
    }
    private func hit(_ time: TimeInterval, y: Double, phases: [Phase]? = nil,
                     lanes: [AgentLane] = []) -> HistoryHover? {
        AgentsLayout.historyHit(x: (time - (now - 3600)) / 10, y: y, width: 360,
                                phases: phases ?? [phase], lanes: lanes, now: now)
    }

    func testTimelineRowEqualityIgnoresClosure() {
        func row(history: ChatHistory? = ChatHistory(), live: LiveState = .working,
                 agentsRunning: Bool = true, now: TimeInterval? = 7200, indent: CGFloat = 20,
                 hover: HistoryHover? = nil,
                 onHover: @escaping (HistoryHover?) -> Void = { _ in }) -> AgentsTimelineRow {
            AgentsTimelineRow(history: history, live: live, agentsRunning: agentsRunning,
                              now: now, indent: indent, hover: hover, onHover: onHover)
        }
        let baseline = row()
        var callbackCalled = false
        XCTAssertEqual(baseline, row(onHover: { _ in callbackCalled = true }))
        XCTAssertFalse(callbackCalled)
        XCTAssertNotEqual(baseline, row(history: nil))
        XCTAssertNotEqual(baseline, row(live: .waiting))
        XCTAssertNotEqual(baseline, row(agentsRunning: false))
        XCTAssertNotEqual(baseline, row(now: now + 15))
        XCTAssertNotEqual(baseline, row(now: nil))
        XCTAssertNotEqual(baseline, row(indent: 21))
        let hover = HistoryHover(chatID: "chat-fake", phase: phase, agentID: nil)
        XCTAssertNotEqual(baseline, row(hover: hover))
        XCTAssertEqual(row(hover: hover), row(hover: hover, onHover: { _ in callbackCalled = true }))
        XCTAssertNotEqual(row(hover: hover), row(hover: HistoryHover(chatID: "chat-fake", phase: phase,
                                                                  agentID: "agent-fake")))
    }

    func testSummaryRowEqualityIgnoresClosure() {
        // Die Summenzeile erhält nur Werte; der Hover-Rückruf gehört allein zum Streifen.
        func row(history: ChatHistory? = ChatHistory(), live: LiveState = .working,
                 agentsRunning: Bool = true, now: TimeInterval? = 7200, indent: CGFloat = 20,
                 hover: HistoryHover? = nil, agent: SubagentInfo? = nil,
                 hoverPrompt: String? = nil, zone: TimeZone = .gmt) -> AgentsSummaryRow {
            AgentsSummaryRow(history: history, live: live, agentsRunning: agentsRunning,
                             now: now, indent: indent, hover: hover, agent: agent,
                             hoverPrompt: hoverPrompt, zone: zone)
        }
        let baseline = row()
        XCTAssertEqual(baseline, row())
        XCTAssertNotEqual(baseline, row(history: nil))
        XCTAssertNotEqual(baseline, row(live: .waiting))
        XCTAssertNotEqual(baseline, row(agentsRunning: false))
        XCTAssertNotEqual(baseline, row(now: now + 15))
        XCTAssertNotEqual(baseline, row(now: nil))
        XCTAssertNotEqual(baseline, row(indent: 21))
        let hover = HistoryHover(chatID: "chat-fake", phase: phase, agentID: nil)
        XCTAssertNotEqual(baseline, row(hover: hover))
        XCTAssertNotEqual(row(hover: hover), row(hover: HistoryHover(chatID: "chat-fake", phase: phase,
                                                                  agentID: "agent-fake")))
        XCTAssertEqual(row(hover: hover, hoverPrompt: "Imaginary task"),
                       row(hover: hover, hoverPrompt: "Imaginary task"))
        XCTAssertNotEqual(row(hover: hover), row(hover: hover, hoverPrompt: "Imaginary task"))
        XCTAssertNotEqual(row(hover: hover, hoverPrompt: "Imaginary task"),
                          row(hover: hover, hoverPrompt: "Another imaginary task"))
        XCTAssertNotEqual(baseline, row(agent: SubagentInfo(id: "agent-fake", type: "Reader", description: "Read")))
        XCTAssertNotEqual(baseline, row(zone: TimeZone(secondsFromGMT: 3600) ?? .gmt))
    }

    func testHitMainPhase() {
        let result = hit(4200, y: 3)
        XCTAssertEqual(result?.phase, phase)
        XCTAssertNil(result?.agentID)
        XCTAssertEqual(hit(4000, y: 13)?.phase, phase)
        XCTAssertNil(hit(4600, y: 13))
    }

    func testHitAgentLane() {
        let result = hit(4500, y: 29, lanes: [lane()])
        XCTAssertEqual(result?.agentID, "agent-fake")
        XCTAssertEqual(result?.phase?.start, 4300)
        XCTAssertEqual(result?.phase?.end, 5000)
        XCTAssertEqual(result?.phase?.model, .sonnet)
        XCTAssertNil(result?.phase?.promptOffset)
        XCTAssertEqual(hit(4500, y: 28, lanes: [lane()])?.agentID, "agent-fake")
        XCTAssertNil(hit(4500, y: 18, lanes: [lane()]))
    }

    func testHitRunningLaneUntilNow() {
        XCTAssertEqual(hit(now - 1, y: 35.99, lanes: [lane(end: nil)])?.agentID, "agent-fake")
        XCTAssertEqual(hit(now, y: 35.99, lanes: [lane(end: nil)])?.phase?.end, now)
        XCTAssertNil(hit(now + 1, y: 35.99, lanes: [lane(end: nil)]))
    }

    func testHitSixthLaneAtItsYPosition() {
        let lanes = (1...6).map { number in
            AgentLane(agentID: "agent-\(number)", lane: number, start: 4300, end: 5000,
                      running: false, model: .sonnet, effort: .low)
        }
        let top = HistoryGeometry.laneTop(6)
        XCTAssertEqual(hit(4500, y: top, lanes: lanes)?.agentID, "agent-6")
        XCTAssertNil(hit(4500, y: top - 1, lanes: lanes))
        XCTAssertNil(hit(4500, y: top + HistoryGeometry.laneHeight, lanes: lanes))
    }

    func testHitGapIsNil() {
        XCTAssertNil(hit(4700, y: 5))
        XCTAssertNil(hit(5100, y: 29, lanes: [lane()]))
        XCTAssertNil(hit(4500, y: 27.99, lanes: [lane()]))
    }

    func testHitOpenGapAtNow() {
        var history = ChatHistory()
        history.lastEvent = now - 60
        history.lastModel = .fable
        history.lastEffort = .max
        history.lastPrompt = 99
        let phases = HistoryRules.phases(history, live: .working, agentsRunning: false, now: now)
        XCTAssertEqual(hit(now, y: 8, phases: phases)?.phase?.promptOffset, 99)
        XCTAssertEqual(hit(now - 30, y: 8, phases: phases)?.phase?.state, .working)
    }

    func testHitOutsideBandsIsNil() {
        let lanes = (1...3).map { number in
            AgentLane(agentID: "agent-\(number)", lane: number, start: 4300, end: 5000,
                      running: false, model: .sonnet, effort: .low)
        }
        for y in [-1.0, 0, 1.99, 14, 16.99, 25, 27.99, 36, 38.99, 47, 48] {
            XCTAssertNil(hit(4500, y: y, lanes: lanes), "y=\(y)")
        }
        for (number, top) in [(1, 17.0), (2, 28.0), (3, 39.0)] {
            XCTAssertEqual(hit(4500, y: top, lanes: lanes)?.agentID, "agent-\(number)")
            XCTAssertEqual(hit(4500, y: top + 7.99, lanes: lanes)?.agentID, "agent-\(number)")
        }
        for x in [-1.0, 361, Double.nan, Double.infinity] {
            XCTAssertNil(AgentsLayout.historyHit(x: x, y: 5, width: 360,
                                                 phases: [phase], lanes: [], now: now))
        }
        XCTAssertNil(AgentsLayout.historyHit(x: 0, y: 5, width: 0, phases: [phase], lanes: [], now: now))
    }

    func testHoverInvalidWhenCollapsedOrSettingOff() {
        let main = HistoryHover(chatID: "chat-fake", phase: phase, agentID: nil)
        let agent = HistoryHover(chatID: "chat-fake", phase: phase, agentID: "agent-fake")
        XCTAssertFalse(AgentsLayout.hoverStillValid(main, expanded: [], promptOnHover: true))
        XCTAssertFalse(AgentsLayout.hoverStillValid(agent, expanded: [], promptOnHover: true))
        XCTAssertFalse(AgentsLayout.hoverStillValid(main, expanded: ["chat-fake"], promptOnHover: false))
        XCTAssertTrue(AgentsLayout.hoverStillValid(main, expanded: ["chat-fake"], promptOnHover: true))
        XCTAssertTrue(AgentsLayout.hoverStillValid(agent, expanded: ["chat-fake"], promptOnHover: false))
    }

    func testHoverHasNoText() {
        struct Control { let text = "Plan the imaginary cards" }
        XCTAssertEqual(strings(in: Control()), ["Plan the imaginary cards"])
        let hover = HistoryHover(chatID: "chat-fake", phase: phase, agentID: "agent-fake")
        XCTAssertEqual(Set(strings(in: hover)), ["chat-fake", "agent-fake"])
    }
}
