import XCTest
import HeadroomQueryCore

// Sollwerte für Anfrage, Antwortformat V1 und `headroom-query` (M-C1, K1a). Tests zuerst: bis K2
// laufen sie rot, weil HeadroomQueryCore nur ein Gerüst ist.
final class QueryProtocolTests: XCTestCase {
    private let now: Int64 = 1_800_000_000

    private func p(_ text: String) -> Result<QueryRequest, QueryError> {
        return QueryRequest.parse(Data(text.utf8), now: now)
    }

    private func object(_ data: Data, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let parsed = try JSONSerialization.jsonObject(with: data)
        return try XCTUnwrap(parsed as? [String: Any], file: file, line: line)
    }

    private func newlineCount(_ data: Data) -> Int {
        return data.filter { $0 == 0x0A }.count
    }

    private func socketPath() throws -> String {
        return try makeShortSocketDirectory() + "/s.sock"
    }

    private func run(_ arguments: [String], path: String, timeout: TimeInterval = 5) -> QueryClient.Outcome {
        return QueryClient.run(arguments: arguments, socketPath: path, timeout: timeout)
    }

    // MARK: Anfrage lesen

    func testParseMinimal() {
        XCTAssertEqual(p("{\"v\":1}\n"), .success(QueryRequest()))
        XCTAssertEqual(p("{\"v\":1}\n{\"v\":2}\n"), .success(QueryRequest()))
    }

    func testParseFull() {
        XCTAssertEqual(p("{\"v\":1,\"agents\":true,\"since\":1799999000}"),
                       .success(QueryRequest(agents: true, since: 1_799_999_000)))
    }

    func testParseIgnoresUnknownKeys() {
        XCTAssertEqual(p("{\"v\":1,\"x\":\"y\"}"), .success(QueryRequest()))
    }

    func testParseRejectsDeepNestingAndHugeNumbers() {
        let deep = String(repeating: "[", count: 2047) + String(repeating: "]", count: 2047)
        XCTAssertLessThan(deep.utf8.count, 4096)
        XCTAssertEqual(p(deep), .failure(.notJSON))
        XCTAssertNotEqual(p("{\"v\":99999999999999999999999}"), .success(QueryRequest()))
        XCTAssertNotEqual(p("{\"v\":1e400}"), .success(QueryRequest()))
        XCTAssertEqual(p("{\"v\":1,\"since\":99999999999999999999999}"), .failure(.badSince))
    }

    func testParseRejectsNotJSON() {
        XCTAssertEqual(p("hello"), .failure(.notJSON))
        XCTAssertEqual(p("[1]"), .failure(.notJSON))
        XCTAssertEqual(QueryRequest.parse(Data(), now: now), .failure(.notJSON))
        XCTAssertEqual(p("{\"v\":1"), .failure(.notJSON))
        XCTAssertEqual(QueryRequest.parse(Data([0xff, 0xfe]), now: now), .failure(.notJSON))
        XCTAssertEqual(p(String(repeating: "[", count: 4000)), .failure(.notJSON))
    }

    func testParseRejectsVersion() {
        XCTAssertEqual(p("{}"), .failure(.badVersion))
        XCTAssertEqual(p("{\"v\":2}"), .failure(.badVersion))
        XCTAssertEqual(p("{\"v\":\"1\"}"), .failure(.badVersion))
        XCTAssertEqual(p("{\"v\":true}"), .failure(.badVersion))
    }

    func testParseRejectsSince() {
        let values = ["-1", "\"5\"", "1.5", "1e20", "9223372036854775808", "true", "null", "1800000006"]
        for value in values {
            XCTAssertEqual(p("{\"v\":1,\"since\":\(value)}"), .failure(.badSince), "since \(value)")
        }
    }

    func testParseAcceptsSinceBounds() {
        XCTAssertEqual(p("{\"v\":1,\"since\":0}"), .success(QueryRequest(agents: false, since: 0)))
        XCTAssertEqual(p("{\"v\":1,\"since\":1800000005}"), .success(QueryRequest(agents: false, since: 1_800_000_005)))
    }

