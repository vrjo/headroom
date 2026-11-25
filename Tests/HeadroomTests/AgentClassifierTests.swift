import XCTest
import ProcessCore
@testable import Headroom

final class AgentClassifierTests: XCTestCase {
    private let shooter = AgentProject(path: "/Users/test/Projects/Shooter", name: "Shooter")
    private let sprachapp = AgentProject(path: "/Users/test/Projects/Sprachapp", name: "Sprachapp")

    private func mib(_ value: UInt64) -> UInt64 { value * 1_048_576 }

    private func classify(_ processes: [ProcessSnapshot]) -> AgentReport {
        AgentClassifier.classify(processes, sessions: AgentFixtures.sessions(for: processes),
                                 projectSlugs: AgentFixtures.projectSlugs, resolver: AgentFixtures.resolver())
    }

    private func report(_ scenario: String) -> AgentReport {
        classify(AgentFixtures.snapshots(scenario))
    }

    private func chat(_ id: String, in report: AgentReport) throws -> AgentChat {
        try XCTUnwrap(report.chats.first { $0.id == id }, "Chat \(id) fehlt")
    }

    private func allPIDs(_ report: AgentReport) -> [pid_t] {
        report.chats.flatMap { $0.memberPIDs } + report.apps.flatMap { $0.memberPIDs }
    }

    // MARK: Claude Code

    func testClaudeRootCollectsItsChildren() throws {
        let report = report("claudeWithChildren")
        XCTAssertEqual(report.chats.count, 2)

        let a = report.chats[0]
        XCTAssertEqual(a.id, "claude:50001:\(AgentFixtures.realStart(50001))")
        XCTAssertEqual(a.kind, .chat(.claude))
        XCTAssertEqual(a.memberPIDs, [2001, 2002, 2003, 50001])
        XCTAssertEqual(a.footprint, mib(1052))
        XCTAssertEqual(a.cpuPercent, 200, accuracy: 1e-9)
        XCTAssertEqual(a.project, shooter)
        XCTAssertEqual(a.title, "Chat A")
        XCTAssertEqual(a.status, .idle)

        let b = report.chats[1]
        XCTAssertEqual(b.id, "claude:50002:\(AgentFixtures.realStart(50002))")
        XCTAssertEqual(b.footprint, mib(100))
        XCTAssertEqual(b.cpuPercent, 80, accuracy: 1e-9)
        XCTAssertEqual(b.status, .busy)
        XCTAssertEqual(b.title, "Chat B")
        XCTAssertEqual(b.project, sprachapp)
    }

    func testClaudeDesktopSSHRootUsesSessionAndCollectsItsChild() throws {
        let version = "2.1.321-0add941e9cdd"
        let root = ProcessSnapshot(
            identity: ProcessCore.ProcessIdentity(pid: 50001, startedAtMicroseconds: AgentFixtures.realStart(50001)),
            ppid: 8000, uid: getuid(), name: version, path: "/Users/test/.claude/remote/ccd-cli/\(version)",
            cwd: shooter.path, footprint: mib(100), cpuPercent: 20)
        let child = snap(8001, root.pid, "node", "/usr/local/bin/node")
        let processes = [root, child]

        XCTAssertEqual(AgentClassifier.cwdCandidates(in: processes), [root.pid])
        let report = classify(processes)
        XCTAssertEqual(report.chats.count, 1)
        let chat = try chat("claude:\(root.pid):\(root.identity.startedAtMicroseconds)", in: report)
        XCTAssertEqual(chat.kind, .chat(.claude))
        XCTAssertEqual(chat.project, shooter)
        XCTAssertEqual(chat.title, "Chat A")
        XCTAssertEqual(chat.status, .idle)
        XCTAssertEqual(chat.memberPIDs, [child.pid, root.pid])
    }

