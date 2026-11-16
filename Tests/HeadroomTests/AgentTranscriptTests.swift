import XCTest
@testable import Headroom

/// M-A1d K1a: Sollwerte für Transkript-Leser, Abbildung und Angriffsfälle. Alles synthetisch:
/// Transkripte, meta.json und Ordner entstehen im Temp-Ordner, nie unter ~/.claude.
final class AgentTranscriptTests: XCTestCase {
    private let slug = "-Users-test-p"
    private let sid = "s1"

    // MARK: Hilfen

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentTranscriptTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// projects/<slug>/ im Temp-Ordner.
    private func makeProjects() throws -> (projects: URL, folder: URL, directory: TranscriptDirectory) {
        let projects = try makeTempDirectory()
        let folder = projects.appendingPathComponent(slug, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (projects, folder, TranscriptDirectory(url: projects))
    }

    /// projects/<slug>/s1/subagents/
    private func makeSubagents() throws -> (subagents: URL, directory: TranscriptDirectory) {
        let layout = try makeProjects()
        let subagents = layout.folder.appendingPathComponent("\(sid)/subagents", isDirectory: true)
        try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
        return (subagents, layout.directory)
    }

    private func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url)
    }

    private func setModified(_ url: URL, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    /// Schreibt agent-<id>.meta.json (wenn meta gesetzt) und agent-<id>.jsonl (wenn age gesetzt, mtime = now − age).
    private func writeAgent(_ subagents: URL, _ id: String, meta: String?, age: TimeInterval?, now: Date) throws {
        if let meta {
            try write(meta, to: subagents.appendingPathComponent("agent-\(id).meta.json"))
        }
        if let age {
            let jsonl = subagents.appendingPathComponent("agent-\(id).jsonl")
            try write("{\"type\":\"user\"}\n", to: jsonl)
            try setModified(jsonl, now.addingTimeInterval(-age))
        }
    }

    // MARK: Zeilen-Bausteine

    private func line(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    private func prompt(mode: String? = nil) -> String {
        var object: [String: Any] = ["type": "user", "message": ["role": "user", "content": "synthetic"]]
        if let mode { object["permissionMode"] = mode }
        return line(object)
    }

    private func result(_ id: String, mode: String? = nil) -> String {
        let content: [[String: Any]] = [["type": "tool_result", "tool_use_id": id, "content": "synthetic"]]
        var object: [String: Any] = ["type": "user", "message": ["role": "user", "content": content]]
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

    private func thinking() -> String {
        let content: [[String: Any]] = [["type": "thinking", "thinking": "synthetic"]]
        let message: [String: Any] = ["role": "assistant", "stop_reason": "tool_use", "content": content]
        return line(["type": "assistant", "message": message])
    }

    private func noise(_ type: String) -> String {
        line(["type": type])
    }

    private func blob() -> String {
        line(["type": "api-request-blob", "message": useMessage("b1", "Bash", command: "swift build")])
    }

    private func sig(_ lines: [String], start: Bool = true) -> TranscriptSignals? {
        AgentActivityRules.signals(tail: Data(lines.joined().utf8), fromFileStart: start)
    }

    private func S(endedTurn: Bool = false, tool: AgentActivity? = nil, planMode: Bool = false) -> TranscriptSignals {
        TranscriptSignals(endedTurn: endedTurn, tool: tool, planMode: planMode)
    }

    // MARK: Namen und Pfade

    func testSafeIDPattern() {
        for good in ["a1B2_-", "0478d35d-0ea1-4937-a376-3202657455cc", String(repeating: "a", count: 64)] {
            XCTAssertTrue(TranscriptDirectory.isSafeID(good), "sollte sicher sein: \(good)")
        }
        for bad in [String(repeating: "a", count: 65), "", "../x", "a/b", "a.b", "a b", "ä", "a\u{0}", ".."] {
            XCTAssertFalse(TranscriptDirectory.isSafeID(bad), "sollte unsicher sein: \(bad.debugDescription)")
        }
    }

    func testSafeSlug() {
        for good in ["-Users-test-p", String(repeating: "a", count: 255)] {
            XCTAssertTrue(TranscriptDirectory.isSafeSlug(good), "sollte sicher sein: \(good)")
        }
        for bad in ["", "a/b", "..", "a.b", String(repeating: "a", count: 256)] {
            XCTAssertFalse(TranscriptDirectory.isSafeSlug(bad), "sollte unsicher sein: \(bad)")
        }
    }

    func testTranscriptURLStaysUnderProjects() throws {
        let projects = try makeTempDirectory()
        let directory = TranscriptDirectory(url: projects)
        let expected = projects.appendingPathComponent("-Users-test-p").appendingPathComponent("s1.jsonl").path
        XCTAssertEqual(directory.transcriptURL(slug: "-Users-test-p", sessionId: "s1")?.path, expected)
        XCTAssertNil(directory.transcriptURL(slug: "-Users-test-p", sessionId: "../x"))
        XCTAssertNil(directory.transcriptURL(slug: "..", sessionId: "s1"))
        XCTAssertNil(directory.transcriptURL(slug: "-Users-test-p", sessionId: ""))
        XCTAssertNil(directory.transcriptURL(slug: "a/b", sessionId: "s1"))
    }

    func testSessionIdParsed() throws {
        func parse(_ value: Any?) throws -> SessionFile? {
            var object: [String: Any] = ["pid": 7, "procStart": "Sat Nov 14 20:49:20 2026", "name": "T"]
            if let value { object["sessionId"] = value }
            let data = try JSONSerialization.data(withJSONObject: object)
            return SessionFile.parse(data, expectedPID: 7)
        }
        XCTAssertEqual(try parse("abc-123")?.sessionId, "abc-123")
        let bad: [Any] = ["../evil", "a/b", "", String(repeating: "a", count: 65), 5]
        for value in bad {
            let file = try XCTUnwrap(parse(value), "Datei bleibt gültig")
            XCTAssertNil(file.sessionId)
            XCTAssertEqual(file.title, "T")
        }
        let without = try XCTUnwrap(parse(nil))
        XCTAssertNil(without.sessionId)
    }

    // MARK: Tail lesen

    func testReadsWholeSmallFile() throws {
        let layout = try makeProjects()
        let file = layout.folder.appendingPathComponent("s1.jsonl")
        try write(text(stop: "end_turn"), to: file)
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
        let tail = try XCTUnwrap(layout.directory.readTail(slug: slug, sessionId: sid))
        XCTAssertEqual(tail.data.count, size)
        XCTAssertTrue(tail.fromFileStart)
        let signals = try XCTUnwrap(AgentActivityRules.signals(tail: tail.data, fromFileStart: tail.fromFileStart))
        XCTAssertTrue(signals.endedTurn)
    }

    func testExactly64KBAndOneByteMore() throws {
        let layout = try makeProjects()
        let file = layout.folder.appendingPathComponent("s1.jsonl")
        let first = use("t1", "Edit")
        let prefix = "{\"type\":\"attachment\",\"pad\":\""
        let suffix = "\"}\n"
        let fixed = first.utf8.count + prefix.utf8.count + suffix.utf8.count
        let padCount = TranscriptDirectory.tailBytes - fixed

        try write(first + prefix + String(repeating: "x", count: padCount) + suffix, to: file)
        let exact = try XCTUnwrap(layout.directory.readTail(slug: slug, sessionId: sid))
        XCTAssertTrue(exact.fromFileStart)
        XCTAssertEqual(exact.data.count, 65_536)
        let exactSignals = try XCTUnwrap(AgentActivityRules.signals(tail: exact.data, fromFileStart: exact.fromFileStart))
        XCTAssertEqual(exactSignals.tool, .editing)

        try write(first + prefix + String(repeating: "x", count: padCount + 1) + suffix, to: file)
        let more = try XCTUnwrap(layout.directory.readTail(slug: slug, sessionId: sid))
        XCTAssertFalse(more.fromFileStart)
        XCTAssertEqual(more.data.count, 65_536)
        XCTAssertNil(AgentActivityRules.signals(tail: more.data, fromFileStart: more.fromFileStart))
    }

    func testEmptyFile() throws {
        let layout = try makeProjects()
        try write("", to: layout.folder.appendingPathComponent("s1.jsonl"))
        let tail = try XCTUnwrap(layout.directory.readTail(slug: slug, sessionId: sid))
        XCTAssertTrue(tail.data.isEmpty)
        XCTAssertNil(AgentActivityRules.signals(tail: Data(), fromFileStart: true))
    }

    func testOversizedSingleLineIsUnknown() throws {
        let layout = try makeProjects()
        let command = String(repeating: "x", count: 70_000)
        try write(use("t1", "Bash", command: command), to: layout.folder.appendingPathComponent("s1.jsonl"))
        let tail = try XCTUnwrap(layout.directory.readTail(slug: slug, sessionId: sid))
        XCTAssertEqual(tail.data.count, 65_536)
        XCTAssertFalse(tail.fromFileStart)
        XCTAssertNil(AgentActivityRules.signals(tail: tail.data, fromFileStart: tail.fromFileStart))
    }

    // MARK: Angriffsfälle am Transkript

    func testSymlinkTranscriptRefused() throws {
        let layout = try makeProjects()
        let target = try makeTempDirectory().appendingPathComponent("target.jsonl")
        try write(text(stop: "end_turn"), to: target)
        try FileManager.default.createSymbolicLink(at: layout.folder.appendingPathComponent("s1.jsonl"),
                                                   withDestinationURL: target)
        XCTAssertNil(layout.directory.stamp(slug: slug, sessionId: sid))
        XCTAssertNil(layout.directory.readTail(slug: slug, sessionId: sid))
    }

    func testDirectoryInsteadOfFileRefused() throws {
        let layout = try makeProjects()
        try FileManager.default.createDirectory(at: layout.folder.appendingPathComponent("s1.jsonl"),
                                                withIntermediateDirectories: true)
        XCTAssertNil(layout.directory.stamp(slug: slug, sessionId: sid))
        XCTAssertNil(layout.directory.readTail(slug: slug, sessionId: sid))
    }

    func testSymlinkedProjectFolderRefused() throws {
        let projects = try makeTempDirectory()
        let real = try makeTempDirectory()
        try write(text(stop: "end_turn"), to: real.appendingPathComponent("s1.jsonl"))
        try FileManager.default.createSymbolicLink(at: projects.appendingPathComponent(slug),
                                                   withDestinationURL: real)
        let directory = TranscriptDirectory(url: projects)
        XCTAssertNil(directory.stamp(slug: slug, sessionId: sid))
        XCTAssertNil(directory.readTail(slug: slug, sessionId: sid))
    }

    func testFifoDoesNotBlock() throws {
        let layout = try makeProjects()
        XCTAssertEqual(mkfifo(layout.folder.appendingPathComponent("s1.jsonl").path, 0o600), 0)
        let started = Date()
        XCTAssertNil(layout.directory.stamp(slug: slug, sessionId: sid))
        XCTAssertNil(layout.directory.readTail(slug: slug, sessionId: sid))
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testStampChangesWithSize() throws {
        let layout = try makeProjects()
        let file = layout.folder.appendingPathComponent("s1.jsonl")
        try write(text(stop: nil), to: file)
        let first = try XCTUnwrap(layout.directory.stamp(slug: slug, sessionId: sid))
        let again = try XCTUnwrap(layout.directory.stamp(slug: slug, sessionId: sid))
        XCTAssertEqual(first, again)

        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text(stop: "end_turn").utf8))
        try handle.close()
        let changed = try XCTUnwrap(layout.directory.stamp(slug: slug, sessionId: sid))
        XCTAssertGreaterThan(changed.size, first.size)
        XCTAssertNotEqual(changed, first)
    }

    // MARK: Signale aus dem Transkript-Ende

    func testEndTurn() throws {
        let signals = try XCTUnwrap(sig([prompt(), text(stop: "end_turn")]))
        XCTAssertTrue(signals.endedTurn)
        XCTAssertNil(signals.tool)
    }

    func testNoiseAtEndSkipped() throws {
        let lines = [text(stop: "end_turn"), noise("attachment"), noise("system"), noise("last-prompt"),
                     noise("agent-name"), noise("api-request"), blob(), noise("file-history-snapshot"),
                     noise("mode"), use("t9", "Edit", sidechain: true)]
        let signals = try XCTUnwrap(sig(lines))
        XCTAssertTrue(signals.endedTurn)
        XCTAssertNil(signals.tool)
    }

    func testOpenAskIsAsking() throws {
        XCTAssertEqual(try XCTUnwrap(sig([use("t1", "AskUserQuestion")])).tool, .asking)
    }

    func testAnsweredAskIsNotAsking() throws {
        let signals = try XCTUnwrap(sig([use("t1", "AskUserQuestion"), result("t1")]))
        XCTAssertNil(signals.tool)
        XCTAssertFalse(signals.endedTurn)
    }

    func testOpenAgentIsDelegating() throws {
        XCTAssertEqual(try XCTUnwrap(sig([use("t2", "Agent")])).tool, .delegating)
        XCTAssertEqual(try XCTUnwrap(sig([use("t2", "Task")])).tool, .delegating)
        XCTAssertNil(try XCTUnwrap(sig([use("t2", "Agent"), result("t2")])).tool)
    }

    func testToolMapping() throws {
        let table: [(String, AgentActivity?)] = [
            ("Edit", .editing), ("Write", .editing), ("MultiEdit", .editing), ("NotebookEdit", .editing),
            ("Read", .reading), ("Grep", .reading), ("Glob", .reading),
            ("WebSearch", .researching), ("WebFetch", .researching),
            ("ExitPlanMode", .planning), ("mcp__ccd_turn__update_plan", .planning),
            ("TodoWrite", nil), ("mcp__other__thing", nil)
        ]
        for (name, expected) in table {
            let signals = try XCTUnwrap(sig([use("t1", name)]), name)
            XCTAssertEqual(signals.tool, expected, name)
        }
        let closed = try XCTUnwrap(sig([use("t1", "Edit"), result("t1")]))
        XCTAssertEqual(closed.tool, .editing)
    }

    func testLastToolUseCounts() throws {
        let first = try XCTUnwrap(sig([use("t1", "Read"), result("t1"), thinking(), use("t2", "Edit")]))
        XCTAssertEqual(first.tool, .editing)
        let second = try XCTUnwrap(sig([thinking(), text(stop: nil), use("t3", "Bash", command: "git status")]))
        XCTAssertEqual(second.tool, .git)
    }

    func testTurnBoundary() throws {
        let ended = try XCTUnwrap(sig([use("t1", "Edit"), result("t1"), text(stop: "end_turn"), prompt()]))
        XCTAssertNil(ended.tool)
        XCTAssertFalse(ended.endedTurn)
        let plain = try XCTUnwrap(sig([use("t1", "Edit"), result("t1"), prompt()]))
        XCTAssertNil(plain.tool)
    }

    func testPlanMode() throws {
        XCTAssertTrue(try XCTUnwrap(sig([prompt(mode: "plan")])).planMode)
        XCTAssertFalse(try XCTUnwrap(sig([prompt(mode: "auto")])).planMode)
        XCTAssertFalse(try XCTUnwrap(sig([prompt(mode: "plan"), prompt(mode: "auto")])).planMode)
        let later = try XCTUnwrap(sig([prompt(mode: "auto"), use("t1", "Read"), result("t1", mode: "plan")]))
        XCTAssertTrue(later.planMode)
    }

    func testBrokenJSONSkipped() throws {
        let signals = try XCTUnwrap(sig([use("t1", "Edit"), "{not json\n", "garbage\n"]))
        XCTAssertEqual(signals.tool, .editing)
        XCTAssertNil(sig(["{not json\n", "garbage\n"]))
    }

    func testCutFirstLineDropped() throws {
        XCTAssertNil(sig([use("t1", "Edit"), noise("attachment")], start: false))
        let whole = try XCTUnwrap(sig([use("t1", "Edit"), noise("attachment")], start: true))
        XCTAssertEqual(whole.tool, .editing)
    }

    func testPartialLastLineSkipped() throws {
        let signals = try XCTUnwrap(sig([text(stop: "end_turn"), "{\"type\":\"assis"]))
        XCTAssertTrue(signals.endedTurn)
    }

    func testSignalsHoldNoText() {
        XCTAssertEqual(Mirror(reflecting: TranscriptSignals()).children.map(\.label),
                       ["endedTurn", "tool", "planMode"])
    }

    // MARK: Abbildungen

    func testBashMapping() {
        let table: [(AgentActivity, [String])] = [
            (.testing, ["swift test", "swift test --filter X", "cd /tmp/x && swift test", "FOO=1 BAR=2 swift test",
                        "xcodebuild test -scheme A", "pytest -q", "npm test", "pnpm test", "yarn test",
                        "npm run test", "vitest run", "jest", "cargo test", "swift build && swift test",
                        "swift test | tail -5", "swift test || true", "cd x\nswift test"]),
            (.building, ["swift build", "xcodebuild -scheme A build", "make", "make -j8 all", "./build.sh",
                         "./scripts/build.sh release", "npm run build", "cargo build --release", "tsc -p .",
                         "git add . && swift build", "swift build 2>&1 | tail"]),
            (.git, ["git status", "gh pr view", "/usr/bin/git log", "swift test; git status", "git"]),
            (.running, ["ls -la", "", "cd /tmp", "echo hi | grep h", "swift --version"])
        ]
        for (expected, commands) in table {
            for command in commands {
                XCTAssertEqual(AgentActivityRules.bashActivity(command), expected, command.debugDescription)
            }
        }
    }

    func testBashToolUsesCommand() {
        XCTAssertEqual(AgentActivityRules.toolActivity(name: "Bash", command: "swift test", open: true), .testing)
        XCTAssertEqual(AgentActivityRules.toolActivity(name: "Bash", command: nil, open: true), .running)
        XCTAssertNil(AgentActivityRules.toolActivity(name: "AskUserQuestion", command: nil, open: false))
    }

    func testCombinePriority() {
        let table: [(AgentStatus?, TranscriptSignals?, ProcessActivity?, AgentActivity?)] = [
            (.idle, S(endedTurn: true), nil, .waitingForUser),
            (.idle, S(endedTurn: true), .testing, .waitingForUser),
            (.busy, S(tool: .asking), .building, .asking),
            (.idle, S(tool: .asking), nil, .asking),
            (.busy, S(tool: .editing), .testing, .testing),
            (.busy, S(tool: .editing), .building, .building),
            (.busy, S(tool: .editing), nil, .editing),
            (.busy, S(tool: .delegating), nil, .delegating),
            (.busy, S(planMode: true), nil, .planning),
            (.busy, S(tool: .editing, planMode: true), nil, .editing),
            (.busy, S(), .devServer, .running),
            (.busy, S(tool: .reading), .devServer, .reading),
            (.busy, nil, nil, .working),
            (.idle, nil, nil, .idle),
            (.idle, S(tool: .editing), nil, .idle),
            (.idle, nil, .devServer, .running),
            (nil, nil, .testing, .testing),
            (nil, nil, nil, nil),
            (nil, nil, .devServer, .running),
            (nil, S(tool: .git), nil, .git),
            (.busy, S(endedTurn: true), nil, .working)
        ]
        for (index, row) in table.enumerated() {
            XCTAssertEqual(AgentActivityRules.combine(status: row.0, transcript: row.1, process: row.2),
                           row.3, "Zeile \(index + 1)")
        }
    }

    func testProcessActivity() {
        XCTAssertEqual(AgentActivityRules.processActivity(names: ["claude", "node", "xctest"]), .testing)
        XCTAssertEqual(AgentActivityRules.processActivity(names: ["swift-build", "swiftpm-testing-helper"]), .testing)
        XCTAssertEqual(AgentActivityRules.processActivity(names: ["swiftc"]), .building)
        XCTAssertEqual(AgentActivityRules.processActivity(names: ["clang", "make"]), .building)
        XCTAssertEqual(AgentActivityRules.processActivity(names: ["vite"]), .devServer)
        XCTAssertEqual(AgentActivityRules.processActivity(names: ["vite", "swift-build"]), .building)
        XCTAssertNil(AgentActivityRules.processActivity(names: ["node", "zsh"]))
        XCTAssertNil(AgentActivityRules.processActivity(names: []))
        XCTAssertNil(AgentActivityRules.processActivity(names: ["Xctest"]))
    }

    func testAgentName() {
        XCTAssertEqual(AgentActivityRules.agentName("umsetzer"), "umsetzer")
        XCTAssertEqual(AgentActivityRules.agentName("a\u{1B}[31mb\u{202E}c"), "a[31mbc")
        XCTAssertEqual(AgentActivityRules.agentName(String(repeating: "y", count: 500)), String(repeating: "y", count: 20))
        XCTAssertEqual(AgentActivityRules.agentName("\u{1B}" + String(repeating: "y", count: 500)),
                       String(repeating: "y", count: 20))
        XCTAssertEqual(AgentActivityRules.agentName(nil), "agent")
        XCTAssertEqual(AgentActivityRules.agentName(""), "agent")
        XCTAssertEqual(AgentActivityRules.agentName("   "), "agent")
    }

    // MARK: Subagenten

    func testRunningSubagents() throws {
        let layout = try makeSubagents()
        let subagents = layout.subagents
        let outside = try makeTempDirectory()
        let now = Date()

        try writeAgent(subagents, "aaa", meta: "{\"agentType\":\"umsetzer\"}", age: 10, now: now)
        try writeAgent(subagents, "bbb", meta: "{\"agentType\":\"zweitblick\",\"finished\":false}", age: 5, now: now)
        try writeAgent(subagents, "ccc", meta: "{\"agentType\":\"x\",\"finished\":true}", age: 5, now: now)
        try writeAgent(subagents, "ddd", meta: "{\"agentType\":\"alt\"}", age: 300, now: now)
        try writeAgent(subagents, "eee", meta: "{\"agentType\":\"e\"}", age: nil, now: now)

        // fff: meta.json als Symlink auf eine gültige Datei.
        let metaTarget = outside.appendingPathComponent("meta-target.json")
        try write("{\"agentType\":\"f\"}", to: metaTarget)
        try writeAgent(subagents, "fff", meta: nil, age: 5, now: now)
        try FileManager.default.createSymbolicLink(at: subagents.appendingPathComponent("agent-fff.meta.json"),
                                                   withDestinationURL: metaTarget)

        // ggg: meta.json über 64 KB.
        let pad = String(repeating: "x", count: TranscriptDirectory.maxMetaBytes + 10)
        try writeAgent(subagents, "ggg", meta: "{\"agentType\":\"g\",\"pad\":\"\(pad)\"}", age: 5, now: now)

        // hhh: jsonl als Symlink auf eine frische reguläre Datei.
        try writeAgent(subagents, "hhh", meta: "{\"agentType\":\"h\"}", age: nil, now: now)
        let jsonlTarget = outside.appendingPathComponent("jsonl-target.jsonl")
        try write("{\"type\":\"user\"}\n", to: jsonlTarget)
        try setModified(jsonlTarget, now.addingTimeInterval(-5))
        try FileManager.default.createSymbolicLink(at: subagents.appendingPathComponent("agent-hhh.jsonl"),
                                                   withDestinationURL: jsonlTarget)

        // iii: meta.json ist ein FIFO.
        try writeAgent(subagents, "iii", meta: nil, age: 5, now: now)
        XCTAssertEqual(mkfifo(subagents.appendingPathComponent("agent-iii.meta.json").path, 0o600), 0)

        // Unsichere id im Dateinamen: nicht in der Liste.
        try write("{\"agentType\":\"dot\"}", to: subagents.appendingPathComponent("agent-a.b.meta.json"))

        let ids = layout.directory.subagentIDs(slug: slug, sessionId: sid)
        XCTAssertEqual(ids, ["aaa", "bbb", "ccc", "ddd", "eee", "fff", "ggg", "hhh", "iii"])

        var memory = SubagentMemory()
        let started = Date()
        let names = layout.directory.runningSubagents(slug: slug, sessionId: sid, ids: ids, now: now, memory: &memory)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        XCTAssertEqual(names, ["umsetzer", "zweitblick"])
        XCTAssertEqual(memory.finished, ["ccc"])
    }

    func testSubagentCap() throws {
        let layout = try makeSubagents()
        let now = Date()
        for index in 0..<100 {
            let id = String(format: "t%03d", index)
            try writeAgent(layout.subagents, id, meta: "{\"agentType\":\"\(id)\"}", age: 5, now: now)
        }
        let ids = layout.directory.subagentIDs(slug: slug, sessionId: sid)
        var memory = SubagentMemory()
        let names = layout.directory.runningSubagents(slug: slug, sessionId: sid, ids: ids, now: now, memory: &memory)
        XCTAssertEqual(names.count, TranscriptDirectory.maxMetaFiles)
        XCTAssertEqual(names, (0..<32).map { String(format: "t%03d", $0) })
    }

    func testSubagentFolderMustBeRealDirectory() throws {
        let layout = try makeProjects()
        let outside = try makeTempDirectory()
        let now = Date()

        // subagents selbst ist ein Symlink.
        let realSubagents = outside.appendingPathComponent("real-subagents", isDirectory: true)
        try FileManager.default.createDirectory(at: realSubagents, withIntermediateDirectories: true)
        try writeAgent(realSubagents, "aaa", meta: "{\"agentType\":\"x\"}", age: 5, now: now)
        let session1 = layout.folder.appendingPathComponent("s1", isDirectory: true)
        try FileManager.default.createDirectory(at: session1, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: session1.appendingPathComponent("subagents"),
                                                   withDestinationURL: realSubagents)
        XCTAssertNil(layout.directory.subagentsStamp(slug: slug, sessionId: "s1"))
        XCTAssertEqual(layout.directory.subagentIDs(slug: slug, sessionId: "s1"), [])

        // Der Sitzungsordner ist ein Symlink.
        let realSession = outside.appendingPathComponent("real-session", isDirectory: true)
        let inner = realSession.appendingPathComponent("subagents", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try writeAgent(inner, "bbb", meta: "{\"agentType\":\"y\"}", age: 5, now: now)
        try FileManager.default.createSymbolicLink(at: layout.folder.appendingPathComponent("s2"),
                                                   withDestinationURL: realSession)
        XCTAssertNil(layout.directory.subagentsStamp(slug: slug, sessionId: "s2"))
        XCTAssertEqual(layout.directory.subagentIDs(slug: slug, sessionId: "s2"), [])
    }

    func testAllAccessorsRejectUnsafeParts() throws {
        let layout = try makeSubagents()
        let now = Date()
        try write(text(stop: "end_turn"), to: layout.subagents.deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("s1.jsonl"))

        // Ziele, auf die ein ungeprüfter Pfad zeigen würde.
        try FileManager.default.createDirectory(at: layout.subagents.appendingPathComponent("agent-.."),
                                                withIntermediateDirectories: true)
        let evilJSONL = layout.subagents.appendingPathComponent("s1.jsonl")
        try write("{\"type\":\"user\"}\n", to: evilJSONL)
        try setModified(evilJSONL, now.addingTimeInterval(-5))
        try write("{\"agentType\":\"evil\"}", to: layout.subagents.appendingPathComponent("s1.meta.json"))

        let unsafe: [(String, String)] = [("..", "s1"), ("a/b", "s1"), (slug, "../x")]
        for (badSlug, badSession) in unsafe {
            let label = "\(badSlug) / \(badSession)"
            var memory = SubagentMemory()
            XCTAssertNil(layout.directory.stamp(slug: badSlug, sessionId: badSession), label)
            XCTAssertNil(layout.directory.readTail(slug: badSlug, sessionId: badSession), label)
            XCTAssertNil(layout.directory.subagentsStamp(slug: badSlug, sessionId: badSession), label)
            XCTAssertEqual(layout.directory.subagentIDs(slug: badSlug, sessionId: badSession), [], label)
            XCTAssertEqual(layout.directory.runningSubagents(slug: badSlug, sessionId: badSession, ids: ["ok1"],
                                                             now: now, memory: &memory), [], label)
        }

        var memory = SubagentMemory()
        XCTAssertEqual(layout.directory.runningSubagents(slug: slug, sessionId: sid, ids: ["../../s1"],
                                                         now: now, memory: &memory), [])

        // Gegenprobe: eine sichere id wird gefunden.
        try writeAgent(layout.subagents, "ok1", meta: "{\"agentType\":\"umsetzer\"}", age: 5, now: now)
        var fresh = SubagentMemory()
        XCTAssertEqual(layout.directory.runningSubagents(slug: slug, sessionId: sid, ids: ["ok1"],
                                                         now: now, memory: &fresh), ["umsetzer"])
    }

    func testRunningAgentFoundBeyondThousandIDs() throws {
        let layout = try makeSubagents()
        let now = Date()
        for index in 0..<1_100 {
            let id = String(format: "u%04d", index)
            let isNew = index == 1_099
            try writeAgent(layout.subagents, id, meta: "{\"agentType\":\"\(isNew ? "neu" : "old")\"}",
                           age: isNew ? 5 : 300, now: now)
        }
        let ids = layout.directory.subagentIDs(slug: slug, sessionId: sid)
        XCTAssertEqual(ids.count, 1_100)
        XCTAssertEqual(ids.last, "u1099")
        var memory = SubagentMemory()
        XCTAssertEqual(layout.directory.runningSubagents(slug: slug, sessionId: sid, ids: ids, now: now,
                                                         memory: &memory), ["neu"])
    }

    func testSubagentMemory() throws {
        let layout = try makeSubagents()
        let now = Date()
        let b1Meta = layout.subagents.appendingPathComponent("agent-b1.meta.json")
        addTeardownBlock {
            // Rechte zurück, sonst bleibt der Temp-Ordner liegen.
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: b1Meta.path)
        }
        try writeAgent(layout.subagents, "a1", meta: "{\"agentType\":\"x\",\"finished\":true}", age: 5, now: now)
        try writeAgent(layout.subagents, "b1", meta: "{\"agentType\":\"y\"}", age: 5, now: now)
        let ids = ["a1", "b1"]
        var memory = SubagentMemory()

        // ① beendet wird gemerkt, laufend ebenso.
        XCTAssertEqual(layout.directory.runningSubagents(slug: slug, sessionId: sid, ids: ids, now: now,
                                                         memory: &memory), ["y"])
        XCTAssertEqual(memory.finished, ["a1"])
        XCTAssertEqual(memory.metas["b1"]?.name, "y")

        // ② beendete id wird nie wieder gelesen.
        try write("{\"agentType\":\"z\"}", to: layout.subagents.appendingPathComponent("agent-a1.meta.json"))
        XCTAssertEqual(layout.directory.runningSubagents(slug: slug, sessionId: sid, ids: ids, now: now,
                                                         memory: &memory), ["y"])

        // ③ gleicher Stempel: Name aus dem Gedächtnis, die Datei wird nicht geöffnet.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: b1Meta.path)
        XCTAssertEqual(layout.directory.runningSubagents(slug: slug, sessionId: sid, ids: ids, now: now,
                                                         memory: &memory), ["y"])

        // ④ neue Größe: wird neu gelesen.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: b1Meta.path)
        try write("{\"agentType\":\"yy\"}", to: b1Meta)
        XCTAssertEqual(layout.directory.runningSubagents(slug: slug, sessionId: sid, ids: ids, now: now,
                                                         memory: &memory), ["yy"])
    }
}
