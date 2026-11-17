import XCTest
import ProcessCore
@testable import Headroom

final class AgentSamplerTests: XCTestCase {
    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentSamplerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func process(pid: pid_t, ppid: pid_t, name: String, path: String,
                         start: Int64 = 1_000_000) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: start),
            ppid: ppid, uid: getuid(), name: name, path: path,
            cwd: nil, footprint: 10 * 1_048_576, cpuPercent: 1
        )
    }

    private func sampler(sessions: URL, projects: URL,
                         scan: @escaping (ProcessTable) -> [ProcessSnapshot],
                         currentDirectory: @escaping (pid_t) -> String? = { _ in nil }) -> AgentSampler {
        AgentSampler(
            sessions: SessionDirectory(url: sessions),
            projectsDirectory: projects,
            resolver: ProjectResolver(uid: 501, fileExists: { _ in false }),
            scan: scan,
            currentDirectory: currentDirectory,
            openFiles: { _ in [] }, runHome: projects.path
        )
    }

    // MARK: Takt

    func testCadence() {
        XCTAssertEqual(AgentCadence.mode(itemShown: false, dashboardOpen: true), .off)
        XCTAssertEqual(AgentCadence.mode(itemShown: false, dashboardOpen: false), .off)
        let background = AgentCadence.mode(itemShown: true, dashboardOpen: false)
        XCTAssertEqual(background, .background)
        XCTAssertEqual(background.interval, 15)
        XCTAssertEqual(background.tolerance, 5)
        let foreground = AgentCadence.mode(itemShown: true, dashboardOpen: true)
        XCTAssertEqual(foreground, .foreground)
        XCTAssertEqual(foreground.interval, 3)
        XCTAssertEqual(foreground.tolerance, 0.3, accuracy: 0.0001)
        XCTAssertNil(AgentCadence.off.interval)
        XCTAssertEqual(AgentCadence.off.tolerance, 0)
    }

    // MARK: Läufe

    func testFirstRunHasNoCPUYet() {
        let sampler = AgentSampler()
        let first = sampler.run(keepReport: true)
        XCTAssertNil(first.summary.cpuPercent)
        XCTAssertEqual(first.report?.cpuMeasured, false)
        let second = sampler.run(keepReport: true)
        XCTAssertNotNil(second.summary.cpuPercent)
        XCTAssertEqual(second.report?.cpuMeasured, true)
    }

    func testReportOnlyWhenAsked() {
        let sampler = AgentSampler()
        XCTAssertNil(sampler.run(keepReport: false).report)
        XCTAssertNotNil(sampler.run(keepReport: true).report)
    }

    func testStopReleasesTable() {
        let sampler = AgentSampler()
        XCTAssertFalse(sampler.isTableAlive)
        _ = sampler.run(keepReport: false)
        XCTAssertTrue(sampler.isTableAlive)
        _ = sampler.run(keepReport: false)
        sampler.stop()
        XCTAssertFalse(sampler.isTableAlive)
        XCTAssertNil(sampler.run(keepReport: false).summary.cpuPercent)
    }

    func testSessionFilesReadOncePerMtimeAndCapped() throws {
        let sessions = try makeTempDirectory()
        let projects = try makeTempDirectory()
        let start = AgentFixtures.realStart(50001)
        let root = process(pid: 50001, ppid: 1, name: "claude", path: "/usr/local/bin/claude", start: start)
        try FileManager.default.copyItem(at: AgentFixtures.directory.fileURL(pid: 50001),
                                         to: sessions.appendingPathComponent("50001.json"))

        let single = sampler(sessions: sessions, projects: projects, scan: { _ in [root] })
        let report = single.run(keepReport: true).report
        XCTAssertEqual(report?.chats.first?.title, "Chat A")
        _ = single.run(keepReport: false)
        XCTAssertEqual(single.sessionFileReads, 1)

        let file = sessions.appendingPathComponent("50001.json")
        let old = try XCTUnwrap(SessionDirectory(url: sessions).modificationDate(pid: 50001))
        try FileManager.default.setAttributes([.modificationDate: old.addingTimeInterval(10)], ofItemAtPath: file.path)
        _ = single.run(keepReport: false)
        XCTAssertEqual(single.sessionFileReads, 2)

        // 250 Sitzungen: je Lauf höchstens 200 Dateien, der Rest im nächsten Lauf.
        let manySessions = try makeTempDirectory()
        var many: [ProcessSnapshot] = []
        for index in 0..<250 {
            let pid = pid_t(60_000 + index)
            many.append(process(pid: pid, ppid: 1, name: "claude", path: "/usr/local/bin/claude"))
            let json = "{\"pid\": \(pid), \"procStart\": \"Sat Nov 14 20:49:20 2026\", \"status\": \"idle\", \"name\": \"Chat \(index)\"}"
            try json.write(to: manySessions.appendingPathComponent("\(pid).json"), atomically: true, encoding: .utf8)
        }
        let capped = sampler(sessions: manySessions, projects: projects, scan: { _ in many })
        _ = capped.run(keepReport: false)
        XCTAssertEqual(capped.sessionFileReads, 200)
        _ = capped.run(keepReport: false)
        XCTAssertEqual(capped.sessionFileReads, 250)
        _ = capped.run(keepReport: false)
        XCTAssertEqual(capped.sessionFileReads, 250)
    }

    func testCwdOnlyForCandidates() throws {
        let sessions = try makeTempDirectory()
        let projects = try makeTempDirectory()
        let fake = [
            process(pid: 7000, ppid: 1, name: "claude", path: "/usr/local/bin/claude"),
            process(pid: 7001, ppid: 7000, name: "node", path: "/usr/local/bin/node"),
            process(pid: 7100, ppid: 1, name: "Finder", path: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder")
        ]
        var asked: [pid_t] = []
        let sampler = sampler(sessions: sessions, projects: projects, scan: { _ in fake },
                              currentDirectory: { pid in asked.append(pid); return "/Users/test/Projects/Shooter" })
        let report = sampler.run(keepReport: true).report
        XCTAssertEqual(asked, [7000])
        XCTAssertEqual(report?.chats.first?.project?.name, "Shooter")
        _ = sampler.run(keepReport: false)
        XCTAssertEqual(asked, [7000])
    }

    func testFailedCwdIsRetriedAfterFourRuns() throws {
        let sessions = try makeTempDirectory()
        let projects = try makeTempDirectory()
        let fake = [process(pid: 7000, ppid: 1, name: "claude", path: "/usr/local/bin/claude")]
        var asked = 0
        let sampler = sampler(sessions: sessions, projects: projects, scan: { _ in fake },
                              currentDirectory: { _ in asked += 1; return nil })
        for _ in 1...4 { _ = sampler.run(keepReport: false) }
        XCTAssertEqual(asked, 1)
        _ = sampler.run(keepReport: false)
        XCTAssertEqual(asked, 2)
    }

    func testServerChildCwdIsReReadOnlyWithOpenDashboard() throws {
        let sessions = try makeTempDirectory()
        let projects = try makeTempDirectory()
        let fake = [
            process(pid: 7000, ppid: 1, name: "claude", path: "/usr/local/bin/claude"),
            process(pid: 7200, ppid: 1, name: "codex", path: "/Applications/ChatGPT.app/Contents/Resources/codex"),
            process(pid: 7201, ppid: 7200, name: "zsh", path: "/bin/zsh")
        ]
        func run(keepReport: Bool) -> [pid_t: Int] {
            var asked: [pid_t: Int] = [:]
            let sampler = sampler(sessions: sessions, projects: projects, scan: { _ in fake },
                                  currentDirectory: { pid in asked[pid, default: 0] += 1; return "/Users/test/Projects/Shooter" })
            for _ in 1...3 { _ = sampler.run(keepReport: keepReport) }
            return asked
        }
        XCTAssertEqual(run(keepReport: true), [7000: 1, 7201: 3])
        XCTAssertEqual(run(keepReport: false), [7000: 1, 7201: 1])
    }
}