    func testParseRejectsAgents() {
        for value in ["1", "\"true\"", "null", "0"] {
            XCTAssertEqual(p("{\"v\":1,\"agents\":\(value)}"), .failure(.badAgents), "agents \(value)")
        }
        XCTAssertEqual(p("{\"v\":1,\"agents\":false}"), .success(QueryRequest(agents: false, since: nil)))
    }

    func testParseSizeLimit() {
        let core = "{\"v\":1}"
        let exact = core + String(repeating: " ", count: 4096 - core.utf8.count - 1) + "\n"
        XCTAssertEqual(exact.utf8.count, 4096)
        XCTAssertEqual(p(exact), .success(QueryRequest()))
        let over = core + String(repeating: " ", count: 4097 - core.utf8.count)
        XCTAssertEqual(over.utf8.count, 4097)
        XCTAssertEqual(p(over), .failure(.tooLarge))
        XCTAssertEqual(p(String(repeating: "x", count: 10_000)), .failure(.tooLarge))
    }

    func testRequestEncodedRoundTrip() {
        let request = QueryRequest(agents: true, since: 42)
        let data = request.encoded()
        XCTAssertEqual(data.last, 0x0A)
        XCTAssertLessThanOrEqual(data.count, QueryLimits.maxRequestBytes)
        XCTAssertEqual(QueryRequest.parse(data, now: 100), .success(request))

        let empty = QueryRequest().encoded()
        XCTAssertEqual(QueryRequest.parse(empty, now: 100), .success(QueryRequest()))
        XCTAssertFalse(String(decoding: empty, as: UTF8.self).contains("\"since\""))
    }

    // MARK: Antwort schreiben

    func testResponseFieldsAndNulls() throws {
        let system = QuerySystem(cpuPct: 312.5, cores: 10, ramUsed: 11_811_160_064, ramTotal: 17_179_869_184,
                                 pressure: 1, swapUsed: 2_147_483_648, watts: nil)
        let data = QueryResponse(host: "m4", at: 1_794_776_540, system: system, agents: nil, apps: nil).encoded()
        let root = try object(data)
        XCTAssertEqual(Set(root.keys), ["v", "host", "os", "at", "system", "agents", "apps", "history", "projectHistory"])
        XCTAssertEqual(root["v"] as? Int, 1)
        XCTAssertEqual(root["host"] as? String, "m4")
        XCTAssertEqual(root["os"] as? String, "macos")
        XCTAssertEqual(root["at"] as? Int, 1_794_776_540)
        for key in ["agents", "apps", "history", "projectHistory"] {
            XCTAssertTrue(root[key] is NSNull, key)
        }
        let sys = try XCTUnwrap(root["system"] as? [String: Any])
        XCTAssertEqual(Set(sys.keys), ["cpuPct", "cores", "ramUsed", "ramTotal", "pressure", "swapUsed", "watts", "gpuPct", "dcInWatts"])
        XCTAssertEqual(sys["cpuPct"] as? Double, 312.5)
        XCTAssertTrue(sys["watts"] is NSNull)
        XCTAssertTrue(sys["gpuPct"] is NSNull)
        XCTAssertTrue(sys["dcInWatts"] is NSNull)
        XCTAssertEqual(data.last, 0x0A)
        XCTAssertEqual(newlineCount(data), 1)
    }

    func testResponseAgentFields() throws {
        let agent = QueryAgent(tool: "claude", project: nil, chat: "synthetic", status: nil,
                               ram: 1_080_000_000, cpuPct: nil, procs: 11)
        let app = QueryApp(name: "Claude", ram: 1_150_000_000, cpuPct: 60.2)
        let data = QueryResponse(host: "m4", at: 1, system: nil, agents: [agent], apps: [app]).encoded()
        let root = try object(data)
        let agents = try XCTUnwrap(root["agents"] as? [[String: Any]])
        let apps = try XCTUnwrap(root["apps"] as? [[String: Any]])
        XCTAssertEqual(agents.count, 1)
        XCTAssertEqual(apps.count, 1)
        guard agents.count == 1, apps.count == 1 else { return }
        XCTAssertEqual(Set(agents[0].keys), ["tool", "project", "chat", "status", "ram", "cpuPct", "procs", "model", "effort", "subagents"])
        XCTAssertTrue(agents[0]["project"] is NSNull)
        XCTAssertTrue(agents[0]["status"] is NSNull)
        XCTAssertTrue(agents[0]["cpuPct"] is NSNull)
        XCTAssertTrue(agents[0]["model"] is NSNull)
        XCTAssertTrue(agents[0]["effort"] is NSNull)
        XCTAssertEqual(agents[0]["subagents"] as? Int, 0)
        XCTAssertEqual((agents[0]["ram"] as? NSNumber)?.uint64Value, 1_080_000_000)
        XCTAssertEqual(Set(apps[0].keys), ["name", "ram", "cpuPct"])
    }

