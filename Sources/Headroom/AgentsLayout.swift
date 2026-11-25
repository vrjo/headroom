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
        for chat in chats where result[chat.id] == .waiting {
            if let end = chat.waitingSince { since[chat.id] = Date(timeIntervalSince1970: end) }
        }
        previousGroups = result
        lastWorking = remembered
        return result
    }
}

enum AgentRow: Equatable, Identifiable {
    case host(String)
    case remote(RemoteAgentRow)
    case solo(SoloWorker)
    case chat(AgentChat)
    case agent(chatID: String, SubagentInfo)
    case more(chatID: String, count: Int)
    case timeline(chatID: String)
    case summary(chatID: String)

    var id: String {
        switch self {
        case .host(let id): return "host:\(id)"
        case .remote(let row): return row.id
        case .solo(let worker): return worker.id
        case .chat(let chat): return chat.id
        case .agent(let chatID, let agent): return "\(chatID)/agent/\(agent.id)"
        case .more(let chatID, _): return "\(chatID)/more"
        case .timeline(let chatID): return "\(chatID)/timeline"
        case .summary(let chatID): return "\(chatID)/summary"
        }
    }
}

struct ChatBlock: Equatable {
    enum Part: Equatable { case none, single, top, middle, bottom }
    let part: Part
    let dashed: Bool
}

/// Höhenreserve für das angepinnte Board mit verzögertem Schrumpfen.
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

/// Ausschließlich Strukturwerte; Eingabetext bleibt im Zustand der Ansicht.
struct HistoryHover: Equatable {
    let chatID: String
    let phase: Phase?
    let agentID: String?
    var lane: Int? = nil
    var workerRole: String? = nil
    var workerHost: String? = nil
}

/// Alles, was über Reihenfolge und Höhe der Agentenliste entscheidet – rein, ohne Oberfläche,
/// damit es als Zustandstest belegbar ist.
enum AgentsLayout {
    /// Aufgabe je Worker-ID für die Hover-Zeile. Mehrdeutige Beschreibungen einer ID bleiben stumm.
    static func workerTasks(_ chat: AgentChat) -> [String: String] {
        let metadata = (chat.subagents + chat.pastAgents).filter {
            $0.tool == .claude && !$0.id.hasPrefix("solo:")
        }
        return Dictionary(grouping: metadata, by: \.id).compactMapValues { agents in
            let descriptions = Set(agents.map(\.description))
            guard descriptions.count == 1, let description = descriptions.first else { return nil }
            let roles = Set(agents.map(\.type))
            return workerTask(description, role: roles.count == 1 ? roles.first : nil)
        }
    }

    /// Erst das normalisierte Kurzlabel, sonst die bereits kurze Anzeige-Beschreibung (E21) nach Prüfung.
    static func workerTask(_ description: String, role: String?) -> String? {
        if let label = HistoryTaskLabel.fromTask(description) { return label }
        return displayTask(description, role: role)
    }

    private static let unsafeTaskCharacters = CharacterSet(charactersIn: "\\~@=<>`$|{}")
    private static let pathLikeTask = #"(?:^|\s)(?:/|~/)"#
    private static let privateTask = #"(?i)password|passwd|passwort|credential|secret|token|api[-_ ]?key|oauth|(?:private|ssh)[-_ ]?key|anmeldedaten|zugangsdaten|schlüssel|kundendaten|personendaten|\.(?:env|pem|key|p12|pfx)\b"#

    private static func displayTask(_ raw: String, role: String?) -> String? {
        guard !raw.contains("\n"), !raw.contains("\r") else { return nil }
        let text = QueryText.clean(raw, maxLength: Int.max)
        guard SecretRedaction.redact(text) == text, !text.contains(SecretRedaction.mark),
              text.rangeOfCharacter(from: unsafeTaskCharacters) == nil,
              text.range(of: pathLikeTask, options: .regularExpression) == nil,
              text.range(of: privateTask, options: .regularExpression) == nil else { return nil }
        let task = withoutRolePrefix(text, role: role)
        if let label = HistoryTaskLabel.fromTask(task) { return label }
        let label = QueryText.clean(task, maxLength: 40).trimmingCharacters(in: .whitespacesAndNewlines)
        return label.contains(where: { $0.isLetter }) ? label : nil
    }

