import XCTest
import Darwin
@testable import Headroom

final class TranscriptScanTests: XCTestCase {
    // Alle Bytes sind erfunden; keine Transkriptdateien werden geöffnet.
    private func scan(_ text: String, chunk: Int = 262_144, start: Int64 = 0,
                      skip: Bool = false) -> (records: [ScanRecord], consumed: Int64) {
        scan(Array(text.utf8), chunk: chunk, start: start, skip: skip)
    }

    private func scan(_ bytes: [UInt8], chunk: Int = 262_144, start: Int64 = 0,
                      skip: Bool = false) -> (records: [ScanRecord], consumed: Int64) {
        var scanner = TranscriptScan(startOffset: start, skipFirstPartial: skip)
        var records: [ScanRecord] = []
        bytes.withUnsafeBytes { raw in
            for index in stride(from: 0, to: bytes.count, by: chunk) {
                scanner.feed(UnsafeRawBufferPointer(rebasing: raw[index..<min(index + chunk, bytes.count)])) {
                    records.append($0)
                }
            }
        }
        return (records, scanner.consumedOffset)
    }

    private func control(file: StaticString = #filePath, line: UInt = #line) {
        let result = scan("{\"type\":\"user\",\"origin\":{\"kind\":\"human\"},\"effort\":\"high\"}\n", chunk: 1)
        XCTAssertEqual(result.records.count, 1, file: file, line: line)
        XCTAssertEqual(result.records.first?.isInput, true, file: file, line: line)
        XCTAssertEqual(result.records.first?.effort, .high, file: file, line: line)
    }

    func testReadsStructureFields() throws {
        let text = """
        {"type":"user","timestamp":"2026-01-01T00:00:00Z","isSidechain":true,"isMeta":true,"isCompactSummary":true,"toolUseResult":{},"origin":{"kind":"human"},"effort":"high","permissionMode":"plan"}
        {"type":"assistant","timestamp":"2026-01-01T00:00:01Z","isSidechain":false,"isMeta":false,"isCompactSummary":false,"toolUseResult":null,"origin":null,"message":{"model":"claude-opus-4-1","stop_reason":"end_turn"},"effort":"max","permissionMode":"default"}
        """ + "\n"
        let records = scan(text, chunk: 3).records
        XCTAssertEqual(records.count, 2)
        let user = try XCTUnwrap(records.first)
        XCTAssertEqual(user.kind, .user)
        XCTAssertEqual(user.time, 1_767_225_600)
        XCTAssertTrue(user.sidechain && user.meta && user.compact && user.toolResult && user.origin && user.human)
        XCTAssertEqual(user.effort, .high)
        XCTAssertEqual(user.plan, true)
        let assistant = try XCTUnwrap(records.last)
        XCTAssertEqual(assistant.kind, .assistant)
        XCTAssertEqual(assistant.time, 1_767_225_601)
        XCTAssertFalse(assistant.sidechain || assistant.meta || assistant.compact || assistant.toolResult || assistant.origin || assistant.human)
        XCTAssertEqual(assistant.model, .opus)
        XCTAssertEqual(assistant.effort, .max)
        XCTAssertEqual(assistant.plan, false)
        XCTAssertTrue(assistant.endTurn)
        XCTAssertEqual(Effort.allCases.sorted(), [.low, .medium, .high, .xhigh, .max])
        XCTAssertNil(FileIdentity.of(descriptor: -1))
        XCTAssertNotNil(FileIdentity.of(descriptor: STDOUT_FILENO))
    }

    func testTimestampAfterMessage() {
        for text in ["\"message\":{\"model\":\"sonnet\"},\"timestamp\":\"2026-01-01T00:00:00Z\"",
                     "\"timestamp\":\"2026-01-01T00:00:00Z\",\"message\":{\"model\":\"sonnet\"}"] {
            let record = scan("{" + text + "}\n", chunk: 1).records.first
            XCTAssertEqual(record?.time, 1_767_225_600)
            XCTAssertEqual(record?.model, .sonnet)
        }
    }