    func testResponseNewFieldsEncoded() throws {
        var system = QuerySystem(cpuPct: 25, cores: 8, ramUsed: 1, ramTotal: 2,
                                 pressure: 1, swapUsed: 0, watts: 18, gpuPct: 42.5, dcInWatts: 65)
        let agent = QueryAgent(tool: "claude", project: nil, chat: "synthetic", status: "busy",
                               ram: 1, cpuPct: 2, procs: 3, model: "opus", effort: "xhigh", subagents: 4)
        let root = try object(QueryResponse(host: "m4", at: 1, system: system, agents: [agent], apps: nil).encoded())
        XCTAssertEqual(root["v"] as? Int, 1)
        let sys = try XCTUnwrap(root["system"] as? [String: Any])
        XCTAssertEqual(sys["gpuPct"] as? Double, 42.5)
        XCTAssertEqual(sys["dcInWatts"] as? Double, 65)
        let entries = try XCTUnwrap(root["agents"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 1)
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry["model"] as? String, "opus")
        XCTAssertEqual(entry["effort"] as? String, "xhigh")
        XCTAssertEqual(entry["subagents"] as? Int, 4)
        for value in [Double.nan, .infinity, -.infinity] {
            system.gpuPct = value
            system.dcInWatts = value
            let nonFinite = try object(QueryResponse(host: "m4", at: 1, system: system, agents: nil, apps: nil).encoded())
            let fields = try XCTUnwrap(nonFinite["system"] as? [String: Any])
            XCTAssertTrue(fields["gpuPct"] is NSNull)
            XCTAssertTrue(fields["dcInWatts"] is NSNull)
        }
    }

    func testResponseNonFiniteBecomesNull() throws {
        let system = QuerySystem(cpuPct: .nan, cores: 4, ramUsed: 1, ramTotal: 2, pressure: 1, swapUsed: 0, watts: .infinity)
        let agent = QueryAgent(tool: "codex", project: "p", chat: "c", status: "working",
                               ram: 1, cpuPct: -.infinity, procs: 1)
        let app = QueryApp(name: "App", ram: 1, cpuPct: .nan)
        let data = QueryResponse(host: "m4", at: 1, system: system, agents: [agent], apps: [app]).encoded()
        XCTAssertFalse(data.isEmpty)
        let root = try object(data)
        let sys = try XCTUnwrap(root["system"] as? [String: Any])
        XCTAssertTrue(sys["cpuPct"] is NSNull)
        XCTAssertTrue(sys["watts"] is NSNull)
        let agents = try XCTUnwrap(root["agents"] as? [[String: Any]])
        XCTAssertTrue(agents.first?["cpuPct"] is NSNull)
        let apps = try XCTUnwrap(root["apps"] as? [[String: Any]])
        XCTAssertTrue(apps.first?["cpuPct"] is NSNull)
    }

    func testResponseSystemNull() throws {
        let data = QueryResponse(host: "m4", at: 1, system: nil, agents: nil, apps: nil).encoded()
        let root = try object(data)
        XCTAssertTrue(root["system"] is NSNull)
    }

    func testErrorResponse() throws {
        for error in QueryError.allCases {
            let data = QueryResponse.error(error)
            let root = try object(data)
            XCTAssertEqual(Set(root.keys), ["error", "v"], error.rawValue)
            XCTAssertEqual(root["error"] as? String, error.rawValue)
            XCTAssertEqual(root["v"] as? Int, 1)
            XCTAssertEqual(data.last, 0x0A)
        }
    }

