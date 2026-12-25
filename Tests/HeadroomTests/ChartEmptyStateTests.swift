import XCTest
@testable import Headroom

final class ChartEmptyStateTests: XCTestCase {
    func testPointerRespectsRecordedTimesRestartsAndInsetBounds() {
        let origin = Date(timeIntervalSince1970: 3600)
        let axis = ChartAxis(first: origin, last: origin.addingTimeInterval(100))
        let times = [0, 20, 30, 40, 50, 60, 100].map { origin.addingTimeInterval(Double($0)) }
        // A non-zero start also exercises battery slices. One point per second.
        func hit(_ x: CGFloat?) -> Inspection<Int> {
            axis.inspection(x, width: 100, range: 1..<times.count, gap: 20,
                            restart: { $0 == 3 }, date: { times[$0] })
        }
        XCTAssertTrue(hit(nil).allowsQuit)
        for x: CGFloat in [-34, 0, 15, 25, 30, 35, 40, 45, 50, 55, 80] {
            switch x {
            case 25, 30:
                guard case .historical(times[2], 2) = hit(x) else { return XCTFail() }
            case 40:
                guard case .historical(times[3], 3) = hit(x) else { return XCTFail() }
            case 45, 50:
                guard case .historical(times[4], 4) = hit(x) else { return XCTFail() }
            case 55:
                guard case .historical(times[5], 5) = hit(x) else { return XCTFail() }
            default:
                let target = origin.addingTimeInterval(max(x, 0))
                guard case .unobserved(target) = hit(x) else {
                    return XCTFail("An empty part of the plot must keep its own bounded time at x=\(x)")
                }
            }
        }
        let narrowBreak = axis.inspection(3.5, width: 10, range: times.indices, gap: 20,
                                          restart: { $0 == 3 }, date: { times[$0] })
        guard case .unobserved(origin.addingTimeInterval(35)) = narrowBreak else { return XCTFail() }
        guard case .historical(times[6], 6) = hit(105) else { return XCTFail() }
        guard case .unobserved(origin) = hit(.nan) else { return XCTFail() }
        let empty = axis.inspection(50, width: 100, range: 0..<0, gap: 10) { _ in
            XCTFail("Empty charts must not access the series")
            return origin
        }
        guard case .unobserved(origin.addingTimeInterval(50)) = empty else { return XCTFail() }
    }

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
        let single = ChartAxis(endingAt: date(1), span: 100)
        XCTAssertEqual(single.x(date(1), width: 200), 200)
        // The first dot moves with elapsed time even if this sensor stops reporting.
        let axis = ChartAxis(endingAt: date(3), span: 100)
        XCTAssertEqual(axis.x(date(1), width: 200), 180)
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