    func testModelInToolInputIgnored() throws {
        control()
        let record = scan(#"{"message":{"content":[{"input":{"model":"claude-haiku-4-5"}}],"model":"sonnet"},"toolUseResult":{"model":"haiku"},"model":"opus"}"# + "\n").records.first
        XCTAssertEqual(record?.model, .sonnet)
        XCTAssertTrue(record?.toolResult == true)
        let ignored = try XCTUnwrap(scan(#"{"message":{"content":[{"input":{"model":"haiku"}}]},"toolUseResult":{"model":"opus"}}"# + "\n").records.first)
        XCTAssertNil(ignored.model)
    }

    func testOriginKindOnlyUnderOrigin() {
        control()
        let record = scan(#"{"type":"user","message":{"kind":"human"}}"# + "\n").records.first
        XCTAssertEqual(record?.human, false)
        XCTAssertEqual(record?.origin, false)
    }

    func testIsInput() {
        let cases: [(String, Bool)] = [
            (#""origin":{"kind":"human"}"#, true),
            (#""permissionMode":"plan","promptSource":"fake","turnOrigin":"fake""#, true),
            ("", true), (#""origin":{"kind":"task-notification"}"#, false),
            (#""origin":{"kind":"peer"},"isMeta":true"#, false),
            (#""origin":{}"#, false), (#""origin":null"#, true),
            (#""isMeta":true"#, false), (#""toolUseResult":{}"#, false),
            (#""isCompactSummary":true"#, false)]
        for (fields, expected) in cases {
            XCTAssertEqual(scan("{\"type\":\"user\"" + (fields.isEmpty ? "" : "," + fields) + "}\n", chunk: 2).records.first?.isInput, expected)
        }
        XCTAssertEqual(scan("{\"type\":\"assistant\"}\n").records.first?.isInput, false)
    }

    func testOriginAndCompactFields() {
        control()
        for (origin, expected) in [("{}", true), ("null", false), (#""fake""#, false)] {
            for compact in ["true", "false", "null"] {
                let record = scan("{\"origin\":\(origin),\"isCompactSummary\":\(compact)}\n").records.first
                XCTAssertEqual(record?.origin, expected)
                XCTAssertEqual(record?.compact, compact == "true")
            }
        }
        XCTAssertEqual(scan("{}\n").records.first?.compact, false)
    }

    func testSyntheticModel() throws {
        control()
        XCTAssertEqual(scan("{\"message\":{\"model\":\"sonnet\"}}\n").records.first?.model, .sonnet)
        let record = try XCTUnwrap(scan("{\"message\":{\"model\":\"<synthetic>\"}}\n").records.first)
        XCTAssertNil(record.model)
        XCTAssertEqual(record.synthetic, true)
        XCTAssertNil(ModelAlias.of(raw: "<synthetic>"))
    }

    func testUnknownFamilyIsOther() {
        XCTAssertEqual(ModelAlias.of(raw: "claude-sonnet-4-5"), .sonnet)
        for family in ["fable", "opus", "sonnet", "haiku"] {
            for suffix in ["", "-4", "-4-5", "-4-20260101", "-4-5-20260101", "-444", "-4-555", "-4-5-6", "-4-"] {
                let raw = suffix.isEmpty ? family : "claude-" + family + suffix
                XCTAssertEqual(scan("{\"message\":{\"model\":\"\(raw)\"}}\n", chunk: 1).records.first?.model,
                               ModelAlias.of(raw: raw))
            }
        }
        for raw in ["claude-future-9-1", "invalid value", "inherit", ""] {
            XCTAssertEqual(ModelAlias.of(raw: raw), .other)
            XCTAssertEqual(scan("{\"message\":{\"model\":\"\(raw)\"}}\n").records.first?.model, .other)
        }
        XCTAssertEqual(ModelAlias.allCases.map(\.display), ["Fable", "Opus", "Sonnet", "Haiku", "Other"])
    }

    func testEffortAndPlan() throws {
        for effort in Effort.allCases {
            XCTAssertEqual(scan("{\"effort\":\"\(effort.rawValue)\"}\n").records.first?.effort, effort)
        }
        XCTAssertEqual(scan("{\"permissionMode\":\"plan\"}\n").records.first?.plan, true)
        XCTAssertEqual(scan("{\"permissionMode\":\"default\"}\n").records.first?.plan, false)
        XCTAssertNil(try XCTUnwrap(scan("{}\n").records.first).plan)
        XCTAssertNil(try XCTUnwrap(scan("{\"message\":{\"effort\":\"high\",\"permissionMode\":\"plan\"}}\n").records.first).effort)
        XCTAssertNil(try XCTUnwrap(scan("{\"effort\":true}\n").records.first).effort)
        for value in ["false", "true", "0", "\"fake\"", "{}", "[]", "null"] {
            XCTAssertEqual(scan("{\"toolUseResult\":\(value)}\n", chunk: 1).records.first?.toolResult, value != "null")
        }
        for value in ["false", "true", "null", "\"true\""] {
            let record = scan("{\"isMeta\":\(value),\"isSidechain\":\(value)}\n", chunk: 1).records.first
            XCTAssertEqual(record?.meta, value == "true")
            XCTAssertEqual(record?.sidechain, value == "true")
        }
    }

    func testLongValueInvalid() throws {
        control()
        for count in [64, 65] {
            let value = String(repeating: "x", count: count)
            let record = try XCTUnwrap(scan("{\"effort\":\"\(value)\",\"permissionMode\":\"\(value)\",\"origin\":{\"kind\":\"\(value)\"},\"message\":{\"model\":\"\(value)\"}}\n", chunk: 7).records.first)
            XCTAssertNil(record.effort)
            XCTAssertEqual(record.plan, count == 64 ? false : nil)
            XCTAssertEqual(record.model, count == 64 ? .other : nil)
            XCTAssertEqual(record.isInput, false)
        }
        XCTAssertEqual(scan("{\"type\":\"user\",\"origin\":{\"kind\":\"\(String(repeating: "x", count: 65))\"}}\n").records.first?.isInput, false)
    }

    func testEscapedValueInvalid() throws {
        control()
        for fields in [#""effort":"h\u0069gh""#, #""permissionMode":"pl\u0061n""#,
                       #""message":{"model":"son\u006eet"}"#, #""type":"us\u0065r""#] {
            let record = try XCTUnwrap(scan("{" + fields + "}\n", chunk: 1).records.first)
            XCTAssertNil(record.effort)
            XCTAssertNil(record.plan)
            XCTAssertNil(record.model)
            XCTAssertEqual(record.kind, .other)
        }
        XCTAssertEqual(scan(#"{"type":"user","origin":{"kind":"hum\u0061n"}}"# + "\n").records.first?.isInput, false)
        XCTAssertNil(try XCTUnwrap(scan(#"{"eff\u006frt":"high"}"# + "\n").records.first).effort)
    }

    func testHugeLineAcrossChunks() {
        let text = "{\"message\":{\"content\":\"" + String(repeating: "x", count: 2 * 1_048_576) +
            "\",\"model\":\"sonnet\"},\"timestamp\":\"2026-01-01T00:00:00Z\",\"effort\":\"high\"}\n"
        let small = scan(text, chunk: 7)
        let large = scan(text, chunk: TranscriptScan.chunkBytes)
        XCTAssertEqual(small.records.count, 1)
        XCTAssertEqual(small.records, large.records)
        XCTAssertEqual(small.records.first?.model, .sonnet)
        XCTAssertEqual(small.records.first?.time, 1_767_225_600)
        XCTAssertEqual(small.records.first?.effort, .high)
        XCTAssertEqual(small.consumed, Int64(text.utf8.count))
    }

    func testBrokenLineSkipped() {
        control()
        let broken = ["{\"type\":\"user\"", "{\"x\":\"unfinished", "{]}", "{}{}", "{\"x\":tru}",
                      "{\"x\":1,}", "{\"x\":[1,]}", "{\"x\" 1}", "{\"x\":01}", "[]", "{\"x\":\"bad\\q\"}",
                      "{\"x\":trueX}", "{\"x\":-}", "{\"x\":1.}", "{\"x\":1e+}", "{\"x\":\"\\u00X0\"}"]
        for prefix in broken {
            let result = scan(prefix + "\n{\"type\":\"user\"}\n", chunk: 1)
            XCTAssertEqual(result.records.count, 1)
            XCTAssertEqual(result.records.first?.kind, .user)
            XCTAssertEqual(result.records.first?.offset, Int64(prefix.utf8.count + 1))
        }
        for invalid: [UInt8] in [[0x80], [0xC0, 0xAF], [0xE0, 0x80, 0x80], [0xED, 0xA0, 0x80],
                                 [0xF4, 0x90, 0x80, 0x80], [0xF0, 0x9F], [0]] {
            let bytes = Array("{\"x\":\"".utf8) + invalid + Array("\"}\n{}\n".utf8)
            XCTAssertEqual(scan(bytes, chunk: 1).records.count, 1)
        }
        XCTAssertEqual(scan("{\"x\":[0,-12,3.5,1e2,-2.5E-3,true,false,null,{}]}\n", chunk: 1).records.count, 1)
    }

    func testQuoteAndBracketInsideStrings() {
        let record = scan(#"{"message":{"content":["{\"x\"}","]","\\","ä🙂"],"model":"haiku"},"effort":"low"}"# + "\n", chunk: 1).records.first
        XCTAssertEqual(record?.model, .haiku)
        XCTAssertEqual(record?.effort, .low)
    }

    func testSkipFirstPartial() {
        control()
        let prefix = "{\"type\":\"assistant\"}\n"
        let result = scan(prefix + "{\"type\":\"user\"}\n", chunk: 2, start: 40, skip: true)
        XCTAssertEqual(result.records.count, 1)
        XCTAssertEqual(result.records.first?.kind, .user)
        XCTAssertEqual(result.records.first?.offset, 40 + Int64(prefix.utf8.count))
        XCTAssertEqual(scan(prefix, skip: true).records.count, 0)
    }

    func testIncompleteLastLineNotEmitted() {
        control()
        let complete = "{\"type\":\"user\"}\n"
        let result = scan(complete + "{\"type\":\"assistant\"}", chunk: 1, start: 90)
        XCTAssertEqual(result.records.count, 1)
        XCTAssertEqual(result.consumed, 90 + Int64(complete.utf8.count))
        XCTAssertEqual(scan("{}", start: 90).consumed, 90)
        var scanner = TranscriptScan(startOffset: 0, skipFirstPartial: false)
        var records: [ScanRecord] = []
        Array("{}".utf8).withUnsafeBytes { scanner.feed($0) { records.append($0) } }
        XCTAssertTrue(records.isEmpty)
        [UInt8(10)].withUnsafeBytes { scanner.feed($0) { records.append($0) } }
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(scanner.consumedOffset, 3)
    }

    func testOffsetsAcrossChunks() {
        let text = "\n  {\"type\":\"user\"}\r\n{}\n\n{\"type\":\"assistant\"}\n"
        let expected: [Int64] = [101, 120, 124]
        for chunk in [1, 2, 7, 262_144] {
            let result = scan(text, chunk: chunk, start: 100)
            XCTAssertEqual(result.records.map(\.offset), expected)
            XCTAssertEqual(result.consumed, 100 + Int64(text.utf8.count))
        }
    }

    func testTimestampFormats() throws {
        let cases: [(String, Double?)] = [
            ("1970-01-01T00:00:00Z", 0), ("1969-12-31T23:59:59Z", -1),
            ("2026-01-01T00:00:00Z", 1_767_225_600),
            ("2026-01-01T00:00:00.123Z", 1_767_225_600.123),
            ("2026-01-01T00:00:00.123456789Z", 1_767_225_600.123456789),
            ("2028-02-29T00:00:00Z", 1_835_395_200), ("2000-02-29T00:00:00Z", 951_782_400),
            ("2026-01-01T00:00:00", nil), ("2026-02-30T00:00:00Z", nil),
            ("1900-02-29T00:00:00Z", nil), ("2026-13-01T00:00:00Z", nil),
            ("2026-01-00T00:00:00Z", nil), ("2026-01-01T24:00:00Z", nil),
            ("2026-01-01T00:60:00Z", nil), ("2026-01-01T00:00:60Z", nil),
            ("2026-01-01T00:00:00.Z", nil), ("2026-01-01T00:00:00.1234567890Z", nil)]
        for (value, expected) in cases {
            let record = try XCTUnwrap(scan("{\"timestamp\":\"\(value)\"}\n", chunk: 1).records.first)
            let actual = record.time
            if let expected { XCTAssertEqual(actual ?? .infinity, expected, accuracy: 0.000001) }
            else { XCTAssertNil(actual) }
        }
    }

    func testDeepNestingBounded() throws {
        // Mit dem Wurzelobjekt sind 63 Listen erlaubt, die 64. wird verworfen.
        for depth in [63, 64] {
            let text = "{\"x\":" + String(repeating: "[", count: depth) +
                String(repeating: "]", count: depth) + "}\n"
            XCTAssertEqual(scan(text, chunk: 7).records.count, depth == 63 ? 1 : 0)
        }
        let unfinished = String(repeating: "{\"x\":[", count: 50_000)
        let recovered = scan(unfinished + "\n{\"type\":\"user\"}\n", chunk: 31, start: 23)
        XCTAssertEqual(recovered.records.count, 1)
        let record = try XCTUnwrap(recovered.records.first)
        XCTAssertEqual(record.kind, .user)
        XCTAssertEqual(record.offset, 23 + Int64(unfinished.utf8.count + 1))

        var scanner = TranscriptScan(startOffset: 37, skipFirstPartial: false)
        var records: [ScanRecord] = []
        let chunk = [UInt8](repeating: 91, count: 65_536)
        let started = ProcessInfo.processInfo.systemUptime
        Array("{\"x\":".utf8).withUnsafeBytes { scanner.feed($0) { records.append($0) } }
        for _ in 0..<160 {
            chunk.withUnsafeBytes { scanner.feed($0) { records.append($0) } }
        }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 1)
        Array("\n{\"type\":\"user\"}\n".utf8).withUnsafeBytes { scanner.feed($0) { records.append($0) } }
        XCTAssertEqual(records.count, 1)
        let valid = try XCTUnwrap(records.first)
        XCTAssertEqual(valid.kind, .user)
        XCTAssertEqual(valid.offset, 37 + 5 + 10 * 1_048_576 + 1)
        XCTAssertEqual(scanner.consumedOffset, valid.offset + 16)
    }

    func testRandomBytesNeverCrash() throws {
        control()
        var state: UInt64 = 0xCAFE_1234
        func next() -> UInt64 { state = state &* 6_364_136_223_846_793_005 &+ 1; return state >> 32 }
        let templates = [
            #"{"message":{"content":{"model":"haiku","stop_reason":"end_turn","effort":"high","permissionMode":"plan","type":"user","timestamp":"2026-01-01T00:00:00Z","isMeta":true,"isSidechain":true,"isCompactSummary":true,"origin":{"kind":"human"},"toolUseResult":{}}},"x":"erfundener Text"}"#,
            #"{"message":{"model":"sonnet"},"effort":"high","x":"erfundener Text"}"#,
            #"{"type":"user","origin":{"kind":"human"},"effort":"high","x":[0,true,false,null,"ä🙂"]}"#
        ].map { Array($0.utf8) }
        let alphabet = Array(#"{}[]":,\u0123456789tfn"#.utf8) + Array(UInt8(128)...UInt8(255))
        var emittedRuns = 0, stringRuns = 0
        let started = ProcessInfo.processInfo.systemUptime
        for run in 0..<6000 {
            var bytes: [UInt8]
            if run < 4000 {
                bytes = templates[Int(next() % UInt64(templates.count))]
                let index = Int(next() % UInt64(bytes.count))
                switch run % 4 {
                case 0: bytes[index] ^= UInt8(1 << (next() % 8))
                case 1: bytes.insert(UInt8(truncatingIfNeeded: next()), at: index)
                case 2: bytes.remove(at: index)
                default: bytes.removeSubrange(index...)
                }
            } else {
                bytes = [123] + (0..<Int(next() % 513)).map { _ in alphabet[Int(next() % UInt64(alphabet.count))] }
            }
            // Eingefügte Zeilenumbrüche gehören zum Fremddatenfall; jede Ausgabe wird einzeln geprüft.
            let result = scan(bytes + [10] + Array("{\"type\":\"user\"}\n".utf8), chunk: 17)
            XCTAssertEqual(result.records.last?.kind, .user)
            XCTAssertEqual(result.records.last?.offset, Int64(bytes.count + 1))
            let mutatedRecords = result.records.filter { $0.offset < Int64(bytes.count + 1) }
            if !mutatedRecords.isEmpty {
                emittedRuns += 1
                // Eine ausgegebene Zeile mit diesem Präfix musste den Schlüssel-Zeichenkettenzustand durchlaufen.
                if bytes.starts(with: [123, 34]) && mutatedRecords.contains(where: { $0.offset == 0 }) {
                    stringRuns += 1
                }
            }
            for record in mutatedRecords {
                let tail = bytes.dropFirst(Int(record.offset))
                let line = Array(tail.prefix { $0 != 10 })
                let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line)) as? [String: Any])
                let message = root["message"] as? [String: Any] ?? [:]
                let origin = root["origin"] as? [String: Any] ?? [:]
                // Unabhängige Strukturprüfung: Felder aus fremder Tiefe dürfen nichts setzen.
                if message["model"] == nil { XCTAssertNil(record.model); XCTAssertFalse(record.synthetic) }
                if message["stop_reason"] == nil { XCTAssertFalse(record.endTurn) }
                if origin["kind"] == nil { XCTAssertFalse(record.human) }
                if root["type"] == nil { XCTAssertEqual(record.kind, .other) }
                if root["timestamp"] == nil { XCTAssertNil(record.time) }
                if root["effort"] == nil { XCTAssertNil(record.effort) }
                if root["permissionMode"] == nil { XCTAssertNil(record.plan) }
                if root["isMeta"] == nil { XCTAssertFalse(record.meta) }
                if root["isSidechain"] == nil { XCTAssertFalse(record.sidechain) }
                if root["isCompactSummary"] == nil { XCTAssertFalse(record.compact) }
                if root["toolUseResult"] == nil { XCTAssertFalse(record.toolResult) }
                if root["origin"] == nil { XCTAssertFalse(record.origin) }
            }
            XCTAssertEqual(result.consumed, Int64(bytes.count + 17))
        }
        XCTAssertGreaterThanOrEqual(emittedRuns, 500)
        XCTAssertGreaterThanOrEqual(stringRuns, 500)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 2)
    }
}