    func testDefaultSocketPath() {
        let path = QueryPaths.defaultSocket(home: URL(fileURLWithPath: "/Users/x"))
        XCTAssertEqual(path, "/Users/x/Library/Application Support/Headroom/collector.sock")
        XCTAssertLessThanOrEqual(path.utf8.count, QueryLimits.maxPathBytes)
    }

    // MARK: Aufruf von headroom-query

    func testArgumentsAccepted() {
        XCTAssertEqual(QueryClient.parseArguments([]), QueryRequest())
        XCTAssertEqual(QueryClient.parseArguments(["--agents"]), QueryRequest(agents: true))
        XCTAssertEqual(QueryClient.parseArguments(["--since", "123"]), QueryRequest(agents: false, since: 123))
        XCTAssertEqual(QueryClient.parseArguments(["--agents", "--since", "0"]), QueryRequest(agents: true, since: 0))
        XCTAssertEqual(QueryClient.parseArguments(["--since", "123", "--agents"]), QueryRequest(agents: true, since: 123))
        XCTAssertEqual(QueryClient.parseArguments(["--since", "999999999999"]),
                       QueryRequest(agents: false, since: 999_999_999_999))
    }

    func testArgumentsRejected() {
        let rejected: [[String]] = [
            ["--since"], ["--since", "-1"], ["--since", "abc"], ["--since", "1.5"],
            ["--since", "1234567890123"], ["--since", "+5"], ["--since", "٣"],
            ["--since=5"], ["--agents", "--agents"], ["--since", "1", "--since", "2"],
            ["-x"], ["mbp"], ["--agents;rm"], ["--agents", "-o", "ProxyCommand=x"]
        ]
        for arguments in rejected {
            XCTAssertNil(QueryClient.parseArguments(arguments), "\(arguments)")
        }
    }

    func testRunUsageError() {
        let outcome = run(["--bogus"], path: "/nonexistent")
        XCTAssertEqual(outcome.exitCode, QueryExit.usage)
        XCTAssertTrue(outcome.stdout.isEmpty)
        XCTAssertTrue(outcome.stderr.contains("usage: headroom-query"))
    }

    func testRunNotRunning() throws {
        let outcome = run([], path: try socketPath())
        XCTAssertEqual(outcome.exitCode, QueryExit.notRunning)
        XCTAssertTrue(outcome.stdout.isEmpty)
    }

    func testRunStaleSocket() throws {
        let path = try socketPath()
        try QueryTestSockets.bindWithoutListen(path: path)
        let outcome = run([], path: path)
        XCTAssertEqual(outcome.exitCode, QueryExit.notRunning)
    }

