import XCTest
@testable import Headroom

final class ChargeHistoryTests: XCTestCase {
    func testFloorUsesEntireSelectedSliceBeyondSixLegs() {
        var history = ChargeHistory()
        let end = Date(timeIntervalSince1970: 1_700_000_000)
        history.record(4, at: end.addingTimeInterval(-8 * 86400))
        history.record(24, at: end.addingTimeInterval(-2 * 86400))
        for hour in -10...0 {
            history.record(hour.isMultiple(of: 2) ? 92 : 67, at: end.addingTimeInterval(Double(hour * 3600)))
        }
        XCTAssertGreaterThan(history.start, 1)
        XCTAssertEqual(ChargeHistory.floor(for: history.slice(.days7, endingAt: end)), 20)
        XCTAssertEqual(ChargeHistory.floor(for: history.slice(.hours12, endingAt: end)), 60)
    }

    func testBreaksSurviveLegacyImportRestartsTrimAndRollback() throws {
        let file = try temporaryFile()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let legacy = [ChargeHistory.Point(t: start.timeIntervalSince1970, p: 80)]
        try JSONEncoder().encode(legacy).write(to: file)
        var history = ChargeHistory()
        history.restore(file: file, history: [], now: start)
        XCTAssertEqual(history.points, legacy)
        let wake = start.addingTimeInterval(60)
        let launch = start.addingTimeInterval(2 * 86400)
        for boundary in [wake, launch] {
            history.recordBreak(at: boundary)
            history.record(75, at: boundary.addingTimeInterval(30))
            history.save(to: file)
            history = ChargeHistory()
            history.restore(file: file, history: [], now: boundary.addingTimeInterval(60))
        }
        XCTAssertEqual(history.breaks, [wake, launch])
        history.record(70, at: wake.addingTimeInterval(120))
        XCTAssertEqual(history.breaks, [wake])
        history.record(60, at: launch.addingTimeInterval(ChargeHistory.retention))
        XCTAssertTrue(history.breaks.isEmpty)
    }

    func testDetailTimelineLeavesTwoHourGap() {
        let points = [0, 60, 7260, 7410].map {
            HistoryPoint(time: Date(timeIntervalSince1970: Double($0)), bytes: 42)
        }
        let timeline = DetailTimeline(points: points, sampleInterval: 60)
        XCTAssertEqual(timeline.axis.x(points[1].time, width: 741), 6, accuracy: 0.001)
        XCTAssertEqual(timeline.axis.x(points[2].time, width: 741), 726, accuracy: 0.001)
        XCTAssertFalse(timeline.startsSegment(1))
        XCTAssertTrue(timeline.startsSegment(2))
        XCTAssertFalse(timeline.startsSegment(3))
        XCTAssertNil(timeline.nearest(360, width: 741))
        XCTAssertEqual(timeline.nearest(726, width: 741), points[2].time)
    }

    func testDetailTimelinePreservesCoarserHistoricalIntervalAfterSpanShortening() {
        // Points recorded at 240s cadence (e.g. 4h span) remain connected after switching to a 15m span (15s interval),
        // while a genuine gap (> 2.5 * 240s) still breaks the curve.
        let points = [0, 240, 480, 720, 1500].map {
            HistoryPoint(time: Date(timeIntervalSince1970: Double($0)), bytes: 64)
        }
        let timeline = DetailTimeline(points: points, sampleInterval: 15)
        XCTAssertFalse(timeline.startsSegment(1))
        XCTAssertFalse(timeline.startsSegment(2))
        XCTAssertFalse(timeline.startsSegment(3))
        XCTAssertTrue(timeline.startsSegment(4))

        // Short 3-point series with a 20-minute sleep gap (0, 60, 1260) must still break at the sleep gap.
        let shortSleep = [0, 60, 1260].map {
            HistoryPoint(time: Date(timeIntervalSince1970: Double($0)), bytes: 64)
        }
        let shortTimeline = DetailTimeline(points: shortSleep, sampleInterval: 60)
        XCTAssertFalse(shortTimeline.startsSegment(1))
        XCTAssertTrue(shortTimeline.startsSegment(2))
    }

    func testSpansIncludeBothEdgesAndPreserveSourceIndices() {
        let end = Date(timeIntervalSince1970: 1_700_000_000)
        var history = ChargeHistory()
        XCTAssertTrue(history.slice(endingAt: end).isEmpty)
        for hour in -170...1 {
            history.record(hour.isMultiple(of: 2) ? 80 : 30,
                           at: end.addingTimeInterval(Double(hour * 3600)))
        }
        let original = history.points
        XCTAssertEqual(BatteryHistorySpan.allCases.map(\.label), ["12h", "24h", "3d", "7d"])
        XCTAssertEqual(history.slice(endingAt: end).count, 73)
        for (span, hours) in zip(BatteryHistorySpan.allCases, [12, 24, 72, 168]) {
            let slice = history.slice(span, endingAt: end)
            let axis = span.axis(endingAt: end)
            XCTAssertEqual(slice.startIndex, 170 - hours)
            XCTAssertEqual(slice.count, hours + 1)
            XCTAssertEqual(slice.first?.date, axis.first)
            XCTAssertEqual(slice.last?.date, axis.last)
            XCTAssertEqual(axis.duration, Double(hours * 3600))
            XCTAssertEqual(axis.x(end.addingTimeInterval(-axis.duration / 2), width: 300), 150)
            XCTAssertEqual(history.slice(span, endingAt: end.addingTimeInterval(-1)).count, hours)
        }
        XCTAssertEqual(history.points, original)
        XCTAssertTrue(history.slice(endingAt: end.addingTimeInterval(10 * 86400)).isEmpty)
    }

    private func temporaryFile() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("history.json")
    }

    func testRepeatedCorruptionKeepsBothOriginalsAndAllowsCleanRestart() throws {
        let file = try temporaryFile()
        let backup = file.appendingPathExtension("corrupt")
        let first = Data("[{".utf8), second = Data("{}".utf8)
        let now = Date()
        var history = ChargeHistory()
        for data in [first, second] {
            try data.write(to: file)
            history.restore(file: file, history: [], now: now)
            history.record(42, at: now)
            history.save(to: file)
            XCTAssertEqual(try Data(contentsOf: backup), first)
        }
        let files = try FileManager.default.contentsOfDirectory(at: file.deletingLastPathComponent(),
                                                                 includingPropertiesForKeys: nil)
        XCTAssertTrue(try files.map { try Data(contentsOf: $0) }.contains(second))
        var restored = ChargeHistory()
        restored.restore(file: file, history: [], now: now)
        XCTAssertEqual(restored.points.map(\.p), [42])
    }

    func testTimelineQuarantinesBeforeNextSaveAndReloads() throws {
        let file = try temporaryFile()
        let original = Data("broken".utf8)
        try original.write(to: file)
        let now = Date()
        let recorder = TimelineRecorder(fileURL: file)
        recorder.load()
        recorder.record([], at: now)
        recorder.save(synchronously: true)
        XCTAssertEqual(try Data(contentsOf: file.appendingPathExtension("corrupt")), original)
        let copy = TimelineRecorder(fileURL: file)
        copy.load()
        XCTAssertEqual(copy.state(at: now, liveIDs: [], liveContext: "")?.time, now)
    }

    func testMissingFileAllowsFirstSave() throws {
        let file = try temporaryFile()
        var history = ChargeHistory()
        history.restore(file: file, history: [])
        history.record(59, at: Date())
        history.save(to: file)
        XCTAssertEqual(try JSONDecoder().decode([ChargeHistory.Point].self, from: Data(contentsOf: file)),
                       history.points)
    }
}
