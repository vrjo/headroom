import AppKit
import XCTest
@testable import Headroom

final class BoardPlacementTests: XCTestCase {
    private let visible = NSRect(x: 100, y: 50, width: 800, height: 600)
    private let size = NSSize(width: 200, height: 150)

    private func defaults() throws -> UserDefaults {
        let name = "BoardPlacementTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testSaveLoadRoundTrip() throws {
        let defaults = try defaults()
        for screen: UInt32? in [nil, 0, UInt32.max] {
            let frame = BoardFrame(x: -120.5, top: 640.25, screen: screen)
            BoardPlacement.save(frame, to: defaults)
            XCTAssertEqual(BoardPlacement.load(defaults), frame)
            let stored = try XCTUnwrap(defaults.dictionary(forKey: BoardPlacement.frameKey))
            XCTAssertEqual(stored["x"] as? Double, frame.x)
            XCTAssertEqual(stored["top"] as? Double, frame.top)
            XCTAssertEqual(stored["screen"] as? Int, screen.map(Int.init))
        }
    }

    func testLoadRejectsGarbage() throws {
        let defaults = try defaults()
        let garbage: [Any] = ["bad", ["x": "12", "top": 20], ["x": Double.nan, "top": 20],
                              ["x": 1e9, "top": 20], ["x": 12], ["x": true, "top": 20],
                              ["x": 12, "top": Double.infinity], ["x": 12, "top": -100001],
                              ["x": 12, "top": 20, "screen": -1],
                              ["x": 12, "top": 20, "screen": 4294967296],
                              ["x": 12, "top": 20, "screen": 1.5],
                              ["x": 12, "top": 20, "screen": "1"]]
        for value in garbage {
            defaults.set(value, forKey: BoardPlacement.frameKey)
            XCTAssertNil(BoardPlacement.load(defaults))
            BoardPlacement.save(BoardFrame(x: -100000, top: 100000, screen: 1), to: defaults)
            XCTAssertEqual(BoardPlacement.load(defaults), BoardFrame(x: -100000, top: 100000, screen: 1))
        }
    }

    func testRestoreOnSavedScreen() {
        let second = NSRect(x: 1000, y: 50, width: 800, height: 600)
        XCTAssertEqual(BoardPlacement.restored(BoardFrame(x: 1100, top: 500, screen: 2), size: size,
                       screens: [(1, visible), (2, second)], fallback: .zero), NSPoint(x: 1100, y: 500))
        XCTAssertEqual(BoardPlacement.restored(nil, size: size, screens: [(1, visible), (2, second)],
                       fallback: NSPoint(x: 1100, y: 500)), NSPoint(x: 1100, y: 500))
    }

    func testRestoreMissingScreenFallsBackToFirst() {
        let frame = BoardFrame(x: 1100, top: 500, screen: 99)
        XCTAssertEqual(BoardPlacement.restored(frame, size: size, screens: [(1, visible)], fallback: .zero),
                       NSPoint(x: 700, y: 500))
        let second = NSRect(x: 1000, y: 50, width: 800, height: 600)
        XCTAssertEqual(BoardPlacement.restored(frame, size: size, screens: [(1, visible), (2, second)],
                       fallback: NSPoint(x: 1100, y: 500)), NSPoint(x: 700, y: 500))
        XCTAssertEqual(BoardPlacement.restored(nil, size: size, screens: [(1, visible)], fallback: .zero),
                       NSPoint(x: 100, y: 200))
        XCTAssertEqual(BoardPlacement.restored(BoardFrame(x: 200, top: 500, screen: 1), size: size,
                       screens: [(1, visible)], fallback: .zero), NSPoint(x: 200, y: 500))
    }

    func testRestorePushesInside() {
        for (frame, expected) in [(BoardFrame(x: 850, top: 100, screen: 1), NSPoint(x: 700, y: 200)),
                                  (BoardFrame(x: -50, top: 900, screen: 1), NSPoint(x: 100, y: 650))] {
            XCTAssertEqual(BoardPlacement.restored(frame, size: size, screens: [(1, visible)], fallback: .zero), expected)
        }
    }

    func testRestoreTallerThanScreenSticksToTop() {
        XCTAssertEqual(BoardPlacement.restored(BoardFrame(x: 300, top: 400, screen: 1),
                       size: NSSize(width: 900, height: 700), screens: [(1, visible)], fallback: .zero),
                       NSPoint(x: 100, y: 650))
    }

    func testSnapLeftAndTopWithin12() {
        for offset: CGFloat in [-12, 0, 12] {
            XCTAssertEqual(BoardPlacement.snapped(topLeft: NSPoint(x: 100 + offset, y: 650 + offset),
                           size: size, visible: visible), NSPoint(x: 100, y: 650))
        }
    }

