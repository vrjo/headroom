import XCTest
@testable import Headroom

final class AgentsItemTests: XCTestCase {
    func testItemText() {
        XCTAssertEqual(AIItemImage.text(busy: nil), "AI")
        XCTAssertEqual(AIItemImage.text(busy: 0), "AI")
        XCTAssertEqual(AIItemImage.text(busy: 3), "AI 3")
        XCTAssertEqual(AIItemImage.text(busy: 12), "AI 12")
        XCTAssertEqual(AIItemImage.text(busy: 120), "AI 99")
    }

    @MainActor
    func testItemWidthHoldsTwoDigits() {
        for busy in [nil, 1, 88, 120] as [Int?] {
            XCTAssertEqual(AIItemImage.image(busy: busy).size.width, AIItemImage.width, "busy \(String(describing: busy))")
        }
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