    func testRunRejectsForeignFile() throws {
        let path = try socketPath()
        try Data("keep".utf8).write(to: URL(fileURLWithPath: path))
        let outcome = run([], path: path)
        XCTAssertEqual(outcome.exitCode, QueryExit.failed)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data("keep".utf8))
    }

    func testRunRelaysAnswer() throws {
        let path = try socketPath()
        let answer = Data("{\"v\":1,\"host\":\"t\"}\n".utf8)
        let server = try TestSocketServer(path: path, reply: .data(answer))
        defer { server.stop() }
        let outcome = run(["--agents"], path: path)
        XCTAssertEqual(outcome.exitCode, QueryExit.ok)
        XCTAssertEqual(outcome.stdout, answer)
        XCTAssertEqual(server.received, QueryRequest(agents: true).encoded())
    }

    func testRunErrorAnswer() throws {
        let path = try socketPath()
        let answer = Data("{\"error\":\"bad-since\",\"v\":1}\n".utf8)
        let server = try TestSocketServer(path: path, reply: .data(answer))
        defer { server.stop() }
        let outcome = run([], path: path)
        XCTAssertEqual(outcome.exitCode, QueryExit.failed)
        XCTAssertEqual(outcome.stdout, answer)
    }

    func testRunOversizeAnswer() throws {
        let path = try socketPath()
        let big = "{\"a\":\"" + String(repeating: "x", count: 2 * 1024 * 1024) + "\"}\n"
        XCTAssertGreaterThan(big.utf8.count, QueryLimits.maxResponseBytes)
        let server = try TestSocketServer(path: path, reply: .data(Data(big.utf8)))
        defer { server.stop() }
        let outcome = run([], path: path)
        XCTAssertEqual(outcome.exitCode, QueryExit.failed)
        XCTAssertTrue(outcome.stdout.isEmpty)
    }

    func testRunNotJSONAnswer() throws {
        let path = try socketPath()
        let server = try TestSocketServer(path: path, reply: .data(Data("hello\n".utf8)))
        defer { server.stop() }
        let outcome = run([], path: path)
        XCTAssertEqual(outcome.exitCode, QueryExit.failed)
        XCTAssertTrue(outcome.stdout.isEmpty)
    }

    func testRunTimeout() throws {
        let path = try socketPath()
        let server = try TestSocketServer(path: path, reply: .silent)
        defer { server.stop() }
        let started = Date()
        let outcome = run([], path: path, timeout: 1)
        XCTAssertEqual(outcome.exitCode, QueryExit.failed)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testRunEmptyAnswer() throws {
        let path = try socketPath()
        let server = try TestSocketServer(path: path, reply: .closeImmediately)
        defer { server.stop() }
        let outcome = run([], path: path)
        XCTAssertEqual(outcome.exitCode, QueryExit.failed)
        XCTAssertTrue(outcome.stdout.isEmpty)
    }

    // MARK: Z1: Gesamtfrist und Lesegrenze (K1d)

    func testRunDripAnswerHitsTotalDeadline() throws {
        let path = try socketPath()
        let server = try TestSocketServer(path: path, reply: .drip)
        defer { server.stop() }
        let started = Date()
        let outcome = run([], path: path, timeout: 1)
        // Zeitlimit = Exit 1 (Vertrag QueryExit.failed); jedes Byte kommt rechtzeitig, nur die Gesamtfrist greift.
        XCTAssertEqual(outcome.exitCode, QueryExit.failed)
        XCTAssertTrue(outcome.stdout.isEmpty)
        XCTAssertLessThanOrEqual(Date().timeIntervalSince(started), 2)
    }

    func testRunStopsReadingAtResponseLimit() throws {
        let path = try socketPath()
        let server = try TestSocketServer(path: path, reply: .flood)
        defer { server.stop() }
        let started = Date()
        let outcome = run([], path: path, timeout: 5)
        // Ein Strom ohne Ende: der Client bricht an der Grenze ab, er liest nicht bis EOF oder bis zur Frist.
        XCTAssertEqual(outcome.exitCode, QueryExit.failed)
        XCTAssertTrue(outcome.stdout.isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }

    func testRunAcceptsHugeTimeouts() throws {
        for timeout in [TimeInterval.infinity, 1e300, TimeInterval.nan] {
            let path = try socketPath()
            let server = try TestSocketServer(path: path, reply: .data(Data("{\"v\":1}\n".utf8)))
            defer { server.stop() }
            let outcome = run([], path: path, timeout: timeout)
            if timeout.isNaN {
                XCTAssertEqual(outcome.exitCode, QueryExit.failed)
            } else {
                XCTAssertEqual(outcome.exitCode, QueryExit.ok, "\(timeout)")
            }
        }
    }

    func testRunRejectsForeignPeerUID() throws {
        let path = try socketPath()
        let server = try TestSocketServer(path: path, reply: .data(Data("{\"v\":1}\n".utf8)))
        defer { server.stop() }
        let outcome = QueryClient.run(arguments: [], socketPath: path, timeout: 5, peerUID: { _ in getuid() + 1 })
        XCTAssertEqual(outcome.exitCode, QueryExit.failed)
        XCTAssertTrue(outcome.stdout.isEmpty)
        XCTAssertFalse(outcome.stderr.isEmpty)
    }

    func testRunRejectsUnknownPeerUID() throws {
        let path = try socketPath()
        let server = try TestSocketServer(path: path, reply: .data(Data("{\"v\":1}\n".utf8)))
        defer { server.stop() }
        let outcome = QueryClient.run(arguments: [], socketPath: path, timeout: 5, peerUID: { _ in nil })
        XCTAssertEqual(outcome.exitCode, QueryExit.failed)
        XCTAssertTrue(outcome.stdout.isEmpty)
    }
}
