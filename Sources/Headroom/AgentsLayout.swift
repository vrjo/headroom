import Foundation

enum AgentSort: String, CaseIterable {
    case memory, compute
}

/// Die Chats hinter „+ n more“, zusammengezählt.
struct AgentMore: Equatable {
    let count: Int
    let footprint: UInt64
    let cpuPercent: Double
}

struct AgentRowsPlan: Equatable {
    let rows: [AgentChat]
    let more: AgentMore?
}

/// Reservierte Höhe eines Abschnitts. Wächst, solange das Dashboard offen ist, nie zurück:
/// Sonst spränge die Blase, sobald ein Chat endet (PROJECT-STATE §3).
struct AgentsReserve: Equatable {
    /// Zeilen-Plätze à 28 pt (Chat-Zeilen, „+ n more“, „No agents running“, leere Zeile).
    var rows: Int = 0
    /// Zeile „Apps: …“ (22 pt) einmal gezeigt → bleibt.
    var appsLine = false

    func grown(to needed: AgentsReserve) -> AgentsReserve {
        AgentsReserve(rows: max(rows, needed.rows), appsLine: appsLine || needed.appsLine)
    }
}

/// Alles, was über Reihenfolge und Höhe der Agentenliste entscheidet – rein, ohne Oberfläche,
/// damit es als Zustandstest belegbar ist.
enum AgentsLayout {
    static let maxRows = 8
    static let rowHeight: Double = 28  // K4a: 40

    static func sorted(_ chats: [AgentChat], by sort: AgentSort) -> [AgentChat] {
        chats.sorted { lhs, rhs in
            switch sort {
            case .memory:
                if lhs.footprint != rhs.footprint { return lhs.footprint > rhs.footprint }
            case .compute:
                if lhs.cpuPercent != rhs.cpuPercent { return lhs.cpuPercent > rhs.cpuPercent }
            }
            // Gleichstand nach Name, dann nach id: eine feste Reihenfolge statt Flackern.
            let order = label(lhs).main.localizedStandardCompare(label(rhs).main)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id < rhs.id
        }
    }

    /// Eingefroren (Zeiger in der Liste): Bekanntes an alter Stelle, Neues hinten.
    static func ordered(_ chats: [AgentChat], by sort: AgentSort, frozen: [String]?) -> [AgentChat] {
        let fresh = sorted(chats, by: sort)
        guard let frozen else { return fresh }
        let byID = Dictionary(chats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let known = frozen.compactMap { byID[$0] }
        let knownIDs = Set(known.map(\.id))
        return known + fresh.filter { !knownIDs.contains($0.id) }
    }

    static func plan(_ chats: [AgentChat], by sort: AgentSort, frozen: [String]?) -> AgentRowsPlan {
        let all = ordered(chats, by: sort, frozen: frozen)
        let rows = Array(all.prefix(maxRows))
        let rest = all.dropFirst(maxRows)
        guard !rest.isEmpty else { return AgentRowsPlan(rows: rows, more: nil) }
        let more = AgentMore(count: rest.count,
                             footprint: rest.reduce(0) { $0 + $1.footprint },
                             cpuPercent: rest.reduce(0) { $0 + $1.cpuPercent })
        return AgentRowsPlan(rows: rows, more: more)
    }

    static func needed(for report: AgentReport?) -> AgentsReserve {
        guard let report else { return AgentsReserve(rows: 1, appsLine: false) }
        let appsLine = report.apps.reduce(0) { $0 + $1.footprint } > 0
        guard !report.chats.isEmpty else { return AgentsReserve(rows: 1, appsLine: appsLine) }
        let plan = plan(report.chats, by: .memory, frozen: nil)
        return AgentsReserve(rows: plan.rows.count + (plan.more != nil ? 1 : 0), appsLine: appsLine)
    }

    /// K1b-Gerüst, Logik folgt in K4a.
    static func slots(reserve: AgentsReserve, used: Int) -> Int { 0 }
    static func detail(_ chat: AgentChat) -> String { "" }
    static func agentsText(_ names: [String]) -> String? { nil }
    static func listHeight(slots: Int, ceiling: Double) -> Double { 0 }

    static func label(_ chat: AgentChat) -> (main: String, tool: String?) {
        let title = AgentText.clean(chat.title)
        let main: String
        if let project = chat.project {
            let name = AgentText.clean(project.name)
            main = title.isEmpty || title == name ? name : "\(name) · \(title)"
        } else {
            main = title
        }
        // Werkzeug immer; nur „left running“ hat keins.
        let tool: String?
        switch chat.kind {
        case .chat(.claude): tool = "Claude"
        case .chat(.codex): tool = "Codex"
        case .chat(.agy): tool = "agy"
        case .leftRunning: tool = nil
        }
        return (main, tool)
    }

    static func memoryHeader(used: UInt64, total: UInt64) -> String {
        let gib = 1_073_741_824.0
        let locale = Locale(identifier: "en_US_POSIX")
        let usedText = String(format: "%.1f", locale: locale, Double(used) / gib)
        let totalText = String(format: "%.0f", locale: locale, Double(total) / gib)
        return "\(usedText) / \(totalText) GB"
    }
}
