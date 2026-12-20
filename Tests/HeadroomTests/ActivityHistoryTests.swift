import XCTest
@testable import Headroom

final class ActivityHistoryTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    func testSharedRingWrapsTwiceAndRanksEachMetricIndependently() {
        let history = ActivityHistory()
        let metrics: [Metric] = [.cpu, .gpu, .energy]
        for tick in 0...920 {
            for metric in metrics {
                let groups = (1...9).map {
                    ActivityHistory.Row(id: String($0), name: metric.label, value: Double(tick + $0))
                }
                history.record(groups, for: metric, at: base.addingTimeInterval(Double(tick)))
            }
        }
        XCTAssertEqual(history.count, 450)
        for metric in metrics {
            XCTAssertNil(history.rows(for: metric, at: base.addingTimeInterval(470)))
            for tick in [471, 899, 920] {
                let time = base.addingTimeInterval(Double(tick))
                let state = history.inspection(for: metric, at: time)
                XCTAssertFalse(state.allowsQuit)
                guard case let .historical(stamp, rows) = state else { return XCTFail() }
                XCTAssertEqual(stamp, time)
                XCTAssertEqual(rows.map(\.id), ["9", "8", "7", "6", "5"])
                XCTAssertEqual(rows.first?.value, Double(tick + 9))
                XCTAssertEqual(rows.first?.name, metric.label)
            }
        }
    }

    func testUnobservedTicksExpirePinnedRows() {
        let history = ActivityHistory()
        history.record(at: base, cpu: [])
        for tick in 1...450 { history.record(at: base.addingTimeInterval(Double(tick))) }
        XCTAssertEqual(history.count, 450)
        guard case .unobserved(base) = history.inspection(for: .cpu, at: base) else {
            return XCTFail()
        }
    }

    func testIdleUnavailableReplacementAndRollback() {
        let history = ActivityHistory()
        history.record(at: base, cpu: [], gpu: .init(status: .measuring), power: .init(status: .unavailable))
        XCTAssertEqual(history.rows(for: .cpu, at: base), [])
        XCTAssertNil(history.rows(for: .gpu, at: base))
        XCTAssertNil(history.rows(for: .energy, at: base))
        history.record(at: base, gpu: .init(status: .ready), power: .init(status: .ready))
        XCTAssertEqual(history.rows(for: .gpu, at: base), [])
        XCTAssertEqual(history.rows(for: .energy, at: base), [])
        let later = base.addingTimeInterval(10)
        history.record(at: later, cpu: [])
        history.record([ActivityHistory.Row(id: "a", name: "App", value: 42)], for: .cpu, at: base)
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.rows(for: .cpu, at: base)?.first?.value, 42)
        XCTAssertNil(history.rows(for: .cpu, at: later))
        XCTAssertEqual(history.rows(for: .gpu, at: base), [])
    }

    func testHoverPinAndGapNeverFallThroughToLive() {
        let history = ActivityHistory()
        let end = base.addingTimeInterval(100)
        let axis = ChartAxis(first: base, last: end)
        let times = [base, base.addingTimeInterval(10), end]
        func hover(_ x: CGFloat?) -> Inspection<Int> {
            axis.inspection(x, width: 100, range: times.indices, gap: 20) { times[$0] }
        }
        XCTAssertTrue(hover(nil).allowsQuit)
        XCTAssertTrue(history.inspection(for: .cpu, at: nil).allowsQuit)
        history.record(at: times[1], cpu: [])
        let pin = hover(9)
        let shifted = Array(times.dropFirst())
        let rebound = pin.resolve { time in
            ChartAxis.index(at: time, range: shifted.indices) { shifted[$0] }
        }
        guard case .historical(times[1], 0) = rebound else { return XCTFail() }
        for metric in Metric.allCases {
            let state = pin.resolve { history.rows(for: metric, at: $0) }
            XCTAssertFalse(state.allowsQuit)
            if metric == .cpu {
                guard case .historical(times[1], _) = state else { return XCTFail() }
            } else {
                guard case .unobserved(times[1]) = state else { return XCTFail() }
            }
        }
        let gap = hover(50).resolve { _ in XCTFail("Gap must bypass lookup"); return 0 }
        guard case .unobserved(base.addingTimeInterval(50)) = gap else { return XCTFail() }
        XCTAssertFalse(gap.allowsQuit)
        let miss = history.inspection(for: .cpu, at: times[1].addingTimeInterval(0.001))
        guard case .unobserved = miss else { return XCTFail() }
        XCTAssertFalse(miss.allowsQuit)
    }

    func testTimelineExactInspectionPreservesLegacyNearestLookup() {
        let recorder = TimelineRecorder()
        recorder.record([], at: base)
        let next = base.addingTimeInterval(1)
        XCTAssertNotNil(recorder.state(at: next, liveIDs: [], liveContext: ""))
        guard case .historical = recorder.inspection(at: base, liveIDs: [], liveContext: ""),
              case .unobserved = recorder.inspection(at: next, liveIDs: [], liveContext: "") else {
            return XCTFail()
        }
    }
}
