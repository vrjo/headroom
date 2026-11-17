import Foundation
import XCTest
@testable import Headroom

final class RolloutScanTests: XCTestCase {
    private let base: TimeInterval = 1_794_876_000

    // Ausschließlich erfundene Vorlagen; Sekunden relativ zu einer festen UTC-Zeit.
    private func line(_ kind: String, _ seconds: Int, model: String? = nil, effort: String? = nil) -> String {
        let formatter = ISO8601DateFormatter()
        let stamp = formatter.string(from: Date(timeIntervalSince1970: base + Double(seconds)))
        let context = kind == "turn_context"
        let payload = context ? "\"model\":\"\(model ?? "gpt-6.1-sol")\",\"effort\":\"\(effort ?? "medium")\"" : "\"type\":\"\(kind)\""
        return "{\"timestamp\":\"\(stamp)\",\"type\":\"\(context ? "turn_context" : "event_msg")\",\"payload\":{\(payload)}}\n"
    }

    private func scan(_ text: String, chunk: Int = 7, start: Int64 = 0, skip: Bool = false) -> [RolloutRecord] {
        scan(Array(text.utf8), chunk: chunk, start: start, skip: skip)
    }

    private func scan(_ bytes: [UInt8], chunk: Int = 7, start: Int64 = 0, skip: Bool = false) -> [RolloutRecord] {
        var scanner = RolloutScan(startOffset: start, skipFirstPartial: skip)
        var records: [RolloutRecord] = []
        bytes.withUnsafeBytes { buffer in
            for pos in stride(from: 0, to: bytes.count, by: chunk) {
                scanner.feed(UnsafeRawBufferPointer(rebasing: buffer[pos..<min(pos + chunk, bytes.count)])) { records.append($0) }
            }
        }
        return records
    }

    private func build(_ text: String, processStart: TimeInterval? = nil, open: Bool = false) -> RunTimelineBuilder {
        var builder = RunTimelineBuilder(processStart: processStart ?? base, openAtFirstRecord: open)
        for record in scan(text) { builder.add(record) }
        return builder
    }

    func testTurnsFromStartAndComplete() {
        let builder = build(line("turn_context", 0) + line("task_started", 1) + line("task_complete", 4) + line("task_started", 8) + line("task_complete", 12))
        XCTAssertEqual(builder.timeline.turns, [RunTurn(start: base + 1, end: base + 4, model: "Sol", effort: .medium), RunTurn(start: base + 8, end: base + 12, model: "Sol", effort: .medium)])
        XCTAssertEqual(builder.timeline.lastLine, base + 12)
    }

    func testAbortedTurn() {
        let builder = build(line("task_started", 1) + line("turn_aborted", 5))
        XCTAssertEqual(builder.timeline.turns, [RunTurn(start: base + 1, end: base + 5, aborted: true)])
        XCTAssertEqual(builder.segments(now: base + 20, alive: true, end: nil, interactive: true).count, 1)
    }

    func testOpenTurnRunsUntilNow() {
        let builder = build(line("task_started", 1) + line("other", 70))
        XCTAssertEqual(builder.segments(now: base + 100, alive: true, end: nil, interactive: false), [LaneSegment(start: base + 1, end: nil)])
    }

    func testOpenTurnStale() {
        let builder = build(line("task_started", 1) + line("other", 40))
        XCTAssertEqual(builder.segments(now: base + 700, alive: true, end: nil, interactive: false), [LaneSegment(start: base + 1, end: base + 640), LaneSegment(start: base + 640, end: nil, state: .stale)])
        XCTAssertEqual(builder.segments(now: base + 640, alive: true, end: nil, interactive: false).count, 1)
    }

    func testOpenTurnProcessGone() {
        let builder = build(line("task_started", 1) + line("other", 40))
        XCTAssertEqual(builder.segments(now: base + 100, alive: false, end: base + 80, interactive: false), [LaneSegment(start: base + 1, end: base + 80)])
        XCTAssertEqual(builder.segments(now: base + 100, alive: false, end: nil, interactive: false).last?.end, base + 40)
    }