/// Handmessung für K4: nur mit HEADROOM_AGENTS_LIVE=1, sonst übersprungen.
final class AgentLiveCheck: XCTestCase {
    func testPrintChatsForFootprintComparison() throws {
        guard ProcessInfo.processInfo.environment["HEADROOM_AGENTS_LIVE"] == "1" else {
            throw XCTSkip("HEADROOM_AGENTS_LIVE=1 setzen, um echte Chats zu messen")
        }
        let sampler = AgentSampler()
        _ = sampler.run(keepReport: true)
        let started = Date()
        let report = try XCTUnwrap(sampler.run(keepReport: true).report)
        let milliseconds = Int(Date().timeIntervalSince(started) * 1000)
        let own = getpid()
        for chat in report.chats {
            let id = chat.id.replacingOccurrences(of: " ", with: "_")
            if chat.memberPIDs.contains(own) {
                print("AGENTCHECK_SKIP \(id)")
            } else {
                print("AGENTCHECK \(id) \(chat.footprint) \(chat.memberPIDs.map(String.init).joined(separator: ","))")
            }
        }
        print("AGENTCHECK_TIME \(milliseconds)")
    }
}

/// K1c (M-C1): Takt mit Fernbedarf und Bericht für Fernanfragen; rot, bis K4 sie erfüllt.
extension AgentSamplerTests {
    func testCadenceRemoteDemand() {
        XCTAssertEqual(AgentCadence.mode(itemShown: false, dashboardOpen: false, remoteDemand: true), .background)
        XCTAssertEqual(AgentCadence.mode(itemShown: true, dashboardOpen: false, remoteDemand: true), .background)
        XCTAssertEqual(AgentCadence.mode(itemShown: true, dashboardOpen: true, remoteDemand: true), .foreground)
        XCTAssertEqual(AgentCadence.mode(itemShown: true, dashboardOpen: true, remoteDemand: false), .foreground)
        XCTAssertEqual(AgentCadence.mode(itemShown: false, dashboardOpen: false, remoteDemand: false), .off)
    }

