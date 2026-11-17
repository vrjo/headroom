import XCTest
import ProcessCore
@testable import Headroom

final class AgyRunTests: XCTestCase {
    private let t: TimeInterval = 1_767_240_000
    private let owner = "claude:7000:2"

    private func observed(owner: String = "claude:7000:2") -> ObservedRun {
        ObservedRun(key: "8000:2", tool: .agy, ownerID: owner, start: t - 100, pid: 8000)
    }

    private final class World {
        var date: Date
        var processes: [ProcessSnapshot] = []
        var probes: [pid_t] = []
        var builds = 0
        init(_ date: Date) { self.date = date }
    }

    private struct Setup {
        let sampler: AgentSampler
        let world: World
        let start: Int64
        var owner: String { "claude:7000:\(start)" }
        var agyKey: String { "8000:\(start)" }
    }

    // Nur erfundene Prozesse und Dateien; sämtliche Zugriffe bleiben im temporären Verzeichnis.
    private func setup(nested: Bool = true, project: Bool = true, mixed: Bool = false) throws -> Setup {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let sessions = base.appendingPathComponent("sessions")
        let projects = base.appendingPathComponent("projects")
        let rollouts = base.appendingPathComponent(".codex/sessions")
        let folder = projects.appendingPathComponent("-Users-test-AgyHistory")
        for dir in [sessions, folder, rollouts] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let procStart = "Sat Nov 14 20:49:20 2026"
        let seconds = try XCTUnwrap(SessionFile.procStartSeconds(procStart))
        let start = seconds * 1_000_000
        let world = World(Date(timeIntervalSince1970: Double(seconds) + 210))
        let time = world.date.timeIntervalSince1970
        func process(_ pid: pid_t, _ tool: String, _ parent: pid_t) -> ProcessSnapshot {
            ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: start),
                ppid: parent, uid: getuid(), name: tool, path: "/usr/local/bin/\(tool)",
                cwd: project ? "/Users/test/AgyHistory" : nil, footprint: 10, cpuPercent: 1)
        }
        func stamp(_ time: TimeInterval) -> String {
            ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: time))
        }
        if nested {
            world.processes.append(process(7000, "claude", 1))
            try Data("{\"pid\":7000,\"procStart\":\"\(procStart)\",\"status\":\"busy\",\"sessionId\":\"s-0\"}".utf8)
                .write(to: sessions.appendingPathComponent("7000.json"))
            let transcript = "{\"type\":\"user\",\"timestamp\":\"\(stamp(time - 100))\"}\n"
                + "{\"type\":\"assistant\",\"timestamp\":\"\(stamp(time - 80))\",\"message\":{\"model\":\"claude-opus-4-6\"}}\n"
            try Data(transcript.utf8).write(to: folder.appendingPathComponent("s-0.jsonl"))
        }
        world.processes.append(process(8000, "agy", nested ? 7000 : 1))
        let rollout = rollouts.appendingPathComponent("rollout-synthetic.jsonl")
        if mixed {
            world.processes.append(process(9000, "codex", 7000))
            let text = [(-90.0, "task_started"), (-60.0, "task_complete"),
                        (-40.0, "task_started"), (-10.0, "task_complete")].map { offset, kind in
                "{\"timestamp\":\"\(stamp(time + offset))\",\"type\":\"event_msg\",\"payload\":{\"type\":\"\(kind)\"}}\n"
            }.joined()
            try Data(text.utf8).write(to: rollout)
        }
        let sampler = AgentSampler(sessions: SessionDirectory(url: sessions), projectsDirectory: projects,
            resolver: ProjectResolver(uid: getuid(), fileExists: { _ in false }),
            scan: { _ in world.processes }, currentDirectory: { _ in nil },
            launchEnvironment: { _ in nested ? ClaudeLaunch(pid: 7000, sessionID: "s-0") : nil },
            openFiles: { pid in
                world.probes.append(pid)
                return mixed && pid == 9000 ? [rollout.path] : []
            }, runHome: base.path, runUID: getuid(),
            rolloutBuild: { descriptor, identity, size, start, now, budget in
                world.builds += 1
                return RolloutReader.build(descriptor: descriptor, identity: identity, size: size,
                    processStart: start, now: now, budget: &budget)
            }, now: { world.date })
        return Setup(sampler: sampler, world: world, start: start)
    }

    private func report(_ s: Setup, expanded: Set<String>? = nil) throws -> AgentReport {
        try XCTUnwrap(s.sampler.run(keepReport: true, expanded: expanded ?? [s.owner]).report)
    }

    private func chat(_ s: Setup) throws -> AgentChat {
        try XCTUnwrap(report(s).chats.first { $0.id == s.owner })
    }

    func testAgyLaneUnderClaude() throws {
        var ledger = RunLedger()
        ledger.observe([observed()], at: t)
        let runs = ledger.runs(owner: owner, now: t)
        XCTAssertEqual(runs.count, 1)
        let run = try XCTUnwrap(runs.first)
        XCTAssertEqual(run.tool, .agy)
        XCTAssertTrue(run.running)
        XCTAssertNil(run.effort)
        XCTAssertNil(run.model)
        XCTAssertEqual(run.segments, [LaneSegment(start: t - 100, end: nil)])
        let info = try XCTUnwrap(ledger.agents(owner: owner).running.first)
        XCTAssertEqual(info.type, "agy")
        XCTAssertEqual(info.tool, .agy)
        XCTAssertNil(info.model)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "HH:mm"
        XCTAssertEqual(info.description, "run")
        let s = try setup()
        let lanes = try XCTUnwrap(chat(s).history).lanes
        XCTAssertEqual(lanes.count, 1)
        XCTAssertEqual(lanes.first?.tool, .agy)
        XCTAssertEqual(lanes.first?.segments.count, 1)
        XCTAssertNil(lanes.first?.effort)
        XCTAssertNil(lanes.first?.segments.first?.effort)
    }

    func testAgyEndedStaysAnHour() throws {
        let s = try setup()
        XCTAssertEqual(try chat(s).subagents.map(\.tool), [.agy])
        s.world.processes.removeAll { $0.pid == 8000 }
        s.world.date.addTimeInterval(5)
        let ended = try chat(s)
        XCTAssertEqual(ended.pastAgents.map(\.id), [s.agyKey])
        XCTAssertEqual(ended.pastAgents.first?.type, "agy")
        XCTAssertEqual(ended.pastAgents.first?.tool, .agy)
        XCTAssertNil(ended.pastAgents.first?.model)
        let step = floor(s.world.date.timeIntervalSince1970 / AgentSampler.historyStep) * AgentSampler.historyStep
        XCTAssertEqual(ended.history?.lanes.first?.segments,
                       [LaneSegment(start: Double(s.start) / 1_000_000, end: step)])
        s.world.date.addTimeInterval(3600)
        XCTAssertEqual(try chat(s).pastAgents.map(\.id), [s.agyKey])
        s.world.date.addTimeInterval(60)
        let expired = try chat(s)
        XCTAssertTrue(expired.pastAgents.isEmpty)
        XCTAssertTrue(expired.history?.lanes.isEmpty == true)
        XCTAssertTrue(s.sampler.runLedger.entries.isEmpty)
    }

    func testStandaloneAgyNoStrip() throws {
        for project in [true, false] {
            let s = try setup(nested: false, project: project)
            let initial = try XCTUnwrap(report(s).chats.first)
            XCTAssertEqual(initial.kind, .chat(.agy))
            XCTAssertNil(initial.parentID)
            XCTAssertEqual(initial.id, project ? "agy-run:/Users/test/AgyHistory" : "agy:\(s.agyKey)")
            let expanded = try XCTUnwrap(report(s, expanded: [initial.id]).chats.first)
            XCTAssertNil(expanded.history)
            XCTAssertTrue(s.sampler.runLedger.runs(owner: initial.id, now: s.world.date.timeIntervalSince1970).isEmpty)
            XCTAssertNil(s.sampler.runLedger.standaloneHistory(owner: initial.id, now: s.world.date.timeIntervalSince1970))
            XCTAssertTrue(s.sampler.runLedger.agents(owner: initial.id).running.isEmpty)
            XCTAssertEqual(s.sampler.runProbes, 0)
        }
        for other in ["codex:1:2", "agy-owner", "claude", ""] {
            var ledger = RunLedger()
            ledger.observe([observed(owner: other)], at: t)
            XCTAssertTrue(ledger.runs(owner: other, now: t).isEmpty)
            XCTAssertTrue(ledger.agents(owner: other).running.isEmpty)
            XCTAssertNil(ledger.standaloneHistory(owner: other, now: t))
            ledger.observe([], at: t + 1)
            XCTAssertTrue(ledger.agents(owner: other).past.isEmpty)
        }
    }

    func testAgyNeverProbed() throws {
        let s = try setup()
        for _ in 0..<10 {
            _ = try chat(s)
            s.world.date.addTimeInterval(5)
        }
        XCTAssertEqual(s.sampler.runProbes, 0)
        XCTAssertEqual(s.sampler.runFileOpens, 0)
        XCTAssertEqual(s.world.builds, 0)
        XCTAssertTrue(s.world.probes.isEmpty)
    }

    func testAgyNeverStale() throws {
        var ledger = RunLedger()
        ledger.observe([observed()], at: t)
        ledger.observe([observed()], at: t + 7200)
        let run = try XCTUnwrap(ledger.runs(owner: owner, now: t + 7200).first)
        XCTAssertNil(run.end)
        XCTAssertTrue(run.running)
        XCTAssertEqual(run.segments, [LaneSegment(start: t - 100, end: nil)])
        let s = try setup()
        _ = try chat(s)
        s.world.date.addTimeInterval(7200)
        let lane = try XCTUnwrap(chat(s).history?.lanes.first)
        XCTAssertTrue(lane.running)
        XCTAssertNil(lane.end)
        XCTAssertEqual(lane.segments.map(\.state), [.working])
        XCTAssertNil(lane.segments.first?.end)
        XCTAssertNil(lane.segments.first?.effort)
    }

    func testMixedOrder() throws {
        let s = try setup(mixed: true)
        let result = try chat(s)
        XCTAssertEqual(result.subagents.map(\.tool), [.codex, .agy])
        let lanes = try XCTUnwrap(result.history).lanes
        XCTAssertEqual(lanes.count, 2)
        let codex = try XCTUnwrap(lanes.first { $0.tool == .codex })
        let agy = try XCTUnwrap(lanes.first { $0.tool == .agy })
        XCTAssertEqual(codex.segments.count, 2)
        XCTAssertEqual(agy.segments, [LaneSegment(start: Double(s.start) / 1_000_000, end: nil)])
        XCTAssertEqual(s.world.probes, [9000])
    }
}