    func testModelChangeBetweenTurns() {
        let builder = build(line("turn_context", 0, effort: "high") + line("task_started", 1) + line("task_complete", 2) + line("turn_context", 3, model: "gpt-6-astra", effort: "low") + line("task_started", 4) + line("task_complete", 5))
        XCTAssertEqual(builder.timeline.turns.map(\.model), ["Sol", "Astra"])
        XCTAssertEqual(builder.timeline.turns.map(\.effort), [.high, .low])
        let pieces = builder.segments(now: base + 6, alive: true, end: nil, interactive: false)
        XCTAssertEqual(pieces.map(\.model), ["Sol", "Astra"])
        XCTAssertEqual(pieces.map(\.effort), [.high, .low])
        let during = build(line("task_started", 0) + line("turn_context", 1, effort: "max"))
        XCTAssertEqual(during.timeline.turns.last?.model, "Sol")
        XCTAssertEqual(during.timeline.turns.last?.effort, .max)
    }

    func testResumeCutsToOwnRuntime() {
        for (end, count, expectedEnd) in [(-600, 0, -600), (20, 1, 20), (-1, 1, 0), (-2, 1, 0), (-3, 0, -3)] {
            let builder = build(line("task_started", end == -600 ? -660 : -60) + line("task_complete", end))
            XCTAssertEqual(builder.timeline.turns.count, count)
            if count == 1 {
                XCTAssertEqual(builder.timeline.turns.first?.start, base)
                XCTAssertEqual(builder.timeline.turns.first?.end, base + Double(expectedEnd))
            }
            for turn in builder.timeline.turns { XCTAssertLessThanOrEqual(turn.start, turn.end ?? .infinity) }
        }
    }

    func testOpenAtFirstRecord() {
        let sequences = [line("other", 1) + line("task_complete", 2), line("other", 1) + line("task_started", 2) + line("task_complete", 3), line("other", 1) + line("other", 2)]
        for open in [true, false] {
            let turns = sequences.map { build($0, open: open).timeline.turns }
            XCTAssertEqual(turns[0], open ? [RunTurn(start: base + 1, end: base + 2)] : [])
            XCTAssertEqual(turns[1], [RunTurn(start: base + 2, end: base + 3)])
            XCTAssertEqual(turns[2], open ? [RunTurn(start: base + 1, end: nil)] : [])
        }
        let context = build(line("turn_context", 1) + line("turn_aborted", 2), open: true)
        XCTAssertEqual(context.timeline.turns, [RunTurn(start: base + 1, end: base + 2, aborted: true, model: "Sol", effort: .medium)])
    }

    func testNoTurnContext() {
        let builder = build(line("task_started", 0) + line("task_complete", 1))
        XCTAssertEqual(builder.timeline.turns, [RunTurn(start: base, end: base + 1)])
    }

    func testUTCTimestamp() throws {
        let stamp = "2026-11-17T11:02:03.500Z"
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let expected = try XCTUnwrap(formatter.date(from: stamp)).timeIntervalSince1970
        let record = try XCTUnwrap(scan("{\"timestamp\":\"\(stamp)\"}\n", chunk: 1).first)
        XCTAssertEqual(try XCTUnwrap(record.time), expected, accuracy: 0.001)
        let missingZ = "{\"timestamp\":\"2026-11-17T11:02:03\",\"type\":\"event_msg\",\"payload\":{\"type\":\"task_started\"}}\n"
        XCTAssertNil(scan(missingZ).first?.time)
        XCTAssertTrue(build(missingZ, open: true).timeline.turns.isEmpty)
    }

    func testKeyOrderPayloadFirst() {
        for type in ["turn_context", "event_msg"] {
            let text = "{\"payload\":{\"model\":\"gpt-6.1-sol\",\"effort\":\"high\"},\"type\":\"\(type)\",\"timestamp\":\"2026-11-17T11:02:03Z\"}\n"
            let record = scan(text, chunk: 1).first
            XCTAssertEqual(record?.model, type == "turn_context" ? "Sol" : nil)
            XCTAssertEqual(record?.effort, type == "turn_context" ? .high : nil)
        }
    }

