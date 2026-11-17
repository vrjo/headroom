import XCTest
import Darwin
@testable import Headroom

final class RunLedgerTests: XCTestCase {
    private let t: TimeInterval = 1_767_240_000
    private let owner = "claude:1:2"

    private func observed(_ key: String = "1:2", start: TimeInterval? = nil,
                          owner: String = "claude:1:2", tool: AgentTool = .codex) -> ObservedRun {
        ObservedRun(key: key, tool: tool, ownerID: owner, start: start ?? t - 100, pid: 1)
    }

    // Ausschließlich erfundene Zeilen in einer temporären Datei.
    private func cursor(_ events: [(TimeInterval, String, String?, String?)],
                        start: TimeInterval, now: TimeInterval) throws -> RolloutCursor {
        let text = events.map { time, kind, model, effort in
            let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: time))
            let payload = kind == "turn_context"
                ? "\"model\":\"\(model ?? "gpt-6-sol")\",\"effort\":\"\(effort ?? "medium")\""
                : "\"type\":\"\(kind)\""
            return "{\"timestamp\":\"\(stamp)\",\"type\":\"\(kind == "turn_context" ? kind : "event_msg")\",\"payload\":{\(payload)}}\n"
        }.joined()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(text.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw NSError(domain: "RunLedgerFixture", code: 1) }
        defer { close(fd) }
        var budget = 2_097_152
        guard let result = RolloutReader.build(descriptor: fd, identity: FileIdentity(device: 1, inode: 2),
            size: Int64(text.utf8.count), processStart: start, now: now, budget: &budget) else {
            throw NSError(domain: "RunLedgerFixture", code: 2)
        }
        XCTAssertTrue(result.loaded)
        return result
    }

    private func attach(_ cursor: RolloutCursor, to ledger: inout RunLedger, key: String = "1:2") {
        guard var entry = ledger.entries[key] else { XCTFail("Missing entry"); return }
        entry.cursor = cursor
        entry.lastRead = t
        ledger.update(entry)
    }

    func testEndWhenProcessMissing() {
        var ledger = RunLedger()
        ledger.observe([observed()], at: t)
        XCTAssertEqual(ledger.entries["1:2"]?.lastSeen, t)
        XCTAssertNil(ledger.entries["1:2"]?.end)
        ledger.observe([observed(owner: "claude:3:4")], at: t + 5)
        XCTAssertEqual(ledger.entries["1:2"]?.ownerID, "claude:3:4")
        XCTAssertEqual(ledger.entries["1:2"]?.lastSeen, t + 5)
        XCTAssertNil(ledger.entries["1:2"]?.end)
        ledger.observe([], at: t + 10)
        XCTAssertEqual(ledger.entries["1:2"]?.end, t + 10)
        ledger.observe([], at: t + 20)
        XCTAssertEqual(ledger.entries["1:2"]?.end, t + 10)
        ledger.update(RunEntry(key: "unknown", tool: .codex, ownerID: owner, start: t, pid: 9, lastSeen: t))
        XCTAssertEqual(ledger.entries.count, 1)
    }

    func testReappearsAfterEmptyScan() throws {
        var ledger = RunLedger()
        ledger.observe([observed()], at: t)
        let c = try cursor([(t - 20, "task_started", nil, nil)], start: t - 100, now: t)
        attach(c, to: &ledger)
        var entry = try XCTUnwrap(ledger.entries["1:2"])
        entry.probe.giveUp()
        ledger.update(entry)
        ledger.observe([], at: t + 1)
        XCTAssertEqual(ledger.entries["1:2"]?.end, t + 1)

        ledger.observe([observed(owner: "moved")], at: t + 2)
        let returned = try XCTUnwrap(ledger.entries["1:2"])
        XCTAssertNil(returned.end)
        XCTAssertEqual(returned.lastSeen, t + 2)
        XCTAssertEqual(returned.ownerID, "moved")
        XCTAssertTrue(returned.probe == entry.probe)
        XCTAssertTrue(returned.cursor == c)
        XCTAssertEqual(returned.lastRead, t)
        XCTAssertEqual(ledger.agents(owner: "moved").running.map(\.id), ["1:2"])
        XCTAssertTrue(ledger.agents(owner: "moved").past.isEmpty)
        XCTAssertTrue(ledger.agents(owner: owner).running.isEmpty)
        XCTAssertTrue(ledger.agents(owner: owner).past.isEmpty)
    }

    func testReappearsAfterExpiry() throws {
        var ledger = RunLedger()
        ledger.observe([observed()], at: t)
        let c = try cursor([(t - 20, "task_started", nil, nil)], start: t - 100, now: t)
        attach(c, to: &ledger)
        var entry = try XCTUnwrap(ledger.entries["1:2"])
        entry.probe.giveUp()
        ledger.update(entry)
        ledger.observe([], at: t + 1)
        ledger.observe([], at: t + 3602)
        XCTAssertTrue(ledger.entries.isEmpty)

        ledger.observe([observed(owner: "moved")], at: t + 3603)
        let returned = try XCTUnwrap(ledger.entries["1:2"])
        XCTAssertNil(returned.end)
        XCTAssertEqual(returned.lastSeen, t + 3603)
        XCTAssertEqual(returned.ownerID, "moved")
        XCTAssertTrue(returned.probe.state == .searching)
        XCTAssertTrue(returned.cursor == nil)
        XCTAssertNil(returned.lastRead)
        XCTAssertEqual(ledger.agents(owner: "moved").running.map(\.id), ["1:2"])
        XCTAssertTrue(ledger.agents(owner: "moved").past.isEmpty)
    }

    func testEndFromLastTurn() throws {
        for finish in [t - 1, t, t + 5, t + 10, t + 11] {
            var ledger = RunLedger()
            ledger.observe([observed()], at: t)
            let c = try cursor([(t - 20, "task_started", nil, nil), (finish, "task_complete", nil, nil)],
                               start: t - 100, now: t + 20)
            attach(c, to: &ledger)
            ledger.observe([], at: t + 10)
            XCTAssertEqual(ledger.entries["1:2"]?.end, (t...t + 10).contains(finish) ? finish : t + 10)
        }
    }

    func testExpiresAfterHour() {
        for age: TimeInterval in [3599, 3600, 3601] {
            var ledger = RunLedger()
            ledger.observe([observed()], at: t)
            ledger.observe([], at: t + 1)
            ledger.observe([], at: t + 1 + age)
            XCTAssertEqual(ledger.entries.count, age > 3600 ? 0 : 1)
        }
    }

    func testCapSixtyFour() {
        var ledger = RunLedger()
        for index in 0..<65 {
            let time = t + Double(index * 2)
            ledger.observe([observed("\(index):2", start: time)], at: time)
            ledger.observe([], at: time + 1)
        }
        XCTAssertEqual(ledger.entries.count, 64)
        XCTAssertNil(ledger.entries["0:2"]?.key)
        XCTAssertEqual(ledger.entries["64:2"]?.end, t + 129)

        var full = RunLedger()
        let live = (0..<64).map { observed("\($0):2") }
        full.observe(live, at: t)
        full.observe([observed("new")] + live, at: t + 1)
        XCTAssertEqual(full.entries.count, 64)
        XCTAssertNil(full.entries["new"]?.key)
        XCTAssertTrue(full.entries.values.allSatisfy { $0.end == nil && $0.lastSeen == t + 1 })
    }

    func testNeverSeenNoEntry() {
        let ledger = RunLedger()
        XCTAssertEqual(ledger.runs(owner: owner, now: t), [])
        XCTAssertNil(ledger.standaloneHistory(owner: owner, now: t))
        XCTAssertTrue(ledger.agents(owner: owner).running.isEmpty)
        XCTAssertTrue(ledger.agents(owner: owner).past.isEmpty)
    }

    func testUnknownOwnerNothing() {
        var ledger = RunLedger()
        ledger.observe([observed(), observed("agy", owner: "agy-owner", tool: .agy)], at: t)
        for absent in ["claude:9:9", "agy-owner"] {
            XCTAssertEqual(ledger.runs(owner: absent, now: t), [])
            XCTAssertNil(ledger.standaloneHistory(owner: absent, now: t))
            XCTAssertTrue(ledger.agents(owner: absent).running.isEmpty)
            XCTAssertTrue(ledger.agents(owner: absent).past.isEmpty)
        }
        ledger.observe([], at: t + 1)
        XCTAssertTrue(ledger.agents(owner: "agy-owner").past.isEmpty)
    }

    func testRunWithoutFileOneBlock() {
        var ledger = RunLedger()
        ledger.observe([observed()], at: t)
        XCTAssertEqual(ledger.runs(owner: owner, now: t).first?.segments,
                       [LaneSegment(start: t - 100, end: nil)])
        guard var entry = ledger.entries["1:2"] else { return XCTFail("Missing entry") }
        entry.probe.giveUp()
        ledger.update(entry)
        XCTAssertEqual(ledger.runs(owner: owner, now: t).first?.segments,
                       [LaneSegment(start: t - 100, end: nil)])
        ledger.observe([], at: t + 10)
        let run = ledger.runs(owner: owner, now: t + 20).first
        XCTAssertEqual(run?.segments, [LaneSegment(start: t - 100, end: t + 10)])
        XCTAssertEqual(run?.tool, .codex)
        XCTAssertNil(run?.model)
        XCTAssertNil(ledger.agents(owner: owner).past.first?.model)
    }

    func testAgentModelFallsBackToArgv() throws {
        var ledger = RunLedger()
        ledger.observe([observed()], at: t - 1)
        var run = observed()
        run.argvEffort = .medium
        ledger.observe([run], at: t)
        XCTAssertEqual(ledger.agents(owner: owner).running.first?.model,
                       ModelInfo(model: nil, effort: "medium"))

        run.argvModel = "Sol"
        ledger.observe([run], at: t)
        XCTAssertEqual(ledger.agents(owner: owner).running.first?.model,
                       ModelInfo(model: "Sol", effort: "medium"))
        XCTAssertEqual(ledger.runs(owner: owner, now: t).first?.effort, .medium)

        run.argvModel = "Anderes"
        run.argvEffort = .low
        ledger.observe([run], at: t)
        XCTAssertEqual(ledger.agents(owner: owner).running.first?.model,
                       ModelInfo(model: "Sol", effort: "medium"))

        let c = try cursor([(t - 90, "task_started", nil, nil),
                            (t - 89, "turn_context", "gpt-6-astra", "high")],
                           start: t - 100, now: t)
        attach(c, to: &ledger)
        XCTAssertEqual(ledger.agents(owner: owner).running.first?.model,
                       ModelInfo(model: "Astra", effort: "high"))
        XCTAssertEqual(ledger.runs(owner: owner, now: t).first?.effort, .high)
    }

    func testStandaloneTotalsUseArgvModel() throws {
        let standalone = "codex:1:2"
        var run = observed(start: t - 180, owner: standalone)
        run.argvModel = "Sol"
        var ledger = RunLedger()
        ledger.observe([run], at: t)
        let history = try XCTUnwrap(ledger.standaloneHistory(owner: standalone, now: t))
        XCTAssertEqual(history.runTotals, [RunTotal(name: "Sol", seconds: 180)])
    }

    func testRunWithCursorSegments() throws {
        var ledger = RunLedger()
        ledger.observe([observed()], at: t)
        let c = try cursor([(t - 90, "task_started", nil, nil),
                            (t - 89, "turn_context", "gpt-6-sol", "low"),
                            (t - 60, "task_complete", nil, nil),
                            (t - 40, "task_started", nil, nil),
                            (t - 39, "turn_context", "gpt-6-sol", "high"),
                            (t - 10, "task_complete", nil, nil)], start: t - 100, now: t)
        attach(c, to: &ledger)
        let run = try XCTUnwrap(ledger.runs(owner: owner, now: t).first)
        XCTAssertEqual(run.segments, [LaneSegment(start: t - 90, end: t - 60, effort: .low, model: "Sol"),
                                      LaneSegment(start: t - 40, end: t - 10, effort: .high, model: "Sol")])
        XCTAssertEqual(run.effort, .high)
        XCTAssertNil(run.model)
        let agent = try XCTUnwrap(ledger.agents(owner: owner).running.first)
        XCTAssertEqual(agent.model, ModelInfo(model: "Sol", effort: "high"))
        XCTAssertEqual(agent.type, "codex")
        XCTAssertEqual(agent.tool, .codex)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "HH:mm"
        XCTAssertEqual(agent.description, "run")
        ledger.observe([observed(owner: "moved")], at: t + 1)
        XCTAssertEqual(ledger.entries["1:2"]?.lastRead, t)
        XCTAssertEqual(ledger.runs(owner: "moved", now: t + 1).first?.segments.count, 2)
    }

    func testResumeCutToOwnRuntime() throws {
        var ledger = RunLedger()
        ledger.observe([observed(start: t - 50)], at: t)
        let c = try cursor([(t - 200, "task_started", nil, nil), (t - 100, "task_complete", nil, nil),
                            (t - 60, "task_started", nil, nil), (t - 20, "task_complete", nil, nil)],
                           start: t - 50, now: t)
        attach(c, to: &ledger)
        let segments = ledger.runs(owner: owner, now: t).flatMap(\.segments)
        XCTAssertEqual(segments, [LaneSegment(start: t - 50, end: t - 20)])
    }

    func testAgentsOrder() {
        var ledger = RunLedger()
        let a = observed("a", start: t - 10), b = observed("b", start: t - 20)
        let c = observed("c", start: t - 30), d = observed("d", start: t - 40)
        ledger.observe([a, b, c, d], at: t)
        ledger.observe([a, b, d], at: t + 1)
        ledger.observe([b, a], at: t + 2)
        XCTAssertEqual(ledger.agents(owner: owner).running.map(\.id), ["b", "a"])
        XCTAssertEqual(ledger.agents(owner: owner).past.map(\.id), ["d", "c"])
    }

    func testTotalsSkipStale() throws {
        var ledger = RunLedger()
        ledger.observe([observed(start: t - 4000)], at: t)
        let c = try cursor([(t - 4000, "task_started", nil, nil)], start: t - 4000, now: t)
        attach(c, to: &ledger)
        let segments = c.builder.segments(now: t, alive: true, end: nil, interactive: false)
        XCTAssertEqual(segments.map(\.state), [.working, .stale])
        let history = try XCTUnwrap(ledger.standaloneHistory(owner: owner, now: t))
        XCTAssertEqual(history.phases.map(\.state), [.working, .stale])
        XCTAssertEqual(history.phases.map(\.start), [t - 3600, t - 3400])
        XCTAssertEqual(history.phases.map(\.end), [t - 3400, t])
        XCTAssertEqual(history.runTotals, [RunTotal(name: "Codex", seconds: 200)])
    }

    func testStandaloneHistoryKeepsLaneOverflow() throws {
        var ledger = RunLedger()
        let runs = (1...10).map { observed("agent-\($0)", start: t - 100) }
        ledger.observe(runs, at: t)
        let history = try XCTUnwrap(ledger.standaloneHistory(owner: owner, now: t))
        XCTAssertEqual(history.laneCount, 8)
        XCTAssertEqual(history.hiddenAgents, 2)
    }

    func testStandaloneBandAndLanes() throws {
        var ledger = RunLedger()
        ledger.observe([observed(start: t - 100)], at: t)
        let c = try cursor([(t - 100, "task_started", nil, nil),
                            (t - 100, "turn_context", "gpt-6-sol", "high"),
                            (t - 20, "task_complete", nil, nil)], start: t - 100, now: t)
        attach(c, to: &ledger)
        let single = try XCTUnwrap(ledger.standaloneHistory(owner: owner, now: t))
        XCTAssertEqual(single.phases, [Phase(start: t - 100, end: t - 20, state: .working, model: nil,
                                             effort: .high, planning: false, promptOffset: nil)])
        XCTAssertTrue(single.lanes.isEmpty)
        ledger.observe([observed(start: t - 100), observed("second", start: t - 80)], at: t)
        let band = try XCTUnwrap(ledger.standaloneHistory(owner: owner, now: t))
        XCTAssertEqual(band.lanes.count, 2)
        XCTAssertEqual(band.phases.map(\.effort), [.high, nil])
        XCTAssertEqual(band.phases.map(\.start), [t - 100, t - 20])
        XCTAssertEqual(band.phases.map(\.end), [t - 20, t])
        XCTAssertEqual(band.runTotals, [RunTotal(name: "Sol", seconds: 80), RunTotal(name: "Codex", seconds: 80)])
        XCTAssertEqual(band.loadedFrom, t - 3600)

        let low = try cursor([(t - 80, "task_started", nil, nil),
                              (t - 80, "turn_context", "gpt-6-sol", "low")], start: t - 80, now: t)
        attach(low, to: &ledger, key: "second")
        let overlap = try XCTUnwrap(ledger.standaloneHistory(owner: owner, now: t))
        XCTAssertEqual(overlap.phases.map(\.effort), [.high, .low])
        XCTAssertEqual(overlap.phases.first?.end, t - 20)
        XCTAssertEqual(overlap.runTotals, [RunTotal(name: "Sol", seconds: 160)])

        var staleLedger = RunLedger()
        staleLedger.observe([observed(start: t - 4000)], at: t)
        let stale = try cursor([(t - 4000, "task_started", nil, nil)], start: t - 4000, now: t)
        attach(stale, to: &staleLedger)
        let history = try XCTUnwrap(staleLedger.standaloneHistory(owner: owner, now: t))
        XCTAssertEqual(history.phases.map(\.state), [.working, .stale])
        XCTAssertEqual(history.phases.map(\.start), [t - 3600, t - 3400])
        XCTAssertEqual(history.phases.map(\.end), [t - 3400, t])
        XCTAssertEqual(history.runTotals, [RunTotal(name: "Codex", seconds: 200)])
    }
}
