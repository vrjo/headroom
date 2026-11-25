import XCTest
import ProcessCore
@testable import Headroom

/// M-A1e K1a: Sollwerte für Agent-Leser (Typ, Beschreibung, Modell) und die Zählung im Sampler (E20–E23).
/// Alles synthetisch: Sitzungsdateien, Transkripte und meta.json entstehen im Temp-Ordner, nie unter ~/.claude.
final class AgentSubagentTests: XCTestCase {
    private let slug = "-Users-test-Shooter"
    private let sid = "s-001"
    private let procStart = "Sat Nov 14 20:49:20 2026"
    private var start: Int64 { SessionFile.procStartSeconds(procStart)! * 1_000_000 }

    // MARK: Hilfen

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentSubagentTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func line(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    private func prompt() -> String {
        line(["type": "user", "message": ["role": "user", "content": "synthetic"]])
    }

    private func assistant(_ model: String, effort: String? = nil) -> String {
        let content: [[String: Any]] = [["type": "text", "text": "synthetic"]]
        let message: [String: Any] = ["model": model, "role": "assistant", "stop_reason": "tool_use", "content": content]
        var object: [String: Any] = ["type": "assistant", "message": message]
        if let effort { object["effort"] = effort }
        return line(object)
    }

    private func setModified(_ url: URL, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    /// Schreibt agent-<id>.meta.json (wenn meta gesetzt) und agent-<id>.jsonl (wenn age gesetzt, mtime = now − age).
    private func writeAgent(_ subagents: URL, _ id: String, age: TimeInterval?, meta: [String: Any]?,
                            now: Date = Date(), content: String = "{\"type\":\"user\"}\n") throws {
        if let meta {
            let data = try JSONSerialization.data(withJSONObject: meta)
            try data.write(to: subagents.appendingPathComponent("agent-\(id).meta.json"))
        }
        if let age {
            let jsonl = subagents.appendingPathComponent("agent-\(id).jsonl")
            try Data(content.utf8).write(to: jsonl)
            try setModified(jsonl, now.addingTimeInterval(-age))
        }
    }

    /// Nur der Leser: projects/<slug>/<sid>/subagents/ im Temp-Ordner.
    private func makeReader() throws -> (subagents: URL, directory: TranscriptDirectory) {
        let projects = try makeTempDirectory()
        let subagents = projects.appendingPathComponent("\(slug)/\(sid)/subagents", isDirectory: true)
        try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
        return (subagents, TranscriptDirectory(url: projects))
    }

    private func scan(_ reader: (subagents: URL, directory: TranscriptDirectory), skip: Set<String> = [],
                      now: Date = Date()) -> SubagentScan {
        let ids = reader.directory.subagentIDs(slug: slug, sessionId: sid)
        var memory = SubagentMemory()
        return reader.directory.scanSubagents(slug: slug, sessionId: sid, ids: ids, skip: skip, now: now,
                                              memory: &memory)
    }

    private func process(pid: pid_t, ppid: pid_t, name: String, path: String) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: start),
            ppid: ppid, uid: getuid(), name: name, path: path,
            cwd: nil, footprint: 10 * 1_048_576, cpuPercent: 1
        )
    }

    /// Eine Claude-Wurzel (pid 7000) mit Sitzungsdatei, deren cwd auf den Slug "-Users-test-Shooter" führt.
    private struct Setup {
        let projects: URL
        let sampler: AgentSampler
        let transcript: URL
        let subagents: URL
    }

    private func makeSetup(status: String, lines: [String]? = nil) throws -> Setup {
        let sessions = try makeTempDirectory()
        let projects = try makeTempDirectory()
        let runHome = try makeTempDirectory()
        let root = process(pid: 7000, ppid: 1, name: "claude", path: "/usr/local/bin/claude")
        let json = "{\"pid\":7000,\"procStart\":\"\(procStart)\",\"status\":\"\(status)\",\"name\":\"Chat A\",\"sessionId\":\"\(sid)\"}"
        try json.write(to: sessions.appendingPathComponent("7000.json"), atomically: true, encoding: .utf8)
        let folder = projects.appendingPathComponent(slug, isDirectory: true)
        let subagents = folder.appendingPathComponent("\(sid)/subagents", isDirectory: true)
        try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
        let transcript = folder.appendingPathComponent("\(sid).jsonl")
        try Data((lines ?? [prompt()]).joined().utf8).write(to: transcript)
        let sampler = AgentSampler(
            sessions: SessionDirectory(url: sessions),
            projectsDirectory: projects,
            resolver: ProjectResolver(uid: 501, fileExists: { _ in false }),
            scan: { _ in [root] },
            currentDirectory: { $0 == 7000 ? "/Users/test/Shooter" : nil },
            runHome: runHome.path
        )
        return Setup(projects: projects, sampler: sampler, transcript: transcript, subagents: subagents)
    }

    private func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func chat(_ setup: Setup, expanded: Set<String> = [], file: StaticString = #filePath,
                      line: UInt = #line) throws -> AgentChat {
        let report = setup.sampler.run(keepReport: true, expanded: expanded).report
        return try XCTUnwrap(report?.chats.first, file: file, line: line)
    }

    // MARK: Leser

    func testScanReadsTypeDescriptionModel() throws {
        let reader = try makeReader()
        try writeAgent(reader.subagents, "a1", age: 10, meta: [
            "agentType": "umsetzer", "description": "synthetic task", "model": "sonnet", "effort": "high"
        ])
        XCTAssertEqual(scan(reader).running, [
            SubagentInfo(id: "a1", type: "umsetzer", description: "synthetic task",
                         model: ModelInfo(model: "Sonnet", effort: "high"))
        ])
    }

    func testScanMetaWithoutModel() throws {
        let reader = try makeReader()
        try writeAgent(reader.subagents, "a1", age: 10, meta: ["agentType": "umsetzer"])
        let running = scan(reader).running
        XCTAssertEqual(running.map(\.id), ["a1"])
        XCTAssertNil(running.first?.model)
    }

    func testScanFinishedNotRunning() throws {
        let reader = try makeReader()
        try writeAgent(reader.subagents, "a1", age: 5, meta: ["agentType": "x", "finished": true])
        try writeAgent(reader.subagents, "b2", age: 5, meta: ["agentType": "y", "finished": false])
        let ids = reader.directory.subagentIDs(slug: slug, sessionId: sid)
        var memory = SubagentMemory()
        let result = reader.directory.scanSubagents(slug: slug, sessionId: sid, ids: ids, skip: [], now: Date(),
                                                    memory: &memory)
        XCTAssertEqual(result.running.map(\.id), ["b2"])
        XCTAssertEqual(memory.finished, ["a1"])
    }

    func testWindow299And301() throws {
        let reader = try makeReader()
        try writeAgent(reader.subagents, "r299", age: 299, meta: ["agentType": "x"])
        try writeAgent(reader.subagents, "r301", age: 301, meta: ["agentType": "x"])
        let result = scan(reader)
        XCTAssertEqual(result.running.map(\.id), ["r299"])
        XCTAssertEqual(result.expired, ["r301"])
    }

    func testSkipCostsNoLstat() throws {
        let reader = try makeReader()
        for id in ["a1", "a2", "a3"] {
            try writeAgent(reader.subagents, id, age: 5, meta: ["agentType": "x"])
        }
        XCTAssertEqual(scan(reader).lstats, 3)
        let skipped = scan(reader, skip: ["a2", "a3"])
        XCTAssertEqual(skipped.lstats, 1)
        XCTAssertEqual(skipped.running.map(\.id), ["a1"])
    }

    func testHundredAgentsCapThirtyTwo() throws {
        let reader = try makeReader()
        for index in 0..<100 {
            try writeAgent(reader.subagents, String(format: "t%03d", index), age: 5, meta: ["agentType": "x"])
        }
        let result = scan(reader)
        XCTAssertEqual(result.metaReads, TranscriptDirectory.maxMetaFiles)
        XCTAssertEqual(result.running.count, 32)
    }

    func testAgentTailModel() throws {
        let reader = try makeReader()
        try writeAgent(reader.subagents, "a1", age: 5, meta: ["agentType": "x"],
                       content: prompt() + assistant("claude-opus-5-5", effort: "medium"))
        XCTAssertNotNil(reader.directory.agentStamp(slug: slug, sessionId: sid, id: "a1"))
        let tail = try XCTUnwrap(reader.directory.agentTail(slug: slug, sessionId: sid, id: "a1"))
        XCTAssertEqual(AgentActivityRules.model(tail: tail.data, fromFileStart: tail.fromFileStart),
                       ModelInfo(model: "Opus 5.5", effort: "medium"))
    }

    /// Echtes Agent-Zeilenformat: alle Zeilen tragen isSidechain:true, effort steht auf oberster Ebene.
    func testAgentTailRealSidechainFormat() throws {
        let reader = try makeReader()
        let user = line(["type": "user", "isSidechain": true, "message": ["role": "user", "content": "synthetic"]])
        let message: [String: Any] = ["model": "claude-sonnet-5-5", "role": "assistant",
                                      "content": [["type": "text", "text": "synthetic"]]]
        let reply = line(["type": "assistant", "isSidechain": true, "effort": "high", "message": message])
        try writeAgent(reader.subagents, "a1", age: 5, meta: ["agentType": "x"], content: user + reply)
        let tail = try XCTUnwrap(reader.directory.agentTail(slug: slug, sessionId: sid, id: "a1"))
        XCTAssertEqual(AgentActivityRules.model(tail: tail.data, fromFileStart: tail.fromFileStart, sidechain: true),
                       ModelInfo(model: "Sonnet 5.5", effort: "high"))
        XCTAssertNil(AgentActivityRules.model(tail: tail.data, fromFileStart: tail.fromFileStart, sidechain: false))
    }

    func testAgentTailUnsafe() throws {
        let reader = try makeReader()
        let outside = try makeTempDirectory()
        let now = Date()
        try writeAgent(reader.subagents, "ok1", age: 5, meta: nil, now: now)

        // Symlink: agent-sym.jsonl zeigt auf eine gültige Datei außerhalb.
        let target = outside.appendingPathComponent("target.jsonl")
        try Data("{\"type\":\"user\"}\n".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: reader.subagents.appendingPathComponent("agent-sym.jsonl"),
                                                   withDestinationURL: target)
        // Ordner statt Datei.
        try FileManager.default.createDirectory(at: reader.subagents.appendingPathComponent("agent-dir.jsonl"),
                                                withIntermediateDirectories: true)

        for bad in ["../x", "a/b", String(repeating: "a", count: 65), "sym", "dir"] {
            XCTAssertNil(reader.directory.agentTail(slug: slug, sessionId: sid, id: bad), "Tail: \(bad)")
            XCTAssertNil(reader.directory.agentStamp(slug: slug, sessionId: sid, id: bad), "Stamp: \(bad)")
        }
        // Gegenprobe: die sichere, reguläre id wird gelesen.
        XCTAssertNotNil(reader.directory.agentTail(slug: slug, sessionId: sid, id: "ok1"))
        XCTAssertNotNil(reader.directory.agentStamp(slug: slug, sessionId: sid, id: "ok1"))
    }

    func testDescriptionControlAnd500() throws {
        let reader = try makeReader()
        try writeAgent(reader.subagents, "a1", age: 5, meta: ["agentType": "x", "description": "ab\u{7}cd"])
        try writeAgent(reader.subagents, "b2", age: 5,
                       meta: ["agentType": "x", "description": String(repeating: "x", count: 500)])
        let running = scan(reader).running
        XCTAssertEqual(running.map(\.description), ["abcd", String(repeating: "x", count: 40)])
    }

    // MARK: Sampler

    func testIdleChatCountsAgents() throws {
        let setup = try makeSetup(status: "idle")
        try writeAgent(setup.subagents, "a1", age: 5, meta: ["agentType": "umsetzer"])
        XCTAssertEqual(try chat(setup).runningAgents, 1)
    }

    func testClosedCountsWithoutTranscripts() throws {
        let setup = try makeSetup(status: "busy")
        try writeAgent(setup.subagents, "a1", age: 5, meta: ["agentType": "umsetzer"])
        try writeAgent(setup.subagents, "b2", age: 5, meta: ["agentType": "zweitblick"])
        let result = setup.sampler.run(keepReport: false)
        XCTAssertNil(result.report)
        XCTAssertEqual(result.summary.subagentCount, 2)
        XCTAssertEqual(setup.sampler.transcriptReads, 0)
        XCTAssertEqual(setup.sampler.agentTailReads, 0)
        XCTAssertEqual(setup.sampler.transcriptAccesses, 0)
    }

    func testClosedHundredOldIDsOneAccess() throws {
        let setup = try makeSetup(status: "busy")
        for index in 0..<100 {
            try writeAgent(setup.subagents, String(format: "t%03d", index), age: 400, meta: ["agentType": "x"])
        }
        _ = setup.sampler.run(keepReport: false)
        let before = setup.sampler.subagentAccesses
        _ = setup.sampler.run(keepReport: false)
        XCTAssertEqual(setup.sampler.subagentAccesses - before, 1)
    }

    func testCountCacheSurvivesDropTranscripts() throws {
        let setup = try makeSetup(status: "busy")
        for index in 0..<100 {
            try writeAgent(setup.subagents, String(format: "t%03d", index), age: 400, meta: ["agentType": "x"])
        }
        _ = setup.sampler.run(keepReport: false)
        setup.sampler.dropTranscripts()
        let before = setup.sampler.subagentAccesses
        _ = setup.sampler.run(keepReport: false)
        XCTAssertEqual(setup.sampler.subagentAccesses - before, 1)
    }

    func testCompletedClaudeAgentCanExpandIdleParentOnReopen() throws {
        let setup = try makeSetup(status: "idle")
        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let workAt = now.addingTimeInterval(-600)
        let timestamp = ISO8601DateFormatter().string(from: workAt)
        try writeAgent(setup.subagents, "done", age: 600, meta: ["agentType": "worker", "status": "completed"],
                       now: now, content: line(["type": "assistant", "timestamp": timestamp, "isSidechain": true,
                                                "message": ["model": "claude-sonnet-4-6", "stop_reason": "end_turn"]]))
        _ = setup.sampler.run(keepReport: false)
        let report = try XCTUnwrap(setup.sampler.run(keepReport: true).report)
        let parent = try XCTUnwrap(report.chats.first)
        XCTAssertEqual(parent.runningAgents, 0)
        XCTAssertNil(parent.history)
        XCTAssertEqual(report.lastWorkByChat[parent.id], workAt.timeIntervalSince1970)
        XCTAssertEqual(AgentsLayout.keepExpanded(current: [], chats: [parent], groups: [parent.id: .idle],
            collapsed: [:], now: now, keepExpanded: false, lastWorkByChat: report.lastWorkByChat).expanded, [parent.id])
        setup.sampler.dropTranscripts()
        XCTAssertEqual(setup.sampler.run(keepReport: true).report?.lastWorkByChat[parent.id], workAt.timeIntervalSince1970)

        let oldWork = ISO8601DateFormatter().string(from: now.addingTimeInterval(-1_000))
        try writeAgent(setup.subagents, "done", age: 0, meta: nil, now: now,
                       content: line(["type": "assistant", "timestamp": oldWork]))
        XCTAssertNil(setup.sampler.run(keepReport: true).report?.lastWorkByChat[parent.id])
    }

    func testExpiredAgentReturnsAfterMetaStampChange() throws {
        let setup = try makeSetup(status: "busy")
        try writeAgent(setup.subagents, "a1", age: 400, meta: ["agentType": "umsetzer"])
        XCTAssertEqual(try chat(setup).runningAgents, 0)
        // Der Agent arbeitet weiter: jsonl wird frisch, meta.json bekommt einen neuen Stempel (andere Größe).
        try writeAgent(setup.subagents, "a1", age: 5, meta: ["agentType": "umsetzer", "description": "weiter"])
        XCTAssertEqual(try chat(setup).runningAgents, 1)
    }

    func testAgentModelOnlyForExpanded() throws {
        let setup = try makeSetup(status: "busy")
        try writeAgent(setup.subagents, "a1", age: 5, meta: ["agentType": "umsetzer"],
                       content: prompt() + assistant("claude-opus-5-5", effort: "high"))
        let closed = try chat(setup, expanded: [])
        XCTAssertEqual(closed.subagents.count, 1)
        XCTAssertNil(closed.subagents.first?.model)
        XCTAssertEqual(setup.sampler.agentTailReads, 0)

        let open = try chat(setup, expanded: [closed.id])
        XCTAssertEqual(open.subagents.first?.model?.model, "Opus 5.5")
        XCTAssertEqual(setup.sampler.agentTailReads, 1)

        _ = try chat(setup, expanded: [closed.id])
        XCTAssertEqual(setup.sampler.agentTailReads, 1)
    }

    func testMetaModelWins() throws {
        let setup = try makeSetup(status: "busy")
        try writeAgent(setup.subagents, "a1", age: 5, meta: ["agentType": "umsetzer", "model": "sonnet", "effort": "high"],
                       content: prompt() + assistant("claude-opus-5-5", effort: "low"))
        let first = try chat(setup)
        let expanded = try chat(setup, expanded: [first.id])
        XCTAssertEqual(expanded.subagents.first?.model, ModelInfo(model: "Sonnet", effort: "high"))
    }

    func testChatModelKeepsLastKnown() throws {
        let setup = try makeSetup(status: "busy", lines: [prompt(), assistant("claude-opus-5-5", effort: "high")])
        XCTAssertEqual(try chat(setup).model, ModelInfo(model: "Opus 5.5", effort: "high"))
        try append(assistant("<synthetic>"), to: setup.transcript)
        XCTAssertEqual(try chat(setup).model, ModelInfo(model: "Opus 5.5", effort: "high"))
    }

    func testSummaryCounts() throws {
        let setup = try makeSetup(status: "busy")
        try writeAgent(setup.subagents, "a1", age: 5, meta: ["agentType": "umsetzer"])
        try writeAgent(setup.subagents, "b2", age: 5, meta: ["agentType": "zweitblick"])
        let summary = setup.sampler.run(keepReport: true).summary
        XCTAssertEqual(summary.busyCount, 1)
        XCTAssertEqual(summary.subagentCount, 2)
    }
}
