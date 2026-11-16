import XCTest
@testable import Headroom

final class AgentsItemTests: XCTestCase {
    func testItemTextCounts() {
        XCTAssertEqual(AIItemImage.text(nil), "AI")
        XCTAssertEqual(AIItemImage.text(AIWorking(chats: 0, subagents: 0)), "AI")
        XCTAssertEqual(AIItemImage.text(AIWorking(chats: 1, subagents: 0)), "1 agent")
        XCTAssertEqual(AIItemImage.text(AIWorking(chats: 2, subagents: 3)), "5 agents")
        XCTAssertEqual(AIItemImage.text(AIWorking(chats: 100, subagents: 20)), "99 agents")
    }

    @MainActor
    func testItemWidthFixed() {
        for working in [nil, AIWorking(chats: 1, subagents: 0), AIWorking(chats: 99, subagents: 0)] as [AIWorking?] {
            XCTAssertEqual(AIItemImage.image(working).size.width, AIItemImage.width, "working \(String(describing: working))")
        }
        let font = MenuBarImages.font(ofSize: MenuBarImages.singleLineSize)
        XCTAssertGreaterThanOrEqual(AIItemImage.width, MenuBarImages.width(of: "99 agents", attributes: [.font: font]))
    }

    func testTooltip() {
        XCTAssertEqual(AIItemImage.tooltip(nil), "AI agents")
        XCTAssertEqual(AIItemImage.tooltip(AIWorking(chats: 0, subagents: 0)), "AI agents")
        XCTAssertEqual(AIItemImage.tooltip(AIWorking(chats: 2, subagents: 3)), "2 chats · 3 subagents working")
        XCTAssertEqual(AIItemImage.tooltip(AIWorking(chats: 1, subagents: 1)), "1 chat · 1 subagent working")
        XCTAssertEqual(AIItemImage.tooltip(AIWorking(chats: 0, subagents: 2)), "0 chats · 2 subagents working")
    }

    func testDashboardIsNotASegment() {
        XCTAssertEqual(Metric.windowMetrics, [.ram, .cpu, .gpu, .energy, .battery, .thermal])
        XCTAssertEqual(Metric.sanitizedOrder(["agents", "cpu", "cpu", "bogus", "ram"]),
                       [.cpu, .ram, .gpu, .energy, .battery, .thermal])
        XCTAssertEqual(Metric.sanitizedOrder([]), Metric.windowMetrics)
    }

    @MainActor
    func testDashboardVisibility() {
        XCTAssertTrue(MonitorModel.agentsDashboardVisible(surfaceOpen: true, metric: .agents, page: .main))
        XCTAssertFalse(MonitorModel.agentsDashboardVisible(surfaceOpen: false, metric: .agents, page: .main))
        XCTAssertFalse(MonitorModel.agentsDashboardVisible(surfaceOpen: true, metric: .ram, page: .main))
        XCTAssertFalse(MonitorModel.agentsDashboardVisible(surfaceOpen: true, metric: .agents, page: .settings))
    }
}
