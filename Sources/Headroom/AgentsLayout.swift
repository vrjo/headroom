import Foundation

enum AgentSort: String, CaseIterable {
    case memory, compute
}

struct AgentRowsPlan: Equatable {
    let rows: [AgentChat]
}

// M-A1e: Gruppen, Zeilen und Aufklappen (R6, R12).

enum AgentGroup: Int, Comparable {
    case working, waiting, idle, leftRunning
    static func < (l: Self, r: Self) -> Bool { l.rawValue < r.rawValue }
}

struct AgentGroupMemory {
    static let holdSeconds: TimeInterval = 10
    /// Zeitpunkt des letzten „working“-Signals je Chat-id.
    private var lastWorking: [String: Date] = [:]

    /// R6: working sofort; zurück erst nach holdSeconds ohne „working-Signal“. Vergisst ids, die fehlen.
    /// Sonst flackerte ein Chat zwischen zwei Werkzeugaufrufen je Messung zwischen den Gruppen hin und her.
    mutating func groups(for chats: [AgentChat], now: Date) -> [String: AgentGroup] {
        var result: [String: AgentGroup] = [:]
        var remembered: [String: Date] = [:]
        for chat in chats {
            let signal = AgentsLayout.signal(chat)
            if signal == .working {
                remembered[chat.id] = now
                result[chat.id] = .working
            } else if signal != .leftRunning, let last = lastWorking[chat.id],
                      now.timeIntervalSince(last) < Self.holdSeconds {
                remembered[chat.id] = last
                result[chat.id] = .working
            } else {
                result[chat.id] = signal
            }
        }
        lastWorking = remembered
        return result
    }
}

enum AgentRow: Equatable, Identifiable {
    case chat(AgentChat)
    case agent(chatID: String, SubagentInfo)
    case more(chatID: String, count: Int)
    var id: String {
        switch self {
        case .chat(let chat): return chat.id
        case .agent(let chatID, let agent): return "\(chatID)/agent/\(agent.id)"
        case .more(let chatID, _): return "\(chatID)/more"
        }
    }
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

    /// Gruppe ohne Hysterese. Codex und agy haben keinen Status: dort zählt die Tätigkeit.
    static func signal(_ chat: AgentChat) -> AgentGroup {
        if chat.kind == .leftRunning { return .leftRunning }
        if chat.status == .busy || chat.runningAgents > 0 || (chat.status == nil && chat.activity != nil) {
            return .working
        }
        if chat.activity == .waitingForUser || chat.activity == .asking { return .waiting }
        return .idle
    }

    /// Gruppen, darin Speicher absteigend, dann Name, dann id. Eingefroren (Zeiger in der Liste): Bekanntes an
    /// alter Stelle, Neues hinten. Aufgeklappte Chats tragen ihre Agentenzeilen direkt darunter, höchstens
    /// `maxAgentRows`, der Rest als „more“-Zeile.
    static func rows(_ chats: [AgentChat], groups: [String: AgentGroup], expanded: Set<String>,
                     frozen: [String]?) -> [AgentRow] {
        func group(_ chat: AgentChat) -> AgentGroup {
            chat.kind == .leftRunning ? .leftRunning : (groups[chat.id] ?? .idle)
        }
        let fresh = chats.sorted { lhs, rhs in
            let (lg, rg) = (group(lhs), group(rhs))
            if lg != rg { return lg < rg }
            if lhs.footprint != rhs.footprint { return lhs.footprint > rhs.footprint }
            // Gleichstand nach Name, dann nach id: eine feste Reihenfolge statt Flackern.
            let order = label(lhs).main.localizedStandardCompare(label(rhs).main)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id < rhs.id
        }
        var ordered = fresh
        if let frozen {
            let byID = Dictionary(chats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let known = frozen.compactMap { byID[$0] }
            let knownIDs = Set(known.map(\.id))
            ordered = known + fresh.filter { !knownIDs.contains($0.id) }
        }
        var result: [AgentRow] = []
        for chat in ordered {
            result.append(.chat(chat))
            guard expanded.contains(chat.id) else { continue }
            result += chat.subagents.prefix(maxAgentRows).map { .agent(chatID: chat.id, $0) }
            if chat.subagents.count > maxAgentRows {
                result.append(.more(chatID: chat.id, count: chat.subagents.count - maxAgentRows))
            }
        }
        return result
    }

    /// Zweite Zeile: „Modell · Tätigkeit (· Last der Kinder) · n agents working“; Texte kommen aus festen Werten.
    static func detail(_ chat: AgentChat, cores: Int) -> String {
        if chat.kind == .leftRunning { return "Left running · no chat attached" }
        var parts: [String] = []
        if let model = ModelName.text(chat.model) { parts.append(model) }
        if let activity = chat.activity {
            var text = activity.text
            let child = Share.percent(cpuPercent: chat.childCPUPercent, cores: cores)
            if child >= 5 { text += " · " + Share.label(child) }
            parts.append(text)
        } else {
            parts.append("—")
        }
        if chat.runningAgents > 0 {
            parts.append("\(chat.runningAgents) agent" + (chat.runningAgents == 1 ? "" : "s") + " working")
        }
        return parts.joined(separator: " · ")
    }

    /// Zweite Zeile eines Subagenten: „Modell · Stufe · Working“.
    static func agentDetail(_ agent: SubagentInfo) -> String {
        [ModelName.text(agent.model), "Working"].compactMap { $0 }.joined(separator: " · ")
    }

    /// R12: behält nur ids von Chats in `chats` mit runningAgents > 0 (Review 9).
    static func pruneExpanded(_ expanded: Set<String>, chats: [AgentChat]) -> Set<String> {
        let open = Set(chats.filter { $0.runningAgents > 0 }.map(\.id))
        return expanded.intersection(open)
    }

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
        let count = rows(report.chats, groups: [:], expanded: expanded, frozen: nil).count
        return AgentsReserve(rows: max(1, count), appsLine: appsLine)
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
