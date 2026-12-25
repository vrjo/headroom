import AppKit
import XCTest
@testable import Headroom

final class PanelNavigationTests: XCTestCase {
    private let order: [Metric] = [.thermal, .fans, .cpu, .ram, .energy, .gpu, .battery]

    private func action(_ key: UInt16, _ characters: String = "",
                        modifiers: NSEvent.ModifierFlags = [], page: Page = .main,
                        pinned: Bool = false, confirming: Bool = false) -> PanelNavigation? {
        PanelNavigation.resolve(key: key, characters: characters, modifiers: modifiers,
                                page: page, pinned: pinned, confirming: confirming, order: order)
    }

    func testCommandDigitsFollowTheCurrentTabOrder() {
        for (index, metric) in order.enumerated() {
            XCTAssertEqual(action(18, String(index + 1), modifiers: .command), .select(metric))
        }
        XCTAssertEqual(action(83, "1", modifiers: [.command, .numericPad], pinned: true), .select(.thermal))
        for digit in ["0", "8", "9", "", "11", "a"] {
            XCTAssertNil(action(18, digit, modifiers: .command))
        }
        XCTAssertNil(action(18, "1"))
        XCTAssertNil(action(18, "1", modifiers: [.command, .shift]))
        XCTAssertNil(action(18, "1", modifiers: .command, page: .settings))
        XCTAssertNil(action(18, "1", modifiers: .command, page: .explanation))
        XCTAssertNil(action(18, "1", modifiers: .command, confirming: true))
    }

    func testOnlyPlainHorizontalArrowsStepHeldHistory() {
        let arrowFlags: NSEvent.ModifierFlags = [.numericPad, .function]
        XCTAssertEqual(action(123, modifiers: arrowFlags, pinned: true), .step(-1))
        XCTAssertEqual(action(124, modifiers: arrowFlags, pinned: true), .step(1))
        for modifier: NSEvent.ModifierFlags in [.shift, .command, .option, .control] {
            XCTAssertNil(action(123, modifiers: modifier, pinned: true))
        }
        XCTAssertNil(action(123))
        XCTAssertNil(action(124, page: .settings, pinned: true))
        XCTAssertNil(action(124, page: .explanation, pinned: true))
        XCTAssertNil(action(125, pinned: true))
        XCTAssertNil(action(126, pinned: true))
    }

    func testCommandLCanEnterHistoryWithoutAPointer() {
        XCTAssertEqual(action(37, "l", modifiers: .command), .hold)
        XCTAssertEqual(action(37, "L", modifiers: [.command, .capsLock], pinned: true), .live)
        XCTAssertNil(action(37, "l", modifiers: .command, confirming: true))
        XCTAssertNil(action(37, "l", modifiers: .command, page: .settings))
        XCTAssertNil(action(37, "l", modifiers: [.command, .control]))
        XCTAssertNil(action(37, "l"))
    }

    func testEscapeDismissesOnlyTheVisibleLayer() {
        XCTAssertEqual(action(53, page: .settings, pinned: true), .back)
        XCTAssertEqual(action(53, page: .explanation), .back)
        XCTAssertEqual(action(53, confirming: true), .cancelQuit)
        XCTAssertEqual(action(53, pinned: true), .live)
        XCTAssertEqual(action(53), .dismissPopover)
        XCTAssertNil(action(53, modifiers: [.command, .option]))
    }
}