    private func assertBounded(_ value: Any, file: StaticString = #filePath, line: UInt = #line) {
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .collection { XCTAssertLessThanOrEqual(mirror.children.count, 64, file: file, line: line) }
        for child in mirror.children { assertBounded(child.value, file: file, line: line) }
    }

    func testHugeLineWithoutGrowth() {
        var scanner = RolloutScan(startOffset: 0, skipFirstPartial: false)
        let size = MemoryLayout.size(ofValue: scanner)
        var records: [RolloutRecord] = []
        func feed(_ bytes: [UInt8]) { bytes.withUnsafeBytes { scanner.feed($0) { records.append($0) } }; assertBounded(scanner) }
        feed(Array((line("task_started", 0) + line("task_complete", 1) + "{\"payload\":{\"message\":\"").utf8))
        let chunk = [UInt8](repeating: 120, count: 262_144)
        for _ in 0..<68 { feed(chunk) }
        feed(Array(("\"}}\n" + line("task_started", 2) + line("task_complete", 3)).utf8))
        XCTAssertEqual(MemoryLayout.size(ofValue: scanner), size)
        var builder = RunTimelineBuilder(processStart: base)
        records.forEach { builder.add($0) }
        XCTAssertEqual(builder.timeline.turns.count, 2)
        XCTAssertEqual(records.count, 5)
    }

    func testSecretTemplate() {
        let secrets = ["sk-live-ABC123", "ghp_SECRET", "-----BEGIN PRIVATE KEY-----"]
        let fields = secrets.map { secret in
            "{\"timestamp\":\"2026-11-17T11:02:03Z\",\"type\":\"event_msg\",\"payload\":{\"model\":\"\(secret)\",\"message\":\"\(secret)\",\"cmd\":\"\(secret)\"},\"cwd\":\"\(secret)\",\"session_meta\":{\"x\":\"\(secret)\"}}\n" +
            "{\"type\":\"turn_context\",\"payload\":{\"model\":\"\(secret + String(repeating: "x", count: 65 - secret.utf8.count))\"}}\n"
        }.joined()
        let records = scan(line("task_started", 0) + fields + line("task_complete", 2), chunk: 1)
        var builder = RunTimelineBuilder(processStart: base)
        records.forEach { builder.add($0) }
        let description = String(describing: records) + String(describing: builder.timeline) + String(describing: builder.segments(now: base + 10, alive: true, end: nil, interactive: true))
        for secret in secrets { XCTAssertFalse(description.contains(secret)) }
        XCTAssertTrue(records.allSatisfy { $0.model == nil })
    }

    func testBrokenLineSkipped() {
        let broken = ["{]}", "{}{}", "[]", "{\"x\":1,}", "{\"x\":[1,]}", "{\"x\":tru}", "{\"x\":01}", "{\"x\":-}", "{\"x\":1.}", "{\"x\":1e+}", "{\"x\":trueX}", "{\"x\":\"bad\\q\"}", "{\"x\":\"\\u00X0\"}", "{\"x\" 1}"]
        for bad in broken {
            let records = scan(line("task_started", 0) + bad + "\n" + line("task_complete", 1), chunk: 1)
            XCTAssertEqual(records.map(\.kind), [.taskStarted, .taskComplete])
        }
        for invalid: [UInt8] in [[0], [0x80], [0xC0, 0xAF], [0xE0, 0x80, 0x80], [0xED, 0xA0, 0x80], [0xF4, 0x90, 0x80, 0x80], [0xF0, 0x9F]] {
            XCTAssertEqual(scan(Array("{\"x\":\"".utf8) + invalid + Array("\"}\n{}\n".utf8), chunk: 1).count, 1)
        }
    }