    func testClaudeDesktopSSHRejectsOtherPathsAndFileNames() {
        let version = "2.1.321-0add941e9cdd"
        let remote = "/Users/test/.claude/remote"
        let cases = [
            ("87375cc7c944eb9d45c8d9267edc70a4b4827961", "\(remote)/srv"),
            (version, "\(remote)/srv"),
            (version, "\(remote)/ccd-cli/cache"),
            (version, "/Users/test/Projects/Shooter/.claude/remote/ccd-cli"),
            ("launcher", "\(remote)/ccd-cli"),
            ("\(version).bak", "\(remote)/ccd-cli")
        ]
        for (name, directory) in cases {
            let path = "\(directory)/\(name)"
            let process = snap(8002, 8000, name, path, cwd: shooter.path)
            XCTAssertTrue(AgentClassifier.cwdCandidates(in: [process]).isEmpty, path)
            XCTAssertTrue(classify([process]).chats.isEmpty, path)
        }
    }

    func testChatMembersLeaveTheAppBaseline() {
        let report = report("claudeWithChildren")
        XCTAssertEqual(report.apps.count, 1)
        XCTAssertEqual(report.apps[0].name, "Claude")
        XCTAssertEqual(report.apps[0].memberPIDs, [1000, 1001, 1010, 1020, 1030])
        XCTAssertEqual(report.apps[0].footprint, mib(842))
        XCTAssertEqual(report.apps[0].cpuPercent, 16, accuracy: 1e-9)

        let pids = allPIDs(report)
        XCTAssertEqual(pids.count, Set(pids).count, "keine PID doppelt")
        XCTAssertFalse(pids.contains(3000))
    }

    func testBusyCountOnlyFromClaudeStatus() {
        XCTAssertEqual(report("claudeWithChildren").busyCount, 1)
        XCTAssertEqual(report("codexServer").busyCount, 0)
    }

    func testMissingOrBrokenSessionFile() {
        let report = report("sessionMissingOrBroken")
        XCTAssertEqual(report.chats.map { $0.rootPID }, [50004, 40001])
        XCTAssertEqual(report.chats.map { $0.title }, ["Shooter", "Sprachapp"])
        XCTAssertEqual(report.chats.map { $0.status }, [nil, nil])
        XCTAssertEqual(report.busyCount, 0)
    }

    func testReusedPidLosesTheSession() {
        let processes = AgentFixtures.snapshots("pidReused")
        let reused = classify(processes)
        XCTAssertEqual(reused.chats.count, 1)
        XCTAssertEqual(reused.chats[0].rootPID, 50003)
        XCTAssertNil(reused.chats[0].status)
        XCTAssertEqual(reused.chats[0].title, "Shooter")
        XCTAssertFalse(allPIDs(reused).contains(50001))

        // Gleiche Liste, aber 50003 startet wieder zur Zeit der Sitzungsdatei (C + 0,9 s).
        let fitted = processes.map { process -> ProcessSnapshot in
            guard process.pid == 50003 else { return process }
            return ProcessSnapshot(
                identity: ProcessCore.ProcessIdentity(pid: 50003,
                                                      startedAtMicroseconds: AgentFixtures.realStart(50003) + 900_000),
                ppid: process.ppid, uid: process.uid, name: process.name, path: process.path,
                cwd: process.cwd, footprint: process.footprint, cpuPercent: process.cpuPercent)
        }
        let valid = classify(fitted)
        XCTAssertEqual(valid.chats.count, 1)
        XCTAssertEqual(valid.chats[0].status, .idle)
        XCTAssertEqual(valid.chats[0].title, "Chat C")
        XCTAssertFalse(allPIDs(valid).contains(50001))
    }

    // MARK: Codex und Antigravity

