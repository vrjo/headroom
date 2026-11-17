import XCTest
import Darwin
@testable import Headroom

final class RolloutHistoryTests: XCTestCase {
    private let now: TimeInterval = 1_767_240_000
    private let mib = 1_048_576
    private let identity = FileIdentity(device: 1, inode: 2)

    private func line(_ age: TimeInterval, _ kind: String = "other", padding: Int = 0) -> String {
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: now - age))
        return "{\"timestamp\":\"\(stamp)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"\(kind)\",\"ignored\":\"\(String(repeating: "x", count: padding))\"}}\n"
    }

    private func file(_ text: String) throws -> (URL, Int32) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(text.utf8).write(to: url)
        let fd = open(url.path, O_RDONLY)
        XCTAssertGreaterThanOrEqual(fd, 0)
        addTeardownBlock { close(fd); try? FileManager.default.removeItem(at: url) }
        return (url, fd)
    }

    private func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func build(_ fd: Int32, _ size: Int, startAge: TimeInterval = 14400,
                       budget: inout Int) throws -> RolloutCursor {
        try XCTUnwrap(RolloutReader.build(descriptor: fd, identity: identity, size: Int64(size),
                                         processStart: now - startAge, now: now, budget: &budget))
    }

    private func advance(_ cursor: inout RolloutCursor, _ fd: Int32, _ size: Int,
                         budget: inout Int) -> TranscriptHistoryReader.Advance {
        RolloutReader.advance(&cursor, descriptor: fd, identity: identity, size: Int64(size), now: now, budget: &budget)
    }

    private func turnsFile() -> String {
        stride(from: 10800, through: 0, by: -300).map {
            line(Double($0 + 60), "task_started", padding: 16000) + line(Double($0), "task_complete", padding: 16000)
        }.joined()
    }

    func testBuildStopsAtWindow() throws {
        let text = turnsFile()
        let (_, fd) = try file(text)
        var budget = Int.max
        let cursor = try build(fd, text.utf8.count, budget: &budget)
        XCTAssertTrue(cursor.loaded)
        XCTAssertLessThan(Int.max - budget, text.utf8.count)
        let turns = cursor.builder.timeline.turns
        XCTAssertLessThan(turns.count, 37)
        for age in stride(from: 3300, through: 0, by: -300) {
            XCTAssertTrue(turns.contains { $0.start == now - Double(age + 60) && $0.end == now - Double(age) })
        }
    }

    func testBuildStopsAtProcessStart() throws {
        let text = turnsFile()
        let (_, fd) = try file(text)
        var budget = Int.max
        let cursor = try build(fd, text.utf8.count, startAge: 1200, budget: &budget)
        XCTAssertTrue(cursor.loaded)
        XCTAssertLessThan(Int.max - budget, text.utf8.count)
        XCTAssertTrue(cursor.builder.timeline.turns.allSatisfy { $0.start >= now - 1200 && ($0.end ?? now) >= now - 1202 })
        XCTAssertEqual(cursor.builder.timeline.turns.count, 5)
    }

    func testBuildResumesWithinBudget() throws {
        let text = line(200, "task_started") + line(100, "task_complete", padding: mib)
        let (_, fd) = try file(text)
        var unlimited = Int.max
        let expected = try build(fd, text.utf8.count, budget: &unlimited).builder.timeline
        var budget = 300_000
        var cursor = try build(fd, text.utf8.count, budget: &budget)
        XCTAssertFalse(cursor.loaded)
        XCTAssertEqual(budget, 0)
        for _ in 0..<20 where !cursor.loaded {
            budget = 300_000
            XCTAssertEqual(advance(&cursor, fd, text.utf8.count, budget: &budget), .advanced)
            XCTAssertGreaterThanOrEqual(budget, 0)
        }
        XCTAssertTrue(cursor.loaded)
        XCTAssertEqual(cursor.builder.timeline, expected)
    }

    func testAdvanceReadsOnlyNewBytes() throws {
        let text = line(200, "task_started")
        let (url, fd) = try file(text)
        var budget = Int.max
        var cursor = try build(fd, text.utf8.count, budget: &budget)
        let extra = line(100, "task_complete")
        try append(extra, to: url)
        budget = mib
        XCTAssertEqual(advance(&cursor, fd, text.utf8.count + extra.utf8.count, budget: &budget), .advanced)
        XCTAssertEqual(mib - budget, extra.utf8.count)
        XCTAssertEqual(cursor.builder.timeline.turns.last?.end, now - 100)
    }

    func testAdvanceUnchanged() throws {
        for text in ["", line(100), String(line(100).dropLast(5))] {
            let (_, fd) = try file(text)
            var budget = Int.max
            var cursor = try build(fd, text.utf8.count, budget: &budget)
            budget = mib
            XCTAssertEqual(advance(&cursor, fd, text.utf8.count, budget: &budget), .unchanged)
            XCTAssertEqual(budget, mib)
            budget = 0
            XCTAssertEqual(advance(&cursor, fd, text.utf8.count, budget: &budget), .unchanged)
        }
    }

    func testAdvanceIncompleteLineWaits() throws {
        let (url, fd) = try file("")
        var budget = Int.max
        var cursor = try build(fd, 0, budget: &budget)
        let bytes = Array(line(100, "task_started").utf8)
        let half = bytes.count / 2
        try append(String(decoding: bytes[..<half], as: UTF8.self), to: url)
        XCTAssertEqual(advance(&cursor, fd, half, budget: &budget), .advanced)
        XCTAssertTrue(cursor.builder.timeline.turns.isEmpty)
        XCTAssertEqual(cursor.readOffset, 0)
        try append(String(decoding: bytes[half...], as: UTF8.self), to: url)
        XCTAssertEqual(advance(&cursor, fd, bytes.count, budget: &budget), .advanced)
        XCTAssertEqual(cursor.builder.timeline.turns.count, 1)
        XCTAssertEqual(cursor.readOffset, Int64(bytes.count))
    }

    func testRebuildOnTruncateAndReplace() throws {
        let text = line(100, "task_started")
        let (url, fd) = try file(text)
        var budget = Int.max
        var cursor = try build(fd, text.utf8.count, budget: &budget)
        try Data().write(to: url)
        XCTAssertEqual(advance(&cursor, fd, 0, budget: &budget), .rebuild)
        let (_, otherFD) = try file(text)
        XCTAssertEqual(RolloutReader.advance(&cursor, descriptor: otherFD, identity: FileIdentity(device: 1, inode: 3),
                                             size: Int64(text.utf8.count), now: now, budget: &budget), .rebuild)
        XCTAssertEqual(advance(&cursor, fd, text.utf8.count + RolloutReader.maxBack + 1, budget: &budget), .rebuild)
    }

    func testHugeLineBetweenJumps() throws {
        let text = line(300, "task_started") + line(250, "task_complete") + line(200, padding: 17 * mib) + line(100, "task_started")
        let (_, fd) = try file(text)
        var budget = 2 * mib
        var cursor = try build(fd, text.utf8.count, budget: &budget)
        var calls = 1
        while !cursor.loaded && calls < 40 {
            XCTAssertGreaterThanOrEqual(budget, 0)
            budget = 2 * mib
            XCTAssertEqual(advance(&cursor, fd, text.utf8.count, budget: &budget), .advanced)
            calls += 1
        }
        XCTAssertGreaterThan(calls, 2)
        XCTAssertGreaterThanOrEqual(budget, 0)
        XCTAssertTrue(cursor.loaded)
        XCTAssertEqual(cursor.builder.timeline.turns, [RunTurn(start: now - 300, end: now - 250), RunTurn(start: now - 100, end: nil)])
    }

    func testBudgetNeverExceeded() throws {
        let text = line(300, "task_started") + line(100, padding: 8 * mib)
        let (_, fd) = try file(text)
        var budget = 0
        var cursor = try build(fd, text.utf8.count, budget: &budget)
        XCTAssertFalse(cursor.loaded)
        var seed: UInt64 = 72
        for _ in 0..<20 {
            seed = seed &* 6364136223846793005 &+ 1
            let limit = mib + Int(seed % UInt64(2 * mib + 1))
            budget = limit
            _ = advance(&cursor, fd, text.utf8.count, budget: &budget)
            XCTAssertGreaterThanOrEqual(budget, 0)
            XCTAssertLessThanOrEqual(limit - budget, limit)
        }
        XCTAssertTrue(cursor.loaded)
    }

    func testDescriptorNotClosed() throws {
        let (url, fd) = try file("")
        var budget = Int.max
        var cursor = try build(fd, 0, budget: &budget)
        XCTAssertTrue(cursor.loaded)
        XCTAssertNotEqual(fcntl(fd, F_GETFD), -1)
        let extra = line(100, "task_started")
        try append(extra, to: url)
        XCTAssertEqual(advance(&cursor, fd, extra.utf8.count, budget: &budget), .advanced)
        XCTAssertNotEqual(fcntl(fd, F_GETFD), -1)
    }

    func testBudgetEndsInsideModel() throws {
        let (url, fd) = try file("")
        var budget = Int.max
        var cursor = try build(fd, 0, budget: &budget)
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: now - 200))
        let prefix = "{\"timestamp\":\"\(stamp)\",\"type\":\"turn_context\",\"payload\":{\"model\":\""
        let extra = prefix + "gpt-6.1-sol\"}}\n" + line(100, "task_started")
        try append(extra, to: url)
        let firstBudget = prefix.utf8.count + 5
        budget = firstBudget
        XCTAssertEqual(advance(&cursor, fd, extra.utf8.count, budget: &budget), .advanced)
        XCTAssertEqual(budget, 0)
        XCTAssertEqual(cursor.readOffset, 0)
        budget = Int.max
        XCTAssertEqual(advance(&cursor, fd, extra.utf8.count, budget: &budget), .advanced)
        XCTAssertEqual(firstBudget + (Int.max - budget), extra.utf8.count)
        XCTAssertEqual(cursor.builder.timeline.turns.last?.model, "Sol")
    }

    func testLongOpenTurnBeforeWindow() throws {
        for completed in [false, true] {
            var text = line(7200, "task_started")
            for age in stride(from: 6900, through: 0, by: -300) {
                if completed && age == 1800 { text += line(1800, "task_complete") }
                if completed && age == 600 { text += line(600, "task_started") }
                text += line(Double(age), padding: 32000)
            }
            let (_, fd) = try file(text)
            var budget = Int.max
            let cursor = try build(fd, text.utf8.count, startAge: 7200, budget: &budget)
            let turns = cursor.builder.timeline.turns
            XCTAssertGreaterThan(try XCTUnwrap(turns.first?.start), now - 7200)
            XCTAssertEqual(turns.count, completed ? 2 : 1)
            XCTAssertLessThanOrEqual(try XCTUnwrap(turns.first?.start), now - 3600)
            XCTAssertNil(turns.last?.end)
            if completed {
                XCTAssertEqual(turns.first?.end, now - 1800)
                XCTAssertEqual(turns.last?.start, now - 600)
            }
        }
    }

    func testSearchUsesFirstRecordOfJump() throws {
        let old = line(7200, padding: 4000)
        let prefix = String(repeating: old, count: 2 * mib / old.utf8.count)
        let first = line(100)
        let second = line(7200, padding: RolloutReader.jump - first.utf8.count - line(7200).utf8.count)
        let text = prefix + first + second
        let (_, fd) = try file(text)
        var budget = Int.max
        let cursor = try build(fd, text.utf8.count, budget: &budget)
        XCTAssertTrue(cursor.loaded)
        // Der spätere alte Record im letzten Sprung darf die Suche nicht beenden.
        XCTAssertGreaterThan(Int.max - budget, 3 * RolloutReader.jump)
    }

    func testReadErrorsAndShortRead() throws {
        var budget = 100
        XCTAssertTrue(RolloutReader.build(descriptor: -1, identity: identity, size: 10,
                                         processStart: now - 1000, now: now, budget: &budget) == nil)
        XCTAssertEqual(budget, 100)
        let text = line(100)
        let (_, fd) = try file(text)
        budget = Int.max
        var cursor = try build(fd, text.utf8.count, budget: &budget)
        budget = 100
        XCTAssertEqual(advance(&cursor, -1, text.utf8.count + 10, budget: &budget), .rebuild)
        XCTAssertEqual(budget, 100)
        // Die angekündigte Größe ist größer als die Datei: kurze Lesung, danach EOF als Fehler.
        budget = 1000
        XCTAssertTrue(RolloutReader.build(descriptor: fd, identity: identity, size: Int64(text.utf8.count + 10),
                                         processStart: now - 1000, now: now, budget: &budget) == nil)
        XCTAssertEqual(1000 - budget, text.utf8.count)
    }
}
