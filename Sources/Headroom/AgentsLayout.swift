import Foundation
import HeadroomQueryCore

// M-A1e: Gruppen, Zeilen und Aufklappen (R6, R12).

struct DetailPart: Equatable {
    let text: String
    var emphasized = false
}

enum DotTone: Equatable { case model(ModelAlias), tool(AgentTool) }
enum ChatDot: Equatable { case working(DotTone), waiting, idle, leftRunning }

enum AgentGroup: Int, Comparable {
    case working, waiting, idle, leftRunning
    static func < (l: Self, r: Self) -> Bool { l.rawValue < r.rawValue }
}

struct AgentGroupMemory {
    static let holdSeconds: TimeInterval = 10
    /// Zeitpunkt des letzten „working“-Signals je Chat-id.
    private var lastWorking: [String: Date] = [:]
    private var previousGroups: [String: AgentGroup] = [:]
    private(set) var since: [String: Date] = [:]

    /// R6: working sofort; zurück erst nach holdSeconds ohne „working-Signal“. Vergisst ids, die fehlen.
    /// Sonst flackerte ein Chat zwischen zwei Werkzeugaufrufen je Messung zwischen den Gruppen hin und her.
    mutating func groups(for chats: [AgentChat], now: Date, resumed: Bool = false) -> [String: AgentGroup] {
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
        since = since.filter { result[$0.key] != nil }
        for (id, group) in result {
            if let previous = previousGroups[id], previous != group {
                // Nach einer Lesepause ist der tatsächliche Wechselzeitpunkt unbekannt.
                since[id] = resumed ? nil : now
            }
        }
        previousGroups = result
        lastWorking = remembered
        return result
    }
}

enum AgentRow: Equatable, Identifiable {
    case host(String)
    case remote(RemoteAgentRow)
    case chat(AgentChat)
    case agent(chatID: String, SubagentInfo)
    case more(chatID: String, count: Int)
    case timeline(chatID: String)
    case summary(chatID: String)
    case pastAgent(chatID: String, SubagentInfo)
    case earlier(chatID: String, count: Int)
    var id: String {
        switch self {
        case .host(let id): return "host:\(id)"
        case .remote(let row): return row.id
        case .chat(let chat): return chat.id
        case .agent(let chatID, let agent): return "\(chatID)/agent/\(agent.id)"
        case .more(let chatID, _): return "\(chatID)/more"
        case .timeline(let chatID): return "\(chatID)/timeline"
        case .summary(let chatID): return "\(chatID)/summary"
        case .pastAgent(let chatID, let agent): return "\(chatID)/past/\(agent.id)"
        case .earlier(let chatID, _): return "\(chatID)/earlier"
        }
    }
}

struct ChatBlock: Equatable {
    enum Part: Equatable { case none, single, top, middle, bottom }
    let part: Part
    let dashed: Bool
}

/// Reservierte Höhe: Blase wächst nur, das Board darf verzögert schrumpfen.
struct AgentsReserve: Equatable {
    /// Zeilen-Plätze à `rowHeight` (Chat-Zeilen, „No agents running“, leere Zeile).
    var rows: Int = 0
    /// Zeile „Apps: …“ (22 pt) einmal gezeigt → bleibt.
    var appsLine = false

    static let shrinkDelay: TimeInterval = 60

    static func settled(current: AgentsReserve, needed: AgentsReserve, lowSince: Date?,
                        now: Date, userAction: Bool, pointerInside: Bool)
        -> (reserve: AgentsReserve, lowSince: Date?) {
        if needed.rows > current.rows || (needed.appsLine && !current.appsLine) {
            return (current.grown(to: needed), nil)
        }
        if needed == current { return (current, nil) }
        if pointerInside {
            return (current, userAction ? .distantPast : (lowSince ?? now))
        }
        if userAction { return (needed, nil) }
        let since = lowSince ?? now
        if now.timeIntervalSince(since) >= shrinkDelay { return (needed, nil) }
        return (current, since)
    }

    func grown(to needed: AgentsReserve) -> AgentsReserve {
        AgentsReserve(rows: max(rows, needed.rows), appsLine: appsLine || needed.appsLine)
    }
}