    func testCodexServerSplitsByOwnCwd() throws {
        let report = report("codexServer")

        let shooterChat = try chat("codex:/Users/test/Projects/Shooter", in: report)
        XCTAssertEqual(shooterChat.kind, .chat(.codex))
        XCTAssertEqual(shooterChat.memberPIDs, [4011, 4012, 4015])
        XCTAssertEqual(shooterChat.footprint, mib(127))
        XCTAssertEqual(shooterChat.cpuPercent, 40, accuracy: 1e-9)
        XCTAssertEqual(shooterChat.rootPID, 4010)
        XCTAssertEqual(shooterChat.title, "Shooter")

        let sprachChat = try chat("codex:/Users/test/Projects/Sprachapp", in: report)
        XCTAssertEqual(sprachChat.memberPIDs, [4013])
        XCTAssertEqual(sprachChat.footprint, mib(3))

        let nowhere = try chat("codex:/private/tmp/claude-501/-Users-test-Projects-Nowhere", in: report)
        XCTAssertEqual(nowhere.memberPIDs, [4016])
        XCTAssertEqual(nowhere.project?.name, "scratchpad")

        let app = try XCTUnwrap(report.apps.first { $0.name == "ChatGPT" })
        XCTAssertEqual(app.memberPIDs, [4000, 4010, 4014, 4020])
        XCTAssertEqual(app.footprint, mib(340))
        XCTAssertEqual(app.cpuPercent, 4, accuracy: 1e-9)

        let pids = allPIDs(report)
        XCTAssertFalse(pids.contains(4098))
        XCTAssertFalse(pids.contains(4099))
    }

    /// Live-Befund 2026-11-16: Codex-Helfer in `/Library` und `~/.codex/plugins/…` wurden zu
    /// Schein-Projekten. Sie gehören zur App-Grundlast.
    func testServerHelpersOutsideProjectsAreNotProjects() {
        XCTAssertTrue(AgentClassifier.isProjectLocation("/Users/test/Projects/Shooter"))
        XCTAssertTrue(AgentClassifier.isProjectLocation("/private/tmp/claude-501/-Users-test-X/y"))
        XCTAssertFalse(AgentClassifier.isProjectLocation("/Library"))
        XCTAssertFalse(AgentClassifier.isProjectLocation("/"))
        XCTAssertFalse(AgentClassifier.isProjectLocation("/Users/test"))
        XCTAssertFalse(AgentClassifier.isProjectLocation("/Users/test/.codex/plugins/cache/x"))
        XCTAssertFalse(AgentClassifier.isProjectLocation("/Users/test/Library/Application Support/X"))
    }

    func testStandaloneCodexIsItsOwnChat() throws {
        let chat = try chat("codex-run:/Users/test/Projects/Sprachapp", in: report("codexServer"))
        XCTAssertEqual(chat.runningAgents, 1)
        XCTAssertEqual(chat.kind, .chat(.codex))
        XCTAssertEqual(chat.memberPIDs, [4100, 4101])
        XCTAssertEqual(chat.footprint, mib(100))
        XCTAssertEqual(chat.cpuPercent, 15, accuracy: 1e-9)
        XCTAssertEqual(chat.project, sprachapp)
        XCTAssertNil(chat.status)
    }

    func testAgyIsARoot() throws {
        let chat = try chat("agy-run:/Users/test/Projects/Shooter", in: report("codexServer"))
        XCTAssertEqual(chat.runningAgents, 1)
        XCTAssertEqual(chat.kind, .chat(.agy))
        XCTAssertEqual(chat.memberPIDs, [7000, 7002])
        XCTAssertEqual(chat.footprint, mib(50))
        XCTAssertEqual(chat.title, "Shooter")
    }

    // MARK: Waisen

    func testOrphanInKnownProjectIsLeftRunning() throws {
        let report = report("orphans")
        XCTAssertEqual(report.chats.map { $0.rootPID }, [50001, 6000, 6100, 6500])

        let left = try chat("left:6000:\(AgentFixtures.start("orphans", pid: 6000))", in: report)
        XCTAssertEqual(left.kind, .leftRunning)
        XCTAssertEqual(left.memberPIDs, [6000, 6001])
        XCTAssertEqual(left.footprint, mib(68))
        XCTAssertEqual(left.project, shooter)
        XCTAssertEqual(left.title, "left running: node")
        XCTAssertNil(left.status)

        let old = try XCTUnwrap(report.chats.first { $0.rootPID == 6100 })
        XCTAssertEqual(old.kind, .leftRunning)
        XCTAssertEqual(old.project, AgentProject(path: "/Users/test/Projects/Old", name: "Old"))

        let scratch = try XCTUnwrap(report.chats.first { $0.rootPID == 6500 })
        XCTAssertEqual(scratch.kind, .leftRunning)
        XCTAssertEqual(scratch.project, shooter)
    }

