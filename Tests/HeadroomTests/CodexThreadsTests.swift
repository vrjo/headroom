import SQLite3
import XCTest
@testable import Headroom

final class CodexThreadsTests: XCTestCase {
    @MainActor
    func testDesktopChatSourcesInSavedAndLiveIndex() throws {
        let index = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: index) }
        XCTAssertNil(CodexThreads.load(nil, index: index))
        XCTAssertFalse(FileManager.default.fileExists(atPath: index.path))
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(index.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE threads (id, name, title, model, reasoning_effort, cwd, archived, originator, source, thread_source, updated_at, rollout_path, agent_nickname);
            CREATE TABLE thread_spawn_edges (parent_thread_id, child_thread_id);
            INSERT INTO threads VALUES
                ('main', 'Solo Main 1', 'Fallback', 'sol', 'medium', '/a', 0, 'Codex Desktop', 'vscode', 'user', 2, '/main', NULL),
                ('other', '', 'Fallback', 'astra', 'high', '/b', 0, 'Codex Desktop', 'vscode', 'user', 3, '/other', NULL),
                ('created', 'Solo Main 2', '', 'sol', 'high', '/a', 0, 'Codex Desktop', 'vscode', 'agent_created_thread', 4, '/created', NULL),
                ('archived', 'Solo Main 2', '', '', '', '/a', 1, 'Codex Desktop', 'vscode', 'agent_created_thread', 5, '/archived', NULL),
                ('agent', 'Solo Main 2', '', '', '', '/a', 0, 'Codex Desktop', 'subagent', 'agent_created_thread', 6, '/agent', NULL),
                ('editor', 'Solo Main 2', '', '', '', '/a', 0, 'VS Code', 'vscode', 'agent_created_thread', 7, '/editor', NULL),
                ('automated', 'Solo Main 2', '', '', '', '/a', 0, 'Codex Desktop', 'vscode', 'automation', 8, '/automated', NULL),
                ('child', 'Solo Main 2', '', '', '', '/a', 0, 'Codex Desktop', 'vscode', 'agent_created_thread', 9, '/child', NULL);
            INSERT INTO thread_spawn_edges VALUES ('created', 'child');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(CodexThreads.load(nil, index: index)?.map(\.name), ["Solo Main 2", "Fallback", "Solo Main 1"])
        let saved = try XCTUnwrap(CodexThreads.load("/a", index: index))
        XCTAssertEqual(saved.map(\.id), ["created", "main"])
        XCTAssertEqual(saved.last?.effort, "medium")
        XCTAssertEqual(saved.last?.model, "sol")
        XCTAssertEqual(CodexThreads.load("/c", index: index)?.count, 0)

        let ids: Set<String> = ["main", "created", "archived", "agent", "editor", "automated", "child"]
        let live = try XCTUnwrap(CodexThreads.load(nil, index: index, openPaths: Set(ids.map { "/" + $0 })))
        XCTAssertEqual(live.map(\.id), ["child", "created", "main"])
        XCTAssertEqual(live.first?.parent, "created")
        XCTAssertEqual(live.filter { $0.parent.isEmpty }.map(\.id), ["created", "main"])
        let exact = try XCTUnwrap(CodexThreads.load(nil, index: index, openPaths: [], historyParents: ids))
        XCTAssertEqual(exact, live)
    }
}
