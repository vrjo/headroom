import ProcessCore
import SQLite3
import XCTest
@testable import Headroom

final class AntigravitySessionsTests: XCTestCase {
    private let now: TimeInterval = 1_800_000_000
    private let id = "00000000-0000-4000-8000-000000000001"
    private let secondID = "00000000-0000-4000-8000-000000000002"

    private func makeHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    @discardableResult
    private func writeTranscript(home: URL, name: String? = nil, modified: TimeInterval? = nil,
                                 steps: [[String: Any]]) throws -> URL {
        let logs = home.appendingPathComponent(".gemini/antigravity/brain")
            .appendingPathComponent(name ?? id).appendingPathComponent(".system_generated/logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let file = logs.appendingPathComponent("transcript.jsonl")
        var data = Data()
        for step in steps {
            data += try JSONSerialization.data(withJSONObject: step)
            data.append(10)
        }
        try data.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: modified ?? now)],
                                              ofItemAtPath: file.path)
        return file
    }

    private func databaseURL(home: URL, name: String? = nil) throws -> URL {
        let conversations = home.appendingPathComponent(".gemini/antigravity/conversations")
        try FileManager.default.createDirectory(at: conversations, withIntermediateDirectories: true)
        return conversations.appendingPathComponent((name ?? id) + ".db")
    }

    private func sqlBlob(_ data: Data) -> String {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        return "X'\(hex)'"
    }

    private func writeProject(home: URL, name: String? = nil, uri: String) throws {
        let url = try databaseURL(home: home, name: name)
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        let blob = Data([0x05]) + Data(uri.utf8) + Data([0x01, 0x08])
        XCTAssertEqual(sqlite3_exec(database, """
            CREATE TABLE trajectory_metadata_blob (data BLOB);
            INSERT INTO trajectory_metadata_blob VALUES (\(sqlBlob(blob)));
            """, nil, nil, nil), SQLITE_OK)
    }

    private func writeSummaries(home: URL, rows: String) -> URL {
        let url = home.appendingPathComponent(".gemini/antigravity/conversation_summaries.db")
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(database, """
            CREATE TABLE conversation_summaries (
                conversation_id TEXT PRIMARY KEY, title TEXT, parent_conversation_id TEXT,
                nesting_depth INTEGER, workspace_uris TEXT, agent_name TEXT
            );
            INSERT INTO conversation_summaries VALUES \(rows);
            """, nil, nil, nil), SQLITE_OK)
        return url
    }

    private func writeWorker(_ id: UUID, directory: URL, worktree: String, phase: String,
                             location: String, pid: pid_t? = nil, finished: Bool = false, taskID: String? = nil) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var fields: [String: Any] = [
            "version": 1, "run_id": id.uuidString, "worktree": worktree, "phase": phase,
            "provider": "codex", "model": "gpt-6.2-sol", "effort": "medium", "location": location,
            "fallback": false, "started_at": now - 60, "updated_at": now - 1
        ]
        if let pid { fields["worker_pid"] = pid }
        if finished { fields["ended_at"] = now - 10 }
        if let taskID { fields["task_id"] = taskID }
        try JSONSerialization.data(withJSONObject: fields).write(to: directory.appendingPathComponent(id.uuidString + ".json"))
    }

    private func orchestratorStep(server: String = "orchestrator-workers", arguments: Any) -> [String: Any] {
        [
            "type": "PLANNER_RESPONSE", "status": "DONE", "created_at": now - 50,
            "tool_calls": [["name": "call_mcp_tool", "args": ["ServerName": server, "Arguments": arguments]]]
        ]
    }

    private func sampleReport(home: URL) throws -> AgentReport {
        let sampler = AgentSampler(sessions: SessionDirectory(url: home), projectsDirectory: home,
            scan: { _ in [] }, runHome: home.path, localDevice: "Air",
            orchestratorDir: home.appendingPathComponent("live"),
            orchestratorHistoryDir: home.appendingPathComponent("history"), antigravityHome: home,
            antigravityRunning: true, now: { Date(timeIntervalSince1970: self.now) })
        return try XCTUnwrap(sampler.run(keepReport: true).report)
    }

    func testSystemOnlyTranscriptsNeedAConfirmedRootBeforeShowing() throws {
        let home = try makeHome()
        let worktree = "/Users/example/Headroom"
        let system: [String: Any] = [
            "type": "SYSTEM_MESSAGE", "content": "<SYSTEM_MESSAGE>Subagent task</SYSTEM_MESSAGE>", "created_at": now - 60
        ]
        try writeTranscript(home: home, steps: [system, orchestratorStep(arguments: ["task_id": "matched-task"])])
        try writeTranscript(home: home, name: secondID, steps: [
            ["type": "USER_INPUT", "created_at": now - 55]
        ])
        let live = home.appendingPathComponent("live")
        let runID = UUID()
        try writeWorker(runID, directory: live, worktree: worktree, phase: "build", location: "mac",
                        taskID: "matched-task")
        let workers = OrchestratorWorkerSnapshot.read(directory: live, now: now).workers
        var sessions = AntigravitySessions(home: home)
        let rootID = "agy-desktop:" + secondID
        XCTAssertEqual(sessions.sample(now: now, appRunning: true, liveWorkers: workers).map(\.id), [rootID])

        _ = writeSummaries(home: home, rows: "('\(id)', '', NULL, 0, NULL, '')")
        XCTAssertEqual(sessions.sample(now: now, appRunning: true).map(\.id), [rootID])
        let report = try sampleReport(home: home)
        XCTAssertEqual(report.orchestratorChatIDs[runID], "agy-desktop:" + id)
        let matched = try XCTUnwrap(report.chats.first { $0.id == "agy-desktop:" + id })
        XCTAssertEqual(matched.title, "Antigravity")
        XCTAssertTrue(AgentsLayout.isRecentlyActiveChat(matched, at: now))
    }

    func testSampleKeepsHistoryBeyondTheCardVisibilityWindow() throws {
        let home = try makeHome()
        for (chatID, end) in [(id, now - 48 * 60), (secondID, now - 12 * 60)] {
            try writeTranscript(home: home, name: chatID, modified: end, steps: [
                ["type": "USER_INPUT", "content": "Prompt", "created_at": end - 60],
                ["type": "PLANNER_RESPONSE", "status": "DONE", "created_at": end]
            ])
        }
        var sessions = AntigravitySessions(home: home)
        let chats = sessions.sample(now: now, appRunning: true)
        XCTAssertEqual(chats.count, 2)
        XCTAssertTrue(chats.allSatisfy { $0.history?.phases.contains { $0.state == .working } == true })
        XCTAssertEqual(chats.filter { AgentsLayout.isRecentlyActiveChat($0, at: now) }.map(\.id),
                       ["agy-desktop:" + secondID])
    }

    func testSummaryTitleAndWorkspaceFallbackWithWALUpdate() throws {
        let home = try makeHome()
        try writeTranscript(home: home, steps: [
            ["type": "USER_INPUT", "content": "Original prompt", "created_at": now - 60]
        ])
        try writeProject(home: home, uri: "outside-of-project")
        let url = writeSummaries(home: home, rows: """
            ('\(id)', '', NULL, 0,
             '["https://example.com","file:///Users/example/%ZZ","file:///Users/example/Project%20One"]', NULL)
            """)
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(database, "PRAGMA journal_mode = WAL; PRAGMA wal_autocheckpoint = 0;",
                                    nil, nil, nil), SQLITE_OK)
        let databaseContents = try Data(contentsOf: url)
        XCTAssertEqual(sqlite3_exec(database, "UPDATE conversation_summaries SET title = '  Conversation title  ';",
                                    nil, nil, nil), SQLITE_OK)

        var sessions = AntigravitySessions(home: home)
        let initial = try XCTUnwrap(sessions.sample(now: now, appRunning: true).first)
        XCTAssertEqual(initial.title, "Conversation title")
        XCTAssertEqual(initial.project?.path, "/Users/example/Project One")
        XCTAssertEqual(initial.project?.name, "Project One")

        XCTAssertEqual(sqlite3_exec(database, "UPDATE conversation_summaries SET title = '   ';",
                                    nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(try Data(contentsOf: url), databaseContents)
        let updated = try XCTUnwrap(sessions.sample(now: now, appRunning: true).first)
        XCTAssertEqual(updated.title, "Original prompt")
        XCTAssertEqual(updated.project, initial.project)
    }

    func testChildConversationsAttachWorkingPhasesToParent() throws {
        let home = try makeHome()
        let depthOnlyID = "00000000-0000-4000-8000-000000000003"
        let project = "/Users/example/Headroom"
        try writeProject(home: home, uri: "file://" + project)
        try writeTranscript(home: home, steps: [
            ["type": "USER_INPUT", "content": "Parent prompt", "created_at": now - 90]
        ])
        try writeTranscript(home: home, name: secondID, steps: [
            ["type": "PLANNER_RESPONSE", "status": "DONE", "tool_calls": [["name": "example"]],
             "created_at": now - 50, "model": "gemini-4-hydrogen-tiered-high"],
            ["type": "PLANNER_RESPONSE", "status": "DONE", "created_at": now - 20,
             "model": "gemini-4-hydrogen-tiered-high"]
        ])
        try writeTranscript(home: home, name: depthOnlyID, steps: [
            ["type": "GENERIC", "created_at": now - 40]
        ])
        _ = writeSummaries(home: home, rows: """
            ('\(secondID)', '', '\(id)', 1, NULL, 'Research'),
            ('\(depthOnlyID)', '', '', 1, NULL, '')
            """)

        var sessions = AntigravitySessions(home: home)
        let parentID = "agy-desktop:" + id
        let chats = sessions.sample(now: now, appRunning: true, includeHistory: false)
        XCTAssertEqual(chats.map(\.id), [parentID])
        let runs = sessions.childSubagentRuns(for: parentID, now: now)
        XCTAssertEqual(runs, [
            AgentRun(agentID: "agy-subagent:" + secondID, start: now - 50, end: now - 20,
                     running: false, model: ModelAlias.of(display: "Hydrogen"), effort: .high, tool: .agy,
                     segments: [LaneSegment(start: now - 50, end: now - 20, effort: .high, model: "Hydrogen")],
                     modelName: "Hydrogen", workerName: "Research", host: "local")
        ])
        XCTAssertTrue(sessions.childSubagentRuns(for: parentID, now: now + HistoryBuilder.window).isEmpty)

        try writeWorker(UUID(), directory: home.appendingPathComponent("live"), worktree: project,
                        phase: "build", location: "mac")
        let report = try sampleReport(home: home)
        XCTAssertEqual(report.chats.filter { $0.kind == .chat(.agy) }.map(\.id), [parentID])
        let parent = try XCTUnwrap(report.chats.first { $0.id == parentID })
        XCTAssertEqual(Set(parent.history?.lanes.compactMap(\.workerName) ?? []), ["Build", "Research"])
    }

    func testTieredGeminiModelNameAndEffort() {
        let model = "gemini-4-hydrogen-tiered-high"
        XCTAssertEqual(ModelName.display(model), "Hydrogen")
        XCTAssertEqual(ModelName.trailingEffort(model), "high")
        XCTAssertNil(ModelName.display("gemini-4-hydrogen-other-high"))
        XCTAssertNil(ModelName.trailingEffort("gemini-4-hydrogen-tiered-unknown"))
    }

    func testTaskIDsDistinguishChatsInTheSameWorkspace() throws {
        let home = try makeHome()
        let project = "/Users/example/Headroom"
        try writeProject(home: home, uri: "file://" + project)
        try writeProject(home: home, name: secondID, uri: "file://" + project)
        let prompt: [String: Any] = ["type": "USER_INPUT", "created_at": now - 80]
        try writeTranscript(home: home, steps: [prompt, orchestratorStep(arguments: ["task_id": "first-task"])])
        try writeTranscript(home: home, name: secondID,
                            steps: [prompt, orchestratorStep(arguments: ["task_id": "second-task"])])

        let live = home.appendingPathComponent("live")
        let build = UUID()
        let review = UUID()
        try writeWorker(build, directory: live, worktree: project, phase: "build", location: "mac", taskID: "first-task")
        try writeWorker(review, directory: live, worktree: project, phase: "review", location: "mac", taskID: "second-task")

        let report = try sampleReport(home: home)
        let first = try XCTUnwrap(report.chats.first { $0.id == "agy-desktop:" + id })
        let second = try XCTUnwrap(report.chats.first { $0.id == "agy-desktop:" + secondID })
        XCTAssertEqual(report.orchestratorChatIDs, [build: first.id, review: second.id])
        XCTAssertEqual(first.history?.lanes.compactMap(\.workerName), ["Build"])
        XCTAssertEqual(second.history?.lanes.compactMap(\.workerName), ["Review"])
    }

    func testQuotedServerAndJSONArgumentsIdentifyChatOutsideProject() throws {
        let home = try makeHome()
        let project = "/Users/example/Headroom"
        let worktree = home.appendingPathComponent("worktree").path
        let taskWorktree = home.appendingPathComponent("task-worktree").path
        try writeProject(home: home, uri: "file://" + project)
        try writeProject(home: home, name: secondID, uri: "outside-of-project")
        let prompt: [String: Any] = ["type": "USER_INPUT", "created_at": now - 80]
        try writeTranscript(home: home, steps: [prompt])
        let arguments = try JSONSerialization.data(withJSONObject: ["task_id": "outside-task", "cwd": worktree + "/."])
        try writeTranscript(home: home, name: secondID, steps: [
            prompt,
            orchestratorStep(server: "\"orchestrator-workers\"", arguments: String(decoding: arguments, as: UTF8.self))
        ])

        let live = home.appendingPathComponent("live")
        let build = UUID()
        let gate = UUID()
        try writeWorker(build, directory: live, worktree: taskWorktree, phase: "build", location: "mac", taskID: "outside-task")
        try writeWorker(gate, directory: live, worktree: worktree, phase: "gate", location: "mac")

        let report = try sampleReport(home: home)
        let outside = try XCTUnwrap(report.chats.first { $0.id == "agy-desktop:" + secondID })
        XCTAssertNil(outside.project)
        XCTAssertEqual(report.orchestratorChatIDs, [build: outside.id, gate: outside.id])
        XCTAssertEqual(Set(outside.history?.lanes.compactMap(\.workerName) ?? []), ["Build", "Gate"])
    }

    func testSharedWorkspaceUsesWorkingPhaseOverlapBeforeLastEventDistance() throws {
        let home = try makeHome()
        let project = "/Users/example/Headroom"
        try writeProject(home: home, uri: "file://" + project)
        try writeProject(home: home, name: secondID, uri: "file://" + project)
        try writeTranscript(home: home, steps: [
            ["type": "USER_INPUT", "created_at": now - 180],
            ["type": "PLANNER_RESPONSE", "status": "DONE", "created_at": now - 91]
        ])
        try writeTranscript(home: home, name: secondID, steps: [
            ["type": "USER_INPUT", "created_at": now - 80],
            ["type": "PLANNER_RESPONSE", "status": "DONE", "created_at": now - 1]
        ])

        let build = UUID()
        try writeWorker(build, directory: home.appendingPathComponent("history"), worktree: project, phase: "build",
                        location: "mac", finished: true)
        let report = try sampleReport(home: home)
        let caller = try XCTUnwrap(report.chats.first { $0.id == "agy-desktop:" + secondID })
        XCTAssertEqual(report.orchestratorChatIDs, [build: caller.id])
        XCTAssertEqual(caller.history?.lanes.compactMap(\.workerName), ["Build"])
    }

    func testWALOnlyUpdatesInvalidateProjectCacheAndBoundProtobufURI() throws {
        let home = try makeHome()
        try writeTranscript(home: home, steps: [["type": "USER_INPUT", "created_at": now - 60]])
        try writeProject(home: home, uri: "outside-of-project")
        let url = try databaseURL(home: home)
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(database, "PRAGMA journal_mode = WAL; PRAGMA wal_autocheckpoint = 0;",
                                    nil, nil, nil), SQLITE_OK)

        var sessions = AntigravitySessions(home: home)
        let initialChat = try XCTUnwrap(sessions.sample(now: now, appRunning: true).first)
        XCTAssertNil(initialChat.project)
        let databaseContents = try Data(contentsOf: url)
        let modificationDate = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate

        for name in ["Headroom%20One", String(repeating: "x", count: 130)] {
            let uri = Data(("file:///Users/example/" + name).utf8)
            var blob = Data([0x0a])
            if uri.count >= 128 {
                blob.append(UInt8(uri.count & 0x7f) | 0x80)
                blob.append(UInt8(uri.count >> 7))
            } else {
                blob.append(UInt8(uri.count))
            }
            blob += uri
            blob.append(0x7a)
            XCTAssertEqual(sqlite3_exec(database, "UPDATE trajectory_metadata_blob SET data = \(sqlBlob(blob));",
                                        nil, nil, nil), SQLITE_OK)
            XCTAssertEqual(try Data(contentsOf: url), databaseContents)
            XCTAssertEqual(try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                           modificationDate)
            let decodedName = try XCTUnwrap(name.removingPercentEncoding)
            XCTAssertEqual(sessions.sample(now: now, appRunning: true).first?.project?.path,
                           "/Users/example/" + decodedName)
        }
    }

    func testTransientDatabaseLockDoesNotCacheMissingProject() throws {
        let home = try makeHome()
        try writeProject(home: home, uri: "file:///Users/example/Headroom")
        try writeTranscript(home: home, steps: [["type": "USER_INPUT", "created_at": now - 60]])
        let url = try databaseURL(home: home)
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(database, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)

        var sessions = AntigravitySessions(home: home)
        let lockedChat = try XCTUnwrap(sessions.sample(now: now, appRunning: true).first)
        XCTAssertNil(lockedChat.project)
        XCTAssertEqual(sqlite3_exec(database, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sessions.sample(now: now, appRunning: true).first?.project?.path, "/Users/example/Headroom")
    }

    func testUsesBoundedTranscriptAndReadOnlyProjectMetadata() throws {
        let home = try makeHome()
        try writeProject(home: home, uri: "file:///Users/example/Project%20One")
        let end = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: now - 5))
        let steps: [[String: Any]] = [
            ["type": "USER_INPUT", "created_at": now - 60,
             "content": "<USER_REQUEST>Inspect Project One</USER_REQUEST><ADDITIONAL_METADATA>\nignore me\n</ADDITIONAL_METADATA>"],
            ["type": "SYSTEM", "created_at": now - 50, "content": String(repeating: "x", count: 600_000)],
            ["type": "USER_INPUT", "created_at": now - 40, "content": "Later prompt"],
            ["type": "PLANNER_RESPONSE", "status": "DONE", "created_at": end, "model": "gemini-4-neon-high"]
        ]
        try writeTranscript(home: home, steps: steps)
        try writeTranscript(home: home, name: "not-a-uuid", steps: steps)
        var sessions = AntigravitySessions(home: home)
        XCTAssertTrue(sessions.sample(now: now, appRunning: false).isEmpty)
        let chats = sessions.sample(now: now, appRunning: true)
        XCTAssertEqual(chats.count, 1)
        let chat = try XCTUnwrap(chats.first)
        XCTAssertEqual(chat.id, "agy-desktop:" + id)
        XCTAssertEqual(chat.kind, .chat(.agy))
        XCTAssertEqual(chat.role, .main)
        XCTAssertEqual(chat.project?.path, "/Users/example/Project One")
        XCTAssertEqual(chat.title, "Inspect Project One")
        XCTAssertEqual(chat.model, ModelInfo(model: "Neon", effort: "high"))
        XCTAssertEqual(chat.status, .idle)
        XCTAssertEqual(chat.waitingSince, now - 5)
        XCTAssertEqual(chat.history?.phases.map(\.state), [.working, .waiting])
        XCTAssertNil(sessions.sample(now: now + 300, appRunning: true).first?.waitingSince)
    }

    func testOpenToolCallAndTranscriptChange() throws {
        let home = try makeHome()
        let prompt: [String: Any] = [
            "type": "USER_INPUT", "created_at": now - 20, "content": "Inspect the tool output"
        ]
        var step: [String: Any] = ["type": "PLANNER_RESPONSE", "created_at": now - 9,
                                    "status": "DONE", "tool_calls": [["name": "example"]]]
        try writeTranscript(home: home, steps: [prompt, step])
        var sessions = AntigravitySessions(home: home)
        XCTAssertEqual(sessions.sample(now: now, appRunning: true).first?.status, .busy)
        XCTAssertEqual(sessions.sample(now: now + 600, appRunning: true).first?.status, .idle)
        step["tool_calls"] = []
        try writeTranscript(home: home, modified: now + 1, steps: [prompt, step])
        let chat = try XCTUnwrap(sessions.sample(now: now + 1, appRunning: true).first)
        XCTAssertEqual(chat.title, "Inspect the tool output")
        XCTAssertEqual(chat.status, .idle)
        XCTAssertEqual(chat.waitingSince, now - 9)
    }

    func testTitleOmitsAntigravityMetadataWithOrWithoutRequestWrapper() throws {
        let cases = [
            ("""
            <SYSTEM_MESSAGE>Before the request</SYSTEM_MESSAGE>
            <USER_REQUEST>
            test
            </USER_REQUEST>
            <ADDITIONAL_METADATA>Ignore this metadata</ADDITIONAL_METADATA>
            <USER_SETTINGS_CHANGE>The user changed
            a setting</USER_SETTINGS_CHANGE>
            """, "test"),
            ("""
            <USER_SETTINGS_CHANGE>Ignore this change</USER_SETTINGS_CHANGE>
            Inspect the dashboard
            <SYSTEM_MESSAGE>Ignore this
            message</SYSTEM_MESSAGE>
            <ADDITIONAL_METADATA>Ignore this metadata</ADDITIONAL_METADATA>
            """, "Inspect the dashboard"),
            ("<USER_REQUEST>Retry the task<SYSTEM_MESSAGE>Ignore this</SYSTEM_MESSAGE>", "Retry the task"),
            ("<USER_SETTINGS_CHANGE>Only metadata</USER_SETTINGS_CHANGE>", "Antigravity")
        ]

        let home = try makeHome()
        var sessions = AntigravitySessions(home: home)
        for (index, (raw, expected)) in cases.enumerated() {
            let timestamp = now + Double(index)
            try writeTranscript(home: home, modified: timestamp,
                                steps: [["type": "USER_INPUT", "content": raw, "created_at": timestamp]])
            XCTAssertEqual(sessions.sample(now: timestamp, appRunning: true).first?.title, expected)
        }
    }

    func testTemporaryWorkersRequireExactMatchAndPeerWorkerPreservesWaiting() throws {
        let home = try makeHome()
        let project = home.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try writeProject(home: home, uri: project.absoluteString)
        try writeTranscript(home: home, steps: [
            ["type": "USER_INPUT", "content": "Inspect the dashboard", "created_at": now - 60],
            ["type": "PLANNER_RESPONSE", "status": "DONE", "created_at": now - 5]
        ])

        let live = home.appendingPathComponent("live")
        let history = home.appendingPathComponent("history")
        var standalone: Set<UUID> = []
        for prefix in ["/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/"] {
            let path = prefix + UUID().uuidString
            let workerID = UUID()
            standalone.insert(workerID)
            try writeWorker(workerID, directory: live, worktree: path, phase: "gate", location: "mac")
            try writeWorker(UUID(), directory: history, worktree: path, phase: "gate", location: "mac", finished: true)
        }
        let scout = UUID()
        try writeWorker(scout, directory: live, worktree: project.path, phase: "scout", location: "mbp")

        let sampler = AgentSampler(sessions: SessionDirectory(url: home), projectsDirectory: home,
            scan: { _ in [] }, runHome: home.path, localDevice: "Air", orchestratorDir: live,
            orchestratorHistoryDir: history, antigravityRunning: true, now: { Date(timeIntervalSince1970: self.now) })
        let result = sampler.run(keepReport: true)
        let report = try XCTUnwrap(result.report)
        let chat = try XCTUnwrap(report.chats.first { $0.kind == .chat(.agy) })
        XCTAssertEqual(Set(report.orchestratorWorkers.map(\.id)), standalone.union([scout]))
        XCTAssertEqual(report.orchestratorChatIDs, [scout: chat.id])
        XCTAssertEqual(chat.subagents.map(\.id), [scout.uuidString])
        XCTAssertTrue(chat.pastAgents.isEmpty)
        XCTAssertEqual(chat.history?.lanes.compactMap(\.workerName), ["Scout"])
        XCTAssertEqual(chat.runningAgents, 1)
        XCTAssertEqual(chat.status, .idle)
        XCTAssertEqual(chat.activity, .waitingForUser)
        XCTAssertEqual(chat.waitingSince, now - 5)
        XCTAssertEqual(result.summary.localWork, standalone.count)
        XCTAssertEqual(result.summary.peerWork, 1)
    }

    func testWorkersKeepMatchingOldChatVisibleAndExcludeLocalProcessTree() throws {
        let home = try makeHome()
        let project = "/Users/example/Headroom"
        try writeProject(home: home, uri: "file://" + project)
        try writeTranscript(home: home, modified: now - HistoryBuilder.window - 1,
                            steps: [["type": "USER_INPUT", "content": "Original task", "created_at": now - 4000]])
        let live = home.appendingPathComponent("live")
        let history = home.appendingPathComponent("history")
        let scout = UUID()
        let build = UUID()
        let review = UUID()

        try writeWorker(build, directory: live, worktree: project, phase: "build", location: "mac", pid: 100)
        try writeWorker(scout, directory: live, worktree: project, phase: "scout", location: "mbp", pid: 200)
        try writeWorker(review, directory: history, worktree: project, phase: "review", location: "mbp",
                        pid: 200, finished: true)

        func process(_ pid: pid_t, _ parent: pid_t, _ name: String) -> ProcessSnapshot {
            ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: 1),
                ppid: parent, uid: getuid(), name: name, path: "/usr/local/bin/" + name,
                cwd: project, footprint: 100, cpuPercent: 1)
        }

        let sampler = AgentSampler(sessions: SessionDirectory(url: home), projectsDirectory: home,
            resolver: ProjectResolver(fileExists: { _ in false }),
            scan: { _ in [process(100, 1, "worker"), process(101, 100, "codex"), process(200, 1, "codex")] },
            launchEnvironment: { _ in nil }, openFiles: { _ in [] }, runHome: home.path, localDevice: "Air",
            orchestratorDir: live, orchestratorHistoryDir: history, antigravityHome: home, antigravityRunning: false,
            now: { Date(timeIntervalSince1970: self.now) })
        let result = sampler.run(keepReport: true)
        let report = try XCTUnwrap(result.report)
        let chat = try XCTUnwrap(report.chats.first { $0.kind == .chat(.agy) })
        XCTAssertFalse(report.chats.contains { $0.memberPIDs.contains(101) })
        XCTAssertTrue(report.chats.contains { $0.memberPIDs.contains(200) })
        XCTAssertEqual(chat.status, .busy)
        XCTAssertEqual(chat.runningAgents, 2)
        XCTAssertEqual(Set(chat.subagents.compactMap(\.host)), ["Air", "Pro"])
        XCTAssertEqual(chat.pastAgents.first?.workerRole, "Review")
        XCTAssertEqual(Set(chat.history?.lanes.compactMap(\.workerName) ?? []), ["Scout", "Build", "Review"])
        XCTAssertEqual(report.orchestratorChatIDs, [scout: chat.id, build: chat.id, review: chat.id])
        XCTAssertTrue(AgentsLayout.isRecentlyActiveChat(chat, at: now))
        XCTAssertEqual(result.summary.localWork, 3)
        XCTAssertEqual(result.summary.peerWork, 1)
        XCTAssertEqual(sampler.run(keepReport: false).summary.peerWork, 1)
    }
}