    func testWindowOfFortyTurns() {
        let text = (0..<45).map { line("task_started", $0 * 2) + line("task_complete", $0 * 2 + 1) }.joined()
        let turns = build(text).timeline.turns
        XCTAssertEqual(turns.count, 40)
        XCTAssertEqual(turns.first?.start, base + 10)
        XCTAssertEqual(turns.last?.end, base + 89)
    }

    func testSegmentsAfterEndAreDropped() {
        // 12:00–12:10, danach ein Resume um 12:30; der erste Lauf endet um 12:15.
        let noon: TimeInterval = 43_200
        var builder = RunTimelineBuilder(processStart: noon)
        for (kind, minute) in [(RolloutRecord.Kind.taskStarted, 0), (.taskComplete, 10),
                               (.taskStarted, 30), (.taskComplete, 40)] {
            builder.add(RolloutRecord(kind: kind, time: noon + Double(minute * 60)))
        }
        let now = noon + 50 * 60, end = noon + 15 * 60
        let first = LaneSegment(start: noon, end: noon + 10 * 60)
        let resumed = LaneSegment(start: noon + 30 * 60, end: noon + 40 * 60)
        XCTAssertEqual(builder.segments(now: now, alive: false, end: end, interactive: false), [first])
        XCTAssertEqual(builder.segments(now: now, alive: false, end: end, interactive: true),
                       [first, LaneSegment(start: noon + 10 * 60, end: end, state: .waiting)])
        XCTAssertEqual(builder.segments(now: now, alive: false, end: nil, interactive: false), [first, resumed])
        XCTAssertEqual(builder.segments(now: now, alive: true, end: end, interactive: false), [first, resumed])
        XCTAssertEqual(builder.segments(now: now, alive: false, end: nil, interactive: true),
                       builder.segments(now: now, alive: false, end: now, interactive: true))
        XCTAssertEqual(builder.segments(now: now, alive: true, end: end, interactive: true),
                       builder.segments(now: now, alive: true, end: nil, interactive: true))

        var crossing = RunTimelineBuilder(processStart: noon)
        crossing.add(RolloutRecord(kind: .taskStarted, time: noon))
        crossing.add(RolloutRecord(kind: .taskComplete, time: noon + 20 * 60))
        for interactive in [false, true] {
            XCTAssertEqual(crossing.segments(now: now, alive: false, end: end, interactive: interactive),
                           [LaneSegment(start: noon, end: end)])
        }
    }

    func testInteractiveWaitingCapped() {
        let builder = build(line("task_started", 0) + line("task_complete", 10) + line("task_started", 130) + line("task_complete", 140) + line("task_started", 680) + line("task_complete", 690))
        let waits = builder.segments(now: base + 750, alive: true, end: nil, interactive: true).filter { $0.state == .waiting }
        XCTAssertEqual(waits, [LaneSegment(start: base + 10, end: base + 130, state: .waiting), LaneSegment(start: base + 140, end: base + 440, state: .waiting), LaneSegment(start: base + 690, end: base + 750, state: .waiting)])
        XCTAssertFalse(builder.segments(now: base + 750, alive: true, end: nil, interactive: false).contains { $0.state == .waiting })
        XCTAssertEqual(builder.segments(now: base + 750, alive: false, end: base + 750, interactive: true).filter { $0.state == .waiting }.count, 2)
    }

    func testEmptyPartialOffsetsAndDepth() {
        XCTAssertTrue(scan("").isEmpty)
        XCTAssertTrue(scan("\n\r\n").isEmpty)
        XCTAssertTrue(scan("{}").isEmpty)
        XCTAssertEqual(scan("{}\n{}", start: 50).map(\.offset), [50])
        XCTAssertEqual(scan("{}\n{}\n", start: 50, skip: true).map(\.offset), [53])
        for depth in [63, 64] {
            let text = "{\"x\":" + String(repeating: "[", count: depth) + String(repeating: "]", count: depth) + "}\n"
            XCTAssertEqual(scan(text, chunk: 1).count, depth == 63 ? 1 : 0)
        }
        var scanner = RolloutScan(startOffset: 50, skipFirstPartial: false)
        var records: [RolloutRecord] = []
        Array("{}".utf8).withUnsafeBytes { scanner.feed($0) { records.append($0) } }
        XCTAssertEqual(scanner.consumedOffset, 50)
        [UInt8(10)].withUnsafeBytes { scanner.feed($0) { records.append($0) } }
        XCTAssertEqual(scanner.consumedOffset, 53)
        XCTAssertEqual(records.count, 1)
    }