    func testUnknownOrphanAndSystemProcessesAreIgnored() {
        let report = report("orphans")
        let pids = allPIDs(report)
        XCTAssertFalse(pids.contains(6200))
        XCTAssertFalse(pids.contains(6300))
        XCTAssertEqual(report.apps, [AgentApp(name: "Gemini", memberPIDs: [6400], footprint: mib(18), cpuPercent: 0)])
    }

    // MARK: Waisen, die Agenten beherbergen

    private func snap(_ pid: pid_t, _ ppid: pid_t, _ name: String, _ path: String, cwd: String? = nil) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: 1_000_000),
            ppid: ppid, uid: getuid(), name: name, path: path, cwd: cwd,
            footprint: mib(10), cpuPercent: 1)
    }

    private let oldDir = "/Users/test/Projects/Old"

    private func launch(_ args: [String]) throws -> ClaudeLaunch {
        var count = Int32(args.count)
        var block = withUnsafeBytes(of: &count) { Array($0) }
        for value in ["/synthetic/" + args[0], ""] + args {
            block.append(contentsOf: value.utf8)
            block.append(0)
        }
        block.append(0)
        return try XCTUnwrap(block.withUnsafeBytes { LaunchEnvironment.parse($0) })
    }

    func testBundledCodexCliAndHeadlessClaudeAreSampledOnBothPaths() throws {
        let bundled = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
        let server = snap(8020, 1, "codex", bundled)
        let cli = snap(8021, 1, "codex", bundled)
        let helper = snap(8022, cli.pid, "node", "/usr/local/bin/node")
        let claude = snap(8023, 1, "claude", "/usr/local/bin/claude")
        let processes = [server, cli, helper, claude]
        let launches = try [
            server.pid: launch(["codex", "app-server", "--model=sol"]),
            cli.pid: launch(["codex", "exec", "-m", "gpt-6.2-sol", "-c", "model_reasoning_effort=medium", "app-server"]),
            claude.pid: launch(["claude", "-p", "--model", "fable", "Implement the change"])
        ]
        XCTAssertTrue(AgentClassifier.isServer(server, launch: launches[server.pid]))
        XCTAssertTrue(AgentClassifier.isServer(server))
        XCTAssertFalse(AgentClassifier.isServer(cli, launch: launches[cli.pid]))
        XCTAssertEqual(AgentClassifier.launchCandidates(in: processes), [server.pid, cli.pid, claude.pid])
        XCTAssertEqual(AgentClassifier.cwdCandidates(in: processes, launches: launches), [cli.pid, claude.pid])

        var openedServers: [pid_t] = []
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sampler = AgentSampler(sessions: SessionDirectory(url: directory), projectsDirectory: directory,
            resolver: AgentFixtures.resolver(), scan: { _ in processes }, currentDirectory: { _ in self.oldDir },
            launchEnvironment: { launches[$0] }, openFiles: { openedServers.append($0); return [] },
            runHome: directory.path)
        let local = try XCTUnwrap(sampler.run(keepReport: true).report)
        let codex = try XCTUnwrap(local.chats.first { $0.kind == .chat(.codex) })
        XCTAssertEqual(codex.memberPIDs, [cli.pid, helper.pid])
        XCTAssertEqual(codex.model, ModelInfo(model: "Sol", effort: "medium"))
        XCTAssertTrue(AgentsCounting.liveChat(codex, at: 1_800_000_000))
        let headless = try XCTUnwrap(local.chats.first { $0.kind == .chat(.claude) })
        XCTAssertEqual(headless.status, .busy)
        XCTAssertEqual(headless.activity, .working)
        XCTAssertTrue(AgentsCounting.liveChat(headless, at: 1_800_000_000))
        XCTAssertTrue(AgentsCounting.isWorkingChat(headless))

        let remote = try XCTUnwrap(sampler.run(keepReport: false, remote: true).remote)
        let agents = QueryState.agents(report: remote).agents
        XCTAssertEqual(Set(agents.compactMap(\.model)), ["sol", "fable"])
        XCTAssertEqual(agents.map(\.status), ["busy", "busy"])
        XCTAssertEqual(openedServers, [server.pid, server.pid])
        XCTAssertEqual(sampler.launchReads, 3)
    }

    func testClaudePrintModeRespectsAnExplicitIdleSession() throws {
        let process = snap(8023, 1, "claude", "/usr/local/bin/claude")
        let idle = SessionFile(pid: process.pid, procStart: "Thu Jan 1 00:00:01 1970", status: .idle, title: nil)
        let printMode = try launch(["claude", "--print", "Do work"])
        XCTAssertTrue(printMode.isPrintMode)
        XCTAssertFalse(try launch(["claude", "--", "--print"]).isPrintMode)
        XCTAssertEqual(try launch(["codex", "--model=gpt-6-astra"]).codexMode, .cli)
        XCTAssertEqual(try launch(["codex", "review"]).codexMode, .cli)
        let report = AgentClassifier.classify([process], sessions: [process.pid: idle], projectSlugs: [],
                                              resolver: AgentFixtures.resolver(), launches: [process.pid: printMode])
        XCTAssertEqual(report.chats.first?.status, .idle)
        XCTAssertFalse(try XCTUnwrap(report.chats.first.map(AgentsCounting.isWorkingChat)))
    }

    func testTmuxOrphanHostingAnAgentIsNotLeftRunning() throws {
        let report = classify([
            snap(8000, 1, "tmux", "/opt/homebrew/bin/tmux", cwd: oldDir),
            snap(8001, 8000, "zsh", "/bin/zsh", cwd: oldDir),
            snap(8002, 8001, "claude", "/usr/local/bin/claude", cwd: oldDir)
        ])
        XCTAssertFalse(report.chats.contains { $0.kind == .leftRunning })
        XCTAssertFalse(allPIDs(report).contains(8000))
        let chat = try chat("claude:8002:1000000", in: report)
        XCTAssertEqual(chat.memberPIDs, [8002])
    }

    func testNodeOrphanHostingAnAgentIsNotLeftRunning() {
        let report = classify([
            snap(8100, 1, "node", "/usr/local/bin/node", cwd: oldDir),
            snap(8101, 8100, "bash", "/bin/bash", cwd: oldDir),
            snap(8102, 8101, "claude", "/usr/local/bin/claude", cwd: oldDir)
        ])
        XCTAssertFalse(report.chats.contains { $0.kind == .leftRunning })
        XCTAssertEqual(report.chats.map { $0.rootPID }, [8102])
    }

    func testPlainNodeOrphanStaysLeftRunning() {
        let report = classify([snap(8200, 1, "node", "/usr/local/bin/node", cwd: oldDir)])
        XCTAssertEqual(report.chats.map { $0.kind }, [.leftRunning])
    }

    func testTerminalMultiplexersAreNeverLeftRunning() {
        for name in ["tmux", "screen", "mosh-server", "zellij"] {
            let report = classify([snap(8300, 1, name, "/opt/homebrew/bin/\(name)", cwd: oldDir)])
            XCTAssertTrue(report.chats.isEmpty, name)
            XCTAssertTrue(AgentClassifier.cwdCandidates(in: [snap(8300, 1, name, "/opt/homebrew/bin/\(name)")]).isEmpty, name)
        }
    }

    // MARK: Hilfsfunktionen und Summen

    func testCwdCandidates() {
        func candidates(_ scenario: String) -> Set<pid_t> {
            AgentClassifier.cwdCandidates(in: AgentFixtures.snapshots(scenario))
        }
        XCTAssertEqual(candidates("claudeWithChildren"), [50001, 50002])
        XCTAssertEqual(candidates("codexServer"), [4011, 4012, 4013, 4014, 4015, 4016, 4100, 7000])
        XCTAssertEqual(candidates("orphans"), [50001, 6000, 6100, 6200, 6500])
    }

    func testComputeUsesWholeMachine() {
        let a = report("claudeWithChildren").chats[0]
        XCTAssertEqual(a.compute(cores: 10), 20, accuracy: 1e-9)
    }

    func testReportTotals() {
        let report = report("claudeWithChildren")
        XCTAssertEqual(report.footprint, mib(1152))
        XCTAssertEqual(report.cpuPercent, 280, accuracy: 1e-9)
        XCTAssertTrue(report.cpuMeasured)
    }
}
