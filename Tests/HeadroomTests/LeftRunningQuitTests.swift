import XCTest
import ProcessCore
@testable import Headroom

/// Risiko-Muster K5: Diese Tests wurden vor dem Code geschrieben. Sie sichern, dass ein Klick auf
/// „left running“ nie etwas anderes trifft als die eine Waisen-PID – und dass Kinder weiterlaufen.
final class LeftRunningQuitTests: XCTestCase {
    private let own = getuid()
    private let start: Int64 = 1_794_600_006_000_000
    private let project = AgentProject(path: "/Users/test/Projects/Shooter", name: "Shooter")

    private func snapshot(pid: pid_t, start: Int64, uid: uid_t? = nil, ppid: pid_t = 1,
                          name: String = "node", path: String = "/opt/homebrew/bin/node") -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: start),
            ppid: ppid, uid: uid ?? own, name: name, path: path,
            cwd: nil, footprint: 58 * 1_048_576, cpuPercent: 0
        )
    }

    private func leftRunning(root: pid_t = 6000, start: Int64? = nil, members: [pid_t] = [6000, 6001]) -> AgentChat {
        let begin = start ?? self.start
        return AgentChat(
            id: "left:\(root):\(begin)", kind: .leftRunning, project: project, title: "left running: node",
            status: nil, rootPID: root, rootStartMicroseconds: begin, memberPIDs: members,
            footprint: 68 * 1_048_576, cpuPercent: 0
        )
    }

    private func claudeChat(root: pid_t, members: [pid_t]) -> AgentChat {
        AgentChat(
            id: "claude:\(root):1", kind: .chat(.claude), project: project, title: "Chat",
            status: nil, rootPID: root, rootStartMicroseconds: 1, memberPIDs: members,
            footprint: 100 * 1_048_576, cpuPercent: 0
        )
    }

    private var baseProcesses: [ProcessSnapshot] {
        [snapshot(pid: 6000, start: start),
         snapshot(pid: 6001, start: start + 1000, ppid: 6000, name: "esbuild", path: "/opt/esbuild")]
    }

    private func report(chats: [AgentChat], apps: [AgentApp] = []) -> AgentReport {
        AgentReport(chats: chats, apps: apps)
    }

    private func refusal(_ verdict: LeftRunningQuit.Verdict) -> LeftRunningQuit.Refusal? {
        if case .refuse(let reason) = verdict { return reason }
        return nil
    }

    // MARK: Prüfung

    func testQuitsOnlyTheOrphanItself() throws {
        let chat = leftRunning()
        let verdict = LeftRunningQuit.check(chat, fresh: report(chats: [chat]), processes: baseProcesses, ownUID: own)
        guard case .quit(let entry) = verdict else { return XCTFail("erwartet .quit, war \(verdict)") }
        XCTAssertEqual(entry.pid, 6000)
        XCTAssertEqual(entry.identity.startedAtMicroseconds, start)
        XCTAssertTrue(entry.killable)
        XCTAssertEqual(entry.uid, own)
        XCTAssertEqual(entry.ppid, 1)
        XCTAssertNotEqual(entry.pid, 6001)
    }

    func testRefusesChangedStartTime() {
        let chat = leftRunning()
        for delta: Int64 in [1, 1_000_000] {
            let processes = [snapshot(pid: 6000, start: start + delta)]
            let verdict = LeftRunningQuit.check(chat, fresh: report(chats: [chat]), processes: processes, ownUID: own)
            XCTAssertEqual(verdict, .refuse(.restarted), "Start + \(delta)")
        }
    }

    func testRefusesForeignUID() {
        let chat = leftRunning()
        let foreign = snapshot(pid: 6000, start: start, uid: own + 1)
        let verdict = LeftRunningQuit.check(chat, fresh: report(chats: [chat]), processes: [foreign], ownUID: own)
        XCTAssertEqual(verdict, .refuse(.foreignUser))
        XCTAssertFalse(LeftRunningQuit.entry(from: foreign, ownUID: own).killable)
    }

    func testRefusesWhenPidIsNowAnAgentRoot() {
        let chat = leftRunning()
        let agent = claudeChat(root: 6000, members: [6000, 6001])
        let verdict = LeftRunningQuit.check(chat, fresh: report(chats: [agent]), processes: baseProcesses, ownUID: own)
        XCTAssertEqual(verdict, .refuse(.partOfAgent))
    }

    func testRefusesWhenPidIsNowAChatMember() {
        let chat = leftRunning()
        let agent = claudeChat(root: 50001, members: [50001, 6000])
        XCTAssertEqual(
            LeftRunningQuit.check(chat, fresh: report(chats: [chat, agent]), processes: baseProcesses, ownUID: own),
            .refuse(.partOfAgent))

        let app = AgentApp(name: "Claude", memberPIDs: [6000], footprint: 1, cpuPercent: 0)
        XCTAssertEqual(
            LeftRunningQuit.check(chat, fresh: report(chats: [chat], apps: [app]), processes: baseProcesses, ownUID: own),
            .refuse(.partOfAgent))
    }

    func testRefusesWhenNoLongerLeftRunning() {
        let chat = leftRunning()
        XCTAssertEqual(
            LeftRunningQuit.check(chat, fresh: report(chats: []), processes: baseProcesses, ownUID: own),
            .refuse(.noLongerLeftRunning))
        let moved = AgentChat(
            id: chat.id, kind: .leftRunning, project: project, title: "left running: esbuild",
            status: nil, rootPID: 6001, rootStartMicroseconds: start + 1000, memberPIDs: [6001],
            footprint: 1, cpuPercent: 0)
        XCTAssertEqual(
            LeftRunningQuit.check(chat, fresh: report(chats: [moved]), processes: baseProcesses, ownUID: own),
            .refuse(.noLongerLeftRunning))
    }

    func testRefusesWhenGone() {
        let chat = leftRunning()
        let processes = [snapshot(pid: 6001, start: start + 1000, ppid: 6000)]
        XCTAssertEqual(
            LeftRunningQuit.check(chat, fresh: report(chats: [chat]), processes: processes, ownUID: own),
            .refuse(.gone))
    }

    func testRefusesWrongKindAndLowPIDs() {
        let agent = claudeChat(root: 6000, members: [6000])
        XCTAssertEqual(
            LeftRunningQuit.check(agent, fresh: report(chats: [agent]), processes: baseProcesses, ownUID: own),
            .refuse(.notLeftRunning))
        for pid: pid_t in [1, 0] {
            let chat = leftRunning(root: pid, members: [pid])
            let processes = [snapshot(pid: pid, start: start)]
            XCTAssertEqual(
                LeftRunningQuit.check(chat, fresh: report(chats: [chat]), processes: processes, ownUID: own),
                .refuse(.protectedPID), "PID \(pid)")
        }
    }

    func testClassifierOrphanScenario() throws {
        let processes = AgentFixtures.snapshots("orphans")
        let report = AgentClassifier.classify(
            processes, sessions: AgentFixtures.sessions(for: processes),
            projectSlugs: AgentFixtures.projectSlugs, resolver: AgentFixtures.resolver())
        let id = "left:6000:\(AgentFixtures.start("orphans", pid: 6000))"
        let chat = try XCTUnwrap(report.chats.first { $0.id == id })
        let verdict = LeftRunningQuit.check(chat, fresh: report, processes: processes, ownUID: own)
        guard case .quit(let entry) = verdict else { return XCTFail("erwartet .quit, war \(verdict)") }
        XCTAssertEqual(entry.pid, 6000)
    }

    // MARK: Zwei Klicks

    func testArmingNeedsTwoClicksWithinWindow() {
        var arming = LeftRunningQuit.Arming()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertFalse(arming.press(id: "a", now: t0))
        XCTAssertTrue(arming.press(id: "a", now: t0.addingTimeInterval(5)))
        XCTAssertFalse(arming.press(id: "a", now: t0.addingTimeInterval(6)))

        let t1 = t0.addingTimeInterval(100)
        XCTAssertFalse(arming.press(id: "a", now: t1))
        XCTAssertFalse(arming.press(id: "a", now: t1.addingTimeInterval(31)))

        arming.reset()
        XCTAssertFalse(arming.press(id: "a", now: t1))
        XCTAssertFalse(arming.press(id: "b", now: t1.addingTimeInterval(1)))
        XCTAssertTrue(arming.press(id: "b", now: t1.addingTimeInterval(2)))
    }

    // MARK: Sampler

    func testRunForQuitReturnsProcessesWithCwd() {
        let orphan = snapshot(pid: 6000, start: start)
        let child = snapshot(pid: 6001, start: start + 1000, ppid: 6000, name: "esbuild", path: "/opt/esbuild")
        func makeSampler() -> AgentSampler {
            AgentSampler(
                sessions: SessionDirectory(url: FileManager.default.temporaryDirectory
                    .appendingPathComponent("LeftRunningQuitTests-\(UUID().uuidString)", isDirectory: true)),
                projectsDirectory: FileManager.default.temporaryDirectory
                    .appendingPathComponent("LeftRunningQuitTests-none-\(UUID().uuidString)", isDirectory: true),
                resolver: ProjectResolver(uid: 501, fileExists: { _ in false }),
                scan: { _ in [orphan, child] },
                currentDirectory: { _ in "/Users/test/Projects/Shooter" },
                runHome: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
            )
        }
        let quit = makeSampler().runForQuit()
        let reference = makeSampler().run(keepReport: true)
        let found = quit.processes.first { $0.pid == 6000 }
        XCTAssertEqual(found?.cwd, "/Users/test/Projects/Shooter")
        XCTAssertEqual(quit.report, reference.report)
    }

    // MARK: Echte Prozesse

    private func spawn(_ path: String, _ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        addTeardownBlock {
            // Nur solange er noch unser ist: eine schon beendete PID kann neu vergeben sein.
            guard process.isRunning else { return }
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
        }
        return process
    }

    /// Sucht Prozesse im echten Scan; neu gestartete sind erst nach einem Moment sichtbar.
    private func scanUntil(_ predicate: ([ProcessSnapshot]) -> ProcessSnapshot?) -> ProcessSnapshot? {
        let table = ProcessTable()
        let deadline = Date().addingTimeInterval(2)
        repeat {
            if let found = predicate(table.scan()) { return found }
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < deadline
        return nil
    }

    private func waitUntil(_ seconds: TimeInterval = 2, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return condition()
    }

    @MainActor
    func testRealOrphanIsTerminatedAndItsChildKeepsRunning() throws {
        let shell = try spawn("/bin/sh", ["-c", "/bin/sleep 60 & wait"])
        let shellPID = shell.processIdentifier
        let childSnapshot = try XCTUnwrap(scanUntil { $0.first { $0.ppid == shellPID } }, "Kind nicht gefunden")
        let childPID = childSnapshot.pid
        let childStart = childSnapshot.identity.startedAtMicroseconds
        addTeardownBlock {
            // Nur dasselbe Kind (PID und Startzeit), nie eine neu vergebene PID.
            let same = ProcessTable().scan().contains {
                $0.pid == childPID && $0.identity.startedAtMicroseconds == childStart
            }
            if same { kill(childPID, SIGKILL) }
        }
        let shellSnapshot = try XCTUnwrap(scanUntil { $0.first { $0.pid == shellPID } })

        let chat = leftRunning(root: shellPID, start: shellSnapshot.identity.startedAtMicroseconds,
                               members: [shellPID, childPID].sorted())
        let verdict = LeftRunningQuit.check(chat, fresh: report(chats: [chat]),
                                            processes: [shellSnapshot, childSnapshot], ownUID: own)
        guard case .quit(let entry) = verdict else { return XCTFail("erwartet .quit, war \(verdict)") }
        XCTAssertEqual(entry.pid, shellPID)

        XCTAssertTrue(ProcessScanner().terminate(entry, style: .graceful))
        XCTAssertTrue(waitUntil { kill(shellPID, 0) != 0 }, "Die Waise lebt noch")
        XCTAssertEqual(kill(childPID, 0), 0, "Das Kind darf nicht mitgehen")
    }

    @MainActor
    func testRealProcessWithChangedStartIsNotSignalled() throws {
        let sleeper = try spawn("/bin/sleep", ["60"])
        let pid = sleeper.processIdentifier
        let real = try XCTUnwrap(scanUntil { $0.first { $0.pid == pid } })
        let shifted = snapshot(pid: pid, start: real.identity.startedAtMicroseconds + 1_000_000)
        let entry = LeftRunningQuit.entry(from: shifted, ownUID: own)
        XCTAssertFalse(ProcessScanner().terminate(entry, style: .graceful))
        XCTAssertEqual(kill(pid, 0), 0)
        XCTAssertTrue(sleeper.isRunning)
    }

    @MainActor
    func testPidGoneBetweenCheckAndSignal() throws {
        let sleeper = try spawn("/bin/sleep", ["60"])
        let pid = sleeper.processIdentifier
        let real = try XCTUnwrap(scanUntil { $0.first { $0.pid == pid } })
        let chat = leftRunning(root: pid, start: real.identity.startedAtMicroseconds, members: [pid])
        let verdict = LeftRunningQuit.check(chat, fresh: report(chats: [chat]), processes: [real], ownUID: own)
        guard case .quit(let entry) = verdict else { return XCTFail("erwartet .quit, war \(verdict)") }

        kill(pid, SIGKILL)
        sleeper.waitUntilExit()
        XCTAssertFalse(ProcessScanner().terminate(entry, style: .graceful))
    }
}
