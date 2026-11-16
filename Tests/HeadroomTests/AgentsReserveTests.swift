import XCTest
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
}
