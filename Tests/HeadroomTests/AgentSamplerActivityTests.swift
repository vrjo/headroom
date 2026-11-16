import XCTest
import ProcessCore
@testable import Headroom

/// M-A1d K1b: Sollwerte für die Sampler-Anbindung der Tätigkeit (E15–E18). Alles synthetisch:
/// Sitzungsdateien und Transkripte entstehen im Temp-Ordner, nie im Benutzerordner des Werkzeugs.
final class AgentSamplerActivityTests: XCTestCase {
    private let slug = "-Users-test-Shooter"
    private let procStart = "Sat Nov 14 20:49:20 2026"
    private var start: Int64 { SessionFile.procStartSeconds(procStart)! * 1_000_000 }

    // MARK: Hilfen

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentSamplerActivityTests-\(UUID().uuidString)", isDirectory: true)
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
            currentDirectory: currentDirectory
        )
    }

    /// Eine Claude-Wurzel (pid 7000) mit Sitzungsdatei, deren cwd auf den Slug "-Users-test-Shooter" führt.
    private struct Setup {
        let sessions: URL
        let projects: URL
        let sampler: AgentSampler
        let transcript: URL
    }

    private func makeSetup(status: String, sessionId: String = "s-001", processStart: Int64? = nil,
                           lines: [String]? = nil) throws -> Setup {
        let sessions = try makeTempDirectory()
        let projects = try makeTempDirectory()
        let root = process(pid: 7000, ppid: 1, name: "claude", path: "/usr/local/bin/claude",
                           start: processStart ?? start)
        let json = "{\"pid\":7000,\"procStart\":\"\(procStart)\",\"status\":\"\(status)\",\"name\":\"Chat A\",\"sessionId\":\"\(sessionId)\"}"
        try json.write(to: sessions.appendingPathComponent("7000.json"), atomically: true, encoding: .utf8)
        let folder = projects.appendingPathComponent(slug, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let transcript = folder.appendingPathComponent("s-001.jsonl")
        if let lines {
            try Data(lines.joined().utf8).write(to: transcript)
        }
        let sampler = sampler(sessions: sessions, projects: projects, scan: { _ in [root] },
                              currentDirectory: { $0 == 7000 ? "/Users/test/Shooter" : nil })
        return Setup(sessions: sessions, projects: projects, sampler: sampler, transcript: transcript)
    }

    private func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func chat(_ setup: Setup, keepReport: Bool = true, file: StaticString = #filePath,
                      line: UInt = #line) throws -> AgentChat {
        let report = setup.sampler.run(keepReport: keepReport).report
        return try XCTUnwrap(report?.chats.first, file: file, line: line)
    }

    // MARK: Zeilen-Bausteine (aus AgentTranscriptTests kopiert)

    private func line(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    private func prompt(mode: String? = nil) -> String {
        var object: [String: Any] = ["type": "user", "message": ["role": "user", "content": "synthetic"]]
        if let mode { object["permissionMode"] = mode }
        return line(object)
    }

    private func useMessage(_ id: String, _ name: String, command: String?) -> [String: Any] {
        var input: [String: Any] = [:]
        if let command { input["command"] = command }
        let content: [[String: Any]] = [["type": "tool_use", "id": id, "name": name, "input": input]]
        return ["role": "assistant", "stop_reason": "tool_use", "content": content]
    }

    private func use(_ id: String, _ name: String, command: String? = nil, sidechain: Bool = false) -> String {
        line(["type": "assistant", "isSidechain": sidechain, "message": useMessage(id, name, command: command)])
    }

    private func text(stop: String?) -> String {
        let content: [[String: Any]] = [["type": "text", "text": "synthetic"]]
        let message: [String: Any] = ["role": "assistant", "stop_reason": stop ?? NSNull(), "content": content]
        return line(["type": "assistant", "message": message])
    }

    // MARK: Tests

    func testNoTranscriptAccessWhileClosed() throws {
        let setup = try makeSetup(status: "busy", lines: [prompt(), use("t1", "Edit")])
        _ = setup.sampler.run(keepReport: false)
        _ = setup.sampler.run(keepReport: false)
        XCTAssertEqual(setup.sampler.transcriptAccesses, 0)
        XCTAssertEqual(setup.sampler.transcriptReads, 0)

        let open = try chat(setup)
        XCTAssertEqual(open.activity, .editing)
        XCTAssertEqual(open.role, .main)
        XCTAssertEqual(setup.sampler.transcriptReads, 1)
    }

    func testUnchangedTranscriptNotReread() throws {
        let setup = try makeSetup(status: "busy", lines: [prompt(), use("t1", "Edit")])
        for _ in 0..<3 { _ = setup.sampler.run(keepReport: true) }
        XCTAssertEqual(setup.sampler.transcriptReads, 1)

        try append(use("t2", "Bash", command: "git status"), to: setup.transcript)
        let changed = try chat(setup)
        XCTAssertEqual(setup.sampler.transcriptReads, 2)
        XCTAssertEqual(changed.activity, .git)
    }

    func testDropTranscriptsReleasesCache() throws {
        let setup = try makeSetup(status: "busy", lines: [prompt(), use("t1", "Edit")])
        _ = setup.sampler.run(keepReport: true)
        XCTAssertEqual(setup.sampler.transcriptReads, 1)
        setup.sampler.dropTranscripts()
        _ = setup.sampler.run(keepReport: true)
        XCTAssertEqual(setup.sampler.transcriptReads, 2)
        _ = setup.sampler.run(keepReport: false)
        _ = setup.sampler.run(keepReport: true)
        XCTAssertEqual(setup.sampler.transcriptReads, 3)
    }

    func testIdleAfterEndTurnIsWaiting() throws {
        let setup = try makeSetup(status: "idle", lines: [prompt(), text(stop: "end_turn")])
        let result = try chat(setup)
        XCTAssertEqual(result.activity, .waitingForUser)
        XCTAssertEqual(result.role, .main)
        XCTAssertEqual(result.agents, [])
    }

    func testSubagentsOnlyForBusyChats() throws {
        let lines = [prompt(), use("t1", "Agent")]
        let busy = try makeSetup(status: "busy", lines: lines)
        let subagents = busy.projects.appendingPathComponent("\(slug)/s-001/subagents", isDirectory: true)
        try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
        for (id, type) in [("a1", "umsetzer"), ("b2", "zweitblick")] {
            try "{\"agentType\":\"\(type)\"}".write(to: subagents.appendingPathComponent("agent-\(id).meta.json"),
                                                   atomically: true, encoding: .utf8)
            try "{\"type\":\"user\"}\n".write(to: subagents.appendingPathComponent("agent-\(id).jsonl"),
                                              atomically: true, encoding: .utf8)
        }
        let running = try chat(busy)
        XCTAssertEqual(running.agents, ["umsetzer", "zweitblick"])
        XCTAssertEqual(running.activity, .delegating)

        // Zweiter Sampler, gleiche Ordner, Sitzung idle: keine Subagenten.
        let idleSessions = try makeTempDirectory()
        let json = "{\"pid\":7000,\"procStart\":\"\(procStart)\",\"status\":\"idle\",\"name\":\"Chat A\",\"sessionId\":\"s-001\"}"
        try json.write(to: idleSessions.appendingPathComponent("7000.json"), atomically: true, encoding: .utf8)
        let root = process(pid: 7000, ppid: 1, name: "claude", path: "/usr/local/bin/claude", start: start)
        let idle = sampler(sessions: idleSessions, projects: busy.projects, scan: { _ in [root] },
                           currentDirectory: { $0 == 7000 ? "/Users/test/Shooter" : nil })
        let idleChat = try XCTUnwrap(idle.run(keepReport: true).report?.chats.first)
        XCTAssertEqual(idleChat.agents, [])
    }

    func testUnsafeSessionIdIsNeverUsed() throws {
        let setup = try makeSetup(status: "busy", sessionId: "../s-001", lines: [prompt(), use("t1", "Edit")])
        // Gültige Datei eine Ebene höher, genau dort, wohin "../s-001" zeigen würde.
        try Data((prompt() + use("t1", "Edit")).utf8)
            .write(to: setup.projects.appendingPathComponent("s-001.jsonl"))
        let result = try chat(setup)
        XCTAssertEqual(setup.sampler.transcriptAccesses, 0)
        XCTAssertEqual(result.activity, .working)
        XCTAssertEqual(result.role, .main)
    }

    func testReusedPidGetsNoRoleAndNoTranscript() throws {
        let setup = try makeSetup(status: "busy", processStart: 1_000_000, lines: [prompt(), use("t1", "Edit")])
        let result = try chat(setup)
        XCTAssertNil(result.role)
        XCTAssertNil(result.activity)
        XCTAssertEqual(setup.sampler.transcriptAccesses, 0)
    }

    func testProcessActivityForAllTools() throws {
        let sessions = try makeTempDirectory()
        let projects = try makeTempDirectory()
        let processes = [
            process(pid: 7100, ppid: 1, name: "codex", path: "/usr/local/bin/codex"),
            process(pid: 7101, ppid: 7100, name: "xctest", path: "/usr/bin/xctest"),
            process(pid: 7200, ppid: 1, name: "claude", path: "/usr/local/bin/claude"),
            process(pid: 7201, ppid: 7200, name: "swift-build", path: "/usr/bin/swift-build")
        ]
        let sampler = sampler(sessions: sessions, projects: projects, scan: { _ in processes })
        let chats = try XCTUnwrap(sampler.run(keepReport: true).report?.chats)
        let codex = try XCTUnwrap(chats.first { $0.rootPID == 7100 })
        let claude = try XCTUnwrap(chats.first { $0.rootPID == 7200 })
        XCTAssertEqual(codex.activity, .testing)
        XCTAssertNil(codex.role)
        XCTAssertEqual(claude.activity, .building)
        XCTAssertNil(claude.role)
    }
}
