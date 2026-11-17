import XCTest
import Darwin
@testable import Headroom

final class TranscriptHistoryTests: XCTestCase {
    private let now: TimeInterval = 1_767_240_000
    private let mib = 1_048_576

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func line(_ age: TimeInterval = 100, type: String = "assistant", padding: Int = 0,
                      model: String = "sonnet") -> String {
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: now - age))
        return "{\"type\":\"\(type)\",\"message\":{\"model\":\"\(model)\",\"content\":\"\(String(repeating: "x", count: padding))\"},\"timestamp\":\"\(stamp)\",\"effort\":\"high\"}\n"
    }

    private func file(_ text: String) throws -> URL {
        let url = try folder().appendingPathComponent("synthetic.jsonl")
        try Data(text.utf8).write(to: url)
        return url
    }

    private func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func history(_ cursor: HistoryCursor) -> ChatHistory {
        cursor.builder.history(runs: [], now: now)
    }

    private func control() throws {
        let url = try file(line(200, type: "user") + line())
        let cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now))
        XCTAssertTrue(cursor.loaded)
        XCTAssertEqual(history(cursor).lastEvent, now - 100)
        XCTAssertEqual(history(cursor).lastPrompt, 0)
        XCTAssertFalse(history(cursor).phases.isEmpty)
    }

    func testBuildStopsAfterOldLine() throws {
        let old = line(7200, padding: 4096)
        let young = line(1800, type: "user") + line()
        let url = try file(String(repeating: old, count: 3 * mib / old.utf8.count) + young)
        var budget = Int.max
        let cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now, budget: &budget))
        XCTAssertTrue(cursor.loaded)
        XCTAssertNil(history(cursor).loadedFrom)
        XCTAssertLessThan(Int.max - budget, mib + 2 * TranscriptHistoryReader.jump)
        XCTAssertEqual(history(cursor).lastEvent, now - 100)
    }

    func testBuildCapsAtMaxBack() throws {
        let young = line(100, padding: 4096)
        let url = try file(String(repeating: young, count: 26 * mib / young.utf8.count + 1))
        var budget = Int.max
        let cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now, budget: &budget))
        let total = Int.max - budget
        let forward = Int(cursor.readOffset - cursor.forwardStart)
        XCTAssertNotNil(history(cursor).loadedFrom)
        XCTAssertLessThanOrEqual(total - forward, TranscriptHistoryReader.maxBack + TranscriptHistoryReader.jump)
        XCTAssertTrue(cursor.loaded)
        try control()
    }

    func testBuildHugeLineBetweenJumps() throws {
        let url = try file(line(7200) + line(200, type: "user", padding: 2 * mib) + line())
        let cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now))
        XCTAssertEqual(history(cursor).lastPrompt, Int64(line(7200).utf8.count))
        XCTAssertEqual(history(cursor).lastModel, .sonnet)
        XCTAssertEqual(history(cursor).lastEvent, now - 100)
    }

    func testBuildLastStampOlderThanWindow() throws {
        try control()
        let url = try file(line(10800) + String(repeating: "{\"type\":\"system\"}\n", count: 3))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now)], ofItemAtPath: url.path)
        var budget = Int.max
        let cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now, budget: &budget))
        XCTAssertTrue(cursor.loaded)
        XCTAssertTrue(history(cursor).phases.isEmpty)
        XCTAssertNil(history(cursor).loadedFrom)
        XCTAssertLessThanOrEqual(Int.max - budget, 2 * TranscriptHistoryReader.jump)
    }

    func testBuildResumesWithinBudget() throws {
        let young = line(100, padding: 4096)
        let url = try file(line(200, type: "user") + String(repeating: young, count: 6 * mib / young.utf8.count))
        let expected = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now))
        var budget = mib
        var cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now, budget: &budget))
        XCTAssertFalse(cursor.loaded)
        var calls = 1
        while !cursor.loaded && calls < 40 {
            XCTAssertLessThanOrEqual(mib - budget, mib + TranscriptHistoryReader.jump)
            budget = mib
            XCTAssertEqual(TranscriptHistoryReader.advance(&cursor, path: url.path, now: now, budget: &budget), .advanced)
            calls += 1
        }
        XCTAssertGreaterThan(calls, 2)
        XCTAssertTrue(cursor.loaded)
        XCTAssertEqual(history(cursor), history(expected))
        XCTAssertEqual(cursor.readOffset, expected.readOffset)
    }

    func testAdvanceReadsOnlyNewBytes() throws {
        let url = try file(line(200, type: "user"))
        var cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now))
        let extra = line()
        try append(extra, to: url)
        var budget = mib
        XCTAssertEqual(TranscriptHistoryReader.advance(&cursor, path: url.path, now: now, budget: &budget), .advanced)
        XCTAssertEqual(mib - budget, extra.utf8.count)
        XCTAssertEqual(history(cursor).lastEvent, now - 100)
        budget = 0
        XCTAssertEqual(TranscriptHistoryReader.advance(&cursor, path: url.path, now: now, budget: &budget), .unchanged)
        XCTAssertEqual(budget, 0)
    }

    func testAdvanceWithoutNewBytesIsUnchanged() throws {
        // Kein Allokationszähler vorhanden; hier nur den Leerlaufvertrag prüfen, keine Zeitgrenze erzwingen.
        for text in ["", line(), line() + "{\"type\":"] {
            let url = try file(text)
            var cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now))
            let before = cursor
            var budget = mib
            XCTAssertEqual(TranscriptHistoryReader.advance(&cursor, path: url.path, now: now, budget: &budget), .unchanged)
            XCTAssertEqual(cursor, before)
            XCTAssertEqual(budget, mib)
        }
    }

    func testAdvanceIncompleteLineWaits() throws {
        let first = line(200, type: "user")
        let extra = line()
        let cut = extra.index(extra.startIndex, offsetBy: extra.count / 2)
        let url = try file(first + extra[..<cut])
        var cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now))
        XCTAssertEqual(cursor.readOffset, Int64(first.utf8.count))
        XCTAssertEqual(history(cursor).lastEvent, now - 200)
        try append(String(extra[cut...]), to: url)
        var budget = mib
        XCTAssertEqual(TranscriptHistoryReader.advance(&cursor, path: url.path, now: now, budget: &budget), .advanced)
        XCTAssertEqual(history(cursor).lastEvent, now - 100)
        XCTAssertEqual(history(cursor).phases.count, 1)
    }

    private func rebuild(_ change: (URL) throws -> Void) throws {
        let url = try file(line(200, type: "user") + line())
        var cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now))
        let before = cursor
        try change(url)
        var budget = mib
        XCTAssertEqual(TranscriptHistoryReader.advance(&cursor, path: url.path, now: now, budget: &budget), .rebuild)
        XCTAssertEqual(cursor, before)
        XCTAssertEqual(budget, mib)
        try control()
    }

    func testAdvanceRebuildOnTruncate() throws {
        try rebuild { try Data().write(to: $0) }
    }

    func testAdvanceRebuildOnReplace() throws {
        try rebuild { try Data(self.line().utf8).write(to: $0, options: .atomic) }
    }

    func testAdvanceRebuildOnGrowthBeyondMaxBack() throws {
        try rebuild { url in
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(TranscriptHistoryReader.maxBack + 4096))
        }
    }

    func testAdvanceGrowthExactlyMaxBackIsAdvanced() throws {
        let url = try file(line())
        var cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now))
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(cursor.readOffset) + UInt64(TranscriptHistoryReader.maxBack))
        var budget = 1
        XCTAssertEqual(TranscriptHistoryReader.advance(&cursor, path: url.path, now: now, budget: &budget), .advanced)
        XCTAssertEqual(budget, 0)
    }

    func testAdvanceGrowthMaxBackPlusOneRebuilds() throws {
        try rebuild { url in
            let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber
            let offset = try XCTUnwrap(size).uint64Value
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.truncate(atOffset: offset + UInt64(TranscriptHistoryReader.maxBack) + 1)
        }
    }

    func testSymlinkRefused() throws {
        try control()
        let url = try file(line())
        let link = url.deletingLastPathComponent().appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        var budget = mib
        XCTAssertNil(TranscriptHistoryReader.build(path: link.path, now: now, budget: &budget))
        XCTAssertNil(TranscriptHistoryReader.agentStart(path: link.path, budget: &budget))
        XCTAssertNil(TranscriptHistoryReader.build(path: url.deletingLastPathComponent().path, now: now))
        XCTAssertEqual(budget, mib)
        let start = try XCTUnwrap(TranscriptHistoryReader.agentStart(path: url.path, budget: &budget))
        XCTAssertNotNil(TranscriptHistoryReader.agentRun(path: url.path, id: "a", start: start, budget: &budget))
        XCTAssertNil(TranscriptHistoryReader.agentRun(path: link.path, id: "a", start: start, budget: &budget))
    }

    func testEmptyFile() throws {
        try control()
        let url = try file("")
        var budget = mib
        let cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now, budget: &budget))
        XCTAssertTrue(cursor.loaded)
        XCTAssertNil(cursor.searchFrom)
        XCTAssertEqual(cursor.readOffset, 0)
        XCTAssertEqual(budget, mib)
    }

    func testAgentStartReadsHeadOnce() throws {
        let first = line(200, padding: 200 * 1024)
        let url = try file(first + line(100, padding: 3 * mib) + line(10, model: "opus"))
        var budget = mib
        let start = try XCTUnwrap(TranscriptHistoryReader.agentStart(path: url.path, budget: &budget))
        XCTAssertEqual(start.start, now - 200)
        XCTAssertLessThanOrEqual(mib - budget, TranscriptHistoryReader.jump)
        budget = mib
        let run = try XCTUnwrap(TranscriptHistoryReader.agentRun(path: url.path, id: "a", start: start, budget: &budget))
        XCTAssertLessThanOrEqual(mib - budget, 65_536)
        XCTAssertEqual(run.end, now - 10)
        XCTAssertEqual(run.model, .opus)
        XCTAssertEqual(run.effort, .high)
        XCTAssertFalse(run.running)
        budget = 0
        XCTAssertNil(TranscriptHistoryReader.agentStart(path: url.path, budget: &budget))
        XCTAssertNil(TranscriptHistoryReader.agentRun(path: url.path, id: "a", start: start, budget: &budget))
        let tooLate = try file(line(200, padding: TranscriptHistoryReader.maxHead) + line())
        budget = 2 * mib
        XCTAssertNil(TranscriptHistoryReader.agentStart(path: tooLate.path, budget: &budget))
        XCTAssertEqual(2 * mib - budget, TranscriptHistoryReader.maxHead)
    }

    func testAgentTailAtConfirmedLineStartKeepsWholeLine() throws {
        let base = line(10, model: "opus")
        let tail = line(10, padding: TranscriptDirectory.tailBytes - base.utf8.count, model: "opus")
        XCTAssertEqual(tail.utf8.count, TranscriptDirectory.tailBytes)
        let url = try file(line(200) + tail)
        var budget = mib
        let start = try XCTUnwrap(TranscriptHistoryReader.agentStart(path: url.path, budget: &budget))
        budget = TranscriptDirectory.tailBytes
        let run = TranscriptHistoryReader.agentRun(path: url.path, id: "a", start: start, budget: &budget)
        XCTAssertEqual(run?.end, now - 10)
        XCTAssertEqual(run?.model, .opus)
        XCTAssertEqual(budget, 0)
    }

    func testAgentTailInsideLineStillSkipsPartialLine() throws {
        // Der Tail sieht wie JSON aus, sein voriges Byte bestätigt aber keinen Zeilenanfang.
        let base = line(10)
        let tail = line(10, padding: TranscriptDirectory.tailBytes - base.utf8.count)
        let url = try file(line(200) + "x" + tail)
        var budget = mib
        let start = try XCTUnwrap(TranscriptHistoryReader.agentStart(path: url.path, budget: &budget))
        budget = TranscriptDirectory.tailBytes
        XCTAssertNil(TranscriptHistoryReader.agentRun(path: url.path, id: "a", start: start, budget: &budget))
        XCTAssertEqual(budget, 0)
        try control()
    }

    func testAgentRunNewIdentityIsNil() throws {
        let url = try file(line())
        var budget = mib
        let start = try XCTUnwrap(TranscriptHistoryReader.agentStart(path: url.path, budget: &budget))
        XCTAssertNotNil(TranscriptHistoryReader.agentRun(path: url.path, id: "a", start: start, budget: &budget))
        try Data(line().utf8).write(to: url, options: .atomic)
        budget = mib
        XCTAssertNil(TranscriptHistoryReader.agentRun(path: url.path, id: "a", start: start, budget: &budget))
        XCTAssertEqual(budget, mib)
    }

    func testAgentRunNoTimestamp() throws {
        let url = try file(line())
        var budget = mib
        let start = try XCTUnwrap(TranscriptHistoryReader.agentStart(path: url.path, budget: &budget))
        XCTAssertNotNil(TranscriptHistoryReader.agentRun(path: url.path, id: "a", start: start, budget: &budget))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data("{\"type\":\"assistant\"}\n".utf8))
        try handle.close()
        XCTAssertNil(TranscriptHistoryReader.agentRun(path: url.path, id: "a", start: start, budget: &budget))
        XCTAssertNil(TranscriptHistoryReader.agentStart(path: url.path, budget: &budget))
    }

    func testMetaHelperMatchesScan() throws {
        let root = try folder()
        let agents = root.appendingPathComponent("project/session/subagents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        let directory = TranscriptDirectory(url: root)
        let path = try XCTUnwrap(directory.agentFilePath(slug: "project", sessionId: "session", id: "a"))
        try Data(line().utf8).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now)], ofItemAtPath: path)
        let metaURL = agents.appendingPathComponent("agent-a.meta.json")
        try Data(#"{"agentType":"worker","description":"Synthetic task","model":"sonnet","effort":"high"}"#.utf8).write(to: metaURL)
        let result = try XCTUnwrap(directory.meta(slug: "project", sessionId: "session", id: "a"))
        XCTAssertFalse(result.finished)
        var memory = SubagentMemory()
        let scan = directory.scanSubagents(slug: "project", sessionId: "session", ids: ["a"], skip: [], now: Date(timeIntervalSince1970: now), memory: &memory)
        XCTAssertEqual(memory.metas["a"], result.meta)
        XCTAssertEqual(scan.running.count, 1)
        XCTAssertEqual(scan.metaReads, 1)
        try Data(#"{"finished":true}"#.utf8).write(to: metaURL)
        XCTAssertEqual(directory.meta(slug: "project", sessionId: "session", id: "a")?.finished, true)
        let finished = directory.scanSubagents(slug: "project", sessionId: "session", ids: ["a"], skip: [], now: Date(timeIntervalSince1970: now), memory: &memory)
        XCTAssertTrue(finished.running.isEmpty)
        XCTAssertTrue(memory.finished.contains("a"))
        XCTAssertNil(directory.agentFilePath(slug: "../project", sessionId: "session", id: "a"))
        XCTAssertNil(directory.meta(slug: "project", sessionId: "session", id: "../a"))
        let nested = agents.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: nested.appendingPathComponent("agent-b.meta.json"))
        XCTAssertEqual(directory.subagentIDs(slug: "project", sessionId: "session"), ["a"])
    }

    func testLineStartingExactlyAtReadOffsetKept() throws {
        let first = line(200, type: "user")
        let second = line(100, type: "user")
        let third = line(10)
        let url = try file(first + second + third)
        let built = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now))
        XCTAssertEqual(history(built).phases.first?.start, now - 200)
        XCTAssertEqual(history(built).lastPrompt, Int64(first.utf8.count))
        XCTAssertEqual(history(built).phases.last?.promptOffset, Int64(first.utf8.count))
        let base = line(7200, model: "opus")
        let exact = line(7200, padding: TranscriptHistoryReader.jump - base.utf8.count, model: "opus")
        XCTAssertEqual(exact.utf8.count, TranscriptHistoryReader.jump)
        let boundary = try file(first + exact)
        var searchBudget = Int.max
        let searched = try XCTUnwrap(TranscriptHistoryReader.build(path: boundary.path, now: now, budget: &searchBudget))
        XCTAssertEqual(Int.max - searchBudget, 2 * (TranscriptHistoryReader.jump + 1))
        XCTAssertEqual(history(searched).lastEvent, now - 7200)
        XCTAssertEqual(history(searched).lastModel, .opus)
        XCTAssertEqual(searched.readOffset, Int64(first.utf8.count + exact.utf8.count))
        for (offset, prompt) in [(first.utf8.count, first.utf8.count), (first.utf8.count + 10, -1)] {
            var cursor = HistoryCursor(identity: built.identity, readOffset: Int64(offset), builder: HistoryBuilder(), searchFrom: nil, loaded: false)
            var budget = mib
            XCTAssertEqual(TranscriptHistoryReader.advance(&cursor, path: url.path, now: now, budget: &budget), .advanced)
            XCTAssertEqual(history(cursor).lastPrompt, prompt < 0 ? nil : Int64(prompt))
            XCTAssertEqual(history(cursor).lastEvent, now - 10)
            if prompt >= 0 { XCTAssertEqual(history(cursor).phases.first?.promptOffset, Int64(prompt)) }
        }
    }

    func testBudgetEndsBeforeFirstNewlineKeepsSkipping() throws {
        // Die zweite Variante sähe bei verlorenem Überspring-Zustand wie eine gültige Eingabe aus.
        for first in [line(200, type: "user", padding: 2 * mib),
                      String(repeating: "x", count: 100) + line(200, type: "user")] {
            let url = try file(first + line(100, type: "user") + line(10))
            let built = try XCTUnwrap(TranscriptHistoryReader.build(path: url.path, now: now))
            var cursor = HistoryCursor(identity: built.identity, readOffset: 100, builder: HistoryBuilder(), searchFrom: nil, loaded: false)
            var budget = 1
            _ = TranscriptHistoryReader.advance(&cursor, path: url.path, now: now, budget: &budget)
            XCTAssertFalse(cursor.loaded)
            XCTAssertNil(history(cursor).lastEvent)
            for _ in 0..<20 where !cursor.loaded {
                budget = TranscriptHistoryReader.jump
                _ = TranscriptHistoryReader.advance(&cursor, path: url.path, now: now, budget: &budget)
            }
            XCTAssertTrue(cursor.loaded)
            XCTAssertEqual(history(cursor).lastPrompt, Int64(first.utf8.count))
            XCTAssertEqual(history(cursor).lastEvent, now - 10)
            XCTAssertEqual(history(cursor).phases.count, 1)
        }
        try control()
    }

    func testBenchRealTranscript() throws {
        guard let path = ProcessInfo.processInfo.environment["HEADROOM_HISTORY_BENCH"], !path.isEmpty else {
            throw XCTSkip("Messhilfe nur bei explizitem Opt-in")
        }
        try Self.bench(path: path)
    }
}

