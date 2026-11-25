import XCTest
import ProcessCore
@testable import Headroom

final class ClaudeSSHSessionSamplerTests: XCTestCase {
    func testRemoteReportUsesClaudeSSHSessionMetadata() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sessions = SessionDirectory(url: home.appendingPathComponent(".claude/sessions"))
        try FileManager.default.createDirectory(at: sessions.url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }

        let pid: pid_t = 7000
        let procStart = "Sat Nov 14 20:49:20 2026"
        let start = try XCTUnwrap(SessionFile.procStartSeconds(procStart)) * 1_000_000
        let binary = "2.1.321-0add941e9cdd"
        let cwd = "/Users/admin/Projects/Example"
        let process = ProcessSnapshot(
            identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: start),
            ppid: 1, uid: getuid(), name: binary,
            path: "/Users/admin/.claude/remote/ccd-cli/\(binary)", cwd: cwd,
            footprint: 1024, cpuPercent: 0
        )
        let json = """
        {"pid":\(pid),"kind":"interactive","cwd":"\(cwd)","name":"SSH Session","status":"busy","procStart":"\(procStart)"}
        """
        try Data(json.utf8).write(to: sessions.fileURL(pid: pid))

        let sampler = AgentSampler(
            sessions: sessions, projectsDirectory: home.appendingPathComponent(".claude/projects"),
            resolver: ProjectResolver(uid: getuid(), fileExists: { _ in false }),
            scan: { _ in [process] }, currentDirectory: { _ in nil },
            launchEnvironment: { _ in nil }, openFiles: { _ in [] }, runHome: home.path
        )
        let report = try XCTUnwrap(sampler.run(keepReport: false, remote: true).remote)
        let agents = QueryState.agents(report: report).agents
        XCTAssertEqual(agents.count, 1)
        let agent = try XCTUnwrap(agents.first)
        XCTAssertEqual(agent.tool, "claude")
        XCTAssertEqual(agent.chat, "SSH Session")
        XCTAssertEqual(agent.status, "busy")
    }
}
