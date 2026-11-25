import SQLite3
import XCTest
@testable import Headroom

final class DesktopModelSwitchTests: XCTestCase {
    private let base: TimeInterval = 1_767_240_000
    private let oldModel = "gpt-6.1-sol"
    private let newModel = "gpt-6.2-sol"

    @MainActor
    func testIncrementalMainChatSwitchReachesExpandedHistoryAndDetail() throws {
        let fixture = try fixture()
        let first = turn(at: 0, model: oldModel)
        try Data(first.utf8).write(to: fixture.main)
        try Data((turn(at: 0, model: oldModel) + turn(at: 5, model: newModel)).utf8).write(to: fixture.child)
        try Data((turn(at: 0, model: oldModel) + turn(at: 5, model: newModel)).utf8).write(to: fixture.cli)
        try Data(turn(at: 2, model: "gpt-5.4").utf8).write(to: fixture.other)

        var sessions = DesktopSessions()
        let paths = Set([fixture.main.path, fixture.child.path, fixture.cli.path, fixture.other.path])
        let initial = sessions.sample(paths: paths, home: fixture.home.path, now: base + 15).chats
        XCTAssertEqual(Set(initial.map(\.id)), [fixture.mainID, fixture.otherID])
        XCTAssertTrue(initial.allSatisfy { $0.history?.modelSwitches == [] })

        let next = turn(at: 39, model: newModel)
        let split = next.firstIndex(of: "\n")!
        try append(String(next[...split]) + String(next[next.index(after: split)...].prefix(24)), to: fixture.main)
        let incomplete = sessions.sample(paths: paths, home: fixture.home.path, now: base + 39).chats
        XCTAssertEqual(incomplete.first { $0.id == fixture.mainID }?.history?.modelSwitches, [])
        try append(String(next[next.index(after: split)...].dropFirst(24)), to: fixture.main)

        let expected = ModelSwitch(time: base + 40, from: oldModel, to: newModel)
        let now = base + 45
        let chats = sessions.sample(paths: paths, home: fixture.home.path, now: now).chats
        let main = try XCTUnwrap(chats.first { $0.id == fixture.mainID })
        XCTAssertEqual(main.history?.modelSwitches, [expected])
        XCTAssertEqual(main.history?.lastModelName, "Sol")
        XCTAssertEqual(chats.first { $0.id == fixture.otherID }?.history?.modelSwitches, [])
        XCTAssertEqual(sessions.sample(paths: paths, home: fixture.home.path, now: now).chats, chats)
        var restarted = DesktopSessions()
        XCTAssertEqual(restarted.sample(paths: paths, home: fixture.home.path, now: now).chats, chats)

        let rows = AgentsLayout.rows([main], groups: [:], expanded: [main.id], frozen: nil)
        XCTAssertTrue(rows.contains(.timeline(chatID: main.id)))
        XCTAssertEqual(HistoryText.modelSwitch(expected, zone: try XCTUnwrap(TimeZone(secondsFromGMT: 0))),
                       "04:00  🔄 gpt-6.1-sol → gpt-6.2-sol")
        for minutes in [5, 15, 30, 60] {
            let edge = expected.time + Double(minutes * 60)
            func detail(_ end: TimeInterval) -> AgentHistoryDetail {
                AgentHistoryDetail(chat: main, now: end, minutes: .constant(minutes), promptOnHover: false,
                                   promptPreview: { _, _ in nil }, dismiss: {})
            }
            XCTAssertEqual(AgentsLayout.visibleModelSwitches(main.history, now: edge, minutes: minutes), [expected])
            XCTAssertEqual(detail(edge).modelSwitchCount, 1)
            XCTAssertEqual(detail(edge + 1).modelSwitchCount, 0)
            let withSwitch = AgentsLayout.timelineExtraHeight(in: rows, now: edge, minutes: minutes)
            let expired = AgentsLayout.timelineExtraHeight(in: rows, now: edge + 1, minutes: minutes)
            XCTAssertEqual(withSwitch - expired, Double(HistoryGeometry.modelSwitchHeight))
        }
        XCTAssertTrue(AgentsLayout.visibleModelSwitches(main.history, now: expected.time - 1, minutes: 5).isEmpty)

        // An atomic replacement resets the existing cursor; its sole turn has no predecessor.
        try Data(turn(at: 50, model: "gpt-5.4").utf8).write(to: fixture.main, options: .atomic)
        let replaced = sessions.sample(paths: paths, home: fixture.home.path, now: base + 55).chats
        XCTAssertEqual(replaced.first { $0.id == fixture.mainID }?.history?.modelSwitches, [])
    }