    /// Echte Lage wie in AgentSamplerActivityTests: Sitzungsdatei 7000.json, Transkript mit Modell, ein laufender
    /// Subagent (meta.json + frische jsonl) und cwd. Nur so erreicht der Lauf den Transkriptpfad (annotate).
    func testRemoteReportWithoutTranscripts() throws {
        let procStart = "Sat Nov 14 20:49:20 2026"
        let started = SessionFile.procStartSeconds(procStart)! * 1_000_000
        let sessions = try makeTempDirectory()
        let projects = try makeTempDirectory()
        let root = process(pid: 7000, ppid: 1, name: "claude", path: "/usr/local/bin/claude", start: started)
        let json = "{\"pid\":7000,\"procStart\":\"\(procStart)\",\"status\":\"busy\",\"name\":\"Chat A\",\"sessionId\":\"s-001\"}"
        try json.write(to: sessions.appendingPathComponent("7000.json"), atomically: true, encoding: .utf8)
        let folder = projects.appendingPathComponent("-Users-test-Shooter", isDirectory: true)
        let subagents = folder.appendingPathComponent("s-001/subagents", isDirectory: true)
        try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
        func line(_ object: [String: Any]) -> String {
            String(decoding: (try? JSONSerialization.data(withJSONObject: object)) ?? Data(), as: UTF8.self) + "\n"
        }
        let user = line(["type": "user", "message": ["role": "user", "content": "synthetic"]])
        let reply = line(["type": "assistant", "message": ["model": "claude-sonnet-5-5", "role": "assistant",
                                                           "stop_reason": "end_turn",
                                                           "content": [["type": "text", "text": "synthetic"]]]])
        try Data((user + reply).utf8).write(to: folder.appendingPathComponent("s-001.jsonl"))
        try Data("{\"agentType\":\"explorer\",\"description\":\"synthetic\"}".utf8)
            .write(to: subagents.appendingPathComponent("agent-a1.meta.json"))
        try Data("{\"type\":\"user\"}\n".utf8).write(to: subagents.appendingPathComponent("agent-a1.jsonl"))
        let fake = [root]
        func makeSampler() -> AgentSampler {
            sampler(sessions: sessions, projects: projects, scan: { _ in fake },
                    currentDirectory: { $0 == 7000 ? "/Users/test/Shooter" : nil })
        }

        // Gegenprobe: offenes Dashboard liest das Transkript und kennt Modell und laufenden Agenten.
        let open = makeSampler()
        let full = try XCTUnwrap(try XCTUnwrap(open.run(keepReport: true).report).chats.first)
        XCTAssertGreaterThan(open.transcriptAccesses, 0)
        XCTAssertNotNil(full.model)
        XCTAssertEqual(full.runningAgents, 1)

        // Fernanfrage bei geschlossenem Dashboard: kein Transkriptzugriff, aber die billige Agentenzählung (E23).
        let closed = makeSampler()
        let result = closed.run(keepReport: false, remote: true)
        XCTAssertNil(result.report)
        let remote = try XCTUnwrap(result.remote)
        XCTAssertEqual(closed.transcriptAccesses, 0)
        XCTAssertEqual(closed.transcriptReads, 0)
        XCTAssertEqual(closed.agentTailReads, 0)
        XCTAssertNil(remote.load)
        XCTAssertEqual(remote.chats.count, 1)
        let chat = try XCTUnwrap(remote.chats.first)
        XCTAssertTrue(chat.subagents.isEmpty)
        XCTAssertNil(chat.model)
        XCTAssertNil(chat.role)
        XCTAssertEqual(chat.runningAgents, 1)
    }

    func testNoRemoteReportWhenNotAsked() throws {
        let sessions = try makeTempDirectory()
        let projects = try makeTempDirectory()
        let fake = [process(pid: 100, ppid: 1, name: "claude", path: "/Users/test/.local/bin/claude")]
        let sampler = sampler(sessions: sessions, projects: projects, scan: { _ in fake })
        XCTAssertNil(sampler.run(keepReport: false, remote: false).remote)
        XCTAssertNil(sampler.run(keepReport: true, remote: false).remote)
    }
}
