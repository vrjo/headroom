import XCTest
import SQLite3
@testable import Headroom

final class DesktopSessionsTests: XCTestCase {
    func testInteractiveHeaderUsesUpdatedIndexWhileHistoryKeepsTurnEffort() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let directory = home.appendingPathComponent(".codex/sessions")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID().uuidString
        let rollout = directory.appendingPathComponent("rollout-\(id).jsonl")
        let highTurn = """
            {"timestamp":"2026-11-19T10:00:00Z","type":"event_msg","payload":{"type":"task_started"}}
            {"timestamp":"2026-11-19T10:00:01Z","type":"turn_context","payload":{"model":"gpt-6.2-sol","effort":"high"}}

            """
        try Data(highTurn.utf8).write(to: rollout)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(home.appendingPathComponent(".codex/state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE threads(id, name, title, model, reasoning_effort, cwd, archived, originator, source, thread_source, updated_at, rollout_path, agent_nickname);
            CREATE TABLE thread_spawn_edges(parent_thread_id,child_thread_id,status);
            INSERT INTO threads VALUES ('\(id)','Cloud Chat','','gpt-6.2-sol','high','/test',0,'Codex Desktop','vscode','user',0,'\(rollout.path)',NULL);
            """, nil, nil, nil), SQLITE_OK)
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-19T10:00:00Z")).timeIntervalSince1970
        var sessions = DesktopSessions()
        func sample(at offset: TimeInterval) throws -> AgentChat {
            try XCTUnwrap(sessions.sample(paths: [rollout.path], home: home.path, now: start + offset).chats.first)
        }
        XCTAssertEqual(try sample(at: 15).model, ModelInfo(model: "Sol", effort: "high"))
        for invalid in ["", "unknown"] {
            XCTAssertEqual(sqlite3_exec(db, "UPDATE threads SET reasoning_effort = '\(invalid)'", nil, nil, nil), SQLITE_OK)
            XCTAssertEqual(try sample(at: 30).model, ModelInfo(model: "Sol", effort: "high"))
        }
        XCTAssertEqual(sqlite3_exec(db, "UPDATE threads SET reasoning_effort = 'medium'", nil, nil, nil), SQLITE_OK)
        let working = try sample(at: 45)
        XCTAssertEqual(working.activity, .working)
        XCTAssertEqual(working.model, ModelInfo(model: "Sol", effort: "medium"))
        XCTAssertEqual(working.history?.lastEffort, .high)
        XCTAssertEqual(working.history?.lastEndedTurn, false)
        XCTAssertEqual(working.history?.phases.first?.effort, .high)

        let handle = try FileHandle(forWritingTo: rollout)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("""
            {"timestamp":"2026-11-19T10:00:50Z","type":"event_msg","payload":{"type":"task_complete"}}

            """.utf8))
        let waiting = try sample(at: 55)
        XCTAssertEqual(waiting.activity, .waitingForUser)
        XCTAssertEqual(waiting.model?.effort, "medium")
        XCTAssertEqual(waiting.history?.lastEffort, .high)
        XCTAssertEqual(waiting.history?.lastEndedTurn, true)

        try handle.write(contentsOf: Data("""
            {"timestamp":"2026-11-19T10:01:00Z","type":"event_msg","payload":{"type":"task_started"}}
            {"timestamp":"2026-11-19T10:01:01Z","type":"turn_context","payload":{"model":"gpt-6.2-sol","effort":"medium"}}

            """.utf8))
        let next = try sample(at: 75)
        XCTAssertEqual(next.model, ModelInfo(model: "Sol", effort: "medium"))
        XCTAssertEqual(next.history?.lastEffort, .medium)
        XCTAssertEqual(next.history?.phases.filter { $0.state == .working }.map(\.effort), [.high, .medium])
        XCTAssertEqual(next.history?.modelSwitches, [])
    }

    func testExternalWorkersUseOnlyTheirExactIndexedParent() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let codex = home.appendingPathComponent(".codex")
        let rollouts = codex.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: rollouts, withIntermediateDirectories: true)
        let main = UUID().uuidString
        let previous = UUID().uuidString
        let test = UUID().uuidString
        let unrelated = UUID().uuidString
        let unknown = UUID().uuidString
        let now: TimeInterval = 1_794_000_000
        let mainPath = rollouts.appendingPathComponent("rollout-" + main + ".jsonl")
        let previousPath = rollouts.appendingPathComponent("rollout-" + previous + ".jsonl")
        let testPath = rollouts.appendingPathComponent("rollout-" + test + ".jsonl")
        let unrelatedPath = rollouts.appendingPathComponent("rollout-" + unrelated + ".jsonl")
        let timestamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: now - 5))
        let openTurn = """
            {"timestamp":"\(timestamp)","type":"event_msg","payload":{"type":"task_started"}}

            """
        for path in [mainPath, unrelatedPath] { try Data(openTurn.utf8).write(to: path) }
        let execTurn = openTurn + """
            {"timestamp":"\(timestamp)","type":"turn_context","payload":{"model":"gpt-6-sol","effort":"high"}}

            """
        try Data(execTurn.utf8).write(to: testPath)
        let previousStart = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: now - 420))
        let previousEnd = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: now - 360))
        let closedTurn = """
            {"timestamp":"\(previousStart)","type":"event_msg","payload":{"type":"task_started"}}
            {"timestamp":"\(previousEnd)","type":"event_msg","payload":{"type":"task_complete"}}

            """
        try Data(closedTurn.utf8).write(to: previousPath)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(codex.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE threads(id, name, title, model, reasoning_effort, cwd, archived, originator, source, thread_source, updated_at, rollout_path, agent_nickname);
            CREATE TABLE thread_spawn_edges(parent_thread_id,child_thread_id,status);
            INSERT INTO threads VALUES
              ('\(main)','Solo Main 2','','astra','high','/main',0,'Codex Desktop','vscode','agent_created_thread',2,'\(mainPath.path)',NULL),
              ('\(previous)','Solo Main 1','','astra','high','/main',0,'Codex Desktop','vscode','user',1,'\(previousPath.path)',NULL),
              ('\(test)','','','sol','medium','/isolated-test',0,'Codex Desktop','exec','user',0,'\(testPath.path)',NULL),
              ('\(unrelated)','Other exec','','sol','high','/isolated-test',0,'Codex Desktop','exec','user',0,'\(unrelatedPath.path)',NULL);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        // All jobs share the same model type; only the phases differ.
        func job(_ id: String, parent: String, ended: TimeInterval?, phase: SoloTaskPhase) -> SoloActivity.Job {
            SoloActivity.Job(id: id, project: "isolated-test", card: "Example", role: "neon",
                model: "gpt-6-sol", effort: "high", host: "mbp", pid: getpid(),
                parentThread: parent, started: now - 100, ended: ended, phase: phase)
        }
        let active = job("active", parent: test, ended: nil, phase: .review)
        let finished = job("finished", parent: test, ended: now - 50, phase: .image)
        let unproven = job("unproven", parent: unknown, ended: nil, phase: .plan)
        let local = SoloActivity.Job(id: "local", project: "main", card: "@arbeit", role: "sol",
            model: "gpt-6-sol", effort: "medium", host: "mac", pid: getpid(),
            parentThread: main, started: now - 100, ended: nil, phase: .build)
        var sessions = DesktopSessions()
        let sampled = sessions.sample(paths: [mainPath.path, previousPath.path, unrelatedPath.path], home: home.path, now: now,
            soloJobs: [active, finished, unproven, local], localDevice: "Air")
        let thread = try XCTUnwrap(sampled.chats.first { $0.id == "desktop:" + test })
        XCTAssertEqual(Set(sampled.chats.map(\.id)), ["desktop:" + main, "desktop:" + previous, "desktop:" + test])
        let visibleChat = try XCTUnwrap(sampled.chats.first { $0.id == "desktop:" + main })
        XCTAssertEqual(visibleChat.title, "Solo Main 2")
        XCTAssertEqual(visibleChat.role, .main)
        XCTAssertEqual(visibleChat.status, .busy)
        XCTAssertEqual(visibleChat.activity, .working)
        XCTAssertTrue(visibleChat.desktopIsInteractive)
        XCTAssertEqual(visibleChat.desktopURL?.lastPathComponent, main)
        XCTAssertEqual(sampled.lastWorkByChat[visibleChat.id], now - 5)
        XCTAssertEqual(visibleChat.subagents.map(\.id), ["solo:local"])
        XCTAssertEqual(visibleChat.history?.lanes.map(\.agentID), ["solo:local"])
        let predecessor = try XCTUnwrap(sampled.chats.first { $0.id == "desktop:" + previous })
        XCTAssertEqual(predecessor.activity, .idle)
        XCTAssertTrue(predecessor.subagents.isEmpty)
        let resolved = SoloWorker(job: local, parentName: sampled.parentNames[main])
        XCTAssertEqual(resolved.parentContext, "Hauptchat · Solo Main 2")
        XCTAssertEqual(resolved.parentURL?.lastPathComponent, main)
        XCTAssertFalse(thread.desktopIsInteractive)
        XCTAssertEqual(thread.model?.effort, "high")
        XCTAssertEqual(thread.history?.lastEffort, .high)
        XCTAssertEqual(thread.history?.phases.first?.effort, .high)
        XCTAssertEqual(thread.project?.name, "isolated-test")
        XCTAssertEqual(thread.title, "Thread " + String(test.suffix(8)))
        XCTAssertEqual(thread.desktopURL?.lastPathComponent, test)
        XCTAssertEqual(sampled.parentNames, [main: "Solo Main 2", test: thread.title])
        XCTAssertTrue(thread.subagents.isEmpty)
        XCTAssertEqual(thread.pastAgents.map(\.id), ["solo:finished"])
        XCTAssertEqual(Set(thread.history?.lanes.map(\.agentID) ?? []), ["solo:active", "solo:finished"])
        XCTAssertEqual(Set(sampled.separateJobs.map(\.id)), ["active", "unproven"])

        // Badges: the same model type with different phases stays bound to the exact parent chat
        // (local job in the main chat, remote job in the exec thread).
        XCTAssertEqual(visibleChat.soloTaskBadges.map(\.id), ["solo:local"])
        XCTAssertEqual(visibleChat.soloTaskBadges.map(\.phase), [.build])
        XCTAssertEqual(visibleChat.soloTaskBadges.first?.modelInfo.model, "Sol")
        XCTAssertEqual(thread.soloTaskBadges.map(\.id), ["solo:active", "solo:finished"])
        XCTAssertEqual(thread.soloTaskBadges.map(\.phaseLetter), ["R", "B"])
        XCTAssertEqual(thread.soloTaskBadges.first?.modelInfo.model, "Sol")
        // The unproven parent (plan) never yields a badge on another chat.
        XCTAssertTrue(predecessor.soloTaskBadges.isEmpty)
        let badgePhases = sampled.chats.flatMap(\.soloTaskBadges).map(\.phase)
        XCTAssertEqual(badgePhases.count, 3)
        XCTAssertEqual(Set(badgePhases), [.build, .review, .image])

        // Stable order: reversed input yields the same chats and badges.
        var reversedSessions = DesktopSessions()
        let reversed = reversedSessions.sample(paths: [unrelatedPath.path, previousPath.path, mainPath.path], home: home.path, now: now,
            soloJobs: [local, unproven, finished, active], localDevice: "Air")
        XCTAssertEqual(reversed.chats.map(\.id), sampled.chats.map(\.id))
        XCTAssertEqual(reversed.chats.map(\.soloTaskBadges), sampled.chats.map(\.soloTaskBadges))

        var completedBuild = local
        completedBuild.ended = now
        let rested = sessions.sample(paths: [previousPath.path], home: home.path, now: now,
            soloJobs: [completedBuild, finished, unproven], localDevice: "Air")
        let built = try XCTUnwrap(rested.chats.first { $0.id == visibleChat.id })
        let imageChecked = try XCTUnwrap(rested.chats.first { $0.id == thread.id })
        XCTAssertEqual(built.soloTaskBadges.map(\.phaseLetter), ["U"])
        XCTAssertEqual(imageChecked.soloTaskBadges.map(\.phaseLetter), ["B"])
        for chat in [built, imageChecked] {
            XCTAssertEqual(chat.activity, .idle)
            XCTAssertEqual(chat.runningAgents, 0)
            XCTAssertTrue(chat.subagents.isEmpty)
        }
        XCTAssertEqual(rested.separateJobs.map(\.id), ["unproven"])

        func receipt(_ phase: String, in thread: String, parent: String, end: TimeInterval,
                     file: String? = nil) throws {
            let folder = home.appendingPathComponent("Library/Application Support/Headroom/SoloChatPhases")
                .appendingPathComponent(thread.lowercased())
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: [
                "id": phase, "phase": phase, "parentThread": parent.lowercased(), "project": "", "card": "",
                "role": "sol", "model": "gpt-6-sol", "effort": "high", "host": "mac", "pid": getpid(),
                "started": end - 60, "ended": end
            ])
            try data.write(to: folder.appendingPathComponent((file ?? phase) + ".json"))
        }
        let old = now - HistoryBuilder.window - 1
        try receipt("build", in: previous, parent: previous, end: old)
        try receipt("review", in: previous, parent: previous, end: now - 50)
        try receipt("test", in: unrelated, parent: unrelated, end: old)
        try receipt("test", in: previous, parent: unrelated, end: old)
        try receipt("test", in: previous, parent: previous, end: old, file: "image")
        try receipt("plan", in: previous, parent: previous, end: now + 1)
        let oldBuild = job("old-build", parent: previous, ended: old - 1, phase: .build)
        let snapshot = SoloActivity.Snapshot(visibleJobs: [],
            finishedByParent: SoloActivity.finishedByParent(in: [oldBuild], now: now))
        let withOldHistory = sessions.sample(paths: [], home: home.path, now: now,
            soloJobs: snapshot, localDevice: "Air")
        let retained = try XCTUnwrap(withOldHistory.chats.first { $0.id == predecessor.id })
        XCTAssertEqual(retained.soloTaskBadges.map(\.phaseLetter), ["R", "U"])
        XCTAssertEqual(retained.soloTaskBadges.map(\.id), ["solo:review", "solo:build"])
        XCTAssertEqual(retained.activity, .idle)
        XCTAssertEqual(withOldHistory.lastWorkByChat[retained.id], now - 360)
        XCTAssertEqual(retained.runningAgents, 0)
        XCTAssertTrue(retained.pastAgents.isEmpty)
        XCTAssertEqual(retained.history?.lanes.count, 0)
        XCTAssertTrue(withOldHistory.separateJobs.isEmpty)
        XCTAssertFalse(withOldHistory.chats.contains { $0.id == "desktop:" + unrelated })
    }

    func testLiveParentWithChildThenFiveMinutesWaiting() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let directory = home.appendingPathComponent(".codex/sessions")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let parent = UUID().uuidString, child = UUID().uuidString
        let main = directory.appendingPathComponent("rollout-" + parent + ".jsonl")
        let sub = directory.appendingPathComponent("rollout-" + child + ".jsonl")
        let start = "{\"timestamp\":\"2026-11-19T10:00:00.000Z\",\"type\":\"event_msg\",\"payload\":{\"type\":\"task_started\"}}\n"
        let end = "{\"timestamp\":\"2026-11-19T10:01:00.000Z\",\"type\":\"event_msg\",\"payload\":{\"type\":\"task_complete\"}}\n"
        func input(_ task: String) -> String {
            """
            {"timestamp":"2026-11-19T10:00:01.000Z","type":"event_msg","payload":{"type":"user_message","message":"\(task)"}}

            """
        }
        try Data((start + input("Plan the new layout")).utf8).write(to: main)
        try Data((start + input("Implement the footer")).utf8).write(to: sub)
        let dbPath = home.appendingPathComponent(".codex/state_5.sqlite").path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbPath, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
          CREATE TABLE threads(id, name, title, model, reasoning_effort, cwd, archived, originator, source, thread_source, updated_at, rollout_path, agent_nickname);
          CREATE TABLE thread_spawn_edges(parent_thread_id,child_thread_id,status);
          INSERT INTO threads VALUES ('\(parent)','Parent','','astra','high','/test',0,'Codex Desktop','vscode','user',0,'\(main.path)',NULL);
          INSERT INTO threads VALUES ('\(child)','Child','','sol','medium','/test',0,NULL,'subagent',NULL,0,'\(sub.path)','Builder');
          INSERT INTO thread_spawn_edges VALUES ('\(parent)','\(child)','open');
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        let t = try XCTUnwrap(ISO8601DateFormatter().date(from:"2026-11-19T10:00:00Z")).timeIntervalSince1970
        var sessions = DesktopSessions()
        let paths: Set<String> = [main.path,sub.path]
        let busy = try XCTUnwrap(sessions.sample(paths: paths, home: home.path, now: t+5).chats.first)
        XCTAssertEqual(busy.role, .main)
        XCTAssertEqual(busy.status, .busy)
        XCTAssertEqual(busy.subagents.map(\.description), ["Builder"])
        XCTAssertEqual(busy.history?.lanes.count, 1)
        XCTAssertEqual(busy.desktopURL?.lastPathComponent, parent)
        XCTAssertEqual(busy.model, ModelInfo(model: "Astra", effort: "high"))
        XCTAssertEqual(busy.history?.lastModelName, "Astra")
        XCTAssertEqual(busy.history?.lanes.first?.trackLabel, "Sol M")
        XCTAssertEqual(busy.history?.lanes.first?.hostLabel, AgentsLayout.deviceName("local"))
        XCTAssertEqual(busy.history?.lanes.first?.workerName, "Builder")
        var childOnly = DesktopSessions()
        let childSample = childOnly.sample(paths: [sub.path], home: home.path, now: t+5)
        let workingChild = try XCTUnwrap(childSample.chats.first)
        XCTAssertEqual(workingChild.id, busy.id)
        XCTAssertEqual(childSample.lastWorkByChat[workingChild.id], t)
        let mainContext = """
        {"timestamp":"2026-11-19T10:00:01.000Z","type":"turn_context","payload":{"model":"gpt-6-sol","effort":"xhigh"}}

        """
        let update = try FileHandle(forWritingTo: main)
        try update.seekToEnd()
        try update.write(contentsOf: Data(mainContext.utf8))
        try update.close()
        let named = sessions.sample(paths: paths, home: home.path, now: t+30, parentThreads: [parent])
        let updated = try XCTUnwrap(named.chats.first)
        XCTAssertEqual(named.parentNames, [parent: "Parent"])
        XCTAssertEqual(updated.model, ModelInfo(model: "Sol", effort: "high"))
        XCTAssertEqual(updated.history?.lastEffort, .xhigh)
        XCTAssertEqual(updated.history?.phases.first?.modelName, "Sol")
        XCTAssertEqual(updated.history?.phases.first?.effort, .xhigh)
        let mainPrompt = try XCTUnwrap(updated.history?.phases.first?.rolloutPrompt)
        let lane = try XCTUnwrap(updated.history?.lanes.first)
        let segment = try XCTUnwrap(lane.segments.first)
        let workerPrompt = try XCTUnwrap(AgentsLayout.lanePhase(lane, segment: segment, now: t+30).rolloutPrompt)
        XCTAssertEqual(mainPrompt.offset, workerPrompt.offset)
        XCTAssertEqual(sessions.promptPreview(owner: updated.id, prompt: mainPrompt), "Plan the new layout")
        XCTAssertEqual(sessions.promptPreview(owner: updated.id, prompt: workerPrompt), "Implement the footer")
        XCTAssertNil(sessions.promptPreview(owner: "desktop:another-parent", prompt: workerPrompt))
        XCTAssertNil(sessions.promptPreview(owner: updated.id,
            prompt: RolloutPrompt(sourceID: child, offset: workerPrompt.offset + 1)))
        for file in [main,sub] {
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(end.utf8))
            try handle.close()
        }
        let closedSample = childOnly.sample(paths: [], home: home.path, now: t+600)
        let closedChild = try XCTUnwrap(closedSample.chats.first)
        XCTAssertEqual(closedSample.lastWorkByChat[closedChild.id], t+60)
        XCTAssertTrue(closedChild.subagents.isEmpty)
        XCTAssertEqual(closedChild.pastAgents.map(\.id), [child])
        XCTAssertEqual(AgentsLayout.keepExpanded(current: [], chats: [closedChild], groups: [closedChild.id: .idle],
            collapsed: [:], now: Date(timeIntervalSince1970: t+600), keepExpanded: false).expanded, [closedChild.id])

        var mainOnly = DesktopSessions()
        let mainSample = mainOnly.sample(paths: [main.path], home: home.path, now: t+959)
        let recentMain = try XCTUnwrap(mainSample.chats.first)
        XCTAssertEqual(recentMain.activity, .idle)
        XCTAssertTrue(recentMain.pastAgents.isEmpty)
        XCTAssertEqual(mainSample.lastWorkByChat[recentMain.id], t+60)
        XCTAssertEqual(AgentsLayout.keepExpanded(current: [], chats: [recentMain], groups: [recentMain.id: .idle],
            collapsed: [:], now: Date(timeIntervalSince1970: t+959),
            keepExpanded: false, lastWorkByChat: mainSample.lastWorkByChat).expanded, [recentMain.id])
        let metadata = try FileHandle(forWritingTo: main)
        try metadata.seekToEnd()
        try metadata.write(contentsOf: Data("""
        {"timestamp":"2026-11-19T10:15:59.000Z","type":"turn_context","payload":{"model":"gpt-6-sol"}}

        """.utf8))
        try metadata.close()
        XCTAssertTrue(mainOnly.sample(paths: [main.path], home: home.path, now: t+960).chats.isEmpty)
        XCTAssertTrue(mainOnly.sample(paths: [], home: home.path, now: t+961).chats.isEmpty)
        let waiting = try XCTUnwrap(sessions.sample(paths: paths, home: home.path, now: t+359).chats.first)
        XCTAssertEqual(waiting.activity, .waitingForUser)
        XCTAssertEqual(waiting.waitingSince, t+60)
        XCTAssertTrue(waiting.subagents.isEmpty)
        XCTAssertEqual(waiting.pastAgents.first?.description, "Builder")
        let afterWait = try XCTUnwrap(sessions.sample(paths: paths, home: home.path, now: t+360).chats.first)
        XCTAssertEqual(afterWait.activity, .idle)
        XCTAssertNil(afterWait.waitingSince)
        let finished = try XCTUnwrap(sessions.sample(paths: [], home: home.path, now: t+360).chats.first)
        XCTAssertEqual(finished.activity, .idle)
        XCTAssertEqual(finished.workingAgents, 0)
        XCTAssertEqual(finished.history?.phases.first?.modelName, "Sol")
        XCTAssertEqual(finished.history?.lanes.first?.hostLabel, AgentsLayout.deviceName("local"))
        func expanded(at time: TimeInterval, collapsed: [String: AgentGroup] = [:]) -> Set<String> {
            AgentsLayout.keepExpanded(current: [], chats: [finished], groups: [finished.id: .idle],
                                      collapsed: collapsed, now: Date(timeIntervalSince1970: time),
                                      keepExpanded: false).expanded
        }
        XCTAssertEqual(expanded(at: t+959), [finished.id])
        XCTAssertTrue(expanded(at: t+960).isEmpty)
        XCTAssertTrue(expanded(at: t+959, collapsed: [finished.id: .waiting]).isEmpty)
        XCTAssertTrue(sessions.sample(paths: [], home: home.path, now: t+3660).chats.isEmpty)

        let closed = sessions.sample(paths: [], home: home.path, now: t+3700, parentThreads: [parent])
        XCTAssertEqual(closed.parentNames, [parent: "Parent"])
        XCTAssertTrue(closed.chats.isEmpty)
    }
}
