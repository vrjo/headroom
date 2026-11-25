import Foundation
import XCTest
@testable import Headroom

final class BoardWidthTests: XCTestCase {
    func testAutomaticWidthFollowsContentWithoutAPreference() throws {
        try withDefaults { defaults in
            let preference = BoardWidth.Preference(defaults)
            XCTAssertEqual(preference.width(automatic: 384), 384)
            XCTAssertEqual(preference.width(automatic: 640), 640)
            XCTAssertEqual(preference.width(automatic: 420), 420)
            XCTAssertNil(defaults.object(forKey: BoardWidth.widthKey))
        }
    }

    func testClamp() {
        XCTAssertEqual(BoardWidth.clamped(300, screenWidth: 1600), 384)
        XCTAssertEqual(BoardWidth.clamped(1200, screenWidth: 1600), 900)
        XCTAssertEqual(BoardWidth.clamped(800, screenWidth: 700), 684)
    }

    func testRelativePreferencePersistsAndClamps() throws {
        try withDefaults { defaults in
            var preference = BoardWidth.Preference(defaults)
            preference.setAdjustment(112, in: defaults)
            preference = BoardWidth.Preference(defaults)
            XCTAssertEqual(preference.width(automatic: 500), 612)
            XCTAssertEqual(preference.width(automatic: 400), 512)
            XCTAssertEqual(preference.width(automatic: 500, screenWidth: 550), 534)
            preference.setAdjustment(-150, in: defaults)
            XCTAssertEqual(BoardWidth.Preference(defaults).width(automatic: 570), 420)
            XCTAssertEqual(BoardWidth.Preference(defaults).width(automatic: 460), 384)
        }
    }

    func testLegacyWidthMigratesRelativeToFirstMeasurement() throws {
        try withDefaults { defaults in
            defaults.set(612, forKey: BoardWidth.widthKey)
            var preference = BoardWidth.Preference(defaults)
            XCTAssertEqual(preference.width(automatic: 500), 612)
            preference.migrate(automatic: 500, in: defaults)
            XCTAssertEqual(BoardWidth.Preference(defaults).width(automatic: 500), 612)
            XCTAssertEqual(BoardWidth.Preference(defaults).width(automatic: 420), 532)

            defaults.set(384, forKey: BoardWidth.widthKey)
            preference = BoardWidth.Preference(defaults)
            preference.migrate(automatic: 500, in: defaults)
            XCTAssertEqual(BoardWidth.Preference(defaults).width(automatic: 500), 500)
        }
    }

    func testRightEdgeStaysInPlaceAndInteriorUsesLeftEdge() {
        let screen = CGRect(x: -1200, y: 0, width: 1200, height: 900)
        let right = CGRect(x: -390, y: 20, width: 384, height: 360)
        XCTAssertEqual(BoardWidth.leftEdge(of: right, for: 620, in: screen), -626)
        XCTAssertEqual(BoardWidth.leftEdge(of: right, for: 384, in: screen), -390)
        let interior = CGRect(x: -950, y: 20, width: 384, height: 360)
        XCTAssertEqual(BoardWidth.leftEdge(of: interior, for: 620, in: screen), -950)
        let constrained = CGRect(x: -500, y: 20, width: 384, height: 360)
        XCTAssertEqual(BoardWidth.leftEdge(of: constrained, for: 620, in: screen), -620)
    }

    private func withDefaults(_ test: (UserDefaults) -> Void) throws {
        let suite = "HeadroomTests.BoardWidth.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        test(defaults)
    }
}
