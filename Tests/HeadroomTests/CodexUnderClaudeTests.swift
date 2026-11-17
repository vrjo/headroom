import XCTest
import ProcessCore
@testable import Headroom

final class CodexUnderClaudeTests: XCTestCase {
    private let project = "/Users/test/Projects/Shooter"
    private let otherProject = "/Users/test/Projects/Sprachapp"
    private let start: Int64 = 1_800_000_000_000_000
    private var parentID: String { "claude:100:\(start)" }

    private func process(_ pid: pid_t, tool: String = "codex", cwd: String? = nil,
                         offset: Int64 = 0, parent: pid_t = 1, path: String? = nil) -> ProcessSnapshot {
        ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: start + offset),
                        ppid: parent, uid: getuid(), name: tool, path: path ?? "/usr/local/bin/\(tool)",
                        cwd: cwd, footprint: UInt64(pid) * 1024, cpuPercent: Double(pid) / 10)
    }

    private func detached(starterOffset: Int64 = 5_000_000, cwd: String? = nil) -> [ProcessSnapshot] {
        [process(100, tool: "claude", cwd: project),
         process(150, tool: "Python", offset: starterOffset),
         process(160, tool: "node", offset: 6_000_000, parent: 150),
         process(200, cwd: cwd, offset: 10_000_000, parent: 160)]
    }

    private func classify(_ processes: [ProcessSnapshot], launches: [pid_t: ClaudeLaunch] = [:],
                          sessions: [pid_t: SessionFile] = [:], requireSessionMatch: Bool = false) -> AgentReport {
        AgentClassifier.classify(processes, sessions: sessions, projectSlugs: [], resolver: AgentFixtures.resolver(),
                                 launches: launches, requireSessionMatch: requireSessionMatch)
    }

    private func session(_ pid: pid_t = 100, id: String = "test-session-1", offset: Int64 = 0) -> SessionFile {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        let text = formatter.string(from: Date(timeIntervalSince1970: Double(start + offset) / 1_000_000))
        return SessionFile(pid: pid, procStart: text, status: .busy, title: "Test", sessionId: id)
    }

    private func run(_ report: AgentReport, pid: pid_t = 200) throws -> AgentChat {
        try XCTUnwrap(report.chats.first { $0.memberPIDs.contains(pid) })
    }

    func testLaunchCandidatesOnlyCodexAndAgyRoots() {
        let processes = [process(100, tool: "claude"),
                         process(110, path: "/Applications/ChatGPT.app/Contents/Resources/codex"),
                         process(111, tool: "node", parent: 110), process(200), process(210, tool: "agy"),
                         process(220, tool: "node"), process(230, tool: "Python")]
        XCTAssertEqual(AgentClassifier.launchCandidates(in: processes), [200, 210])
    }

    func testDetachedRunUnderChat() throws {
        let chat = try run(classify(detached(cwd: project), launches: [200: ClaudeLaunch(pid: 100, sessionID: nil)]))
        XCTAssertEqual(chat.id, "codex-run:@\(parentID)")
        XCTAssertEqual(chat.parentID, parentID)
        XCTAssertEqual(chat.runningAgents, 1)
        XCTAssertEqual(chat.memberPIDs, [200])
        XCTAssertEqual(chat.footprint, 200 * 1024)
        XCTAssertEqual(chat.cpuPercent, 20)
        XCTAssertEqual(chat.subagents.map(\.id), ["200:\(start + 10_000_000)"])
    }

    func testFollowUpRunAfterPidReuseNotAttached() throws {
        let launches = [pid_t(200): ClaudeLaunch(pid: 100, sessionID: nil)]
        let rejected = try run(classify(detached(starterOffset: -60_000_000, cwd: project), launches: launches))
        XCTAssertNil(rejected.parentID)
        XCTAssertEqual(rejected.id, "codex-run:\(project)")
        XCTAssertEqual(try run(classify(detached(cwd: project), launches: launches)).parentID, parentID)
    }

    func testDirectChildOfChatAttached() throws {
        let processes = [process(90, tool: "zsh", offset: -100_000_000),
                         process(100, tool: "claude", parent: 90), process(101, tool: "claude"),
                         process(150, tool: "zsh", offset: -20_000_000, parent: 100),
                         process(160, tool: "node", offset: -15_000_000, parent: 150),
                         process(200, offset: -10_000_000, parent: 160)]
        // Beide Zeitvergleiche scheitern; nur der Vorfahren-Zweig erlaubt Chat 100.
        XCTAssertEqual(try run(classify(processes, launches: [200: ClaudeLaunch(pid: 100, sessionID: nil)])).parentID, parentID)
        XCTAssertNil(try run(classify(processes, launches: [200: ClaudeLaunch(pid: 101, sessionID: nil)])).parentID)
    }

    func testOrphanedRunNeedsMatchingSession() throws {
        for tool in ["codex", "agy"] {
            let processes = [process(100, tool: "claude"), process(200, tool: tool, offset: 10_000_000)]
            // PID-Zuordnung und Sitzungs-Rückweg verlangen bei fehlenden Vorfahren dieselbe Absicherung.
            for pid: pid_t? in [100, nil] {
                let matching = [pid_t(200): ClaudeLaunch(pid: pid, sessionID: "test-session-1")]
                XCTAssertNil(try run(classify(processes, launches: [200: ClaudeLaunch(pid: pid, sessionID: nil)],
                                             sessions: [100: session()])).parentID)
                XCTAssertEqual(try run(classify(processes, launches: matching,
                                               sessions: [100: session()])).parentID, parentID)
                XCTAssertNil(try run(classify(processes, launches: [200: ClaudeLaunch(pid: pid, sessionID: "test-session-2")],
                                             sessions: [100: session()])).parentID)
                XCTAssertEqual(try run(classify(processes, launches: matching,
                                               sessions: [100: session()])).parentID, parentID)
                XCTAssertNil(try run(classify(processes, launches: matching,
                                             sessions: [100: session(offset: -60_000_000)])).parentID)
                XCTAssertEqual(try run(classify(processes, launches: matching,
                                               sessions: [100: session()])).parentID, parentID)
            }
        }
    }

    func testOrphanedRunWithAncestorChatStillAttached() throws {
        for tool in ["codex", "agy"] {
            // Der Chat hängt direkt an launchd; als Vorfahre genügt er auch ohne Sitzungs-ID.
            let processes = [process(100, tool: "claude"),
                             process(200, tool: tool, offset: -10_000_000, parent: 100)]
            XCTAssertEqual(try run(classify(processes, launches: [200: ClaudeLaunch(pid: 100, sessionID: nil)])).parentID, parentID)
        }
    }

    func testClaudePidNotAClaudeRoot() throws {
        let processes = detached(cwd: project)
        XCTAssertNil(try run(classify(processes, launches: [200: ClaudeLaunch(pid: 160, sessionID: nil)])).parentID)
        XCTAssertEqual(try run(classify(processes, launches: [200: ClaudeLaunch(pid: 100, sessionID: nil)])).parentID, parentID)
    }

    func testTwoChatsSameFolderEachOwnRun() throws {
        let processes = detached(cwd: project) + [process(101, tool: "claude", cwd: project),
                                                  process(201, cwd: project, offset: 10_000_000, parent: 160)]
        let report = classify(processes, launches: [200: ClaudeLaunch(pid: 100, sessionID: nil),
                                                   201: ClaudeLaunch(pid: 101, sessionID: nil)])
        XCTAssertEqual(try run(report).parentID, parentID)
        XCTAssertEqual(try run(report, pid: 201).parentID, "claude:101:\(start)")
        XCTAssertEqual(report.chats.filter { $0.parentID != nil }.count, 2)
    }

    func testWorktreeRunAttachedToStartingChat() throws {
        let processes = detached(cwd: otherProject) + [process(201, cwd: project, offset: 20_000_000, parent: 160)]
        let report = classify(processes, launches: [200: ClaudeLaunch(pid: 100, sessionID: nil),
                                                   201: ClaudeLaunch(pid: 100, sessionID: nil)])
        let chat = try run(report)
        XCTAssertEqual(chat.parentID, parentID)
        XCTAssertEqual(chat.project, AgentProject(path: otherProject, name: "Sprachapp"))
        XCTAssertEqual(chat.title, "Sprachapp")
        XCTAssertEqual(chat.memberPIDs, [200, 201])
        XCTAssertEqual(chat.runningAgents, 2)
        XCTAssertEqual(chat.subagents.map(\.id), ["200:\(start + 10_000_000)", "201:\(start + 20_000_000)"])
    }

    func testRootWithoutProjectAttached() throws {
        let processes = detached()
        let attached = try run(classify(processes, launches: [200: ClaudeLaunch(pid: 100, sessionID: nil)]))
        XCTAssertEqual(attached.id, "codex-run:@\(parentID)")
        XCTAssertNil(attached.project)
        XCTAssertEqual(attached.title, "Codex")
        let standalone = try run(classify(processes))
        XCTAssertEqual(standalone.id, "codex:200:\(start + 10_000_000)")
        XCTAssertNil(standalone.parentID)
        // Auch bei projektloser kleinster PID stammt das Projekt vom ersten Lauf mit Projekt.
        let mixed = processes + [process(201, cwd: project, offset: 20_000_000, parent: 160)]
        let group = try run(classify(mixed, launches: [200: ClaudeLaunch(pid: 100, sessionID: nil),
                                                      201: ClaudeLaunch(pid: 100, sessionID: nil)]))
        XCTAssertEqual(group.project?.path, project)
    }

    func testSessionFallbackUnique() throws {
        for pid: pid_t? in [nil, 160] {
            let report = classify(detached(), launches: [200: ClaudeLaunch(pid: pid, sessionID: "test-session-1")],
                                  sessions: [100: session()])
            XCTAssertEqual(try run(report).parentID, parentID)
        }
    }

    func testSessionFallbackAmbiguous() throws {
        let processes = detached() + [process(101, tool: "claude")]
        let launches = [pid_t(200): ClaudeLaunch(pid: nil, sessionID: "test-session-1")]
        XCTAssertNil(try run(classify(processes, launches: launches, sessions: [100: session(), 101: session(101)])).parentID)
        XCTAssertEqual(try run(classify(processes, launches: launches, sessions: [100: session()])).parentID, parentID)
        // Ein jüngerer Chat darf auch über die Sitzung nicht nachträglich Eltern-Chat werden.
        XCTAssertNil(try run(classify(detached(starterOffset: -60_000_000), launches: launches,
                                     sessions: [100: session()])).parentID)
    }

    func testSessionFallbackIgnoresStaleSessionFile() throws {
        let launches = [pid_t(200): ClaudeLaunch(pid: nil, sessionID: "test-session-1")]
        XCTAssertNil(try run(classify(detached(), launches: launches, sessions: [100: session(offset: -60_000_000)])).parentID)
        XCTAssertEqual(try run(classify(detached(), launches: launches, sessions: [100: session()])).parentID, parentID)
    }

    func testRequireSessionMatch() throws {
        let processes = detached()
        let launches = [pid_t(200): ClaudeLaunch(pid: 100, sessionID: "test-session-1")]
        XCTAssertNil(try run(classify(processes, launches: launches, sessions: [100: session(id: "test-session-2")],
                                     requireSessionMatch: true)).parentID)
        XCTAssertNil(try run(classify(processes, launches: launches, requireSessionMatch: true)).parentID)
        XCTAssertEqual(try run(classify(processes, launches: launches, sessions: [100: session()],
                                       requireSessionMatch: true)).parentID, parentID)
        XCTAssertEqual(try run(classify(processes, launches: [200: ClaudeLaunch(pid: 100, sessionID: nil)],
                                       requireSessionMatch: true)).parentID, parentID)
        XCTAssertEqual(try run(classify(processes, launches: launches, sessions: [100: session(id: "test-session-2")])).parentID, parentID)
    }

    func testCodexAndAgyUnderSameChatSeparateGroups() throws {
        let processes = detached() + [process(201, tool: "agy", offset: 10_000_000, parent: 160)]
        let report = classify(processes, launches: [200: ClaudeLaunch(pid: 100, sessionID: nil),
                                                   201: ClaudeLaunch(pid: 100, sessionID: nil)])
        XCTAssertEqual(try run(report).id, "codex-run:@\(parentID)")
        let agy = try run(report, pid: 201)
        XCTAssertEqual(agy.id, "agy-run:@\(parentID)")
        XCTAssertEqual(agy.parentID, parentID)
        XCTAssertEqual(agy.title, "Antigravity")
        XCTAssertEqual(agy.subagents.map(\.type), ["agy"])
    }

    func testWorkingAgentsAndSubagentCountIncludeRunCount() throws {
        var chat = try XCTUnwrap(classify([process(100, tool: "claude")]).chats.first)
        chat.runningAgents = 1
        XCTAssertEqual(chat.workingAgents, 1)
        chat.runCount = 2
        XCTAssertEqual(chat.workingAgents, 3)
        XCTAssertEqual(AgentReport(chats: [chat], apps: []).subagentCount, 3)
    }

    func testEmptyLaunchesKeepsParentNil() throws {
        let processes = detached(cwd: project)
        let report = classify(processes)
        XCTAssertTrue(report.chats.allSatisfy { $0.parentID == nil })
        XCTAssertEqual(try run(report).id, "codex-run:\(project)")
        // Rauchtest ohne Startumgebung; die unveränderten CodexRunGroupTests sichern die Bitgleichheit ab.
        XCTAssertEqual(try run(classify(processes, launches: [200: ClaudeLaunch(pid: 100, sessionID: nil)])).parentID, parentID)
    }
}