/// Beide Oberflächen haben eigene Reserven; Änderungen melden weiterhin denselben Höhenzustand.
struct AgentsSurfaceReserves: Equatable {
    var bubble = AgentsReserve()
    var board = AgentsReserve()

    subscript(surface: AgentsSurface) -> AgentsReserve {
        get { surface == .board ? board : bubble }
        set {
            if surface == .board { board = newValue } else { bubble = newValue }
        }
    }
}

/// Ausschließlich Strukturwerte; Eingabetext bleibt im Zustand der Ansicht.
struct HistoryHover: Equatable {
    let chatID: String
    let phase: Phase?
    let agentID: String?
}

/// Alles, was über Reihenfolge und Höhe der Agentenliste entscheidet – rein, ohne Oberfläche,
/// damit es als Zustandstest belegbar ist.
enum AgentsLayout {
    static func laneBlocks(_ lane: AgentLane, now: TimeInterval) -> [LaneSegment] {
        if !lane.segments.isEmpty { return lane.segments }
        guard lane.tool == .claude else { return [] }
        return [LaneSegment(start: lane.start, end: lane.end ?? now, state: .working, effort: lane.effort)]
    }

    /// Koordinaten relativ zum Canvas; die Chat-ID ergänzt der Aufrufer.
    static func historyHit(x: Double, y: Double, width: Double, phases: [Phase],
                           lanes: [AgentLane], now: TimeInterval) -> HistoryHover? {
        guard x.isFinite, y.isFinite, width.isFinite, now.isFinite,
              width > 0, x >= 0, x <= width else { return nil }
        let time = now - HistoryBuilder.window + x / width * HistoryBuilder.window
        func contains(_ start: TimeInterval, _ end: TimeInterval) -> Bool {
            end > start && time >= start && (time < end || (time == now && end == now))
        }
        if y >= HistoryGeometry.top && y < HistoryGeometry.bandBottom {
            guard let phase = phases.first(where: { contains($0.start, $0.end) }) else { return nil }
            return HistoryHover(chatID: "", phase: phase, agentID: nil)
        }
        for number in 1...HistoryLanes.maximumCount {
            let top = HistoryGeometry.laneTop(number)
            guard y >= top && y < top + HistoryGeometry.laneHeight else { continue }
            guard let lane = lanes.first(where: {
                $0.lane == number && contains($0.start, $0.end ?? now)
            }) else { return nil }
            guard laneBlocks(lane, now: now).contains(where: { contains($0.start, $0.end ?? now) }) else {
                return nil
            }
            let phase = Phase(start: lane.start, end: lane.end ?? now, state: .working,
                              model: lane.model, effort: lane.effort, planning: false, promptOffset: nil)
            return HistoryHover(chatID: "", phase: phase, agentID: lane.agentID)
        }
        return nil
    }

    static func hoverStillValid(_ hover: HistoryHover, expanded: Set<String>, promptOnHover: Bool) -> Bool {
        expanded.contains(hover.chatID) && (hover.agentID != nil || promptOnHover)
    }

    static let rowHeight: Double = 40
    static let maxAgentRows = 8
    static let loadBlockHeight: Double = 60
    /// Dünne Legende der Verlauf-Streifen unten im Dashboard; zählt zur Fensterhöhe außerhalb der Liste
    /// (der Deckel rechnet „Fensterhöhe minus Liste“, die Zeile ist also schon eingerechnet).
    static let legendHeight: Double = 14

    /// Die Legende steht nur, solange irgendwo ein Verlauf-Streifen sichtbar ist.
    static func showsLegend(rows: [AgentRow]) -> Bool {
        rows.contains { if case .timeline = $0 { return true } else { return false } }
    }

    /// Gruppe ohne Hysterese. Codex und agy haben keinen Status: dort zählt die Tätigkeit.
    static func signal(_ chat: AgentChat) -> AgentGroup {
        if chat.kind == .leftRunning { return .leftRunning }
        if chat.status == .busy || chat.runningAgents > 0 || (chat.status == nil && chat.activity != nil) {
            return .working
        }
        if chat.activity == .waitingForUser || chat.activity == .asking { return .waiting }
        if chat.runCount > 0 { return .working }
        return .idle
    }

