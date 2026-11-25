import XCTest
import ProcessCore
@testable import Headroom

final class RunSamplerTests: XCTestCase {
    private final class World {
        var date: Date
        var processes: [ProcessSnapshot] = []
        var paths: [pid_t: [String]] = [:]
        var probes: [pid_t] = []
        var nilPaths = false
        var failBuild = false
        var builds = 0
        init(_ date: Date) { self.date = date }
    }

    private struct Setup {
        let sampler: AgentSampler
        let world: World
        let base: URL
        let claudeFiles: [URL]
        let rolloutFiles: [URL]
        let start: Int64
        var owner: String { "claude:7000:\(start)" }
        var group: String { "codex-run:/Users/test/RunHistory" }
        func key(_ index: Int = 0) -> String { "\(8000 + index):\(start)" }
    }

    private func stamp(_ time: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: time))
    }

    private func claude(_ time: TimeInterval, user: Bool = false) -> String {
        "{\"type\":\"\(user ? "user" : "assistant")\",\"timestamp\":\"\(stamp(time))\",\"message\":{\"model\":\"claude-opus-4-6\"}}\n"
    }

    private func event(_ time: TimeInterval, _ kind: String) -> String {
        "{\"timestamp\":\"\(stamp(time))\",\"type\":\"event_msg\",\"payload\":{\"type\":\"\(kind)\"}}\n"
    }

    private func turn(_ time: TimeInterval) -> String {
        event(time, "task_started")
        + "{\"timestamp\":\"\(stamp(time + 1))\",\"type\":\"turn_context\",\"payload\":{\"model\":\"gpt-6-sol\",\"effort\":\"high\"}}\n"
        + event(time + 20, "task_complete")
    }

    private func setup(claudes: Int = 1, runs: Int = 1, nested: Bool = true,
                       project: Bool = true) throws -> Setup {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let sessions = base.appendingPathComponent("sessions")
        let projects = base.appendingPathComponent("projects")
        let rollouts = base.appendingPathComponent(".codex/sessions")
        for dir in [sessions, projects, rollouts] {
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
                cwd: project ? "/Users/test/RunHistory" : nil, footprint: 10, cpuPercent: 1)
        }
        var claudeFiles: [URL] = [], rolloutFiles: [URL] = []
        for index in 0..<claudes {
            let pid = pid_t(7000 + index)
            world.processes.append(process(pid, "claude", 1))
            try Data("{\"pid\":\(pid),\"procStart\":\"\(procStart)\",\"status\":\"busy\",\"sessionId\":\"s-\(index)\"}".utf8)
                .write(to: sessions.appendingPathComponent("\(pid).json"))
            let folder = projects.appendingPathComponent("-Users-test-RunHistory")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("s-\(index).jsonl")
            try Data((claude(time - 100, user: true) + claude(time - 80)).utf8).write(to: file)
            claudeFiles.append(file)
        }
        for index in 0..<runs {
            let pid = pid_t(8000 + index)
            world.processes.append(process(pid, "codex", nested ? 7000 : 1))
            let file = rollouts.appendingPathComponent("rollout-synthetic-\(index).jsonl")
            try Data((turn(time - 90) + turn(time - 40)).utf8).write(to: file)
            world.paths[pid] = [file.path]
            rolloutFiles.append(file)
        }
        let sampler = AgentSampler(sessions: SessionDirectory(url: sessions), projectsDirectory: projects,
            resolver: ProjectResolver(uid: getuid(), fileExists: { _ in false }),
            scan: { _ in world.processes }, currentDirectory: { _ in nil },
            launchEnvironment: { _ in nested ? ClaudeLaunch(pid: 7000, sessionID: "s-0") : nil },
            openFiles: { pid in
                world.probes.append(pid)
                return world.nilPaths ? nil : world.paths[pid] ?? []
            }, runHome: base.path, runUID: getuid(),
            rolloutBuild: { descriptor, identity, size, start, now, budget in
                world.builds += 1
                guard !world.failBuild else { return nil }
                return RolloutReader.build(descriptor: descriptor, identity: identity, size: size,
                    processStart: start, now: now, budget: &budget)
            }, now: { world.date })
        return Setup(sampler: sampler, world: world, base: base, claudeFiles: claudeFiles,
                     rolloutFiles: rolloutFiles, start: start)
    }

    private func report(_ s: Setup, expanded: Set<String>? = nil) throws -> AgentReport {
        try XCTUnwrap(s.sampler.run(keepReport: true, expanded: expanded ?? [s.owner]).report)
    }

    private func owner(_ s: Setup) throws -> AgentChat {
        try XCTUnwrap(report(s).chats.first { $0.id == s.owner })
    }

    private func found(_ s: Setup, _ index: Int = 0) -> Bool {
        guard let entry = s.sampler.runLedger.entries[s.key(index)], case .found = entry.probe.state else { return false }
        return true
    }

    private func withoutFile(_ s: Setup) -> Bool {
        guard let entry = s.sampler.runLedger.entries[s.key()], case .withoutFile = entry.probe.state else { return false }
        return true
    }

    private func append(_ text: String, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    func testRolloutTaskStaysInItsOwnTurnAndWorker() throws {
        let s = try setup()
        let clock = s.world.date.timeIntervalSince1970
        let start = event(clock - 18, "task_started")
        let input = """
        {"timestamp":"\(stamp(clock - 17))","type":"event_msg","payload":{"type":"user_message","message":"Check the worker result"}}

        """
        try append(start + input + event(clock - 12, "task_complete") + turn(clock - 10), to: s.rolloutFiles[0])
        let chat = try owner(s)
        let lane = try XCTUnwrap(chat.history?.lanes.first { $0.agentID == s.key() })
        let worked = try XCTUnwrap(lane.segments.first { $0.start == clock - 18 })
        let nextTurn = try XCTUnwrap(lane.segments.first { $0.start == clock - 10 })
        let reference = try XCTUnwrap(AgentsLayout.lanePhase(lane, segment: worked, now: clock).rolloutPrompt)
        XCTAssertEqual(s.sampler.rolloutPromptPreview(chatID: chat.id, prompt: reference), "Check the worker result")
        XCTAssertNil(s.sampler.rolloutPromptPreview(chatID: "wrong-chat", prompt: reference))
        XCTAssertNil(AgentsLayout.lanePhase(lane, segment: nextTurn, now: clock).rolloutPrompt)
    }

    func testLoadedRunOpenedOncePerRun() throws {
        let s = try setup()
        _ = try owner(s)
        XCTAssertEqual(s.sampler.runLedger.entries[s.key()]?.cursor?.loaded, true)
        let offset = s.sampler.runLedger.entries[s.key()]?.cursor?.readOffset
        for _ in 0..<2 {
            let before = s.sampler.runFileOpens
            _ = try owner(s)
            XCTAssertEqual(s.sampler.runFileOpens - before, 1)
            XCTAssertEqual(s.sampler.runLedger.entries[s.key()]?.cursor?.readOffset, offset)
        }
        // Auch nach Zuwachs ist ein geladener Eintrag in Schritt (1) fertig.
        try append(turn(s.world.date.timeIntervalSince1970 - 10), to: s.rolloutFiles[0])
        let before = s.sampler.runFileOpens
        _ = try owner(s)
        XCTAssertEqual(s.sampler.runFileOpens - before, 1)
        XCTAssertGreaterThan(s.sampler.runLedger.entries[s.key()]?.cursor?.readOffset ?? 0, offset ?? 0)
    }

    func testRunSkippedWithEmptyQuarterIsReadFromRemainder() throws {
        let s = try setup(runs: 2)
        for _ in 0..<2 { _ = try owner(s) }
        let first = s.sampler.runLedger.entries[s.key()]?.cursor?.readOffset ?? 0
        let second = s.sampler.runLedger.entries[s.key(1)]?.cursor?.readOffset ?? 0
        let padding = String(repeating: "x", count: 600_000) + "\n"
        try append(padding, to: s.rolloutFiles[0])
        try append(turn(s.world.date.timeIntervalSince1970 - 10), to: s.rolloutFiles[1])
        let before = s.sampler.runFileOpens
        _ = try owner(s)
        XCTAssertEqual(s.sampler.runFileOpens - before, 2)
        XCTAssertEqual(s.sampler.runLedger.entries[s.key()]?.cursor?.readOffset, first)
        XCTAssertGreaterThan(s.sampler.runLedger.entries[s.key(1)]?.cursor?.readOffset ?? 0, second)
        XCTAssertLessThanOrEqual(s.sampler.historyBytesThisRun, 2_097_152)
    }

    func testLoadingRunResumesWithoutReopening() throws {
        let s = try setup()
        let text = String(repeating: event(s.world.date.timeIntervalSince1970 - 10, "other"), count: 4000)
        XCTAssertGreaterThan(text.utf8.count, 262_144)
        XCTAssertLessThan(text.utf8.count, 524_288)
        try Data(text.utf8).write(to: s.rolloutFiles[0])
        _ = try owner(s)
        XCTAssertEqual(s.sampler.runFileOpens, 1)
        XCTAssertEqual(s.sampler.runLedger.entries[s.key()]?.cursor?.loaded, true)
        XCTAssertEqual(s.sampler.runLedger.entries[s.key()]?.cursor?.readOffset, Int64(text.utf8.count))
        XCTAssertLessThanOrEqual(s.sampler.historyBytesThisRun, 2_097_152)
    }

    func testReadFailureInFirstStepDoesNotReopen() throws {
        let s = try setup()
        s.world.failBuild = true
        _ = try owner(s)
        XCTAssertTrue(withoutFile(s))
        XCTAssertTrue(s.sampler.runLedger.entries[s.key()]?.cursor == nil)
        XCTAssertEqual(s.world.builds, 1)
        XCTAssertEqual(s.sampler.runFileOpens, 1)
        _ = try owner(s)
        XCTAssertEqual(s.sampler.runFileOpens, 1)
        XCTAssertEqual(s.world.builds, 1)
    }

    func testLedgerUpdatesWithoutKeepReport() throws {
        let s = try setup()
        _ = s.sampler.run(keepReport: false, expanded: [s.owner])
        XCTAssertEqual(s.sampler.runLedger.entries[s.key()]?.ownerID, s.owner)
        XCTAssertEqual(s.sampler.runProbes, 0)
        XCTAssertTrue(s.world.probes.isEmpty)
        XCTAssertEqual(s.world.builds, 0)
        XCTAssertEqual(s.sampler.historyBytesThisRun, 0)
        _ = try owner(s)
        XCTAssertTrue(s.sampler.runLedger.entries[s.key()]?.cursor != nil)
        s.sampler.dropTranscripts()
        XCTAssertTrue(s.sampler.runLedger.entries[s.key()]?.cursor == nil)
        XCTAssertNil(s.sampler.runLedger.entries[s.key()]?.lastRead)
        _ = try owner(s)
        s.sampler.stop()
        XCTAssertEqual(s.sampler.runLedger.entries.count, 1)
        XCTAssertTrue(s.sampler.runLedger.entries[s.key()]?.cursor == nil)
        XCTAssertNil(s.sampler.runLedger.entries[s.key()]?.lastRead)
    }

    func testProbeOnlyExpandedAndOnePerRun() throws {
        let s = try setup(runs: 2)
        _ = try report(s, expanded: [])
        XCTAssertEqual(s.sampler.runProbes, 0)
        _ = try owner(s)
        XCTAssertEqual(s.sampler.runProbes, 1)
        XCTAssertEqual(s.world.probes, [8000])
        _ = try owner(s)
        XCTAssertEqual(s.sampler.runProbes, 2)
        XCTAssertTrue(found(s) && found(s, 1))
        let before = s.sampler.runLedger.entries[s.key()]?.lastRead
        s.world.date.addTimeInterval(3)
        _ = try report(s, expanded: [])
        XCTAssertEqual(s.sampler.runProbes, 2)
        XCTAssertEqual(s.sampler.runLedger.entries[s.key()]?.lastRead, before)
        XCTAssertEqual(s.sampler.historyBytesThisRun, 0)
    }

    func testAmbiguousGivesNoFile() throws {
        let s = try setup(runs: 2)
        s.world.paths[8000] = s.rolloutFiles.map(\.path)
        let chat = try owner(s)
        XCTAssertTrue(withoutFile(s))
        let lane = try XCTUnwrap(chat.history?.lanes.first { $0.agentID == s.key() })
        XCTAssertEqual(lane.segments.count, 1)
        XCTAssertNil(lane.segments.first?.model)
        XCTAssertNil(chat.subagents.first { $0.id == s.key() }?.model)
    }

    func testEightAttemptsThenBlock() throws {
        let s = try setup()
        s.world.nilPaths = true
        for _ in 0..<4 { _ = try owner(s) }
        s.world.nilPaths = false
        s.world.paths = [:]
        for _ in 0..<4 { _ = try owner(s) }
        XCTAssertEqual(s.sampler.runProbes, 8)
        XCTAssertTrue(withoutFile(s))
        let chat = try owner(s)
        XCTAssertEqual(s.sampler.runProbes, 8)
        XCTAssertEqual(chat.history?.lanes.first?.segments.count, 1)
        XCTAssertNil(chat.history?.lanes.first?.segments.first?.model)
    }

    func testLaneUnderClaudeChat() throws {
        let s = try setup()
        let baseline = try setup(runs: 0)
        let chat = try owner(s)
        let lane = try XCTUnwrap(chat.history?.lanes.first)
        XCTAssertEqual(lane.tool, .codex)
        XCTAssertEqual(lane.segments.count, 2)
        XCTAssertEqual(chat.subagents.first?.model?.model, "Sol")
        XCTAssertEqual(chat.history?.phases, try owner(baseline).history?.phases)
        // Neue Stücke müssen auch innerhalb desselben Ausgabeschritts sichtbar werden.
        try append(turn(s.world.date.timeIntervalSince1970 - 10), to: s.rolloutFiles[0])
        XCTAssertEqual(try owner(s).history?.lanes.first?.segments.count, 3)
    }

    func testPastRunStaysAnHour() throws {
        let s = try setup()
        _ = try owner(s)
        s.world.processes.removeAll { $0.pid == 8000 }
        let past = try owner(s)
        XCTAssertEqual(past.pastAgents.first?.id, s.key())
        XCTAssertEqual(past.pastAgents.first?.model?.model, "Sol")
        s.world.date.addTimeInterval(3590)
        XCTAssertEqual(try owner(s).pastAgents.count, 1)
        s.world.date.addTimeInterval(70)
        XCTAssertTrue(try owner(s).pastAgents.isEmpty)
        XCTAssertNil(s.sampler.runLedger.entries[s.key()]?.end)
    }

    func testOwnerRowMissingNothingDrawn() throws {
        let s = try setup()
        _ = try owner(s)
        s.world.processes = []
        let r = try report(s)
        XCTAssertTrue(r.chats.isEmpty)
        XCTAssertNotNil(s.sampler.runLedger.entries[s.key()]?.end)
    }

    func testResumeCutsTurns() throws {
        let s = try setup()
        let start = Double(s.start) / 1_000_000
        try Data((turn(start - 100) + turn(start - 10) + turn(start + 40)).utf8).write(to: s.rolloutFiles[0])
        let lane = try XCTUnwrap(owner(s).history?.lanes.first)
        XCTAssertEqual(lane.segments.count, 2)
        XCTAssertTrue(lane.segments.allSatisfy { $0.start >= start })
    }

    private func largeSetup() throws -> Setup {
        let s = try setup(claudes: 3, runs: 2)
        let ids = Set((0..<3).map { "claude:\(7000 + $0):\(s.start)" })
        for _ in 0..<2 { _ = try report(s, expanded: ids) }
        // Erst geladene Cursor, dann großer Zuwachs: Fortschritt ist am Offset messbar.
        let padding = String(repeating: "x", count: 2000)
        let time = s.world.date.timeIntervalSince1970 - 5
        let c = claude(time).dropLast(2) + ",\"ignored\":\"\(padding)\"}\n"
        let r = event(time, "other").dropLast(2) + ",\"ignored\":\"\(padding)\"}\n"
        for file in s.claudeFiles { try append(String(repeating: String(c), count: 6000), to: file) }
        for file in s.rolloutFiles { try append(String(repeating: String(r), count: 6000), to: file) }
        return s
    }

    func testBudgetNeverExceeded() throws {
        let s = try largeSetup()
        let ids = Set((0..<3).map { "claude:\(7000 + $0):\(s.start)" })
        for _ in 0..<8 {
            _ = try report(s, expanded: ids)
            XCTAssertLessThanOrEqual(s.sampler.historyBytesThisRun, 2_097_152)
        }
    }

    func testQuarterRuleBothProgress() throws {
        let s = try largeSetup()
        let ids = Set((0..<3).map { "claude:\(7000 + $0):\(s.start)" })
        for _ in 0..<5 {
            let c = s.sampler.historyCache.mapValues { $0.cursor.readOffset }
            let r = s.sampler.runLedger.entries.mapValues { $0.cursor?.readOffset ?? 0 }
            _ = try report(s, expanded: ids)
            XCTAssertTrue(s.sampler.historyCache.contains { $0.value.cursor.readOffset > (c[$0.key] ?? 0) })
            XCTAssertTrue(s.sampler.runLedger.entries.contains { ($0.value.cursor?.readOffset ?? 0) > (r[$0.key] ?? 0) })
            XCTAssertLessThanOrEqual(s.sampler.historyBytesThisRun, 2_097_152)
        }
    }

    func testStandaloneRowHistory() throws {
        let s = try setup(claudes: 0, runs: 2, nested: false)
        for _ in 0..<2 { _ = try report(s, expanded: [s.group]) }
        let chat = try XCTUnwrap(report(s, expanded: [s.group]).chats.first)
        XCTAssertFalse(chat.history?.phases.isEmpty ?? true)
        XCTAssertEqual(chat.history?.lanes.count, 2)
        XCTAssertTrue(chat.subagents.allSatisfy { $0.model?.model == "Sol" })
        XCTAssertNil(try report(s, expanded: []).chats.first?.history)
    }

    func testSingleProcessStandalone() throws {
        let s = try setup(claudes: 0, nested: false, project: false)
        let id = "codex:\(s.key())"
        try Data(turn(s.world.date.timeIntervalSince1970 - 90).utf8).write(to: s.rolloutFiles[0])
        let chat = try XCTUnwrap(report(s, expanded: [id]).chats.first)
        XCTAssertEqual(s.sampler.runLedger.entries[s.key()]?.ownerID, id)
        XCTAssertFalse(chat.history?.phases.isEmpty ?? true)
        XCTAssertTrue(chat.history?.lanes.isEmpty ?? false)
        let server = try setup(claudes: 0, runs: 0, nested: false)
        server.world.processes = [
            ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: 9000, startedAtMicroseconds: server.start),
                ppid: 1, uid: getuid(), name: "codex", path: "/Applications/ChatGPT.app/Contents/MacOS/codex",
                cwd: nil, footprint: 10, cpuPercent: 1),
            ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: 9001, startedAtMicroseconds: server.start),
                ppid: 9000, uid: getuid(), name: "zsh", path: "/bin/zsh",
                cwd: "/Users/test/RunHistory", footprint: 10, cpuPercent: 1)
        ]
        let serverIDs = Set(try report(server, expanded: []).chats.map(\.id))
        XCTAssertTrue(serverIDs.contains("codex:/Users/test/RunHistory"))
        let r = try report(server, expanded: serverIDs)
        XCTAssertTrue(server.sampler.runLedger.entries.isEmpty)
        XCTAssertTrue(r.chats.allSatisfy { $0.history == nil })
        XCTAssertEqual(server.sampler.runProbes, 0)
    }

    func testReadFailureGivesUp() throws {
        let s = try setup()
        _ = try owner(s)
        s.sampler.dropTranscripts()
        s.world.processes.removeAll { $0.pid == 8000 }
        try FileManager.default.removeItem(at: s.rolloutFiles[0])
        let chat = try owner(s)
        XCTAssertTrue(withoutFile(s))
        XCTAssertTrue(s.sampler.runLedger.entries[s.key()]?.cursor == nil)
        XCTAssertEqual(chat.history?.lanes.first?.segments.count, 1)
        let probes = s.sampler.runProbes
        try Data(turn(s.world.date.timeIntervalSince1970 - 30).utf8).write(to: s.rolloutFiles[0])
        for _ in 0..<3 {
            _ = try owner(s)
            XCTAssertTrue(withoutFile(s))
            XCTAssertTrue(s.sampler.runLedger.entries[s.key()]?.cursor == nil)
        }
        XCTAssertEqual(s.sampler.runProbes, probes)
        XCTAssertNotNil(s.sampler.runLedger.entries[s.key()]?.end)
        let shortened = try setup()
        _ = try owner(shortened)
        try Data(turn(shortened.world.date.timeIntervalSince1970 - 30).utf8).write(to: shortened.rolloutFiles[0])
        _ = try owner(shortened)
        XCTAssertTrue(shortened.sampler.runLedger.entries[shortened.key()]?.cursor == nil)
        XCTAssertTrue(found(shortened))
        _ = try owner(shortened)
        XCTAssertEqual(shortened.sampler.runLedger.entries[shortened.key()]?.cursor?.loaded, true)
        XCTAssertTrue(found(shortened))
    }

    func testBuildFailureGivesUp() throws {
        let s = try setup()
        s.world.failBuild = true
        _ = try owner(s)
        XCTAssertTrue(withoutFile(s))
        XCTAssertTrue(s.sampler.runLedger.entries[s.key()]?.cursor == nil)
        XCTAssertEqual(s.world.builds, 1)
        let lastRead = s.sampler.runLedger.entries[s.key()]?.lastRead
        for _ in 0..<3 {
            s.world.date.addTimeInterval(3)
            _ = try owner(s)
            XCTAssertEqual(s.sampler.runLedger.entries[s.key()]?.lastRead, lastRead)
            XCTAssertTrue(withoutFile(s))
        }
        XCTAssertEqual(s.world.builds, 1)
        XCTAssertEqual(s.sampler.runProbes, 1)
        let retry = try setup()
        _ = try owner(retry)
        try Data().write(to: retry.rolloutFiles[0])
        _ = try owner(retry)
        XCTAssertTrue(retry.sampler.runLedger.entries[retry.key()]?.cursor == nil)
        XCTAssertEqual(retry.world.builds, 1)
        retry.world.failBuild = true
        _ = try owner(retry)
        XCTAssertTrue(withoutFile(retry))
        XCTAssertEqual(retry.world.builds, 2)
        for _ in 0..<3 { _ = try owner(retry) }
        XCTAssertEqual(retry.world.builds, 2)
    }

    func testClaudeHistoryUnchangedWithoutRuns() throws {
        let s = try setup(runs: 0)
        var budget = AgentSampler.historyBytesPerRun
        let cursor = try XCTUnwrap(TranscriptHistoryReader.build(path: s.claudeFiles[0].path,
            now: s.world.date.timeIntervalSince1970, budget: &budget))
        let step = floor(s.world.date.timeIntervalSince1970 / AgentSampler.historyStep) * AgentSampler.historyStep
        let expected = cursor.builder.history(runs: [], now: step)
        XCTAssertEqual(try owner(s).history, expected)
        s.world.date.addTimeInterval(2)
        XCTAssertEqual(try owner(s).history, expected)
        XCTAssertEqual(s.sampler.runProbes, 0)
    }
}
