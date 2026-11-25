import Darwin
import Foundation
import ProcessCore
import XCTest
@testable import Headroom

final class IncrementalWorkerHistoryTestsWithRoles: XCTestCase {
    private final class World {
        var time: TimeInterval
        var processes: [ProcessSnapshot] = []
        init(time: TimeInterval) { self.time = time }
    }

    private struct Fixture {
        let sampler: AgentSampler
        let world: World
        let owner: String
        let worker: String
        let edge: TimeInterval
        let stand: URL
        let subagents: URL

        func report() throws -> AgentReport {
            try XCTUnwrap(sampler.run(keepReport: true, expanded: [owner]).report)
        }
    }

    private func record(_ time: TimeInterval, type: String) -> String {
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: time))
        return "{\"timestamp\":\"\(stamp)\",\"type\":\"\(type)\",\"message\":{\"model\":\"claude-sonnet-4-6\"}}\n"
    }

    private func fixture(session: Bool? = true, associated: Bool = true,
                         workerOffset: Double? = 2, workerHasProject: Bool = true) throws -> Fixture {
        var canonical = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let temporary = FileManager.default.temporaryDirectory.path
        guard realpath(temporary, &canonical) != nil else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let home = URL(fileURLWithPath: String(cString: canonical), isDirectory: true)
            .appendingPathComponent(UUID().uuidString)
        let sessions = home.appendingPathComponent("sessions")
        let projects = home.appendingPathComponent("projects")
        let folder = projects.appendingPathComponent("-Users-test-SamplerRoleHistory")
        let subagents = folder.appendingPathComponent("verified-session/subagents")
        let run = home.appendingPathComponent(".claude/solo-daten/codex/test-run")
        for dir in [sessions, subagents, run] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        addTeardownBlock { try FileManager.default.removeItem(at: home) }
        let procStart = "Sat Nov 14 20:49:20 2026"
        let seconds = try XCTUnwrap(SessionFile.procStartSeconds(procStart))
        let edge = floor((Double(seconds) + 120) / 15) * 15
        let world = World(time: edge + 5)
        let start = seconds * 1_000_000
        func process(_ pid: pid_t, _ type: String, _ ppid: pid_t, _ started: Int64) -> ProcessSnapshot {
            ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: started),
                ppid: ppid, uid: getuid(), name: type, path: "/usr/local/bin/\(type)",
                cwd: pid == 7000 || workerHasProject ? "/Users/test/SamplerRoleHistory" : nil, footprint: 10, cpuPercent: 1)
        }
        world.processes = [process(7000, "claude", 1, start)]
        let workerStart = Int64((edge + (workerOffset ?? 0)) * 1_000_000)
        if workerOffset != nil {
            world.processes.append(process(8000, "codex", associated ? 7000 : 1, workerStart))
        }
        if let session {
            let stamp = session ? procStart : "Sat Nov 14 20:48:20 2026"
            try Data("{\"pid\":7000,\"procStart\":\"\(stamp)\",\"status\":\"busy\",\"sessionId\":\"verified-session\"}".utf8)
                .write(to: sessions.appendingPathComponent("7000.json"))
        }
        try Data((record(edge - 90, type: "user") + record(edge - 60, type: "assistant")).utf8)
            .write(to: folder.appendingPathComponent("verified-session.jsonl"))
        let stand = run.appendingPathComponent("stand.json")
        try writeRole("pruefen", to: stand)
        let sampler = AgentSampler(sessions: SessionDirectory(url: sessions), projectsDirectory: projects,
            resolver: ProjectResolver(uid: getuid(), fileExists: { _ in false }),
            scan: { _ in world.processes }, currentDirectory: { _ in nil },
            launchEnvironment: { _ in
                ClaudeLaunch(pid: associated ? 7000 : nil, sessionID: "unverified-launch-session",
                             codexModel: "gpt-6-sol", codexEffort: "medium",
                             codexOutput: run.appendingPathComponent("letzte.md").path)
            }, openFiles: { _ in [] }, runHome: home.path, runUID: getuid(),
            now: { Date(timeIntervalSince1970: world.time) })
        return Fixture(sampler: sampler, world: world, owner: "claude:7000:\(start)",
                       worker: "8000:\(workerStart)", edge: edge, stand: stand, subagents: subagents)
    }

    private func writeRole(_ art: String, to stand: URL, pid: pid_t = 8000) throws {
        try Data("{\"codex_pid\":\(pid),\"sid\":\"verified-session\",\"art\":\"\(art)\"}".utf8).write(to: stand)
    }

    func testVerifiedRoleReachesReportHistoryAndPast() throws {
        let f = try fixture()
        let run = f.stand.deletingLastPathComponent()
        let home = (0..<4).reduce(run) { path, _ in path.deletingLastPathComponent() }
        XCTAssertEqual(ClaudeStarterRoles.label(outputPath: run.appendingPathComponent("letzte.md").path,
            pid: 8000, sessionID: "verified-session", home: home.path, uid: getuid()), "Review")
        let report = try f.report()
        let child = try XCTUnwrap(report.chats.first { $0.id == f.owner })
        XCTAssertEqual(child.subagents.first?.workerRole, "Review")
        XCTAssertNotNil(child.subagents.first?.model)
        XCTAssertEqual(f.sampler.runLedger.entries[f.worker]?.workerRole, "Review")
        let main = try XCTUnwrap(report.chats.first { $0.id == f.owner })
        XCTAssertEqual(f.sampler.historyCache[f.owner]?.cursor.loaded, true)
        XCTAssertEqual(main.history?.lanes.first { $0.agentID == f.worker }?.workerName, "Review")
        try writeRole("lauf", to: f.stand)
        XCTAssertEqual(try f.report().chats.first { $0.id == f.owner }?.subagents.first?.workerRole, "Review")
        f.world.processes.removeLast()
        f.world.time += 2
        let finished = try XCTUnwrap(try f.report().chats.first { $0.id == f.owner })
        XCTAssertEqual(finished.pastAgents.first { $0.id == f.worker }?.workerRole, "Review")
        XCTAssertEqual(finished.history?.lanes.first { $0.agentID == f.worker }?.workerName, "Review")
    }

    func testRoleLookupGuards() throws {
        let closed = try fixture()
        _ = closed.sampler.run(keepReport: false, expanded: [closed.owner])
        XCTAssertNotNil(closed.sampler.runLedger.entries[closed.worker])
        XCTAssertNil(closed.sampler.runLedger.entries[closed.worker]?.workerRole)
        XCTAssertEqual(try closed.report().chats.first { $0.id == closed.owner }?.subagents.first?.workerRole, "Review")
        for session: Bool? in [nil, false] {
            let f = try fixture(session: session)
            XCTAssertNotNil(try f.report().chats.first { $0.id == f.owner }?.subagents.first { $0.id == f.worker })
            XCTAssertEqual(f.sampler.runLedger.entries[f.worker]?.ownerID, f.owner)
            XCTAssertNil(f.sampler.runLedger.entries[f.worker]?.workerRole)
        }
        let unassociated = try fixture(associated: false)
        let chat = try XCTUnwrap(try unassociated.report().chats.first { $0.kind == .chat(.codex) })
        XCTAssertNil(chat.parentID)
        XCTAssertNotNil(unassociated.sampler.runLedger.entries[unassociated.worker])
        XCTAssertNil(unassociated.sampler.runLedger.entries[unassociated.worker]?.workerRole)
        let standalone = try fixture(associated: false, workerHasProject: false)
        let soloID = "codex:\(standalone.worker)"
        XCTAssertNotNil(try standalone.report().chats.first { $0.id == soloID })
        XCTAssertEqual(standalone.sampler.runLedger.entries[standalone.worker]?.ownerID, soloID)
        XCTAssertNil(standalone.sampler.runLedger.entries[standalone.worker]?.workerRole)
        let wrongPID = try fixture()
        try writeRole("pruefen", to: wrongPID.stand, pid: 8001)
        _ = try wrongPID.report()
        XCTAssertNil(wrongPID.sampler.runLedger.entries[wrongPID.worker]?.workerRole)
    }

    func testLoadedHistoryShowsCodexAtAndAfterEdgeAndKeepsGridOtherwise() throws {
        for offset: Double in [0, 2, -1, 7] {
            let f = try fixture(workerOffset: offset)
            let main = try XCTUnwrap(try f.report().chats.first { $0.id == f.owner })
            let fresh = offset >= 0 && offset < 5
            XCTAssertEqual(f.sampler.historyCache[f.owner]?.cursor.loaded, true)
            XCTAssertEqual(f.sampler.historyCache[f.owner]?.shownKey?.step, fresh ? f.world.time : f.edge)
            XCTAssertEqual(main.history?.lanes.contains { $0.agentID == f.worker && $0.running }, offset < 5)
        }
    }

    func testLoadedHistoryShowsClaudeTranscriptWorkerAtEdge() throws {
        let f = try fixture(workerOffset: nil)
        let agent = f.subagents.appendingPathComponent("agent-a1.jsonl")
        let meta = f.subagents.appendingPathComponent("agent-a1.meta.json")
        try Data(#"{"agentType":"test","finished":false}"#.utf8).write(to: meta)
        try Data(record(f.edge, type: "assistant").utf8).write(to: agent)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: f.world.time - 1)],
                                             ofItemAtPath: agent.path)
        let main = try XCTUnwrap(try f.report().chats.first { $0.id == f.owner })
        XCTAssertEqual(f.sampler.historyCache[f.owner]?.cursor.loaded, true)
        XCTAssertEqual(f.sampler.historyCache[f.owner]?.shownKey?.step, f.world.time)
        XCTAssertTrue(main.history?.lanes.contains { $0.agentID == "a1" && $0.running } == true)
    }
}
