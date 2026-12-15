import XCTest
@testable import Headroom

final class LightweightTests: XCTestCase {
    func testInterruptionAllowsOneDelayedReadUntilRecovery() throws {
        var recovery = HelperRecovery()
        XCTAssertGreaterThanOrEqual(HelperRecovery.delay, 1)
        let first = try XCTUnwrap(recovery.reserve())
        for _ in 0..<100 { XCTAssertNil(recovery.reserve()) }
        XCTAssertEqual(recovery.ticket, first)
        recovery.reset()
        XCTAssertNil(recovery.ticket)
        XCTAssertNotEqual(try XCTUnwrap(recovery.reserve()), first)
    }

    func testCPUUsesWholeMachineCapacity() {
        XCTAssertEqual(LoadScale.machine(100, cores: 18), 5.55556, accuracy: 0.00001)
        XCTAssertEqual(LoadScale.machine(900, cores: 18), 50)
        XCTAssertEqual(LoadScale.machine(1810, cores: 18), 100)
        XCTAssertEqual(LoadScale.machine(-20, cores: 0), 0)
    }

    func testNewRowCannotInheritQuitEvenAfterWaiting() {
        var guardState = QuitGuard()
        let position = CGPoint(x: 12, y: 22)
        XCTAssertTrue(guardState.permits("A", at: position, time: 1))
        XCTAssertFalse(guardState.permits("A", at: position, time: 1.1))
        XCTAssertFalse(guardState.permits("B", at: CGPoint(x: 16, y: 23), time: 4))
        XCTAssertFalse(guardState.permits("B", at: position, time: 20))
        guardState.pointerMoved(to: .zero)
        XCTAssertTrue(guardState.permits("B", at: position, time: 21))
        XCTAssertFalse(guardState.permits("C", at: position, time: 23))
        XCTAssertTrue(guardState.permits("C", at: .zero, time: 24))
    }

    func testTwoDotsRepresentThreeDistinctTabs() {
        XCTAssertEqual(StatusDot.allCases.map(\.metric), Metric.dotMetrics)
        XCTAssertEqual(StatusDot.ram.tabs, [.ram])
        XCTAssertEqual(StatusDot.cpu.tabs, [.cpu, .gpu])
        let colors = DotColors(memory: 19, compute: 91)
        XCTAssertEqual(StatusDot.ram.level(in: colors), 19)
        XCTAssertEqual(StatusDot.cpu.level(in: colors), 91)
    }

    func testRealTimesAndGapsHaveMatchingHitTargets() {
        let times = [0, 60, 120, 2220, 2280].map { Date(timeIntervalSince1970: Double($0)) }
        let axis = ChartAxis(first: times[0], last: times[4])
        XCTAssertEqual(axis.x(times[1], width: 380), 10, accuracy: 0.001)
        func index(_ x: CGFloat) -> Int? {
            axis.nearest(x, width: 380, range: times.indices, gap: ChargeHistory.gap, date: { times[$0] })
        }
        XCTAssertEqual(index(12), 1)
        XCTAssertNil(index(180))
        XCTAssertEqual(index(369), 3)
        XCTAssertEqual(index(380), 4)
    }

    func testChargeWindowKeepsThreePairsAndIgnoresSmallTopUps() {
        var history = ChargeHistory()
        for (i, p) in [10, 90, 20, 85, 30, 80, 78, 80, 35, 75, 40].enumerated() {
            history.record(Double(p), at: Date(timeIntervalSince1970: Double(i * 60)))
        }
        XCTAssertEqual(history.points[history.start].p, 20)
        XCTAssertEqual(history.points.last?.p, 40)
        XCTAssertEqual(history.floor, 10)
    }

    func testChargeHistoryPersistsWithoutNewTimerOrRepeatedWrites() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = dir.appendingPathComponent("battery.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        var history = ChargeHistory()
        let now = Date()
        history.record(nil, at: now)
        history.record(101, at: now)
        for second in 0...305 {
            history.record(72, at: now.addingTimeInterval(Double(second)))
        }
        history.record(73, at: now.addingTimeInterval(306))
        XCTAssertEqual(history.points.map(\.p), [72, 72, 73])
        history.save(to: file)
        var restored = ChargeHistory()
        restored.restore(file: file, history: [], now: now.addingTimeInterval(307))
        XCTAssertEqual(restored.points, history.points)
        restored.record(70, at: now.addingTimeInterval(20))
        XCTAssertEqual(restored.points.map(\.p), [72, 70])
        restored.record(54, at: now.addingTimeInterval(ChargeHistory.retention + 30))
        XCTAssertEqual(restored.points.map(\.p), [54])
    }

    func testChargeImportBoundsAndMergesOriginalMeasurements() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = dir.appendingPathComponent("battery.json")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let imported = (0...ChargeHistory.maxCount).map { ChargeHistory.Point(t: Double($0), p: Double($0 % 100)) }
        try JSONEncoder().encode(imported.reversed().map { $0 }).write(to: file)
        let now = Date(timeIntervalSince1970: Double(ChargeHistory.maxCount + 10))
        var sample = MemorySample(time: now, total: 0, appMemory: 0, wired: 0, compressed: 0,
                                  cachedFiles: 0, free: 0, fileBacked: 0, swapTotal: 0, swapUsed: 0,
                                  swapRate: 0, level: .normal)
        sample.batteryPercent = 75
        var restored = ChargeHistory()
        restored.restore(file: file, history: [sample], now: now)
        XCTAssertEqual(restored.points.count, ChargeHistory.maxCount)
        XCTAssertEqual(restored.points.first?.t, 2)
        XCTAssertEqual(restored.points.last?.p, 75)
    }
}
