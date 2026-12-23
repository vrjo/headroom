import XCTest
@testable import Headroom

final class ActivityHistoryTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    func testDelayedSystemInsertRespectsWindowBreakAndRegularSpacing() {
        let history = ActivityHistory()
        history.window = 12
        history.minimumSpacing = 4
        func t(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }
        let row = ActivityHistory.Row(id: "sys", name: "System", value: 30)
        history.recordScan(at: t(4), cpu: [])
        history.recordScan(at: t(8), cpu: [], gpu: ([], 2), power: ([], 2, .measuredCPUOnly))
        history.recordScan(at: t(12), cpu: [], gpu: ([row], 4), power: ([row], 4, .estimatedSystemAllocation))
        XCTAssertTrue(history.recordSystemCPU(at: t(7), rows: [row], now: t(13)))
        XCTAssertTrue(history.recordSystemCPU(at: t(1), rows: [], now: t(13)))
        XCTAssertFalse(history.recordSystemCPU(at: t(7), rows: [], now: t(13)))
        XCTAssertFalse(history.recordSystemCPU(at: t(0), rows: [row], now: t(13)))
        XCTAssertFalse(history.recordSystemCPU(at: t(14), rows: [row], now: t(13)))
        XCTAssertEqual(history.count, 5)
        XCTAssertEqual(history.rows(for: .cpu, at: t(7)), [row])
        XCTAssertEqual(history.snapshot(for: .cpu, at: t(6))?.observedTime, t(7))
        XCTAssertEqual(history.rows(for: .cpu, at: t(8)), [])
        XCTAssertEqual(history.rows(for: .cpu, at: t(12)), [])
        XCTAssertEqual(history.rows(for: .gpu, at: t(12)), [row])
        XCTAssertEqual(history.snapshot(for: .energy, at: t(12))?.powerMode, .estimatedSystemAllocation)
        history.recordBreak(at: t(14))
        XCTAssertFalse(history.recordSystemCPU(at: t(13), rows: [row], now: t(15)))
        XCTAssertTrue(history.recordSystemCPU(at: t(14), rows: [row], now: t(15)))
        XCTAssertNil(history.snapshot(for: .cpu, at: t(13.9)))
        history.recordScan(at: t(15), cpu: [])
        XCTAssertEqual(history.rows(for: .cpu, at: t(15)), [])
        history.recordScan(at: t(13), cpu: [])
        XCTAssertNil(history.rows(for: .cpu, at: t(14)))
        XCTAssertNil(history.rows(for: .cpu, at: t(15)))
    }

    func testSystemOnlyNeverMovesRegularCPUSpacingOrOtherMetrics() {
        let history = ActivityHistory()
        history.minimumSpacing = 4
        let systemTime = base.addingTimeInterval(3)
        let next = base.addingTimeInterval(4)
        history.recordScan(at: base, cpu: [])
        history.recordScan(at: systemTime, gpu: ([], 3), power: ([], 3, .measuredCPUOnly))
        XCTAssertTrue(history.recordSystemCPU(at: systemTime, rows: [], now: systemTime))
        history.recordScan(at: next, cpu: [], gpu: ([], 1), power: ([], 1, .measuredCPUOnly))
        XCTAssertEqual(history.rows(for: .cpu, at: next), [])
        for metric in [Metric.gpu, .energy] {
            XCTAssertEqual(history.rows(for: metric, at: systemTime), [])
            XCTAssertNil(history.rows(for: metric, at: next))
        }
    }

    func testCoincidentSkippedUserScanMergesWithoutShiftingNextRegularTick() {
        let user = ActivityHistory.Row(id: "u", name: "User", value: 20)
        let system = ActivityHistory.Row(id: "s", name: "System", value: 10)
        let skipped = base.addingTimeInterval(3)
        let next = base.addingTimeInterval(6)
        for systemFirst in [false, true] {
            let history = ActivityHistory()
            history.minimumSpacing = 4
            history.recordScan(at: base, cpu: [user])
            if systemFirst {
                XCTAssertTrue(history.recordSystemCPU(at: skipped, rows: [system], now: skipped))
            }
            history.recordScan(at: skipped, cpu: [user])
            history.recordScan(at: next, cpu: [user])
            if !systemFirst {
                XCTAssertNil(history.rows(for: .cpu, at: skipped))
                XCTAssertTrue(history.recordSystemCPU(at: skipped, rows: [system], now: next))
            }
            XCTAssertEqual(history.rows(for: .cpu, at: skipped), [user, system])
            XCTAssertEqual(history.rows(for: .cpu, at: next), [user])
        }
    }

    @MainActor
    func testSameTimestampCombinesSharedGroupBeforeRankingInEitherOrder() throws {
        typealias Row = ActivityHistory.Row
        let shared = Row(id: "both", name: "Shared", value: 9)
        let user = (10...14).map { Row(id: "u\($0)", name: "User", value: Double($0)) } + [shared]
        let system = (11...15).map { Row(id: "s\($0)", name: "System", value: Double($0)) } + [shared]
        for systemFirst in [true, false] {
            let history = ActivityHistory()
            if systemFirst {
                XCTAssertTrue(history.recordSystemCPU(at: base, rows: system, now: base))
            }
            history.recordScan(at: base, cpu: user, gpu: ([], 3), power: ([], 3, .measuredCPUOnly))
            if !systemFirst {
                history.recordScan(at: base.addingTimeInterval(3))
                XCTAssertTrue(history.recordSystemCPU(at: base, rows: system, now: base.addingTimeInterval(3)))
            }
            XCTAssertFalse(history.recordSystemCPU(at: base, rows: system, now: base.addingTimeInterval(3)))
            XCTAssertEqual(history.count, 1)
            let snapshot = try XCTUnwrap(history.snapshot(for: .cpu, at: base))
            XCTAssertEqual(snapshot.rows.map(\.id), ["both", "s15", "u14", "s14", "u13"])
            XCTAssertEqual(snapshot.rows.first?.value, 18)
            XCTAssertFalse(snapshot.systemCPUOnly)
            let view = ActivityHistoryList(metric: .cpu, inspection: .historical(base, snapshot))
            XCTAssertFalse(view.headerLine(for: snapshot).contains("system processes only"))
            XCTAssertEqual(history.rows(for: .gpu, at: base), [])
            XCTAssertEqual(history.rows(for: .energy, at: base), [])
        }
    }

    @MainActor
    func testSystemOnlyHeaderAndSchemaOneRoundTripPreserveUnknownSchema() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let oldTime = Date().addingTimeInterval(-60)
        let legacy = """
        {"schemaVersion":1,"breaks":[],"records":[
          {"time":\(oldTime.timeIntervalSinceReferenceDate),"cpu":{"rows":[{"id":"u","name":"User","value":2}]}}
        ]}
        """
        try Data(legacy.utf8).write(to: url)
        let history = ActivityHistory(fileURL: url)
        history.load()
        XCTAssertEqual(history.rows(for: .cpu, at: oldTime)?.first?.value, 2)
        XCTAssertEqual(history.snapshot(for: .cpu, at: oldTime)?.systemCPUOnly, false)
        let stamp = Date()
        let row = ActivityHistory.Row(id: "s", name: "System", value: 12)
        XCTAssertTrue(history.recordSystemCPU(at: stamp, rows: [row], now: stamp))
        history.save(synchronously: true)
        let store = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(store["schemaVersion"] as? Int, 1)
        history.load()
        let snapshot = try XCTUnwrap(history.snapshot(for: .cpu, at: stamp, maxDistance: 0))
        XCTAssertTrue(snapshot.systemCPUOnly)
        XCTAssertEqual(snapshot.rows, [row])
        let view = ActivityHistoryList(metric: .cpu, inspection: .historical(stamp, snapshot))
        XCTAssertTrue(view.headerLine(for: snapshot).contains("partial · system processes only"))
        XCTAssertEqual(history.rows(for: .cpu, at: oldTime)?.first?.value, 2)

        let future = Data(#"{"schemaVersion":2, "segments":[{"new":true}]}"#.utf8)
        try future.write(to: url)
        history.load()
        let now = Date()
        XCTAssertTrue(history.recordSystemCPU(at: now, rows: [row], now: now))
        history.save(synchronously: true)
        XCTAssertEqual(try Data(contentsOf: url), future)
    }

    func testWindowPrunesAndRanksEachMetricIndependently() {
        let history = ActivityHistory()
        history.window = 600
        history.minimumSpacing = 1
        let metrics: [Metric] = [.cpu, .gpu, .energy]
        for tick in 0...920 {
            for metric in metrics {
                let groups = (1...9).map {
                    ActivityHistory.Row(id: String($0), name: metric.label, value: Double(tick + $0))
                }
                history.record(groups, for: metric, at: base.addingTimeInterval(Double(tick)))
            }
        }
        XCTAssertEqual(history.count, 601)
        for metric in metrics {
            XCTAssertNil(history.rows(for: metric, at: base.addingTimeInterval(319)))
            for tick in [320, 899, 920] {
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
        for tick in 1...3661 { history.record(at: base.addingTimeInterval(Double(tick))) }
        XCTAssertEqual(history.count, 0)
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
        history.record(at: base, gpu: .init(status: .ready, intervalSeconds: 1), power: .init(status: .ready))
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
