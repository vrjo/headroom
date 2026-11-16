import Foundation

enum AgentSort: String, CaseIterable {
    case memory, compute
}

struct AgentRowsPlan: Equatable {
    let rows: [AgentChat]
}

// M-A1e K1c: Gerüst für Gruppen, Zeilen und Aufklappen (R6, R12). Nur Typen und Stubs, die Logik kommt in K4a1/K4b.

enum AgentGroup: Int, Comparable {
    case working, waiting, idle, leftRunning
    static func < (l: Self, r: Self) -> Bool { l.rawValue < r.rawValue }
}

struct AgentGroupMemory {
    static let holdSeconds: TimeInterval = 10
    /// R6: working sofort; zurück erst nach holdSeconds ohne „working-Signal“. Vergisst ids, die fehlen.
    mutating func groups(for chats: [AgentChat], now: Date) -> [String: AgentGroup] { [:] }
}

enum AgentRow: Equatable, Identifiable {
    case chat(AgentChat)
    case agent(chatID: String, SubagentInfo)
    case more(chatID: String, count: Int)
    var id: String { "" }   // Stub: chat.id · "<chatID>/agent/<id>" · "<chatID>/more"
}

/// Reservierte Höhe eines Abschnitts. Wächst, solange das Dashboard offen ist, nie zurück:
/// Sonst spränge die Blase, sobald ein Chat endet (PROJECT-STATE §3).
struct AgentsReserve: Equatable {
    /// Zeilen-Plätze à `rowHeight` (Chat-Zeilen, „No agents running“, leere Zeile).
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
    static let rowHeight: Double = 40
    static let maxAgentRows = 8
    static let loadBlockHeight: Double = 60

    static func signal(_ chat: AgentChat) -> AgentGroup { .idle }                     // Gruppe ohne Hysterese

    static func rows(_ chats: [AgentChat], groups: [String: AgentGroup], expanded: Set<String>,
                     frozen: [String]?) -> [AgentRow] { [] }

    static func detail(_ chat: AgentChat, cores: Int) -> String { "" }

    static func agentDetail(_ agent: SubagentInfo) -> String { "" }

    /// R12: behält nur ids von Chats in `chats` mit runningAgents > 0 (Review 9).
    static func pruneExpanded(_ expanded: Set<String>, chats: [AgentChat]) -> Set<String> { expanded }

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
        AgentRowsPlan(rows: ordered(chats, by: sort, frozen: frozen))
    }

    static func needed(for report: AgentReport?, expanded: Set<String> = []) -> AgentsReserve {
        guard let report else { return AgentsReserve(rows: 1, appsLine: false) }
        let appsLine = report.apps.reduce(0) { $0 + $1.footprint } > 0
        return AgentsReserve(rows: max(1, report.chats.count), appsLine: appsLine)
    }

    /// Zeilen-Plätze einer Rechner-Liste. Die Reserve ist maßgeblich. `max` fängt nur den Augenblick ab,
    /// in dem die Antwort schon da ist und die Reserve noch nicht nachgezogen hat – sonst würde abgeschnitten.
    /// Einzige Quelle für Ansicht und Modell-Deckel: rechnen beide verschieden, pendelt das Fenster.
    static func slots(reserve: AgentsReserve, used: Int) -> Int {
        max(reserve.rows, used, 1)
    }

    /// Zweite Zeile einer Chat-Zeile: „Rolle · Tätigkeit · Agenten“; Texte kommen aus festen Werten.
    static func detail(_ chat: AgentChat) -> String {
        if chat.kind == .leftRunning { return "Left running · no chat attached" }
        var parts: [String] = []
        if let role = chat.role { parts.append(role.text) }
        parts.append(chat.activity?.text ?? "—")
        if let agents = agentsText(chat.agents) { parts.append(agents) }
        return parts.joined(separator: " · ")
    }

    /// "1 agent: a" · "2 agents: a, b" · "4 agents: a, b +2"; leer → nil.
    static func agentsText(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let count = names.count
        let shown = names.prefix(2).map { AgentText.clean($0) }.joined(separator: ", ")
        return "\(count) agent" + (count == 1 ? "" : "s") + ": " + shown + (count > 2 ? " +\(count - 2)" : "")
    }

    /// Mindestens drei Zeilen bleiben sichtbar, auch wenn der Deckel kleiner ist.
    static func listHeight(slots: Int, ceiling: Double) -> Double {
        min(Double(max(slots, 1)) * rowHeight, max(ceiling, 3 * rowHeight))
    }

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
