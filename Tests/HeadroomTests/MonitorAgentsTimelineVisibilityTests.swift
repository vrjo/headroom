import AppKit
import XCTest
@testable import Headroom

final class MonitorAgentsTimelineVisibilityTests: XCTestCase {
    @MainActor
    func testDisplayWakeWaitsForUnlockBeforeRestartingMonitoring() {
        let model = MonitorModel.shared
        let workspace = NSWorkspace.shared.notificationCenter
        let savedMetric = model.metric
        let savedShowAI = model.showAIItem
        let savedPage = model.page
        let savedExpanded = model.programsExpanded
        defer {
            workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
            model.testSetScreenLocked(false)
            model.popoverClosed()
            model.metric = savedMetric
            model.showAIItem = savedShowAI
            model.page = savedPage
            model.programsExpanded = savedExpanded
        }

        model.metric = .thermal
        model.showAIItem = true
        model.popoverOpened()
        XCTAssertEqual(model.testPressureTimerInterval(), 1)
        XCTAssertNotNil(model.testThermalTimerInterval())
        XCTAssertNotNil(model.testAgentTimerInterval())
        let ticks = model.testPressureTickCount()

        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        model.testSetScreenLocked(true)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        model.testTick()
        XCTAssertEqual(model.testPressureTickCount(), ticks)
        XCTAssertNil(model.testPressureTimerInterval())
        XCTAssertNil(model.testProcessTimerInterval())
        XCTAssertNil(model.testThermalTimerInterval())
        XCTAssertNil(model.testAgentTimerInterval())
        XCTAssertTrue(model.remote.isPaused)

        model.testSetScreenLocked(false)
        XCTAssertEqual(model.testPressureTickCount(), ticks + 1)
        XCTAssertEqual(model.testPressureTimerInterval(), 1)
        XCTAssertNotNil(model.testThermalTimerInterval())
        XCTAssertNotNil(model.testAgentTimerInterval())
        XCTAssertFalse(model.remote.isPaused)

        model.metric = .ram
        XCTAssertNotNil(model.testProcessTimerInterval())
        model.testSetScreenLocked(true)
        XCTAssertNil(model.testProcessTimerInterval())

        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        model.testSetScreenLocked(false)
        XCTAssertNil(model.testPressureTimerInterval())
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertEqual(model.testPressureTickCount(), ticks + 2)
        XCTAssertNotNil(model.testProcessTimerInterval())
    }
}
