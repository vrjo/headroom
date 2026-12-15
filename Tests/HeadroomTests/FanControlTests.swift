import XCTest
@testable import Headroom

final class FanControlTests: XCTestCase {
    func testSeparateProfiles() {
        let report = "Battery Power:\n powermode   1\nAC Power:\n powermode 0\n"
        XCTAssertEqual(FanPowerSource.battery.mode(in: report), .quiet)
        XCTAssertEqual(FanPowerSource.charger.mode(in: report), .auto)
        XCTAssertEqual(FanPowerSource.charger.mode(in: " AC Power: \n powermode 2"), .high)
        XCTAssertNil(FanPowerSource.battery.mode(in: "Battery Power:\nAC Power:\n powermode 1"))
        XCTAssertNil(FanPowerSource.charger.mode(in: ""))
        XCTAssertNil(FanPowerSource.charger.mode(in: "AC Power:\n powermode 7"))
        XCTAssertEqual(FanPowerMode.allCases.map { FanPowerSource.charger.command(mode: $0) },
                       ["/usr/bin/pmset -c powermode 1", "/usr/bin/pmset -c powermode 0",
                        "/usr/bin/pmset -c powermode 2"])
        XCTAssertEqual(FanPowerMode.allCases.map { FanPowerSource.battery.command(mode: $0) },
                       ["/usr/bin/pmset -b powermode 1", "/usr/bin/pmset -b powermode 0",
                        "/usr/bin/pmset -b powermode 2"])
    }

    func testSliderPositionsAndCancelledDrag() {
        XCTAssertEqual(FanPowerMode.at(x: 0, width: 222), .quiet)
        XCTAssertEqual(FanPowerMode.at(x: 73, width: 222), .quiet)
        XCTAssertEqual(FanPowerMode.at(x: 74, width: 222), .auto)
        XCTAssertEqual(FanPowerMode.at(x: 147, width: 222), .auto)
        XCTAssertEqual(FanPowerMode.at(x: 148, width: 222), .high)
        XCTAssertEqual(FanPowerMode.at(x: 222, width: 222), .high)
        XCTAssertNil(FanPowerMode.at(x: 223, width: 222))
        XCTAssertNil(FanPowerMode.at(x: -1, width: 222))
    }

    @MainActor
    func testNoAutomaticChangeNoCurrentOrUnsupportedRequest() async {
        let fake = SimulatedFanPower(result: true, capabilities: "lowpowermode")
        let modes = FanModes(executor: fake)
        await modes.change(.quiet, for: .charger)
        await modes.refresh()
        await modes.change(.auto, for: .charger)
        await modes.change(.quiet, for: .battery)
        await modes.change(.high, for: .charger)
        await modes.refresh()
        let attempts = await fake.attempts
        XCTAssertEqual(attempts, [])
        XCTAssertFalse(modes.busy)
    }

    @MainActor
    func testVerifyReadbackAndIgnoreDuplicateRequestsDuringApproval() async {
        let fake = SimulatedFanPower(result: true)
        let modes = FanModes(executor: fake)
        await modes.refresh()
        let request = Task { await modes.change(.high, for: .charger) }
        for _ in 0..<100 where !modes.busy { await Task.yield() }
        XCTAssertTrue(modes.busy)
        await modes.change(.high, for: .charger)
        await modes.change(.auto, for: .battery)
        await modes.refresh()
        await request.value
        XCTAssertFalse(modes.busy)
        XCTAssertTrue(modes.message.contains("High confirmed"))
        XCTAssertEqual(FanPowerSource.charger.mode(in: modes.state!.report), .high)
        XCTAssertEqual(FanPowerSource.battery.mode(in: modes.state!.report), .quiet)
        await modes.change(.auto, for: .charger)
        await modes.change(.high, for: .battery)
        XCTAssertEqual(FanPowerSource.charger.mode(in: modes.state!.report), .auto)
        XCTAssertEqual(FanPowerSource.battery.mode(in: modes.state!.report), .high)
        let attempts = await fake.attempts
        XCTAssertEqual(attempts, ["/usr/bin/pmset -c powermode 2", "/usr/bin/pmset -c powermode 0",
                                  "/usr/bin/pmset -b powermode 2"])
    }

    @MainActor
    func testCancelledOrUnconfirmedChangeKeepsActualMode() async {
        for success in [true, false] {
            let fake = SimulatedFanPower(result: success, updateReport: false)
            let modes = FanModes(executor: fake)
            await modes.refresh()
            await modes.change(.high, for: .battery)
            await modes.refresh()
            XCTAssertFalse(modes.busy)
            XCTAssertTrue(modes.message.contains(success ? "unconfirmed" : "cancelled"))
            XCTAssertEqual(FanPowerSource.battery.mode(in: modes.state!.report), .quiet)
        }
    }
}