    func testFieldLimitsEscapesAndScopes() {
        for model in ["gpt-6.1-sol", "gpt-6.1-so\\u006c", String(repeating: "x", count: 65)] {
            let record = scan("{\"type\":\"turn_context\",\"payload\":{\"model\":\"\(model)\",\"effort\":\"h\\u0069gh\"}}\n", chunk: 1).first
            XCTAssertEqual(record?.model, model == "gpt-6.1-sol" ? "Sol" : nil)
            XCTAssertNil(record?.effort)
        }
        for effort in Effort.allCases {
            XCTAssertEqual(scan(line("turn_context", 0, effort: effort.rawValue)).first?.effort, effort)
        }
        let record = scan(#"{"type":"turn_context","model":"gpt-6-astra","effort":"max","payload":{"x":{"model":"gpt-6-astra","effort":"max"},"a":[{"model":"gpt-6-astra"}],"message":[0,-12,3.5,1e2,-2.5E-3,true,false,null,"ä🙂","\u1234"]}}"# + "\n", chunk: 1).first
        XCTAssertEqual(record?.kind, .turnContext)
        XCTAssertNil(record?.model)
        XCTAssertNil(record?.effort)
    }

    func testModelBufferIsClearedAtLineAndError() {
        var scanner = RolloutScan(startOffset: 0, skipFirstPartial: false)
        var records: [RolloutRecord] = []
        func feed(_ text: String) {
            Array(text.utf8).withUnsafeBytes { scanner.feed($0) { records.append($0) } }
        }
        func heldBytes() -> [UInt8] {
            Mirror(reflecting: scanner).children.compactMap { $0.value as? [UInt8] }.flatMap { $0 }
        }
        feed(#"{"type":"turn_context","payload":{"model":"gpt-6.1-"#)
        XCTAssertEqual(heldBytes().filter { $0 != 0 }, Array("gpt-6.1-".utf8))
        feed("sol\"}}\n")
        XCTAssertEqual(records.first?.model, "Sol")
        XCTAssertTrue(heldBytes().allSatisfy { $0 == 0 })
        feed(#"{"payload":{"model":"gpt-6-astra"}!"#)
        // Sofort bei der kaputten Zeile löschen, nicht erst beim nächsten LF.
        XCTAssertTrue(heldBytes().allSatisfy { $0 == 0 })
        feed("\n")
        feed(#"{"payload":{"message":"erfundener Text"#)
        XCTAssertTrue(heldBytes().allSatisfy { $0 == 0 })
        feed("\"}}\n")
        XCTAssertTrue(heldBytes().allSatisfy { $0 == 0 })
        XCTAssertEqual(records.count, 2)
    }

    func testMonotonicTimeAndRepeatedStart() {
        let builder = build(line("task_complete", 0) + line("task_started", 10) + line("other", 20) + line("task_started", 15) + line("turn_context", 18) + line("task_complete", 19))
        XCTAssertEqual(builder.timeline.turns, [RunTurn(start: base + 10, end: base + 20), RunTurn(start: base + 20, end: base + 20, model: "Sol", effort: .medium)])
        XCTAssertEqual(builder.timeline.lastLine, base + 20)
        let pieces = builder.segments(now: base + 5, alive: true, end: nil, interactive: true)
        XCTAssertTrue(pieces.allSatisfy { $0.start <= base + 5 && ($0.end ?? base + 5) <= base + 5 && $0.start <= ($0.end ?? base + 5) })
    }
}