    /// Entfernt genau ein Präfix „<Typ>:“, wenn es dem eigenen Worker-Typ entspricht und Text übrig bleibt.
    private static func withoutRolePrefix(_ text: String, role: String?) -> String {
        guard let role = role?.trimmingCharacters(in: .whitespacesAndNewlines), !role.isEmpty,
              let range = text.range(of: role + ":", options: [.anchored, .caseInsensitive]) else { return text }
        let rest = text[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? text : rest
    }

    static func chatTool(_ chat: AgentChat) -> AgentTool {
        if case .chat(let tool) = chat.kind { return tool }
        return .claude
    }

    static func deviceName(_ id: String) -> String {
        switch id {
        case "mac": return "Air"
        case "local": return LocalDeviceIdentity.label
        case "mbp": return "Pro"
        default: return id
        }
    }

    static func laneBlocks(_ lane: AgentLane, now: TimeInterval) -> [LaneSegment] {
        if !lane.segments.isEmpty { return lane.segments }
        guard lane.tool == .claude else { return [] }
        return [LaneSegment(start: lane.start, end: lane.end ?? now, state: .working, effort: lane.effort)]
    }

    static func lanePhase(_ lane: AgentLane, segment: LaneSegment, now: TimeInterval) -> Phase {
        let state: PhaseState = segment.state == .working ? .working : segment.state == .waiting ? .waiting : .stale
        return Phase(start: segment.start, end: segment.end ?? lane.end ?? now, state: state,
            model: ModelAlias.of(display: segment.model) ?? lane.model, effort: segment.effort ?? lane.effort,
            planning: false, promptOffset: nil, modelName: segment.model ?? lane.modelName,
            rolloutPrompt: segment.rolloutPromptOffset.map { RolloutPrompt(sourceID: lane.agentID, offset: $0) },
            taskLabel: segment.taskLabel)
    }

    static func lanesInWindow(_ lanes: [AgentLane], now: TimeInterval, minutes: Int) -> [AgentLane] {
        let runs = lanes.compactMap { lane -> AgentRun? in
            guard !lane.segments.isEmpty || lane.tool == .claude else { return nil }
            return AgentRun(agentID: lane.agentID, start: lane.start, end: lane.end,
                            running: lane.running, model: lane.model, effort: lane.effort,
                            tool: lane.tool, segments: lane.segments, modelName: lane.modelName,
                            workerName: lane.workerName, host: lane.host)
        }
        return HistoryBuilder.workerLanes(runs, now: now, window: Double(minutes) * 60)
    }

    static func visibleLanes(_ history: ChatHistory?, now: TimeInterval?, minutes: Int) -> HistoryLanes {
        let lanes = history?.lanes ?? []
        return HistoryLanes(lanes: now.map { lanesInWindow(lanes, now: $0, minutes: minutes) } ?? lanes)
    }

    /// Koordinaten relativ zum Canvas; die Chat-ID ergänzt der Aufrufer.
    static func historyHit(x: Double, y: Double, width: Double, phases: [Phase],
                           lanes: [AgentLane], now: TimeInterval, window: Double = HistoryBuilder.window, mainPro: Bool = false) -> HistoryHover? {
        guard x.isFinite, y.isFinite, width.isFinite, now.isFinite,
              width > 0, x >= 0, x <= width else { return nil }
        guard window.isFinite, window > 0 else { return nil }
        let time = now - window + x / width * window
        func contains(_ start: TimeInterval, _ end: TimeInterval) -> Bool {
            end > start && time >= start && (time < end || (time == now && end == now))
        }
        func containsProBar(_ start: TimeInterval, _ end: TimeInterval) -> Bool {
            let left = HistoryGeometry.x(start, now: now, width: width, window: window)
            let right = HistoryGeometry.x(end, now: now, width: width, window: window)
            return right > left && right - left < HistoryGeometry.proMinimumWidth
                && HistoryGeometry.barRange(left: left, right: right, width: width, pro: true).contains(x)
        }
        if y >= HistoryGeometry.top && y < HistoryGeometry.bandBottom {
            guard let phase = phases.last(where: {
                $0.state != .paused && (contains($0.start, $0.end) || (mainPro && containsProBar($0.start, $0.end)))
            }) else { return nil }
            return HistoryHover(chatID: "", phase: phase, agentID: nil)
        }
        let firstLaneTop = HistoryGeometry.laneTop(1)
        guard y >= firstLaneTop else { return nil }
        let stride = HistoryGeometry.laneHeight + HistoryGeometry.laneGap
        let row = (y - firstLaneTop) / stride
        guard row < Double(lanes.lazy.map(\.lane).max() ?? 0) else { return nil }
        let number = Int(row) + 1
        guard y < HistoryGeometry.laneTop(number) + HistoryGeometry.laneHeight else { return nil }
        let blocks = lanes.filter { $0.lane == number }.flatMap { lane in
            laneBlocks(lane, now: now).map { (lane, $0) }
        }
        // Minimum-width bars can overlap. The last painted slot is on top.
        guard let (lane, segment) = blocks.last(where: { lane, segment in
            let end = segment.end ?? lane.end ?? now
            return contains(segment.start, end) || (lane.isPro && containsProBar(segment.start, end))
        }) else { return nil }
        let phase = lanePhase(lane, segment: segment, now: now)
        return HistoryHover(chatID: "", phase: phase, agentID: lane.agentID, lane: lane.lane,
                            workerRole: lane.workerName ?? (lane.tool == .claude ? "Agent" : lane.tool == .codex ? "Codex" : "agy"),
                            workerHost: lane.host.map(deviceName))
    }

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
        if chat.runCount > 0 { return .working }
        return .idle
    }

