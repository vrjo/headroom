import Foundation
import XCTest
@testable import Headroom

final class BoardWidthTests: XCTestCase {
    func testDefaultIs384() throws {
        try withDefaults { defaults in
            XCTAssertEqual(BoardWidth.load(defaults), 384)
        }
    }

    func testClamp() {
        XCTAssertEqual(BoardWidth.clamped(300, screenWidth: 1600), 384)
        XCTAssertEqual(BoardWidth.clamped(1200, screenWidth: 1600), 900)
        XCTAssertEqual(BoardWidth.clamped(800, screenWidth: 700), 684)
    }

    func testPersistRoundTrip() throws {
        try withDefaults { defaults in
            BoardWidth.save(612, to: defaults)
            XCTAssertEqual(BoardWidth.load(defaults), 612)
        }
    }

    private func withDefaults(_ test: (UserDefaults) -> Void) throws {
        let suite = "HeadroomTests.BoardWidth.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        test(defaults)
    }
}
