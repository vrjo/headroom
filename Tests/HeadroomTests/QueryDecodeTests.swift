import XCTest
import HeadroomQueryCore

// Sollwerte für K2; die Positivkontrolle verhindert grüne Negativtests im Gerüst.
final class QueryDecodeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func valid(agents: Int = 1) -> Data {
        let agent = QueryAgent(tool: "claude", project: "project", chat: "chat", status: "busy",
                               ram: 1024, cpuPct: 25, procs: 3, model: "opus", effort: "high", subagents: 2)
        let system = QuerySystem(cpuPct: 150, cores: 8, ramUsed: 4096, ramTotal: 8192,
                                 pressure: 1, swapUsed: 512, watts: 20, gpuPct: 40, dcInWatts: 60)
        return QueryResponse(host: "mac", at: 1_800_000_000, system: system,
                             agents: Array(repeating: agent, count: agents),
                             apps: [QueryApp(name: "Editor", ram: 2048, cpuPct: 10)]).encoded()
    }

    private func run(_ data: Data, exit: Int32? = 0, timedOut: Bool = false,
                     truncated: Bool = false) -> Result<RemoteSnapshot, RemoteFailure> {
        return QueryDecode.outcome(exitCode: exit, timedOut: timedOut, truncated: truncated,
                                   stdout: data, receivedAt: now)
    }

    private func snapshot(_ data: Data, file: StaticString = #filePath,
                          line: UInt = #line) throws -> RemoteSnapshot {
        let value: RemoteSnapshot?
        switch run(data) {
        case .success(let decoded): value = decoded
        case .failure: value = nil
        }
        return try XCTUnwrap(value, "Gültige Antwort muss gelingen", file: file, line: line)
    }

    private func object() throws -> [String: Any] {
        return try XCTUnwrap(JSONSerialization.jsonObject(with: valid()) as? [String: Any])
    }

    private func encoded(_ object: [String: Any]) throws -> Data {
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private func changed(_ change: (inout [String: Any]) throws -> Void) throws -> Data {
        var root = try object()
        try change(&root)
        return try encoded(root)
    }

    private func system(_ fields: [String: Any]) throws -> Data {
        return try changed { root in
            var value = try XCTUnwrap(root["system"] as? [String: Any])
            value.merge(fields) { _, new in new }
            root["system"] = value
        }
    }

    private func agent(_ fields: [String: Any]) throws -> Data {
        return try changed { root in
            let rows = try XCTUnwrap(root["agents"] as? [[String: Any]])
            var value = try XCTUnwrap(rows.first)
            value.merge(fields) { _, new in new }
            root["agents"] = [value]
        }
    }

    private func firstAgent(_ data: Data) throws -> RemoteAgent {
        let value = try snapshot(data)
        XCTAssertEqual(value.agents?.count, 1)
        return try XCTUnwrap(value.agents?.first)
    }

    private func failure(_ data: Data, _ expected: RemoteFailure, exit: Int32? = 0,
                         timedOut: Bool = false, truncated: Bool = false,
                         file: StaticString = #filePath, line: UInt = #line) {
        // Keine Ferntexte in Fehlermeldungen ausgeben.
        XCTAssertTrue(run(data, exit: exit, timedOut: timedOut, truncated: truncated) == .failure(expected),
                      "Erwartete Fehlerzuordnung", file: file, line: line)
    }

    func testDecodesValidResponse() throws {
        let value = try snapshot(valid())
        XCTAssertTrue(value.host == "mac")
        XCTAssertEqual(value.receivedAt, now)
        XCTAssertFalse(value.clockDiffers)
        XCTAssertEqual(value.system, RemoteSystem(cpuPct: 150, gpuPct: 40, cores: 8, ramUsed: 4096,
                                                ramTotal: 8192, pressure: 1, swapUsed: 512, watts: 20, dcInWatts: 60))
        XCTAssertTrue(value.agents == [RemoteAgent(tool: "claude", project: "project", chat: "chat", status: "busy",
                                                  ram: 1024, cpuPct: 25, procs: 3, model: "opus", effort: "high", subagents: 2)])
        XCTAssertTrue(value.apps == [RemoteApp(name: "Editor", ram: 2048, cpuPct: 10)])
        _ = try snapshot(Data(valid().dropLast()))
    }

    func testOversizeRejected() throws {
        _ = try snapshot(valid())
        failure(Data(repeating: 0x20, count: 2 * 1024 * 1024 + 1), .badResponse)
        failure(valid(), .badResponse, truncated: true)
    }

    func testBrokenJSONRejected() throws {
        _ = try snapshot(valid())
        for data in [Data("{".utf8), Data("garbage".utf8), Data([0xff, 0xfe])] {
            failure(data, .badResponse)
        }
    }

    func testTwoLinesRejected() throws {
        _ = try snapshot(valid())
        failure(valid() + valid(), .badResponse)
        failure(Data("{\n\"v\":1}".utf8), .badResponse)
    }

    func testEmptyRejected() throws {
        _ = try snapshot(valid())
        failure(Data(), .badResponse)
        failure(Data("\n".utf8), .badResponse)
    }

    func testRootArrayRejected() throws {
        _ = try snapshot(valid())
        failure(Data("[]".utf8), .badResponse)
        failure(Data("[{}]".utf8), .badResponse)
    }

    func testDepthLimit() throws {
        _ = try snapshot(valid())
        // Wurzelobjekt zählt als Ebene 1, Zusatzfeld als weitere Ebenen.
        for depth in [64, 65] {
            let nesting = String(repeating: "[", count: depth - 1) + "0" + String(repeating: "]", count: depth - 1)
            var root = try object()
            root.removeValue(forKey: "history")
            let base = String(decoding: try encoded(root).dropLast(), as: UTF8.self)
            let data = Data((base + ",\"history\":" + nesting + "}").utf8)
            if depth == 65 { failure(data, .badResponse) } else { _ = try snapshot(data) }
        }
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: valid(agents: 200)) as? [String: Any])
        let apps = try XCTUnwrap(root["apps"] as? [[String: Any]])
        let app = try XCTUnwrap(apps.first)
        root["apps"] = Array(repeating: app, count: 200)
        let many = try snapshot(encoded(root))
        XCTAssertEqual(many.agents?.count, 200)
        XCTAssertEqual(many.apps?.count, 200)
        _ = try snapshot(agent(["chat": "{[\"\\]}" + String(repeating: "[", count: 100)]))
    }

    func testVersionVariants() throws {
        _ = try snapshot(valid())
        for version: Any in [2, "1", true, 1.5, NSNull()] {
            failure(try changed { $0["v"] = version }, .badVersion)
        }
        failure(try changed { $0.removeValue(forKey: "v") }, .badVersion)
    }

    func testNumbersOutOfRangeBecomeNil() throws {
        let baseline = try snapshot(valid())
        let good = try XCTUnwrap(baseline.system)
        for literal in ["NaN", "Infinity", "-Infinity"] {
            let text = String(decoding: valid(), as: UTF8.self)
                .replacingOccurrences(of: "\"gpuPct\":40", with: "\"gpuPct\":" + literal)
            failure(Data(text.utf8), .badResponse)
        }
        for bad in [-1.0, 1e300] {
            let value = try snapshot(system(["cpuPct": bad, "gpuPct": bad, "ramUsed": bad,
                                             "ramTotal": bad, "swapUsed": bad, "watts": bad, "dcInWatts": bad]))
            let s = try XCTUnwrap(value.system)
            XCTAssertNil(s.cpuPct); XCTAssertNil(s.gpuPct); XCTAssertNil(s.ramUsed)
            XCTAssertNil(s.ramTotal); XCTAssertNil(s.swapUsed); XCTAssertNil(s.watts); XCTAssertNil(s.dcInWatts)
            XCTAssertEqual(s.cores, 8); XCTAssertEqual(s.pressure, 1)
            let a = try firstAgent(agent(["ram": bad, "cpuPct": bad, "procs": bad, "subagents": bad]))
            XCTAssertNil(a.ram); XCTAssertNil(a.cpuPct); XCTAssertNil(a.procs); XCTAssertNil(a.subagents)
            XCTAssertTrue(a.chat == "chat")
        }
        for pressure in [0, 3, -1, 5] {
            let s = try XCTUnwrap(snapshot(system(["pressure": pressure])).system)
            XCTAssertNil(s.pressure); XCTAssertEqual(s.ramTotal, good.ramTotal)
        }
        for pressure in [1, 2, 4] {
            XCTAssertEqual(try snapshot(system(["pressure": pressure])).system?.pressure, pressure)
        }
        for cores in [0, 2000] {
            let s = try XCTUnwrap(snapshot(system(["cores": cores])).system)
            XCTAssertNil(s.cores); XCTAssertNil(s.cpuPct); XCTAssertEqual(s.watts, 20)
        }
        let s = try XCTUnwrap(snapshot(system(["cpuPct": 841, "gpuPct": 101, "watts": 2001,
                                              "dcInWatts": 2001, "ramUsed": 1_125_899_906_842_625])).system)
        XCTAssertNil(s.cpuPct); XCTAssertNil(s.gpuPct); XCTAssertNil(s.watts); XCTAssertNil(s.dcInWatts); XCTAssertNil(s.ramUsed)
        let a = try firstAgent(agent(["procs": 100001, "subagents": 10001, "cpuPct": 841]))
        XCTAssertNil(a.procs); XCTAssertNil(a.subagents); XCTAssertNil(a.cpuPct)
        let edge = try XCTUnwrap(snapshot(system(["cores": 1024, "cpuPct": 107520, "gpuPct": 100,
                                                 "ramUsed": 1_125_899_906_842_624, "ramTotal": 1_125_899_906_842_624,
                                                 "swapUsed": 1_125_899_906_842_624, "watts": 2000, "dcInWatts": 2000])).system)
        XCTAssertEqual(edge.cores, 1024); XCTAssertEqual(edge.cpuPct, 107520); XCTAssertEqual(edge.gpuPct, 100)
        XCTAssertEqual(edge.ramUsed, 1 << 50); XCTAssertEqual(edge.ramTotal, 1 << 50); XCTAssertEqual(edge.swapUsed, 1 << 50)
        XCTAssertEqual(edge.watts, 2000); XCTAssertEqual(edge.dcInWatts, 2000)
        let edgeAgent = try firstAgent(agent(["procs": 100000, "subagents": 10000, "cpuPct": 840]))
        XCTAssertEqual(edgeAgent.procs, 100000); XCTAssertEqual(edgeAgent.subagents, 10000); XCTAssertEqual(edgeAgent.cpuPct, 840)
    }

    func testFloatingPointVersionRejected() throws {
        let text = String(decoding: valid(), as: UTF8.self)
        XCTAssertTrue(text.contains("\"v\":1"), "Versionsliteral muss vorhanden sein")
        _ = try snapshot(Data(text.utf8))
        // JSONSerialization würde 1.0 zu 1 normalisieren: das Drahtliteral gezielt erhalten.
        failure(Data(text.replacingOccurrences(of: "\"v\":1", with: "\"v\":1.0").utf8), .badVersion)
    }

    func testBooleanNumbersBecomeNil() throws {
        let good = try XCTUnwrap(snapshot(valid()).system)
        XCTAssertEqual(good.cores, 8)
        XCTAssertEqual(good.pressure, 1)
        for field in ["cores", "pressure"] {
            let value = try XCTUnwrap(snapshot(system([field: true])).system)
            if field == "cores" {
                XCTAssertNil(value.cores)
                XCTAssertNil(value.cpuPct)
                XCTAssertEqual(value.pressure, 1)
            } else {
                XCTAssertNil(value.pressure)
                XCTAssertEqual(value.cores, 8)
            }
        }
    }

    func testAppNumbersOutOfRangeBecomeNil() throws {
        let good = try XCTUnwrap(snapshot(valid()).apps?.first)
        XCTAssertEqual(good.ram, 2048)
        XCTAssertEqual(good.cpuPct, 10)
        for fields: [String: Any] in [["ram": -1, "cpuPct": -1],
                                      ["ram": 1_125_899_906_842_625, "cpuPct": 841]] {
            let data = try changed { root in
                let rows = try XCTUnwrap(root["apps"] as? [[String: Any]])
                var app = try XCTUnwrap(rows.first)
                app.merge(fields) { _, new in new }
                root["apps"] = [app]
            }
            let app = try XCTUnwrap(snapshot(data).apps?.first)
            XCTAssertNil(app.ram)
            XCTAssertNil(app.cpuPct)
            XCTAssertTrue(app.name == good.name)
        }
    }

    func testMissingOrNonStringHostRejected() throws {
        let good = try snapshot(valid())
        XCTAssertTrue(good.host == "mac")
        failure(try changed { $0.removeValue(forKey: "host") }, .badResponse)
        for host: Any in [1, true, NSNull(), ["mac"], ["name": "mac"]] {
            failure(try changed { $0["host"] = host }, .badResponse)
        }
    }

    func testErrorResponseExitZeroRejected() throws {
        _ = try snapshot(valid())
        failure(Data("{\"error\":\"too-large\",\"v\":1}".utf8), .badResponse)
        // Auch ein sonst gültiger Snapshot darf mit diesem Schlüssel kein Erfolg sein.
        failure(try changed { $0["error"] = "too-large" }, .badResponse)
    }

    func testTextsCleanedAndCapped() throws {
        _ = try snapshot(valid())
        let dirty = " \u{0000}a\nb\t\r\u{202E}\u{200B}\u{2028}\u{2029}c "
        let data = try changed { root in
            root["host"] = dirty
            root["agents"] = [["tool": "claude", "chat": dirty, "project": dirty, "status": "idle"]]
            root["apps"] = [["name": dirty]]
        }
        let value = try snapshot(data)
        XCTAssertTrue(value.host == "a b  c")
        XCTAssertTrue(value.agents?.first?.chat == "a b  c")
        XCTAssertTrue(value.agents?.first?.project == "a b  c")
        XCTAssertTrue(value.apps?.first?.name == "a b  c")
        for text in [String(repeating: "x", count: 10000), "a" + String(repeating: "\u{0301}", count: 10000)] {
            let capped = try snapshot(changed { root in
                root["host"] = text
                root["agents"] = [["tool": "codex", "chat": text, "project": text]]
                root["apps"] = [["name": text]]
            })
            XCTAssertTrue(capped.host == QueryText.clean(text, maxLength: 40))
            let row = try XCTUnwrap(capped.agents?.first)
            let app = try XCTUnwrap(capped.apps?.first)
            for cleaned in [row.chat, try XCTUnwrap(row.project), app.name] {
                XCTAssertTrue(cleaned == QueryText.clean(text, maxLength: 80))
                XCTAssertLessThanOrEqual(cleaned.count, 80)
                XCTAssertLessThanOrEqual(cleaned.unicodeScalars.count, 320)
            }
            XCTAssertLessThanOrEqual(capped.host.count, 40)
            XCTAssertLessThanOrEqual(capped.host.unicodeScalars.count, 160)
        }
    }

    func testUnknownToolDropsRow() throws {
        _ = try snapshot(valid())
        for tool in ["claude", "codex", "agy"] {
            XCTAssertTrue(try firstAgent(agent(["tool": tool])).tool == tool)
        }
        for tool: Any in ["unknown", "CLAUDE", 1, NSNull()] {
            XCTAssertEqual(try snapshot(agent(["tool": tool])).agents?.count, 0)
        }
        for chat: Any in [1, true, NSNull()] {
            XCTAssertEqual(try snapshot(agent(["chat": chat])).agents?.count, 0)
        }
    }

    func testStatusWhitelist() throws {
        _ = try snapshot(valid())
        for status in ["busy", "waiting", "idle"] {
            XCTAssertTrue(try firstAgent(agent(["status": status])).status == status)
        }
        for status: Any in ["working", "BUSY", 2, NSNull()] {
            XCTAssertNil(try firstAgent(agent(["status": status])).status)
        }
    }

    func testAgentAndAppLimit() throws {
        _ = try snapshot(valid())
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: valid(agents: 201)) as? [String: Any])
        let rows = try XCTUnwrap(root["apps"] as? [[String: Any]])
        let app = try XCTUnwrap(rows.first)
        root["apps"] = Array(repeating: app, count: 201)
        let value = try snapshot(encoded(root))
        XCTAssertEqual(value.agents?.count, 200)
        XCTAssertEqual(value.apps?.count, 200)
    }

    func testErrorResponseExit1() throws {
        _ = try snapshot(valid())
        let cases: [(QueryError, RemoteErrorCode)] = [(.tooLarge, .tooLarge), (.notJSON, .notJSON),
                                                     (.badVersion, .badVersion), (.badSince, .badSince), (.badAgents, .badAgents)]
        for (source, target) in cases {
            failure(QueryResponse.error(source), .serverError(target), exit: 1)
        }
        for text in ["{}", "{\"v\":1,\"error\":2}", "{\"v\":2,\"error\":\"bad-since\"}", "broken"] {
            failure(Data(text.utf8), .failed, exit: 1)
        }
    }

    func testUnknownErrorCode() throws {
        _ = try snapshot(valid())
        failure(Data("{\"error\":\"future-code\",\"v\":1}".utf8), .serverError(.unknown), exit: 1)
    }

    func testOtherExitNeverDecoded() throws {
        let data = valid()
        _ = try snapshot(data)
        failure(data, .failed, exit: 2)
        failure(data, .failed, exit: 1)
        failure(Data("not JSON".utf8), .failed, exit: 2)
    }

    func testExitCodeMapping() throws {
        _ = try snapshot(valid())
        for (code, expected): (Int32, RemoteFailure) in [(3, .notRunning), (127, .notInstalled), (255, .unreachable), (9, .failed)] {
            failure(valid(), expected, exit: code)
            failure(Data(), expected, exit: code)
        }
        failure(valid(), .timeout, timedOut: true)
        failure(valid(), .timeout, exit: nil, timedOut: true)
        failure(valid(), .timeout, exit: 3, timedOut: true)
        failure(valid(), .failed, exit: nil)
    }

    func testOldServerMissingNewFields() throws {
        _ = try snapshot(valid())
        let data = try changed { root in
            var s = try XCTUnwrap(root["system"] as? [String: Any])
            s.removeValue(forKey: "gpuPct"); s.removeValue(forKey: "dcInWatts")
            root["system"] = s
            let rows = try XCTUnwrap(root["agents"] as? [[String: Any]])
            var a = try XCTUnwrap(rows.first)
            for key in ["model", "effort", "subagents"] { a.removeValue(forKey: key) }
            root["agents"] = [a]
        }
        let value = try snapshot(data)
        let s = try XCTUnwrap(value.system)
        let a = try XCTUnwrap(value.agents?.first)
        XCTAssertNil(s.gpuPct); XCTAssertNil(s.dcInWatts)
        XCTAssertNil(a.model); XCTAssertNil(a.effort); XCTAssertNil(a.subagents)
        XCTAssertEqual(s.cpuPct, 150); XCTAssertTrue(a.chat == "chat")
    }

    func testUnknownFieldsIgnored() throws {
        let baseline = try snapshot(valid())
        let data = try changed { root in
            root["history"] = ["garbage", 42, NSNull()] as [Any]
            root["projectHistory"] = ["invalid": true]
            root["future"] = ["x": [1, 2, 3]]
            var s = try XCTUnwrap(root["system"] as? [String: Any])
            s["future"] = "ignored"; root["system"] = s
        }
        XCTAssertTrue(try snapshot(data) == baseline)
    }

    func testReceivedAtAndClock() throws {
        _ = try snapshot(valid())
        for delta in [-31_536_000, -3601, -3600, 0, 3600, 3601, 31_536_000] {
            let value = try snapshot(changed { $0["at"] = 1_800_000_000 + delta })
            XCTAssertEqual(value.receivedAt, now)
            XCTAssertEqual(value.clockDiffers, abs(delta) > 3600)
        }
        let missing = try snapshot(changed { $0.removeValue(forKey: "at") })
        XCTAssertFalse(missing.clockDiffers)
        XCTAssertEqual(missing.receivedAt, now)
    }

    func testFuzzNeverCrashes() throws {
        _ = try snapshot(valid())
        let original = Array(valid())
        var seed: UInt64 = 0xC0DE_1234
        func next() -> UInt64 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return seed
        }
        XCTAssertFalse(original.isEmpty)
        guard original.count > 0 else { return }
        for variant in 0..<200 {
            var bytes = original
            let index = Int(next() % UInt64(bytes.count))
            guard bytes.indices.contains(index) else { XCTFail("Ungültiger Mutationsindex"); return }
            switch variant % 3 {
            case 0: bytes[index] = UInt8(truncatingIfNeeded: next())
            case 1: bytes.remove(at: index)
            default:
                let byte = bytes[index]
                bytes.insert(byte, at: index)
            }
            _ = run(Data(bytes))
        }
    }

    func testModelEffortWhitelist() throws {
        _ = try snapshot(valid())
        for model in ["opus", "sonnet", "haiku", "fable", "sol", "astra"] {
            XCTAssertTrue(try firstAgent(agent(["model": model])).model == model)
        }
        for effort in ["low", "medium", "high", "xhigh", "max"] {
            XCTAssertTrue(try firstAgent(agent(["effort": effort])).effort == effort)
        }
        for model: Any in ["gpt", "OPUS", true, NSNull()] {
            XCTAssertNil(try firstAgent(agent(["model": model])).model)
        }
        for effort: Any in ["ultra", "HIGH", 1, NSNull()] {
            XCTAssertNil(try firstAgent(agent(["effort": effort])).effort)
        }
    }

    /// Z2: ein Host, der nach dem Bereinigen leer ist, gilt als ungültig (Positivkontrolle: ein echter Name gelingt).
    func testEmptyHostAfterCleaningRejected() throws {
        _ = try snapshot(changed { $0["host"] = "mbp" })
        for host in ["", "   ", "\u{0000}", "\u{202E}\u{200B}"] {
            failure(try changed { $0["host"] = host }, .badResponse)
        }
    }
}
