import XCTest
import ProcessCore
import HeadroomQueryCore
@testable import Headroom

final class LaunchSamplerTests: XCTestCase {
    private let start: Int64 = 1_800_000_000_000_000
    private var directory: URL = FileManager.default.temporaryDirectory
    private var processes: [ProcessSnapshot] = []
    private var reads: [pid_t] = []
    private var tick = 0
    private var readTicks: [Int] = []
    private var response: ClaudeLaunch? = ClaudeLaunch(pid: 100, sessionID: "test-session-1")

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("LaunchSamplerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        processes = [process(100, tool: "claude"), process(200), process(201, tool: "node", parent: 200)]
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func process(_ pid: pid_t, tool: String = "codex", parent: pid_t = 100,
                         offset: Int64 = 10_000_000, path: String? = nil) -> ProcessSnapshot {
        ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: start + (tool == "claude" ? 0 : offset)),
                        ppid: tool == "claude" ? 1 : parent, uid: getuid(), name: tool,
                        path: path ?? "/usr/local/bin/\(tool)", cwd: "/Users/test/Projects/Test",
                        footprint: 1024, cpuPercent: 2)
    }

    private func sampler() -> AgentSampler {
        AgentSampler(sessions: SessionDirectory(url: directory), projectsDirectory: directory,
                     resolver: AgentFixtures.resolver(), scan: { _ in self.tick += 1; return self.processes },
                     currentDirectory: { _ in nil }, launchEnvironment: { pid in
                         self.reads.append(pid)
                         self.readTicks.append(self.tick)
                         return self.response
                     }, openFiles: { _ in [] }, runHome: directory.path)
    }

    func testTwoRunsReadOnceAcrossTicks() {
        processes.append(process(300, tool: "agy"))
        let sampler = sampler()
        for open in [false, true, false] { _ = sampler.run(keepReport: open) }
        XCTAssertEqual(sampler.launchReads, 3)
        XCTAssertEqual(Set(reads), [100, 200, 300])
    }

    func testSamplerPassesArgvModel() throws {
        response = ClaudeLaunch(pid: 100, sessionID: "test-session-1",
                                codexModel: "gpt-6.1-sol", codexEffort: "medium")
        let sampler = sampler()
        let report = try XCTUnwrap(sampler.run(keepReport: true).report)
        let agent = try XCTUnwrap(report.chats.flatMap(\.subagents).first { $0.tool == .codex })
        XCTAssertEqual(agent.model, ModelInfo(model: "Sol", effort: "medium"))
        XCTAssertEqual(sampler.runFileOpens, 0)
        XCTAssertEqual(reads, [100, 200])
    }

    func testReadsOnlyCandidateLaunches() {
        processes += [process(300, tool: "agy"),
                      process(400, path: "/Applications/ChatGPT.app/Contents/Resources/codex"),
                      process(401, tool: "node", parent: 400), process(500, tool: "Python")]
        let sampler = sampler()
        _ = sampler.run(keepReport: true)
        XCTAssertEqual(Set(reads), [100, 200, 300, 400])
        XCTAssertEqual(reads.count, 4)
    }

    func testFailedReadRetriesAtMostThreeTimes() {
        response = nil
        let sampler = sampler()
        for _ in 0..<20 { _ = sampler.run(keepReport: false) }
        XCTAssertEqual(sampler.launchReads, 6)
        XCTAssertEqual(readTicks, [1, 1, 5, 5, 9, 9])
    }

    func testEmptyLaunchIsNotRetried() {
        response = ClaudeLaunch(pid: nil, sessionID: nil)
        let sampler = sampler()
        for _ in 0..<10 { _ = sampler.run(keepReport: false) }
        XCTAssertEqual(sampler.launchReads, 2)
    }

    func testStopClearsLaunchCache() {
        let sampler = sampler()
        _ = sampler.run(keepReport: false)
        sampler.stop()
        _ = sampler.run(keepReport: false)
        XCTAssertEqual(sampler.launchReads, 4)
        response = nil
        sampler.stop()
        for _ in 0..<9 { _ = sampler.run(keepReport: false) }
        XCTAssertEqual(sampler.launchReads, 10)
        sampler.stop()
        _ = sampler.run(keepReport: false)
        XCTAssertEqual(sampler.launchReads, 12)
    }

    func testNewIdentityReadsAgain() {
        let sampler = sampler()
        _ = sampler.run(keepReport: false)
        processes[1] = process(200, offset: 20_000_000)
        _ = sampler.run(keepReport: false)
        XCTAssertEqual(reads, [100, 200, 200])
        XCTAssertEqual(sampler.launchReads, 3)
    }

    func testStaleIdentityNeverPassedToClassify() throws {
        let sampler = sampler()
        let first = try XCTUnwrap(sampler.run(keepReport: false, remote: true).remote)
        XCTAssertEqual(first.chats.first { $0.rootPID == 100 }?.runCount, 1)
        processes[1] = process(200, offset: 20_000_000)
        response = nil
        for _ in 0..<2 {
            let next = try XCTUnwrap(sampler.run(keepReport: false, remote: true).remote)
            XCTAssertEqual(next.chats.first { $0.rootPID == 100 }?.runCount, 0)
            XCTAssertTrue(next.chats.contains { $0.id.hasPrefix("codex-run:") && $0.parentID == nil })
        }
        XCTAssertEqual(reads, [100, 200, 200])
    }

    private func checkNested(_ report: AgentReport, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(report.chats.contains { $0.id.hasPrefix("codex-run:") }, file: file, line: line)
        XCTAssertEqual(report.chats.count, 1, file: file, line: line)
        XCTAssertEqual(report.chats.first?.runCount, 1, file: file, line: line)
    }

    func testNestedInEveryRun() throws {
        let sampler = sampler()
        let closed = sampler.run(keepReport: false)
        XCTAssertNil(closed.report)
        XCTAssertEqual(closed.summary.subagentCount, 1)
        let open = try XCTUnwrap(sampler.run(keepReport: true).report)
        checkNested(open)
        XCTAssertEqual(open.chats.first?.subagents.map(\.type), ["codex"])
        checkNested(try XCTUnwrap(sampler.run(keepReport: false, remote: true).remote))
        checkNested(sampler.runForQuit().report)
    }

    func testRemoteReportHasNoRunRowAndNoIdentifiers() throws {
        let report = try XCTUnwrap(sampler().run(keepReport: true, remote: true).remote)
        checkNested(report)
        let agents = QueryState.agents(report: report).agents
        XCTAssertEqual(agents.count, 1)
        XCTAssertEqual(agents.first?.subagents, 1)
        let data = QueryResponse(host: "synthetic", at: 0, system: nil, agents: agents, apps: []).encoded()
        let json = String(decoding: data, as: UTF8.self)
        for forbidden in ["test-session-1", "codex exec", "since", "200:1800000010000000"] {
            XCTAssertFalse(json.contains(forbidden), "Remote result must contain no run identifiers")
        }
    }

    func testRunPIDsStayInParentMembers() throws {
        let report = try XCTUnwrap(sampler().run(keepReport: true).report)
        XCTAssertEqual(report.chats.first?.memberPIDs, [100, 200, 201])
    }
}
