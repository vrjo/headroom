import XCTest
import ProcessCore
@testable import Headroom

/// Worker-Spuren eines aufgeklappten Claude-Chats, solange das Haupttranskript fehlt oder noch lädt.
final class IncrementalWorkerHistoryTests: XCTestCase {
    private final class World {
        var date: Date
        var processes: [ProcessSnapshot] = []
        var paths: [pid_t: [String]] = [:]
        init(_ date: Date) { self.date = date }
    }

    private enum Transcript { case missing, long }

    private struct Setup {
        let sampler: AgentSampler
        let world: World
        let start: Int64
        let now: TimeInterval
        let freshKey: String?
        var owner: String { "claude:7000:\(start)" }
        var key: String { "8000:\(start)" }
    }

    private func stamp(_ time: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: time))
    }

    private func claude(_ time: TimeInterval, user: Bool = false) -> String {
        "{\"type\":\"\(user ? "user" : "assistant")\",\"timestamp\":\"\(stamp(time))\",\"message\":{\"model\":\"claude-sonnet-4-6\"}}\n"
    }

    private func event(_ time: TimeInterval, _ kind: String) -> String {
        "{\"timestamp\":\"\(stamp(time))\",\"type\":\"event_msg\",\"payload\":{\"type\":\"\(kind)\"}}\n"
    }

    private func turn(_ time: TimeInterval) -> String {
        event(time, "task_started")
        + "{\"timestamp\":\"\(stamp(time + 1))\",\"type\":\"turn_context\",\"payload\":{\"model\":\"gpt-6-sol\",\"effort\":\"medium\"}}\n"
        + event(time + 20, "task_complete")
    }

    private func setup(_ transcript: Transcript, runs: Bool = true, fresh: Bool = false) throws -> Setup {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let sessions = base.appendingPathComponent("sessions")
        let projects = base.appendingPathComponent("projects")
        let rollouts = base.appendingPathComponent(".codex/sessions")
        let folder = projects.appendingPathComponent("-Users-test-RunHistory")
        for dir in [sessions, folder, rollouts] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let procStart = "Sat Nov 14 20:49:20 2026"
        let seconds = try XCTUnwrap(SessionFile.procStartSeconds(procStart))
        let start = seconds * 1_000_000
        var now = Double(seconds) + 210
        // Mit frischem Lauf liegt jetzt 5 s nach der Schrittkante; ein Start 3 s vor jetzt liegt hinter der Kante.
        if fresh { now = floor(now / AgentSampler.historyStep) * AgentSampler.historyStep + 5 }
        let world = World(Date(timeIntervalSince1970: now))
        func process(_ pid: pid_t, _ tool: String, _ parent: pid_t, _ started: Int64) -> ProcessSnapshot {
            ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: started),
                ppid: parent, uid: getuid(), name: tool, path: "/usr/local/bin/\(tool)",
                cwd: "/Users/test/RunHistory", footprint: 10, cpuPercent: 1)
        }
        world.processes.append(process(7000, "claude", 1, start))
        try Data("{\"pid\":7000,\"procStart\":\"\(procStart)\",\"status\":\"busy\",\"sessionId\":\"s-0\"}".utf8)
            .write(to: sessions.appendingPathComponent("7000.json"))
        if transcript == .long {
            let head = claude(now - 100, user: true) + claude(now - 80)
            let filler = claude(now - 60)
            let text = head + String(repeating: filler, count: 3_145_728 / filler.utf8.count + 1)
            try Data(text.utf8).write(to: folder.appendingPathComponent("s-0.jsonl"))
        }
        var freshKey: String?
        if runs {
            world.processes.append(process(8000, "codex", 7000, start))
            let file = rollouts.appendingPathComponent("rollout-synthetic-0.jsonl")
            try Data((turn(now - 90) + turn(now - 40)).utf8).write(to: file)
            world.paths[8000] = [file.path]
            if fresh {
                let micros = Int64((now - 3) * 1_000_000)
                world.processes.append(process(8001, "codex", 7000, micros))
                freshKey = "8001:\(micros)"
            }
        }
        let sampler = AgentSampler(sessions: SessionDirectory(url: sessions), projectsDirectory: projects,
            resolver: ProjectResolver(uid: getuid(), fileExists: { _ in false }),
            scan: { _ in world.processes }, currentDirectory: { _ in nil },
            launchEnvironment: { _ in ClaudeLaunch(pid: 7000, sessionID: "s-0") },
            openFiles: { pid in world.paths[pid] ?? [] }, runHome: base.path, runUID: getuid(),
            now: { world.date })
        return Setup(sampler: sampler, world: world, start: start, now: now, freshKey: freshKey)
    }

    private func owner(_ s: Setup, expanded: Set<String>? = nil) throws -> AgentChat {
        let report = try XCTUnwrap(s.sampler.run(keepReport: true, expanded: expanded ?? [s.owner]).report)
        return try XCTUnwrap(report.chats.first { $0.id == s.owner })
    }

    func testMissingTranscriptShowsObservedWorkerWithGap() throws {
        let s = try setup(.missing)
        let history = try XCTUnwrap(owner(s).history)
        XCTAssertTrue(history.phases.isEmpty)
        XCTAssertNil(history.lastEvent)
        XCTAssertEqual(history.loadedFrom, s.now)
        let lanes = history.lanes.filter { $0.agentID == s.key }
        XCTAssertEqual(lanes.count, 1)
        XCTAssertEqual(lanes.first?.tool, .codex)
        XCTAssertEqual(lanes.first?.segments.count, 2)
        let drawn = HistoryRules.phases(history, live: .working, agentsRunning: true, now: s.now)
        XCTAssertFalse(drawn.isEmpty)
        XCTAssertTrue(drawn.allSatisfy { $0.state == .notLoaded })
        XCTAssertEqual(s.sampler.historyBuilds, 0)
        XCTAssertNil(try owner(s, expanded: []).history)
    }

    func testFreshRunVisibleBeforeStepEdge() throws {
        let s = try setup(.missing, fresh: true)
        let key = try XCTUnwrap(s.freshKey)
        let history = try XCTUnwrap(owner(s).history)
        XCTAssertTrue(history.lanes.contains { $0.agentID == key && $0.running })
        XCTAssertTrue(history.phases.isEmpty)
    }

    func testWithoutRunsStaysNil() throws {
        let s = try setup(.missing, runs: false)
        XCTAssertNil(try owner(s).history)
        let long = try setup(.long, runs: false)
        XCTAssertNil(try owner(long).history)
        XCTAssertEqual(long.sampler.historyCache[long.owner]?.cursor.loaded, false)
    }

    func testLongTranscriptKeepsWorkerContinuous() throws {
        let s = try setup(.long)
        var sawPartial = false
        var laneStart: TimeInterval?
        for _ in 0..<12 {
            let history = try XCTUnwrap(owner(s).history)
            XCTAssertLessThanOrEqual(s.sampler.historyBytesThisRun, AgentSampler.historyBytesPerRun)
            let lanes = history.lanes.filter { $0.agentID == s.key }
            XCTAssertEqual(lanes.count, 1)
            if let laneStart {
                XCTAssertEqual(lanes.first?.start, laneStart)
            } else {
                laneStart = lanes.first?.start
            }
            if s.sampler.historyCache[s.owner]?.cursor.loaded == true {
                XCTAssertTrue(sawPartial)
                XCTAssertFalse(history.phases.isEmpty)
                XCTAssertEqual(history.lanes.count, lanes.count + history.lanes.filter { $0.agentID != s.key }.count)
                return
            }
            sawPartial = true
            XCTAssertTrue(history.phases.isEmpty)
            XCTAssertEqual(history.loadedFrom, s.now)
        }
        XCTFail("Transkript wurde nicht vollständig geladen")
    }
}
