import XCTest
@testable import Headroom

final class ShareTests: XCTestCase {
    func testDividesByCores() {
        XCTAssertEqual(Share.percent(cpuPercent: 100, cores: 10), 10, accuracy: 1e-9)
        XCTAssertEqual(Share.percent(cpuPercent: 350, cores: 10), 35, accuracy: 1e-9)
        XCTAssertEqual(Share.percent(cpuPercent: 0, cores: 10), 0, accuracy: 1e-9)
    }

    func testClampsTo100() {
        XCTAssertEqual(Share.percent(cpuPercent: 1200, cores: 10), 100, accuracy: 1e-9)
        XCTAssertEqual(Share.percent(cpuPercent: 700, cores: 1), 100, accuracy: 1e-9)
        XCTAssertEqual(Share.percent(cpuPercent: -5, cores: 10), 0, accuracy: 1e-9)
        XCTAssertEqual(Share.percent(cpuPercent: .nan, cores: 10), 0, accuracy: 1e-9)
    }

    func testZeroOrNegativeCoresCountAsOne() {
        XCTAssertEqual(Share.percent(cpuPercent: 40, cores: 0), 40, accuracy: 1e-9)
        XCTAssertEqual(Share.percent(cpuPercent: 40, cores: -3), 40, accuracy: 1e-9)
    }

    func testLabelBelowOnePercent() {
        XCTAssertEqual(Share.label(0), "0 %")
        XCTAssertEqual(Share.label(0.1), "<1 %")
        XCTAssertEqual(Share.label(0.49), "<1 %")
        XCTAssertEqual(Share.label(0.5), "1 %")
    }

    func testLabelRounding() {
        XCTAssertEqual(Share.label(1.4), "1 %")
        XCTAssertEqual(Share.label(12.5), "13 %")
        XCTAssertEqual(Share.label(99.6), "100 %")
        XCTAssertEqual(Share.label(100), "100 %")
    }

    func testFigureHasNoUnit() {
        XCTAssertEqual(Share.figure(0.2), "<1")
        XCTAssertEqual(Share.figure(35), "35")
    }
}
