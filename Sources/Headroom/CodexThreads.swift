import SQLite3
import SwiftUI

/// The desktop app can share one process across multiple chats. The index
/// describes saved sessions, including ones without a running helper process.
struct CodexThreads: View {
    struct Entry: Identifiable, Equatable {
        let id, name, model, effort, project: String
        var path = ""
        var parent = ""
        var nickname = ""
        var isInteractive = true
        var displayName: String { name.isEmpty ? "Thread " + String(id.suffix(8)) : name }
        var url: URL? {
            guard UUID(uuidString: id) != nil else { return nil }
            return URL(string: "codex://threads/" + id)
        }
    }

    let project: String?
    @State private var entries: [Entry] = []
    @State private var unavailable = false

    nonisolated static func load(_ project: String?, index: URL, openPaths: Set<String>? = nil,
                                 historyParents: Set<String> = []) -> [Entry]? {
        if openPaths?.isEmpty == true && historyParents.isEmpty { return [] }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(index.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        var filters: [String] = []
        var arguments: [String] = []
        let main = "(source = 'vscode' AND thread_source IN ('user', 'agent_created_thread') AND originator = 'Codex Desktop')"
        if let project {
            filters.append("AND cwd = ?")
            arguments.append(project)
        }
        if let openPaths {
            func matching(_ column: String, _ values: Set<String>) -> String {
                let placeholders = Array(repeating: "?", count: values.count).joined(separator: ",")
                arguments.append(contentsOf: values.sorted())
                return "\(column) IN (\(placeholders))"
            }
            var matches: [String] = []
            let tracked = "\(main) OR edge.parent_thread_id IS NOT NULL"
            if !openPaths.isEmpty {
                matches.append("(\(matching("rollout_path", openPaths)) AND (\(tracked)))")
            }
            if !historyParents.isEmpty {
                // Controller jobs can also reference an exec thread by its exact ID.
                matches.append("""
                    (\(matching("threads.id", historyParents)) AND (\(tracked) OR (source = 'exec' AND thread_source = 'user')))
                    """)
            }
            filters.append("AND (" + matches.joined(separator: " OR ") + ")")
        } else {
            filters.append("AND " + main)
            filters.append("AND NOT EXISTS (SELECT 1 FROM thread_spawn_edges WHERE child_thread_id = threads.id)")
        }
        let filter = filters.joined(separator: " ")
        let limit = openPaths == nil ? "LIMIT 50" : ""
        let fields = openPaths == nil ? "" : ", rollout_path, edge.parent_thread_id, agent_nickname, source"
        let join = openPaths == nil ? "" : "LEFT JOIN thread_spawn_edges edge ON edge.child_thread_id = threads.id"
        let sql = """
            SELECT id, COALESCE(NULLIF(name, ''), substr(title, 1, 90)), model, reasoning_effort, cwd \(fields)
            FROM threads \(join) WHERE archived = 0 \(filter)
            ORDER BY updated_at DESC, id \(limit)
            """
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return nil }
        for (i, value) in arguments.enumerated() {
            sqlite3_bind_text(query, Int32(i+1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        func field(_ column: Int32) -> String {
            sqlite3_column_text(query, column).map { String(cString: $0) } ?? ""
        }
        var result: [Entry] = []
        var code = sqlite3_step(query)
        while code == SQLITE_ROW {
            result.append(Entry(id: field(0), name: field(1), model: field(2), effort: field(3), project: field(4),
                                path: openPaths == nil ? "" : field(5), parent: openPaths == nil ? "" : field(6),
                                nickname: openPaths == nil ? "" : field(7),
                                isInteractive: openPaths == nil || field(8) != "exec"))
            code = sqlite3_step(query)
        }
        return code == SQLITE_DONE ? result : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Gespeicherte Codex-Hauptchats").font(.headline)
            if entries.isEmpty {
                Text(unavailable ? "Chatindex nicht verfügbar" : "Keine gespeicherten Hauptchats").font(.caption)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(entries) { entry in
                            if let url = entry.url {
                              Link(destination: url) { VStack(alignment: .leading) {
                                Text(entry.name.isEmpty ? entry.id : entry.name).lineLimit(2)
                                let folder = project == nil ? URL(fileURLWithPath: entry.project).lastPathComponent : ""
                                Text([folder, entry.model, entry.effort].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                              }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                              .buttonStyle(.plain).help("Chat in Codex öffnen")
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 220)
            }
        }
        .padding(12).frame(width: 310)
        .task {
            let index = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/state_5.sqlite")
            let found = Self.load(project, index: index)
            entries = found ?? []
            unavailable = found == nil
        }
    }
}