    func testNoSnapAt13() {
        for point in [NSPoint(x: 113, y: 637), NSPoint(x: 687, y: 400)] {
            XCTAssertEqual(BoardPlacement.snapped(topLeft: point, size: size, visible: visible), point)
        }
        XCTAssertEqual(BoardPlacement.snapped(topLeft: NSPoint(x: 112, y: 638), size: size, visible: visible),
                       NSPoint(x: 100, y: 650))
    }

    func testSnapRightUsesWidth() {
        for x: CGFloat in [688, 712] {
            XCTAssertEqual(BoardPlacement.snapped(topLeft: NSPoint(x: x, y: 400), size: size, visible: visible),
                           NSPoint(x: 700, y: 400))
        }
    }

    func testBottomEdgeDoesNotSnap() {
        let point = NSPoint(x: 300, y: 205)
        XCTAssertEqual(BoardPlacement.snapped(topLeft: point, size: size, visible: visible), point)
        XCTAssertEqual(BoardPlacement.snapped(topLeft: NSPoint(x: 300, y: 645), size: size, visible: visible),
                       NSPoint(x: 300, y: 650))
    }

    func testPinnedDefaultFalse() throws {
        let defaults = try defaults()
        XCTAssertFalse(BoardPlacement.isPinned(defaults))
        BoardPlacement.setPinned(true, defaults)
        XCTAssertTrue(BoardPlacement.isPinned(defaults))
        BoardPlacement.setPinned(false, defaults)
        XCTAssertFalse(BoardPlacement.isPinned(defaults))
    }

    @MainActor
    func testDetachedBoardStartsAtNormalLevelAndCanFloat() throws {
        _ = NSApplication.shared
        let board = FloatingWindow.agentsBoard
        board.open(model: .shared)
        defer { board.close() }

        let window = try XCTUnwrap(board.window)
        XCTAssertEqual(window.level, .normal)
        XCTAssertFalse(window.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(window.collectionBehavior.contains(.fullScreenNone))
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertFalse(window.isMovableByWindowBackground)
        board.setAlwaysOnTop(true)
        XCTAssertEqual(window.level, .floating)
        XCTAssertTrue(window.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(window.collectionBehavior.contains(.fullScreenAuxiliary))
        board.setAlwaysOnTop(false)
        XCTAssertEqual(window.level, .normal)
        XCTAssertFalse(window.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(window.collectionBehavior.contains(.fullScreenNone))
        board.setAlwaysOnTop(true)
        board.close()
        board.open(model: .shared)
        XCTAssertEqual(board.window?.level, .normal)
        XCTAssertFalse(board.alwaysOnTop)
    }

    @MainActor
    func testAgentsShownWithBoardOnly() {
        XCTAssertTrue(MonitorModel.agentsShown(bubble: false, boardOpen: true))
        XCTAssertTrue(MonitorModel.agentsShown(bubble: true, boardOpen: true))
    }

    @MainActor
    func testAgentsShownWithBubbleOnly() {
        XCTAssertTrue(MonitorModel.agentsShown(bubble: true, boardOpen: false))
    }

    @MainActor
    func testNothingShown() {
        XCTAssertFalse(MonitorModel.agentsShown(bubble: false, boardOpen: false))
    }

    @MainActor
    func testCeilingUsesGivenFrame() {
        let upper = NSRect(x: 200, y: 250, width: 400, height: 350)
        let lower = NSRect(x: 200, y: 150, width: 400, height: 350)
        let upperCeiling = ContentWindow.ceiling(frame: upper, visible: visible, currentListHeight: 200)
        let lowerCeiling = ContentWindow.ceiling(frame: lower, visible: visible, currentListHeight: 200)
        XCTAssertEqual(upperCeiling, 392)
        XCTAssertEqual(lowerCeiling, 292)
        XCTAssertNotEqual(upperCeiling, lowerCeiling)
    }

    @MainActor
    func testCeilingNeverBelowMinimum() {
        let frame = NSRect(x: 200, y: -250, width: 400, height: 350)
        XCTAssertEqual(ContentWindow.ceiling(frame: frame, visible: visible, currentListHeight: 200),
                       MonitorModel.minimumListHeight)
    }

    @MainActor
    func testPopoverCeilingUsesTopAndAllowsForArrow() {
        XCTAssertEqual(ContentWindow.agentPopoverCeiling(top: 600, visible: visible, arrowHeight: 8), 534)
        XCTAssertEqual(ContentWindow.agentPopoverCeiling(top: 600, visible: visible, arrowHeight: 0), 542)
        XCTAssertEqual(ContentWindow.agentPopoverCeiling(top: 3, visible: visible, arrowHeight: 8), 0)
    }

}