    func testMissingUnrelatedOrConflictingContextBreaksEvidence() throws {
        let fixture = try fixture()
        let conflict = UUID()
        let missing = UUID()
        let previous = turn(at: 0, model: oldModel, effort: "low")
        let same = turn(at: 5, model: oldModel, effort: "max")
        let wrongTurn = event("task_started", at: 10, id: missing)
            + context(at: 11, id: UUID(), model: newModel)
            + event("task_complete", at: 12, id: missing)
        let unknown = turn(at: 15, model: nil)
        let afterGap = turn(at: 20, model: newModel)
        let conflicting = event("task_started", at: 25, id: conflict)
            + context(at: 26, id: conflict, model: oldModel)
            + context(at: 27, id: conflict, model: "gpt-5.4")
            + event("task_complete", at: 28, id: conflict)
        let next = turn(at: 30, model: oldModel)
        let confirmed = turn(at: 35, model: "gpt-5.4")
        try Data((previous + same + wrongTurn + unknown + afterGap + conflicting + next + confirmed).utf8).write(to: fixture.main)
        var sessions = DesktopSessions()
        let chat = try XCTUnwrap(sessions.sample(paths: [fixture.main.path], home: fixture.home.path, now: base + 42).chats.first)
        let expected = ModelSwitch(time: base + 36, from: oldModel, to: "gpt-5.4")
        XCTAssertEqual(chat.history?.modelSwitches, [expected])

        let repeated = (0..<RunTimeline.maxTurns).map { turn(at: Double(45 + $0 * 4), model: "gpt-5.4") }
        try append(repeated.joined(), to: fixture.main)
        let later = try XCTUnwrap(sessions.sample(paths: [fixture.main.path], home: fixture.home.path, now: base + 240).chats.first)
        XCTAssertEqual(later.history?.modelSwitches, [expected])
    }

    func testBoundedColdReadOmitsUnknownPredecessorThenFindsNewSwitch() throws {
        let fixture = try fixture()
        let old = turn(at: -3700, model: oldModel)
        let padding = "{\"ignored\":\"" + String(repeating: "x", count: 3 * RolloutReader.jump) + "\"}\n"
        let cut = event("other", at: -3660, id: UUID())
        try Data((old + padding + cut + turn(at: -200, model: newModel)).utf8).write(to: fixture.main)
        var sessions = DesktopSessions()
        let paths = Set([fixture.main.path])
        let chat = try XCTUnwrap(sessions.sample(paths: paths, home: fixture.home.path, now: base).chats.first)
        XCTAssertEqual(chat.history?.modelSwitches, [])
        try append(turn(at: 0, model: "gpt-5.4"), to: fixture.main)
        let after = try XCTUnwrap(sessions.sample(paths: paths, home: fixture.home.path, now: base + 5).chats.first)
        XCTAssertEqual(after.history?.modelSwitches, [ModelSwitch(time: base + 1, from: newModel, to: "gpt-5.4")])
    }

    private func timestamp(_ offset: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: base + offset))
    }

    private func event(_ kind: String, at time: TimeInterval, id: UUID) -> String {
        "{\"timestamp\":\"\(timestamp(time))\",\"type\":\"event_msg\",\"payload\":{\"type\":\"\(kind)\",\"turn_id\":\"\(id)\"}}\n"
    }

    private func context(at time: TimeInterval, id: UUID, model: String?, effort: String = "high") -> String {
        let modelField = model.map { ",\"model\":\"\($0)\"" } ?? ""
        return "{\"timestamp\":\"\(timestamp(time))\",\"type\":\"turn_context\",\"payload\":{\"turn_id\":\"\(id)\",\"effort\":\"\(effort)\"\(modelField)}}\n"
    }

    private func turn(at time: TimeInterval, model: String?, effort: String = "high") -> String {
        let id = UUID()
        return event("task_started", at: time, id: id)
            + context(at: time + 1, id: id, model: model, effort: effort)
            + event("task_complete", at: time + 2, id: id)
    }

    private func append(_ text: String, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func fixture() throws -> (home: URL, main: URL, child: URL, cli: URL, other: URL, mainID: String, otherID: String) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        addTeardownBlock { try FileManager.default.removeItem(at: home) }
        let directory = home.appendingPathComponent(".codex/sessions")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let main = UUID(), child = UUID(), cli = UUID(), other = UUID()
        func path(_ id: UUID) -> URL { directory.appendingPathComponent("rollout-\(id).jsonl") }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(home.appendingPathComponent(".codex/state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE threads(id, name, title, model, reasoning_effort, cwd, archived, originator, source, thread_source, updated_at, rollout_path, agent_nickname);
            CREATE TABLE thread_spawn_edges(parent_thread_id, child_thread_id, status);
            INSERT INTO threads VALUES
                ('\(main)','Main','','astra','high','/test',0,'Codex Desktop','vscode','user',0,'\(path(main).path)',NULL),
                ('\(child)','Child','','sol','high','/test',0,NULL,'subagent',NULL,0,'\(path(child).path)','Builder'),
                ('\(cli)','CLI','','sol','high','/test',0,'codex_cli_rs','cli','user',0,'\(path(cli).path)',NULL),
                ('\(other)','Other','','sol','high','/test',0,'Codex Desktop','vscode','user',0,'\(path(other).path)',NULL);
            INSERT INTO thread_spawn_edges VALUES ('\(main)','\(child)','open');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        return (home, path(main), path(child), path(cli), path(other), "desktop:\(main)", "desktop:\(other)")
    }
}