    private static func isListableAgent(_ agent: SubagentInfo) -> Bool {
        agent.tool != .codex || agent.model?.model != nil
    }

    /// Gruppen, darin Speicher absteigend, dann Name, dann id. Eingefroren (Zeiger in der Liste): Bekanntes an
    /// alter Stelle, Neues hinten. Aufgeklappte Hauptchats reservieren zwei Verlaufsplätze; danach bis zu
    /// `maxAgentRows` laufende Agenten, weitere als „more“-Zeile.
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
            if chat.role == .main || (isStandaloneRun(chat) && chat.history != nil) {
                result.append(.timeline(chatID: chat.id))
                result.append(.summary(chatID: chat.id))
            }
            let agents = chat.subagents.filter(isListableAgent)
            result += agents.prefix(maxAgentRows).map { .agent(chatID: chat.id, $0) }
            let hidden = agents.count - maxAgentRows
            if hidden > 0 {
                result.append(.more(chatID: chat.id, count: hidden))
            }
        }
        return result
    }

    /// Dauertexte aus den vom Modell gelieferten Minuten.
    static func sinceText(minutes: Int?) -> String? {
        guard let minutes else { return nil }
        if minutes < 1 { return "for <1 min" }
        if minutes < 60 { return "for \(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return "for \(hours) h" + (rest == 0 ? "" : " \(rest) min")
    }

    static func historyNow(_ now: Date, chats: [AgentChat]) -> TimeInterval? {
        guard chats.contains(where: { $0.history != nil }) else { return nil }
        return floor(now.timeIntervalSince1970 / 15) * 15
    }

    static func sinceMinutes(since: [String: Date], groups: [String: AgentGroup], now: Date) -> [String: Int] {
        since.reduce(into: [:]) { result, entry in
            if groups[entry.key] == .working || groups[entry.key] == .waiting {
                result[entry.key] = max(0, Int(now.timeIntervalSince(entry.value)) / 60)
            }
        }
    }

    /// Drei Fassungen der Unterzeile, von vollständig bis kompakt.
    static func details(_ chat: AgentChat, cores: Int, sinceMinutes: Int? = nil,
                        expanded: Bool = false) -> [[DetailPart]] {
        if chat.kind == .leftRunning {
            return Array(repeating: [DetailPart(text: "Left running · no chat attached")], count: 3)
        }
        let fullModel = ModelName.text(chat.model).map { DetailPart(text: $0) }
        let shortModel = chat.model?.model?.split(whereSeparator: { $0.isWhitespace }).first.map {
            DetailPart(text: String($0) + (chat.model?.effort.map { " · " + $0 } ?? ""))
        }
        let activity = chat.activity.map {
            DetailPart(text: $0.text, emphasized: $0 == .waitingForUser || $0 == .asking)
        }
        let child = Share.percent(cpuPercent: chat.childCPUPercent, cores: cores)
        let load = activity != nil && child >= 5 ? DetailPart(text: Share.label(child)) : nil
        // Codex-Läufe ohne Modell werden nicht gelistet, also auch nicht gezählt.
        let working = max(0, chat.workingAgents - chat.subagents.filter { !isListableAgent($0) }.count)
        let agents = !expanded && working > 0
            ? DetailPart(text: "\(working) agent" + (working == 1 ? "" : "s") + " working") : nil
        let since = sinceText(minutes: sinceMinutes).map { DetailPart(text: $0) }
        return [[fullModel, activity, load, agents, since].compactMap { $0 },
                [shortModel, activity, load, agents, since].compactMap { $0 },
                [shortModel, activity].compactMap { $0 }]
    }

    static func detail(_ chat: AgentChat, cores: Int, sinceMinutes: Int? = nil,
                       expanded: Bool = false) -> String {
        details(chat, cores: cores, sinceMinutes: sinceMinutes, expanded: expanded)[0]
            .map(\.text).joined(separator: " · ")
    }

    private static func dotTone(tool: AgentTool, model: String?) -> DotTone {
        if tool == .claude, let alias = ModelAlias.of(display: model), alias != .other {
            return .model(alias)
        }
        return .tool(tool)
    }

    static func chatDot(_ chat: AgentChat) -> ChatDot {
        guard case .chat(let tool) = chat.kind else { return .leftRunning }
        if chat.status == .busy || (chat.status == nil && chat.activity != nil) {
            return .working(dotTone(tool: tool, model: chat.model?.model))
        }
        if chat.activity == .waitingForUser || chat.activity == .asking { return .waiting }
        return .idle
    }

    static func remoteDot(_ agent: RemoteAgent) -> ChatDot {
        if agent.status == "busy" {
            return .working(dotTone(tool: AgentTool(rawValue: agent.tool) ?? .codex,
                                    model: ModelName.display(agent.model)))
        }
        return agent.status == "waiting" ? .waiting : .idle
    }

    static func legendTones(rows: [AgentRow], chats: [AgentChat], now: TimeInterval?) -> [ModelAlias] {
        var tones: Set<ModelAlias> = []
        for row in rows {
            switch row {
            case .chat(let chat):
                if case .working(.model(let model)) = chatDot(chat) { tones.insert(model) }
            case .remote(let row):
                if case .working(.model(let model)) = remoteDot(row.agent) { tones.insert(model) }
            case .timeline(let id):
                guard let now, let chat = chats.first(where: { $0.id == id }),
                      let history = chat.history else { continue }
                for phase in HistoryRules.phases(history, live: HistoryRules.live(for: chat),
                                                agentsRunning: chat.workingAgents > 0, now: now)
                    where phase.state == .working || phase.state == .delegated || phase.state == .waiting {
                    tones.insert(phase.model ?? .other)
                }
                for lane in history.lanes
                    where min(lane.end ?? now, now) > max(lane.start, now - HistoryBuilder.window) {
                    tones.insert(lane.model ?? .other)
                }
            default: break
            }
        }
        return [.fable, .opus, .sonnet, .haiku, .other].filter { tones.contains($0) }
    }

    static func agentDot(_ agent: SubagentInfo, lane: AgentLane?) -> DotTone {
        switch agent.tool {
        case .claude: return .model(ModelAlias.of(display: agent.model?.model) ?? .other)
        case .codex: return .tool(.codex)
        case .agy: return .tool(.agy)
        }
    }

    /// Nur sichtbare Punkte und Streifen tragen zur Legende bei; Werkzeugläufe sind keine Modelle.
    static func legendEntries(rows: [AgentRow], chats: [AgentChat], now: TimeInterval?) -> [DotTone] {
        var tones: [DotTone] = []
        func add(_ tone: DotTone) {
            guard tone != .tool(.claude), !tones.contains(tone) else { return }
            tones.append(tone)
        }
        for row in rows {
            switch row {
            case .chat(let chat):
                if case .working(let tone) = chatDot(chat) { add(tone) }
            case .remote(let row):
                if case .working(let tone) = remoteDot(row.agent) { add(tone) }
            case .agent(let id, let agent), .pastAgent(let id, let agent):
                let lane = chats.first { $0.id == id }?.history?.lanes.first { $0.agentID == agent.id }
                add(agentDot(agent, lane: lane))
            case .timeline(let id):
                guard let now, let chat = chats.first(where: { $0.id == id }),
                      let history = chat.history else { continue }
                let phases = HistoryRules.phases(history, live: HistoryRules.live(for: chat),
                                                agentsRunning: chat.workingAgents > 0, now: now)
                switch chat.kind {
                case .chat(.claude):
                    for phase in phases where phase.state == .working || phase.state == .delegated || phase.state == .waiting {
                        add(.model(phase.model ?? .other))
                    }
                case .chat(let tool):
                    if phases.contains(where: { $0.state == .working }) { add(.tool(tool)) }
                case .leftRunning: break
                }
                for lane in history.lanes
                    where min(lane.end ?? now, now) > max(lane.start, now - HistoryBuilder.window) {
                    if lane.tool == .claude { add(.model(lane.model ?? .other)) }
                    if case .tool(let tool) = lane.tone { add(.tool(tool)) }
                }
            default: break
            }
        }
        let order: [DotTone] = [.model(.fable), .model(.opus), .model(.sonnet), .model(.haiku),
                                .tool(.codex), .tool(.agy), .model(.other)]
        return order.filter { tones.contains($0) }
    }

    /// Erste Zeile: Werkzeug und Modell für Läufe, sonst Typ und Beschreibung.
    static func agentTitle(_ agent: SubagentInfo) -> (name: String, rest: String) {
        switch agent.tool {
        case .codex:
            guard let model = agent.model?.model else { return ("Codex", "") }
            let rest = [model, agent.model?.effort].compactMap { $0 }.joined(separator: " ")
            return ("Codex", rest)
        case .agy:
            return ("agy", "")
        case .claude:
            return (agent.type, agent.description)
        }
    }

    /// Zweite Zeile: bei Claude Modell und Stufe, mit Bahn Zeitraum, dann Tätigkeit.
    static func agentDetail(_ agent: SubagentInfo, lane: AgentLane? = nil,
                            zone: TimeZone = .current, now: TimeInterval? = nil) -> String {
        let span = lane.map {
            HistoryText.span($0.start, $0.end ?? now ?? Date().timeIntervalSince1970, running: true, zone: zone)
        }
        return [agent.tool == .claude ? ModelName.text(agent.model) : nil, span, lane?.segments.last?.state == .stale ? "No activity" : "Working"].compactMap { $0 }.joined(separator: " · ")
    }

    /// Beendete Agenten tragen Zeitraum und Dauer statt einer laufenden Tätigkeit.
    static func pastAgentDetail(_ agent: SubagentInfo, lane: AgentLane?,
                                zone: TimeZone = .current, now: TimeInterval? = nil) -> String {
        let span = lane.map {
            HistoryText.span($0.start, $0.end ?? now ?? Date().timeIntervalSince1970, running: false, zone: zone)
        }
        let parts = [agent.tool == .claude ? ModelName.text(agent.model) : nil, span].compactMap { $0 }
        return parts.isEmpty ? "Finished" : parts.joined(separator: " · ")
    }

    static func canExpand(_ chat: AgentChat) -> Bool {
        // Eigenständige Läufe laden ihren Verlauf erst beim Aufklappen.
        chat.role == .main || (isStandaloneRun(chat) && !chat.id.hasPrefix("codex-run:"))
            || chat.subagents.contains(where: isListableAgent)
    }

    static func isStandaloneRun(_ chat: AgentChat) -> Bool {
        chat.kind == .chat(.codex) && chat.parentID == nil
            && (chat.id.hasPrefix("codex-run:") || chat.id == "codex:\(chat.rootPID):\(chat.rootStartMicroseconds)")
    }

    /// R12: behält nur ids vorhandener, aufklappbarer Chats.
    static func pruneExpanded(_ expanded: Set<String>, chats: [AgentChat]) -> Set<String> {
        let open = Set(chats.filter { canExpand($0) }.map(\.id))
        return expanded.intersection(open)
    }

    // Sekunden bis zum automatischen Zuklappen nach dem Ende der Arbeitsphase.
    static let autoCollapseDelay: TimeInterval = 60

    // Aufrufer mit explizitem Zweier-Tupel behalten ihren Rückgabetyp.
    @_disfavoredOverload
    static func keepExpanded(current: Set<String>, chats: [AgentChat], groups: [String: AgentGroup],
                             collapsed: [String: AgentGroup])
        -> (expanded: Set<String>, collapsed: [String: AgentGroup]) {
        let next = keepExpanded(current: current, chats: chats, groups: groups, collapsed: collapsed,
                                openedByUser: [])
        return (next.expanded, next.collapsed)
    }

    static func keepExpanded(current: Set<String>, chats: [AgentChat], groups: [String: AgentGroup],
                             collapsed: [String: AgentGroup], openedByUser: Set<String> = [],
                             since: [String: Date] = [:], pending: [String: Date] = [:], now: Date = Date())
        -> (expanded: Set<String>, collapsed: [String: AgentGroup], openedByUser: Set<String>,
            pending: [String: Date]) {
        let collapsedNext = collapsed.filter { groups[$0.key] == $0.value }
        let chatIDs = Set(chats.map(\.id))
        let openedNext = openedByUser.intersection(chatIDs).filter { groups[$0] != .working }
        // Nur live arbeitende Chats klappen von selbst auf; wartende bleiben zu, bis der Nutzer sie öffnet.
        let auto = Set(chats.filter { groups[$0.id] == .working && canExpand($0) }.map(\.id))
        var open = current.union(auto).subtracting(collapsedNext.keys)
        var pendingNext: [String: Date] = [:]
        for id in open {
            guard let group = groups[id], group != .working, !openedNext.contains(id) else { continue }
            let start = pending[id] ?? since[id] ?? now
            if now.timeIntervalSince(start) >= autoCollapseDelay {
                open.remove(id)
            } else {
                pendingNext[id] = start
            }
        }
        let expanded = pruneExpanded(open, chats: chats)
        return (expanded, collapsedNext, openedNext, pendingNext.filter { expanded.contains($0.key) })
    }

    /// Aufklappzustand und Höhenbedarf entstehen gemeinsam, bevor das Modell sie veröffentlicht.
    static func expansionState(current: Set<String>, chats: [AgentChat], groups: [String: AgentGroup],
                               collapsed: [String: AgentGroup], keepExpanded: Bool, tab: AgentsTab,
                               report: AgentReport?, remoteStates: [RemoteHostState], reserve: AgentsReserve,
                               limit: Int, openedByUser: Set<String> = [], since: [String: Date] = [:],
                               pending: [String: Date] = [:], now: Date = Date())
        -> (expanded: Set<String>, collapsed: [String: AgentGroup], visibleRows: Int, reserve: AgentsReserve,
            openedByUser: Set<String>, pending: [String: Date]) {
        let next = keepExpanded
            ? Self.keepExpanded(current: current, chats: chats, groups: groups, collapsed: collapsed,
                                openedByUser: openedByUser, since: since, pending: pending, now: now)
            : (expanded: pruneExpanded(current, chats: chats), collapsed: [:],
               openedByUser: openedByUser, pending: [:])
        let count = visibleRows(tab: tab, report: report, remoteStates: remoteStates,
                                groups: groups, expanded: next.expanded, limit: limit)
        let needed = Self.needed(visibleRows: count, appsLine: report?.apps.contains { $0.footprint > 0 } == true)
        return (next.expanded, next.collapsed, count, reserve.grown(to: needed), next.openedByUser, next.pending)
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

    /// Ein Verlauf-Streifen folgt direkt auf seine Chat-Zeile.
    static func timelineExtraHeight(in rows: [AgentRow]) -> Double {
        var extraHeight = 0.0
        var parent: AgentChat?
        for row in rows {
            switch row {
            case .chat(let chat):
                parent = chat
            case .timeline(let chatID):
                let history = parent?.id == chatID ? parent?.history : nil
                let laneCount = history?.laneCount ?? HistoryLanes.minimumCount
                extraHeight += Double(HistoryGeometry.height(laneCount: laneCount)) - rowHeight
            default:
                parent = nil
            }
        }
        return extraHeight
    }

    /// Der Bildschirmdeckel lässt mindestens drei normale Zeilenhöhen Platz.
    /// Nur belegte Streifen-Zeilen brauchen die zusätzliche Höhe.
    static func listHeight(slots: Int, ceiling: Double, rows: [AgentRow] = []) -> Double {
        let height = Double(max(slots, 1)) * rowHeight + timelineExtraHeight(in: rows)
        return min(height, max(ceiling, 3 * rowHeight))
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

// Fern-Zeilen bleiben eigene Anzeigeobjekte ohne lokale Prozessrechte.
struct RemoteAgentRow: Equatable, Identifiable {
    let id: String
    let host: String
    let agent: RemoteAgent
}

enum AgentsTab: Equatable { case all, local, host(String) }

extension AgentsLayout {
    static let maxAllRows = 8
    static let maxAllRowsBoard = 40
    static let tabBarHeight: Double = 30
    static func remoteRows(alias: String, snapshot: RemoteSnapshot?) -> [RemoteAgentRow] {
        (snapshot?.agents ?? []).enumerated().map {
            RemoteAgentRow(id: "remote:\(alias):\($0.offset)", host: alias, agent: $0.element)
        }
    }
    static func tabs(enabledHosts: [String]) -> [AgentsTab] {
        enabledHosts.isEmpty ? [] : [.all, .local] + enabledHosts.map { .host($0) }
    }
    static func selectedTab(stored: String, enabledHosts: [String]) -> AgentsTab {
        if stored == "local" { return .local }
        return enabledHosts.first { stored == "host:\($0)" }.map { .host($0) } ?? .all
    }
    static func storageKey(_ tab: AgentsTab) -> String {
        switch tab {
        case .all: return "all"
        case .local: return "local"
        case .host(let alias): return "host:\(alias)"
        }
    }
    static func allRows(local: [AgentChat], groups: [String: AgentGroup], remote: [RemoteAgentRow], hosts: [String],
                        frozen: [String]?, expanded: Set<String> = [], limit: Int = maxAllRows) -> (rows: [AgentRow], more: Int) {
        func key(_ row: AgentRow) -> (AgentGroup, UInt64, String) {
            switch row {
            case .chat(let chat):
                return (chat.kind == .leftRunning ? .leftRunning : groups[chat.id] ?? .idle,
                        chat.footprint, label(chat).main)
            case .remote(let row):
                let group: AgentGroup = row.agent.status == "busy" ? .working
                    : (row.agent.status == "waiting" ? .waiting : .idle)
                return (group, row.agent.ram ?? 0, remoteLabel(row.agent))
            default: return (.idle, 0, row.id)
            }
        }
        let fresh = (local.map { AgentRow.chat($0) } + remote.map { .remote($0) }).sorted {
            let l = key($0), r = key($1)
            if l.0 != r.0 { return l.0 < r.0 }
            if l.1 != r.1 { return l.1 > r.1 }
            let order = l.2.localizedStandardCompare(r.2)
            if order != .orderedSame { return order == .orderedAscending }
            return $0.id < $1.id
        }
        let localIDs = Set(local.map(\.id))
        var seen: Set<String> = []
        let pinned = (frozen ?? []).filter {
            !$0.hasPrefix("remote:") && localIDs.contains($0) && seen.insert($0).inserted
        }
        let known = pinned.compactMap { id in fresh.first { $0.id == id } }
        let ordered = known + fresh.filter { !seen.contains($0.id) }
        func host(_ row: AgentRow) -> String {
            if case .remote(let remote) = row { return remote.host }
            return "local"
        }
        // Auswahl bleibt global und folgt der frischen Reihenfolge (wie `visibleRows` beim Öffnen), damit Festhalten
        // die Zahl der „more“-Zeilen je Rechner nicht ändert; Festhalten ordnet nur die gewählten Zeilen.
        // Bewusste Wahl: fällt ein Chat beim Messen aus den ersten `limit`, verschwindet er auch beim Festhalten.
        let chosen = Set(fresh.prefix(limit).map(\.id))
        let selected = ordered.filter { chosen.contains($0.id) }
        let hidden = fresh.dropFirst(limit)
        var hostIDs = ["local"] + hosts
        for remote in remote where !hostIDs.contains(remote.host) {
            hostIDs.append(remote.host)
        }
        var result: [AgentRow] = []
        for id in hostIDs {
            result.append(.host(id))
            for row in selected where host(row) == id {
                if case .chat(let chat) = row {
                    result += rows([chat], groups: groups, expanded: expanded, frozen: nil)
                } else {
                    result.append(row)
                }
            }
            let count = hidden.filter { host($0) == id }.count
            if count > 0 { result.append(.more(chatID: "host:\(id)", count: count)) }
        }
        return (result, hidden.count)
    }

    static func hostWorking(local: [AgentChat], remote: [RemoteAgentRow]) -> Int {
        let count = AgentsCounting.header(local: local, groups: [:], remote: remote)
        return count.chats + count.agents
    }

    static func remoteDetail(_ agent: RemoteAgent) -> String {
        var parts = [ModelName.display(agent.model), ModelName.effort(agent.effort)].compactMap { $0 }
        if let count = agent.subagents, count > 0 {
            parts.append("\(count) agent" + (count == 1 ? "" : "s") + " working")
        }
        return parts.joined(separator: " · ")
    }

    static func blockParts(_ rows: [AgentRow]) -> [ChatBlock] {
        func childID(_ row: AgentRow) -> String? {
            switch row {
            case .agent(let id, _), .more(let id, _), .timeline(let id), .summary(let id): return id
            default: return nil
            }
        }
        var parent: AgentChat?
        return rows.enumerated().map { index, row in
            let nextID = index + 1 < rows.count ? childID(rows[index + 1]) : nil
            switch row {
            case .chat(let chat):
                parent = chat
                return ChatBlock(part: nextID == chat.id ? .top : .single, dashed: chat.role == .main)
            case .remote:
                parent = nil
                return ChatBlock(part: .single, dashed: false)
            default:
                guard let chat = parent, childID(row) == chat.id else {
                    parent = nil
                    return ChatBlock(part: .none, dashed: false)
                }
                return ChatBlock(part: nextID == chat.id ? .middle : .bottom, dashed: chat.role == .main)
            }
        }
    }

    static func remoteLabel(_ agent: RemoteAgent) -> String {
        guard let project = agent.project, !project.isEmpty else { return agent.chat }
        return agent.chat.isEmpty || agent.chat == project ? project : "\(project) · \(agent.chat)"
    }
    static func toolCounts(local: [AgentChat], remote: [RemoteAgentRow]) -> [(tool: AgentTool, count: Int)] {
        let tools = local.compactMap { chat -> AgentTool? in
            if case .chat(let tool) = chat.kind { return tool }
            return nil
        } + remote.compactMap { AgentTool(rawValue: $0.agent.tool) }
        return [AgentTool.claude, .codex, .agy].map { tool in (tool, tools.filter { $0 == tool }.count) }
    }
    static func quitTarget(_ row: AgentRow, isLocal: Bool) -> AgentChat? {
        guard isLocal, case .chat(let chat) = row, chat.kind == .leftRunning else { return nil }
        return chat
    }
    static func needed(visibleRows: Int, appsLine: Bool) -> AgentsReserve {
        AgentsReserve(rows: max(1, visibleRows), appsLine: appsLine)
    }

    /// Dieselbe Rechnung beim Öffnen und beim Zeichnen: unabhängig von onAppear.
    static func visibleRows(tab: AgentsTab, report: AgentReport?, remoteStates: [RemoteHostState],
                            groups: [String: AgentGroup] = [:], expanded: Set<String> = [],
                            limit: Int = maxAllRows) -> Int {
        max(1, dashboardRows(tab: tab, report: report, remoteStates: remoteStates,
                             groups: groups, expanded: expanded, limit: limit).count)
    }

    static func dashboardRows(tab: AgentsTab, report: AgentReport?, remoteStates: [RemoteHostState],
                              groups: [String: AgentGroup], expanded: Set<String>, limit: Int) -> [AgentRow] {
        let local = report?.chats ?? []
        if tab == .local || (tab == .all && remoteStates.isEmpty) {
            return rows(local, groups: groups, expanded: expanded, frozen: nil)
        }
        switch tab {
        case .host(let alias):
            guard let state = remoteStates.first(where: { $0.alias == alias }),
                  state.status == .ok || state.status == .stale else { return [] }
            return remoteRows(alias: alias, snapshot: state.snapshot).map { .remote($0) }
        default:
            let remote = remoteStates.flatMap { state -> [RemoteAgentRow] in
                guard state.status == .ok || state.status == .stale else { return [] }
                return remoteRows(alias: state.alias, snapshot: state.snapshot)
            }
            return allRows(local: local, groups: groups, remote: remote, hosts: remoteStates.map(\.alias),
                           frozen: nil, expanded: expanded, limit: limit).rows
        }
    }
}