private extension TranscriptHistoryTests {
    static func bench(path: String) throws {
        let now = Date().timeIntervalSince1970
        var budget = Int.max
        let begin = DispatchTime.now().uptimeNanoseconds
        let built = try XCTUnwrap(TranscriptHistoryReader.build(path: path, now: now, budget: &budget))
        let ms = Double(DispatchTime.now().uptimeNanoseconds - begin) / 1_000_000
        let bytes = Int.max - budget
        var times: [Double] = []
        budget = 4_194_304
        let first = DispatchTime.now().uptimeNanoseconds
        var cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: path, now: now, budget: &budget))
        times.append(Double(DispatchTime.now().uptimeNanoseconds - first) / 1_000_000)
        while !cursor.loaded {
            budget = 4_194_304
            let tick = DispatchTime.now().uptimeNanoseconds
            let result = TranscriptHistoryReader.advance(&cursor, path: path, now: now, budget: &budget)
            XCTAssertEqual(result, .advanced)
            guard result == .advanced else { return }
            times.append(Double(DispatchTime.now().uptimeNanoseconds - tick) / 1_000_000)
        }
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        let info = try XCTUnwrap(FileIdentity.of(descriptor: descriptor))
        XCTAssertTrue(info.regular)
        XCTAssertEqual(info.identity, built.identity)
        guard info.regular, info.identity == built.identity else { return }
        var buffer = [UInt8](repeating: 0, count: TranscriptHistoryReader.jump)
        var offset = built.forwardStart
        var scan = TranscriptScan(startOffset: offset, skipFirstPartial: offset > 0)
        var records = 0
        var classes = [Int](repeating: 0, count: 5)
        while offset < built.readOffset {
            let count = buffer.withUnsafeMutableBytes {
                pread(descriptor, $0.baseAddress, min($0.count, Int(built.readOffset - offset)), off_t(offset))
            }
            XCTAssertGreaterThan(count, 0)
            guard count > 0 else { break }
            buffer.withUnsafeBytes { raw in
                scan.feed(UnsafeRawBufferPointer(rebasing: raw[..<count])) { record in
                    records += 1
                    guard record.kind == .user, !record.sidechain else { return }
                    let category = record.isInput ? (record.human ? 0 : 1)
                        : record.compact ? 2 : record.origin && !record.human ? 3 : 4
                    classes[category] += 1
                }
            }
            offset += Int64(count)
        }
        let phases = built.builder.history(runs: [], now: now).phases.count
        let estimatedForwardBlocks = (Int(info.size - built.forwardStart) + TranscriptHistoryReader.jump - 1) / TranscriptHistoryReader.jump
        // Die optierte Messhilfe gibt nur Messwerte mit Bezeichnung aus, niemals Pfade oder Inhalte.
        print(bytes, ms, bytes > 0 ? ms * 10_000_000 / Double(bytes) : 0, records, phases,
              "geschätzte Vorwärtsblöcke", estimatedForwardBlocks)
        print(times.count, times.reduce(0, +) / Double(times.count), times.max() ?? 0)
        print(classes[0], classes[1], classes[2], classes[3], classes[4])
    }
}
