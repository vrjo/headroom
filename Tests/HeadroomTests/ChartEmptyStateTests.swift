import XCTest
@testable import Headroom

final class ChartEmptyStateTests: XCTestCase {
    func testAllTabsCountOnlyUsableSamplesAndReserveScaleUntilKnown() {
        let tracker = SensorAvailabilityTracker()
        let empty = ChartSamples(0..<4) { _ in false }
        let one = ChartSamples(0..<4) { $0 == 1 }
        let two = ChartSamples(0..<4) { $0 == 1 || $0 == 3 }
        XCTAssertFalse(empty.hasScale)
        XCTAssertTrue(one.hasScale)
        XCTAssertTrue(two.hasScale)
        XCTAssertNil(empty.singleIndex)
        XCTAssertEqual(one.singleIndex, 1)
        XCTAssertNil(two.singleIndex)
        for metric in Metric.allCases {
            let waiting = empty.status(tracker, metric: metric) { _ in XCTFail(); return nil }
            XCTAssertEqual(waiting, .collectingFirst)
            XCTAssertEqual(waiting.message, "Live · collecting first reading")
            let building = one.status(tracker, metric: metric) { i in "value \(i)" }
            XCTAssertEqual(building, .buildingHistory(currentValue: "value 1"))
            XCTAssertEqual(building.message, "Building history")
            let ready = two.status(tracker, metric: metric) { _ in XCTFail(); return nil }
            XCTAssertEqual(ready, .ready)
            XCTAssertNil(ready.message)
        }
    }

    func testSingleReadingAtRightAndRealSpanAfterSecondReading() {
        let start = Date(timeIntervalSince1970: 1000)
        func date(_ i: Int) -> Date { start.addingTimeInterval(Double(i) * 5) }
        let one = ChartSamples(0..<4) { $0 == 1 }
        let single = one.axis(endingAt: date(3), span: 100, date: date)
        XCTAssertEqual(single.x(date(1), width: 200), 200)
        let two = ChartSamples(0..<4) { $0 >= 2 }
        let axis = two.axis(endingAt: date(3), span: 100, date: date)
        XCTAssertEqual(axis.x(date(2), width: 200), 190)
        XCTAssertEqual(axis.x(date(3), width: 200), 200)
        XCTAssertFalse(ChartAxis.breaksLine(from: date(2), to: date(3), gap: 5))
        XCTAssertTrue(ChartAxis.breaksLine(from: date(2), to: date(3), gap: 5, restart: true))
        XCTAssertTrue(ChartAxis.breaksLine(from: date(1), to: date(3), gap: 5))
    }

    func testStaleOverridesHistoryAndRecoversIndependently() {
        var tracker = SensorAvailabilityTracker()
        for metric: Metric in [.gpu, .energy, .battery, .thermal, .fans] {
            for missed in 0..<3 {
                XCTAssertEqual(tracker.missedIntervals(for: metric), missed)
                XCTAssertEqual(tracker.state(for: metric, sampleCount: 0), .collectingFirst)
                tracker.record(metric, valid: false)
            }
            XCTAssertEqual(tracker.state(for: metric, sampleCount: 0), .sensorNotResponding)
            XCTAssertEqual(tracker.state(for: metric, sampleCount: 2).message, "Sensor not responding")
            XCTAssertEqual(tracker.state(for: .cpu, sampleCount: 2), .ready)
            tracker.record(metric, valid: true)
            XCTAssertEqual(tracker.missedIntervals(for: metric), 0)
            XCTAssertEqual(tracker.state(for: metric, sampleCount: 2), .ready)
        }
    }

    func testGPUHistoryPreservesGapsAndMeasuredZero() throws {
        var sample = MemorySample(time: Date(), total: 1024, appMemory: 100, wired: 100,
                                  compressed: 20, cachedFiles: 50, free: 256, fileBacked: 100,
                                  swapTotal: 0, swapUsed: 0, swapRate: 0, level: .normal)
        for percent: Double? in [nil, 0, 76] {
            sample.chartGPUPercent = percent
            let data = try JSONEncoder().encode(sample)
            let restored = try JSONDecoder().decode(ChartHistoryPoint.self, from: data)
            XCTAssertEqual(restored.sample.chartGPUPercent, percent)
        }
    }

    func testKnownAbsenceNeverAccumulatesMisses() {
        var tracker = SensorAvailabilityTracker()
        for metric: Metric in [.battery, .fans] {
            for _ in 0..<5 { tracker.record(metric, valid: false, hardwareUnavailable: true) }
            XCTAssertEqual(tracker.state(for: metric, sampleCount: 0), .hardwareUnavailable)
            XCTAssertEqual(tracker.state(for: metric, sampleCount: 1).message, "Not available on this Mac")
            XCTAssertEqual(tracker.missedIntervals(for: metric), 0)
            tracker.record(metric, valid: false)
            XCTAssertEqual(tracker.state(for: metric, sampleCount: 0), .collectingFirst)
        }
    }
}
