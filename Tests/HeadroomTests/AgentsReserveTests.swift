import XCTest
import Combine
@testable import Headroom

final class AgentsReserveTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1000)
    private let large = AgentsReserve(rows: 8, appsLine: true)
    private let small = AgentsReserve(rows: 2, appsLine: false)

    private func settle(_ current: AgentsReserve, _ needed: AgentsReserve, since: Date? = nil,
                        elapsed: TimeInterval = 0, action: Bool = false, inside: Bool = false)
        -> (reserve: AgentsReserve, lowSince: Date?) {
        AgentsReserve.settled(current: current, needed: needed, lowSince: since,
                              now: now.addingTimeInterval(elapsed), userAction: action, pointerInside: inside)
    }

    func testGrowsImmediately() {
        let result = settle(small, large, since: now)
        XCTAssertEqual(result.reserve, large)
        XCTAssertNil(result.lowSince)
    }

    func testStaysForFiftyNineSeconds() {
        let start = settle(large, small)
        XCTAssertEqual(start.reserve, large)
        XCTAssertEqual(start.lowSince, now)
        XCTAssertEqual(settle(large, small, since: start.lowSince, elapsed: 59).reserve, large)
        XCTAssertEqual(settle(large, small, since: start.lowSince, elapsed: 60).reserve, small)
    }

    func testShrinksAtSixty() {
        XCTAssertEqual(AgentsReserve.shrinkDelay, 60)
        let result = settle(large, small, since: now, elapsed: 60)
        XCTAssertEqual(result.reserve, small)
        XCTAssertNil(result.lowSince)
    }

    func testUserActionShrinksAtOnce() {
        XCTAssertEqual(settle(large, small).reserve, large)
        let result = settle(large, small, action: true)
        XCTAssertEqual(result.reserve, small)
        XCTAssertNil(result.lowSince)
    }

    func testRiseResetsLowSince() {
        XCTAssertNotNil(settle(large, small).lowSince)
        XCTAssertNil(settle(small, large, since: now).lowSince)
        XCTAssertNil(settle(large, large, since: now).lowSince)
        XCTAssertEqual(settle(large, small, elapsed: 90).lowSince, now.addingTimeInterval(90))
    }

    func testAppsLineCounts() {
        let rowsOnly = AgentsReserve(rows: 8, appsLine: false)
        let appsOnly = AgentsReserve(rows: 2, appsLine: true)
        XCTAssertEqual(settle(rowsOnly, appsOnly).reserve, large)
        XCTAssertNil(settle(rowsOnly, appsOnly, since: now).lowSince)
        XCTAssertEqual(settle(large, rowsOnly, since: now, elapsed: 59).reserve, large)
        XCTAssertEqual(settle(large, rowsOnly, since: now, elapsed: 60).reserve, rowsOnly)
    }

    func testPointerInsideNeverShrinks() {
        let held = settle(large, small, since: now, elapsed: 90, inside: true)
        XCTAssertEqual(held.reserve, large)
        XCTAssertEqual(held.lowSince, now)
        XCTAssertEqual(settle(large, small, since: held.lowSince, elapsed: 90).reserve, small)
    }

    func testUserActionUnderPointerShrinksAfterLeaving() {
        let held = settle(large, small, action: true, inside: true)
        XCTAssertEqual(held.reserve, large)
        XCTAssertEqual(held.lowSince, .distantPast)
        XCTAssertEqual(settle(large, small, since: held.lowSince, inside: true).reserve, large)
        XCTAssertEqual(settle(large, small, since: held.lowSince).reserve, small)
    }

    func testPointerInsideStillGrows() {
        XCTAssertEqual(settle(large, small, inside: true).reserve, large)
        XCTAssertEqual(settle(small, large, inside: true).reserve, large)
    }

    @MainActor
    func testBubbleNeverShrinksWhileBoardOpen() {
        let model = MonitorModel.shared
        let shown = model.showAIItem
        model.showAIItem = false
        defer { model.showAIItem = shown }
        model.testSetDashboardOpen(true, board: true)
        defer { model.agentsDashboardClosed(); model.testSetDashboardOpen(false, board: false) }
        model.growAgentReserve(visibleRows: 40, appsLine: true, surface: .board)
        model.growAgentReserve(visibleRows: 8, appsLine: true, surface: .bubble)
        model.testSetReserveUserActionPending(true)
        model.growAgentReserve(visibleRows: 2, appsLine: false, surface: .bubble)
        XCTAssertEqual(model.agentReserve.bubble, AgentsReserve(rows: 8, appsLine: true))
        XCTAssertEqual(model.agentReserve.board, AgentsReserve(rows: 40, appsLine: true))
    }

    @MainActor
    func testReopeningBubbleResetsOnlyBubbleReserve() {
        let model = MonitorModel.shared
        let shown = model.showAIItem
        let metric = model.metric
        let page = model.page
        model.showAIItem = false
        model.metric = .agents
        model.page = .main
        model.testSetDashboardOpen(true, board: true)
        model.popoverOpened()
        defer {
            model.popoverClosed()
            model.agentsDashboardClosed()
            model.testSetDashboardOpen(false, board: false)
            model.metric = metric
            model.page = page
            model.showAIItem = shown
        }
        model.growAgentReserve(visibleRows: 40, appsLine: true, surface: .board)
        model.growAgentReserve(visibleRows: 8, appsLine: true, surface: .bubble)
        model.popoverClosed()
        // Ohne erneutes Öffnen bleibt die gewachsene Reserve erhalten.
        XCTAssertEqual(model.testAgentVisibleRows(surface: .bubble), 8)
        XCTAssertEqual(model.testAgentVisibleRows(surface: .board), 40)
        XCTAssertEqual(model.agentReserve.bubble, AgentsReserve(rows: 8, appsLine: true))
        XCTAssertEqual(model.agentReserve.board, AgentsReserve(rows: 40, appsLine: true))
        model.popoverOpened()
        XCTAssertEqual(model.agentReserve.bubble, AgentsReserve())
        XCTAssertEqual(model.testAgentVisibleRows(surface: .bubble), 0)
        XCTAssertEqual(model.testAgentVisibleRows(surface: .board), 40)
        XCTAssertEqual(model.agentReserve.board, AgentsReserve(rows: 40, appsLine: true))
    }

    @MainActor
    func testBubbleTabChangeDoesNotConsumeBoardUserAction() {
        let model = MonitorModel.shared
        let shown = model.showAIItem
        model.showAIItem = false
        defer { model.showAIItem = shown }
        let tab = model.agentsTab
        model.testSetDashboardOpen(true, board: true)
        defer {
            model.agentsDashboardClosed()
            model.testSetDashboardOpen(false, board: false)
            model.agentsTab = tab
        }
        model.growAgentReserve(visibleRows: 40, appsLine: false, surface: .board)
        model.testSetReserveUserActionPending(true)
        model.selectAgentsTab("local", surface: .bubble)
        model.growAgentReserve(visibleRows: 2, appsLine: false, surface: .bubble)
        model.growAgentReserve(visibleRows: 2, appsLine: false, surface: .board)
        XCTAssertEqual(model.agentReserve.board.rows, 40)
        // Der nächste reguläre Agentenlauf kann die unverbrauchte Boardaktion noch anwenden.
        model.testApplyAgents(summary: nil, report: AgentReport(chats: [], apps: []))
        XCTAssertEqual(model.agentReserve.board.rows, 1)
        model.growAgentReserve(visibleRows: 40, appsLine: false, surface: .board)
        model.testSetReserveUserActionPending(true)
        model.growAgentReserve(visibleRows: 1, appsLine: false, surface: .bubble)
        model.growAgentReserve(visibleRows: 1, appsLine: false, surface: .board)
        XCTAssertEqual(model.agentReserve.board.rows, 1)
    }

    @MainActor
    func testTogglePublishesReserveBeforeExpanded() {
        let model = MonitorModel.shared
        let shown = model.showAIItem
        model.showAIItem = false
        defer { model.showAIItem = shown }
        model.testSetDashboardOpen(true, board: true)
        defer { model.agentsDashboardClosed(); model.testSetDashboardOpen(false, board: false) }
        let chat = AgentChat(id: "reserve-test", kind: .chat(.claude), project: nil, title: "Test",
            status: .busy, rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1],
            footprint: 100, cpuPercent: 0, runningAgents: 2,
            subagents: [SubagentInfo(id: "a", type: "worker", description: "Test"),
                        SubagentInfo(id: "b", type: "worker", description: "Test")])
        model.testApplyAgents(summary: nil, report: AgentReport(chats: [chat], apps: []))
        var reserves: [Int] = []
        let subscription = model.$expandedAgentChats.dropFirst().sink { expanded in
            if expanded.contains(chat.id) { reserves.append(model.agentReserve.board.rows) }
        }
        model.toggleAgentChat(chat.id, surface: .bubble)
        XCTAssertEqual(reserves.first, 3)
        withExtendedLifetime(subscription) {}
    }

    @MainActor
    func testDashboardCloseClearsCollapsedChats() {
        let model = MonitorModel.shared
        let shown = model.showAIItem
        model.showAIItem = false
        defer { model.showAIItem = shown }
        let keep = model.agentsKeepExpanded
        model.testSetDashboardOpen(true, board: true)
        defer {
            model.agentsDashboardClosed()
            model.testSetDashboardOpen(false, board: false)
            model.agentsKeepExpanded = keep
        }
        let chat = AgentChat(id: "collapsed-test", kind: .chat(.claude), project: nil, title: "Test",
            status: .busy, rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1],
            footprint: 100, cpuPercent: 0, runningAgents: 1,
            subagents: [SubagentInfo(id: "worker", type: "umsetzer", description: "Implement")])
        model.agentsKeepExpanded = true
        model.testApplyAgents(summary: nil, report: AgentReport(chats: [chat], apps: []))
        model.toggleAgentChat(chat.id)
        XCTAssertFalse(model.testCollapsedChats().isEmpty)
        model.agentsDashboardClosed()
        XCTAssertTrue(model.testCollapsedChats().isEmpty)
    }
}