    private static func isListableAgent(_ agent: SubagentInfo) -> Bool {
        agent.finishedAt == nil && (agent.tool != .codex || agent.model?.model != nil || agent.workerRole != nil)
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
        if minutes < 1 { return "seit <1 Min." }
        if minutes < 60 { return "seit \(minutes) Min." }
        let hours = minutes / 60, rest = minutes % 60
        return "seit \(hours) Std." + (rest == 0 ? "" : " \(rest) Min.")
    }

    static func historyNow(_ now: Date, chats: [AgentChat]) -> TimeInterval? {
        guard chats.contains(where: { $0.history != nil }) else { return nil }
        let time = now.timeIntervalSince1970
        let tick = floor(time / 15) * 15
        var latestProvisionalSample = tick
        for chat in chats {
            guard let history = chat.history else { continue }
            // Clipping at the tick would give a newly started running lane no width.
            if history.lanes.contains(where: { $0.running && $0.start >= tick && $0.start < time }) {
                return time
            }
            // Worker-only Claude history stores its observation time in loadedFrom.
            if chat.kind == .chat(.claude), history.phases.isEmpty, history.lastEvent == nil,
               !history.lanes.isEmpty, let sample = history.loadedFrom,
               sample > latestProvisionalSample, sample <= time {
                latestProvisionalSample = sample
            }
        }
        // A short completed worker can start and end within the current tick.
        let latestWorkerEnd = chats.lazy.flatMap(\.pastAgents).compactMap(\.finishedAt)
            .filter { $0 > tick && $0 <= time }.max() ?? tick
        let latestDesktopPhaseEnd = chats.lazy.filter { $0.desktopURL != nil }
            .compactMap { $0.history?.phases.last?.end }.filter { $0 > tick && $0 <= time }.max() ?? tick
        return max(latestProvisionalSample, latestWorkerEnd, latestDesktopPhaseEnd)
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
            return Array(repeating: [DetailPart(text: "Läuft weiter · kein Chat verbunden")], count: 3)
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
        // Codex-Läufe ohne Modell oder Rolle werden nicht gelistet.
        let working = max(0, chat.workingAgents - chat.subagents.filter { !isListableAgent($0) }.count)
        let agents = !expanded && working > 0
            ? DetailPart(text: "\(working) Agent" + (working == 1 ? "" : "en") + " aktiv") : nil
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

    static func agentDot(_ agent: SubagentInfo, lane: AgentLane?) -> DotTone {
        switch agent.tool {
        case .claude: return .model(ModelAlias.of(display: agent.model?.model) ?? .other)
        case .codex: return .tool(.codex)
        case .agy: return .tool(.agy)
        }
    }

    /// Erste Zeile: Werkzeug und Modell für Läufe, sonst Typ und Beschreibung.
    static func agentTitle(_ agent: SubagentInfo) -> (name: String, rest: String) {
        if let host = agent.host {
            let device = deviceName(host)
            return (agent.type, [device, agent.model?.model ?? "Unbekanntes Modell", agent.model?.effort]
                .compactMap { $0 }.joined(separator: " · "))
        }
        switch agent.tool {
        case .codex:
            if let role = agent.workerRole {
                let details = ["Codex", agent.model?.model, agent.model?.effort].compactMap { $0 }
                return (role, details.joined(separator: " "))
            }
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
        let status: String
        switch lane?.segments.last?.state {
        case .stale: status = "Keine Aktivität"
        case .waiting: status = "Wartet"
        default: status = "Aktiv"
        }
        let span = lane.map {
            HistoryText.span($0.start, $0.end ?? now ?? Date().timeIntervalSince1970, running: true, zone: zone)
        }
        return [agent.tool == .claude ? ModelName.text(agent.model) : nil, span, status].compactMap { $0 }.joined(separator: " · ")
    }

    static func canExpand(_ chat: AgentChat) -> Bool {
        // Eigenständige Läufe laden ihren Verlauf erst beim Aufklappen.
        chat.role == .main || isStandaloneRun(chat)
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

    static func keepExpandedHelp(enabled: Bool) -> String {
        enabled
            ? "Automatisches Aufklappen aktiver Chats ausschalten."
            : "Aktive Chats automatisch aufklappen. Einzelne Chats lassen sich weiter zuklappen."
    }

    // Sekunden bis zum automatischen Zuklappen nach dem Ende der Arbeitsphase.
    static let autoCollapseDelay: TimeInterval = 300
    static let recentWorkWindow: TimeInterval = 15 * 60

    static func isRecentWork(_ timestamp: TimeInterval, now: TimeInterval) -> Bool {
        timestamp > now - recentWorkWindow && timestamp <= now
    }

    static func isRecentlyActiveChat(_ chat: AgentChat, at now: TimeInterval) -> Bool {
        if AgentsCounting.liveChat(chat, at: now) { return true }
        if chat.pastAgents.contains(where: { $0.finishedAt.map { isRecentWork($0, now: now) } == true }) {
            return true
        }
        guard let history = chat.history else { return false }
        if history.phases.contains(where: { $0.state == .working && isRecentWork($0.end, now: now) }) {
            return true
        }
        return history.lanes.contains { lane in
            if lane.segments.isEmpty {
                return lane.end.map { isRecentWork($0, now: now) } == true
            }
            return lane.segments.contains { segment in
                segment.state == .working && segment.end.map { isRecentWork($0, now: now) } == true
            }
        }
    }

    static func showsChatMemory(_ chat: AgentChat, sinceMinutes: Int?) -> Bool {
        if chat.id.hasPrefix("agy-desktop:") { return chat.footprint > 0 }
        if chat.desktopURL != nil { return false }
        if chat.rootPID > 0 && chat.footprint == 0 { return true }
        return !(chat.role == .main && chat.activity == .waitingForUser && sinceMinutes != nil)
    }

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
                             since: [String: Date] = [:], pending: [String: Date] = [:], now: Date = Date(),
                             keepExpanded: Bool = true, lastWorkByChat: [String: TimeInterval] = [:])
        -> (expanded: Set<String>, collapsed: [String: AgentGroup], openedByUser: Set<String>,
            pending: [String: Date]) {
        let time = now.timeIntervalSince1970
        let expandable = chats.filter { $0.kind != .leftRunning && canExpand($0) }
        let chatIDs = Set(expandable.map(\.id))
        let recent = Set(expandable.filter { chat in
            lastWorkByChat[chat.id].map { isRecentWork($0, now: time) } == true
                || chat.pastAgents.contains { $0.finishedAt.map { isRecentWork($0, now: time) } == true }
        }.map(\.id))
        let collapsedNext = collapsed.filter { id, group in
            chatIDs.contains(id) && (recent.contains(id) || (keepExpanded && groups[id] == group))
        }
        let openedNext = openedByUser.intersection(chatIDs)
        let working = keepExpanded ? chatIDs.filter { groups[$0] == .working } : []
        let retained = keepExpanded ? current.intersection(chatIDs) : []
        var open = recent.union(working).union(openedNext).union(retained).subtracting(collapsedNext.keys)
        var pendingNext: [String: Date] = [:]
        for id in retained.intersection(open).subtracting(working).subtracting(openedNext) {
            guard groups[id] != nil else { continue }
            let start = pending[id] ?? since[id] ?? now
            if now.timeIntervalSince(start) >= autoCollapseDelay && !recent.contains(id) {
                open.remove(id)
            } else {
                pendingNext[id] = start
            }
        }
        return (open, collapsedNext, openedNext, pendingNext)
    }

    /// Aufklappzustand und Höhenbedarf entstehen gemeinsam, bevor das Modell sie veröffentlicht.
    static func expansionState(current: Set<String>, chats: [AgentChat], groups: [String: AgentGroup],
                               collapsed: [String: AgentGroup], keepExpanded: Bool, tab: AgentsTab,
                               report: AgentReport?, remoteStates: [RemoteHostState], reserve: AgentsReserve,
                               limit: Int, openedByUser: Set<String> = [], since: [String: Date] = [:],
                               pending: [String: Date] = [:], now: Date = Date(),
                               lastWorkByChat: [String: TimeInterval]? = nil)
        -> (expanded: Set<String>, collapsed: [String: AgentGroup], visibleRows: Int, reserve: AgentsReserve,
            openedByUser: Set<String>, pending: [String: Date]) {
        let next = Self.keepExpanded(current: current, chats: chats, groups: groups, collapsed: collapsed,
                                     openedByUser: openedByUser, since: since, pending: pending, now: now,
                                     keepExpanded: keepExpanded, lastWorkByChat: lastWorkByChat ?? report?.lastWorkByChat ?? [:])
        let count = visibleRows(tab: tab, report: report, remoteStates: remoteStates,
                                groups: groups, expanded: next.expanded, limit: limit, includeSoloWorkers: false)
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

    static func visibleModelSwitches(_ history: ChatHistory?, now: TimeInterval?, minutes: Int) -> [ModelSwitch] {
        guard let now, let history else { return [] }
        let left = now - Double(minutes) * 60
        return history.modelSwitches.reversed().filter { $0.time >= left && $0.time <= now }
    }

    /// Ein Verlauf-Streifen folgt direkt auf seine Chat-Zeile.
    static func timelineExtraHeight(in rows: [AgentRow], now: TimeInterval? = nil, minutes: Int = 60) -> Double {
        var extraHeight = 0.0
        var parent: AgentChat?
        for row in rows {
            switch row {
            case .chat(let chat):
                parent = chat
            case .timeline(let chatID):
                let history = parent?.id == chatID ? parent?.history : nil
                let laneCount = visibleLanes(history, now: now, minutes: minutes).count
                let switches = visibleModelSwitches(history, now: now, minutes: minutes)
                extraHeight += Double(HistoryGeometry.height(laneCount: laneCount, modelSwitchCount: switches.count)) - rowHeight
            case .summary:
                extraHeight += Double(HistoryGeometry.summaryHeight) - rowHeight
            default:
                parent = nil
            }
        }
        return extraHeight
    }

    /// Der Bildschirmdeckel lässt mindestens drei normale Zeilenhöhen Platz.
    /// Nur belegte Streifen-Zeilen brauchen die zusätzliche Höhe.
    static func listHeight(slots: Int, ceiling: Double, rows: [AgentRow] = [],
                           now: TimeInterval? = nil, minutes: Int = 60) -> Double {
        let height = Double(max(slots, 1)) * rowHeight + timelineExtraHeight(in: rows, now: now, minutes: minutes)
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
    static func peerAlias(localDevice: String = LocalDeviceIdentity.label) -> String {
        localDevice == "Pro" ? "mac" : "mbp"
    }

    static func soloHost(_ worker: SoloWorker, localDevice: String = LocalDeviceIdentity.label) -> String {
        let localAlias = localDevice == "Pro" ? "mbp" : "mac"
        switch worker.host {
        case "local", localAlias, localDevice: return "local"
        case "Air": return "mac"
        case "Pro": return "mbp"
        default: return worker.host
        }
    }

    static func dashboardHosts(_ configured: [String], workers: [SoloWorker], knownHosts: [String] = [],
                               localDevice: String = LocalDeviceIdentity.label) -> [String] {
        var seen = Set(configured).union(["local"])
        return configured + Set(knownHosts + workers.map { soloHost($0, localDevice: localDevice) }).sorted()
            .filter { seen.insert($0).inserted }
    }

    static func soloRows(_ workers: [SoloWorker], host: String,
                         localDevice: String = LocalDeviceIdentity.label) -> [AgentRow] {
        workers.filter { $0.job.ended == nil && soloHost($0, localDevice: localDevice) == host }.map { .solo($0) }
    }

    static func proHistoryHost(tab: AgentsTab, hasHostTabs: Bool, localDevice: String = LocalDeviceIdentity.label) -> String? {
        if localDevice == "Pro" {
            return tab == .local || (tab == .all && !hasHostTabs) ? "local" : nil
        }
        return tab == .host("mbp") ? "mbp" : nil
    }

    static func soloHistory(_ workers: [SoloWorker], host: String, now: TimeInterval, minutes: Int,
                            localDevice: String = LocalDeviceIdentity.label) -> [SoloWorker] {
        let left = now - Double(minutes) * 60
        return workers.filter {
            guard soloHost($0, localDevice: localDevice) == host, let end = $0.job.ended else { return false }
            return end > left && end <= now
        }.sorted { ($0.job.ended ?? 0, $0.id) > ($1.job.ended ?? 0, $1.id) }
    }

    static func allRows(local: [AgentChat], groups: [String: AgentGroup], remote: [RemoteAgentRow], hosts: [String],
                        frozen: [String]?, expanded: Set<String> = [], limit: Int = maxAllRows,
                        workers: [SoloWorker] = [], localDevice: String = LocalDeviceIdentity.label)
        -> (rows: [AgentRow], more: Int) {
        func key(_ row: AgentRow) -> (AgentGroup, UInt64, String) {
            switch row {
            case .chat(let chat):
                return (chat.kind == .leftRunning ? .leftRunning : groups[chat.id] ?? .idle,
                        chat.footprint, label(chat).main)
            case .remote(let row):
                let group: AgentGroup = (row.agent.status == "busy" || row.agent.status == nil) ? .working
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
        var hostIDs = ["local"] + dashboardHosts(hosts, workers: workers, localDevice: localDevice)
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
            result += soloRows(workers, host: id, localDevice: localDevice)
        }
        return (result, hidden.count)
    }

    static func hostWorking(local: [AgentChat], remote: [RemoteAgentRow], workers: [SoloWorker] = []) -> Int {
        let count = AgentsCounting.header(local: local, groups: [:], remote: remote, workers: workers)
        return count.chats + count.agents
    }

    static func remoteDetail(_ agent: RemoteAgent) -> String {
        var parts = [ModelName.display(agent.model), ModelName.effort(agent.effort)].compactMap { $0 }
        if agent.status == "waiting" { parts.append("Wartet auf dich") }
        if let count = agent.subagents, count > 0 {
            parts.append("\(count) Agent" + (count == 1 ? "" : "en") + " aktiv")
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
            case .remote, .solo:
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
    static func toolCounts(local: [AgentChat], remote: [RemoteAgentRow], workers: [SoloWorker] = [],
                           orchestratorWorkers: [OrchestratorWorkerStatus] = []) -> [(tool: AgentTool, count: Int)] {
        let tools = local.compactMap { chat -> AgentTool? in
            if case .chat(let tool) = chat.kind { return tool }
            return nil
        } + remote.compactMap { AgentTool(rawValue: $0.agent.tool) }
            + workers.filter { $0.job.ended == nil }.map(\.tool)
            + orchestratorWorkers.filter { $0.endedAt == nil }.map(\.tool)
        return [AgentTool.claude, .codex, .agy].map { tool in (tool, tools.filter { $0 == tool }.count) }
    }
    static func quitTarget(_ row: AgentRow, isLocal: Bool) -> AgentChat? {
        guard isLocal, case .chat(let chat) = row, chat.kind == .leftRunning else { return nil }
        return chat
    }
    static func needed(visibleRows: Int, appsLine: Bool) -> AgentsReserve {
        AgentsReserve(rows: max(1, visibleRows), appsLine: appsLine)
    }

    static func visibleRows(tab: AgentsTab, report: AgentReport?, remoteStates: [RemoteHostState],
                            groups: [String: AgentGroup] = [:], expanded: Set<String> = [],
                            limit: Int = maxAllRows, includeSoloWorkers: Bool = true) -> Int {
        max(1, dashboardRows(tab: tab, report: report, remoteStates: remoteStates,
                             groups: groups, expanded: expanded, limit: limit, includeSoloWorkers: includeSoloWorkers).count)
    }

    static func dashboardRows(tab: AgentsTab, report: AgentReport?, remoteStates: [RemoteHostState],
                              groups: [String: AgentGroup], expanded: Set<String>, limit: Int,
                              localDevice: String = LocalDeviceIdentity.label, includeSoloWorkers: Bool = true) -> [AgentRow] {
        let local = report?.chats ?? []
        // Worker rows are sized by the view per device, independently of the board's shared reserve.
        let workers = includeSoloWorkers ? report?.soloWorkers ?? [] : []
        let hosts = dashboardHosts(remoteStates.map(\.alias), workers: workers,
                                   knownHosts: report?.soloHosts ?? [], localDevice: localDevice)
        if tab == .local || (tab == .all && hosts.isEmpty) {
            return rows(local, groups: groups, expanded: expanded, frozen: nil)
                + soloRows(workers, host: "local", localDevice: localDevice)
        }
        let remote = remoteStates.flatMap { state -> [RemoteAgentRow] in
            guard state.status == .ok else { return [] }
            return remoteRows(alias: state.alias, snapshot: state.snapshot)
        }
        if case .host(let alias) = tab {
            return remote.filter { $0.host == alias }.map { .remote($0) }
                + soloRows(workers, host: alias, localDevice: localDevice)
        }
        return allRows(local: local, groups: groups, remote: remote, hosts: hosts, frozen: nil,
                       expanded: expanded, limit: limit, workers: workers, localDevice: localDevice).rows
    }
}
