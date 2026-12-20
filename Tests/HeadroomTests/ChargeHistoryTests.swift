import XCTest
@testable import Headroom

final class ChargeHistoryTests: XCTestCase {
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
        XCTAssertEqual(history.slice(endingAt: end).count, 25)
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
