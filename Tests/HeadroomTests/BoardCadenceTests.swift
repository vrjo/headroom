import Foundation
import XCTest
@testable import Headroom

final class BoardCadenceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func mode(_ board: BoardDemand, item: Bool = true, bubble: Bool = false,
                      remote: Bool = false) -> AgentCadence {
        return AgentCadence.mode(itemShown: item, bubbleShowsAgents: bubble, board: board, remoteDemand: remote)
    }

    func testPinnedIntervalTenToleranceTwo() {
        XCTAssertEqual(AgentCadence.pinned.interval, 10)
        XCTAssertEqual(AgentCadence.pinned.tolerance, 2)
        XCTAssertTrue(AgentCadence.pinned.readsTranscripts)
        XCTAssertTrue(AgentCadence.foreground.readsTranscripts)
        XCTAssertFalse(AgentCadence.off.readsTranscripts)
        XCTAssertFalse(AgentCadence.background.readsTranscripts)
    }

    func testBoardShownIsPinned() {
        XCTAssertEqual(mode(.shown), .pinned)
        XCTAssertEqual(mode(.shown, remote: true), .pinned)
    }

    func testTouchedIsForegroundFor30s() {
        for age in [0.0, 29.9, 30.0] {
            let board = BoardDemand.of(open: true, visible: true, touchedAt: now.addingTimeInterval(-age), now: now)
            XCTAssertEqual(board, age < 30 ? .touched : .shown)
            XCTAssertEqual(mode(board), age < 30 ? .foreground : .pinned)
        }
        XCTAssertEqual(BoardDemand.touchHold, 30)
        XCTAssertEqual(BoardDemand.of(open: true, visible: true, touchedAt: nil, now: now), .shown)
    }

    func testHiddenBoardIsBackground() {
        for open in [false, true] {
            let board = BoardDemand.of(open: open, visible: false, touchedAt: now, now: now)
            XCTAssertEqual(board, open ? .hidden : .closed)
            XCTAssertEqual(mode(board), .background)
            XCTAssertFalse(mode(board).readsTranscripts)
        }
        XCTAssertEqual(BoardDemand.of(open: false, visible: true, touchedAt: now, now: now), .closed)
        XCTAssertTrue(mode(.shown).readsTranscripts)
    }

    func testBubbleWinsOverBoard() {
        for board: BoardDemand in [.closed, .hidden, .shown, .touched] {
            XCTAssertEqual(mode(board, bubble: true), .foreground)
        }
        XCTAssertEqual(mode(.shown, bubble: false), .pinned)
    }

    func testNoItemNoBoardCadence() {
        for board: BoardDemand in [.closed, .hidden, .shown, .touched] {
            for bubble in [false, true] {
                XCTAssertEqual(mode(board, item: false, bubble: bubble), .off)
                XCTAssertEqual(mode(board, item: false, bubble: bubble, remote: true), .background)
            }
        }
        XCTAssertEqual(mode(.shown, item: true), .pinned)
    }

    func testFutureTouchIsNotTouched() {
        XCTAssertEqual(BoardDemand.of(open: true, visible: true, touchedAt: now.addingTimeInterval(1), now: now), .shown)
        XCTAssertEqual(BoardDemand.of(open: true, visible: true, touchedAt: now, now: now), .touched)
    }

    func testVisibilityReasons() {
        var visibility = BoardVisibility()
        XCTAssertTrue(visibility.isVisible)
        XCTAssertTrue(visibility.reasons.isEmpty)
        visibility.set("occluded", hidden: true)
        visibility.set("lock", hidden: true)
        visibility.set("occluded", hidden: true)
        XCTAssertEqual(visibility.reasons, ["occluded", "lock"])
        XCTAssertFalse(visibility.isVisible)
        visibility.set("occluded", hidden: false)
        XCTAssertFalse(visibility.isVisible)
        visibility.set("screen", hidden: false)
        XCTAssertEqual(visibility.reasons, ["lock"])
        visibility.set("lock", hidden: false)
        XCTAssertTrue(visibility.isVisible)
        visibility.set("screen", hidden: true)
        XCTAssertFalse(visibility.isVisible)
        visibility.set("screen", hidden: false)
        XCTAssertTrue(visibility.isVisible)
    }
    @MainActor
    func testHiddenBoardKeepsLastReport() {
        let held = AgentReport(chats: [], apps: [], cpuMeasured: false)
        let fresh = AgentReport(chats: [], apps: [])
        XCTAssertEqual(MonitorModel.heldReport(readsTranscripts: false, dashboardOpen: true,
                                             fresh: fresh, held: held), held)
        XCTAssertEqual(MonitorModel.heldReport(readsTranscripts: false, dashboardOpen: true,
                                             fresh: nil, held: held), held)
    }

    @MainActor
    func testClosedDropsReport() {
        let held = AgentReport(chats: [], apps: [])
        XCTAssertNil(MonitorModel.heldReport(readsTranscripts: false, dashboardOpen: false,
                                            fresh: held, held: held))
    }

    @MainActor
    func testReadingUsesFresh() {
        let held = AgentReport(chats: [], apps: [], cpuMeasured: false)
        let fresh = AgentReport(chats: [], apps: [])
        XCTAssertEqual(MonitorModel.heldReport(readsTranscripts: true, dashboardOpen: true,
                                             fresh: fresh, held: held), fresh)
        XCTAssertNil(MonitorModel.heldReport(readsTranscripts: true, dashboardOpen: true,
                                            fresh: nil, held: held))
    }

    func testOpeningHiddenBoardDoesNotReadTranscripts() {
        for reason in ["occluded", "screen", "lock"] {
            var visibility = BoardVisibility()
            visibility.set(reason, hidden: true)
            let demand = BoardDemand.of(open: true, visible: visibility.isVisible, touchedAt: nil, now: now)
            XCTAssertEqual(mode(demand), .background)
            XCTAssertFalse(mode(demand).readsTranscripts)
        }
    }

    @MainActor
    func testTouchedBoardRemoteDemandRequiresItemAndCadence() {
        for cadence: AgentCadence in [.off, .background, .pinned, .foreground] {
            for item in [false, true] {
                XCTAssertEqual(MonitorModel.boardRemoteActive(board: .touched, itemShown: item, cadence: cadence),
                               item && cadence != .off)
                XCTAssertFalse(MonitorModel.boardRemoteActive(board: .shown, itemShown: item, cadence: cadence))
            }
        }
    }

}
