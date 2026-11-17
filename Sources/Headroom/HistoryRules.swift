import Foundation

/// Im Builder ist delegated zunächst ein Kandidat; Agentenläufe entscheiden erst bei der Ausgabe.
enum PhaseState: Equatable { case working, waiting, delegated, paused, stale, notLoaded }

struct Phase: Equatable {
    var start: TimeInterval
    var end: TimeInterval
    var state: PhaseState
    var model: ModelAlias?
    var effort: Effort?
    var planning: Bool
    var promptOffset: Int64?
}

struct LaneSegment: Equatable {
    enum State: Equatable { case working, waiting, stale }
    var start: TimeInterval
    var end: TimeInterval?
    var state: State = .working
    var effort: Effort? = nil
    var model: String? = nil
}

struct RunTotal: Equatable {
    let name: String
    let seconds: TimeInterval
}

struct AgentRun: Equatable {
    let agentID: String
    var start: TimeInterval
    var end: TimeInterval?
    var running: Bool
    var model: ModelAlias?
    var effort: Effort?
    var tool: AgentTool = .claude
    var segments: [LaneSegment] = []
}

struct AgentLane: Equatable {
    let agentID: String
    let lane: Int
    let start: TimeInterval
    let end: TimeInterval?
    let running: Bool
    let model: ModelAlias?
    let effort: Effort?
    var tool: AgentTool = .claude
    var segments: [LaneSegment] = []
}

extension AgentLane {
    var tone: DotTone {
        switch tool {
        case .claude: return .model(model ?? .other)
        case .codex: return .tool(.codex)
        case .agy: return .tool(.agy)
        }
    }
}

extension ModelAlias {
    static func of(display: String?) -> ModelAlias? {
        guard let display, !display.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return QueryState.modelAlias(display).flatMap(Self.init(rawValue:)) ?? .other
    }
}

struct HistoryLanes: Equatable {
    static let minimumCount = 3
    static let maximumCount = 8

    var lanes: [AgentLane] = []
    var hiddenAgents = 0

    var count: Int {
        min(Self.maximumCount, max(Self.minimumCount, lanes.lazy.map(\.lane).max() ?? 0))
    }
}

struct ChatHistory: Equatable {
    var phases: [Phase] = []
    var lastEvent: TimeInterval? = nil
    var lastEndedTurn = false
    var lastModel: ModelAlias? = nil
    var lastEffort: Effort? = nil
    var lastPlanning = false
    var lastPrompt: Int64? = nil
    var agentLanes = HistoryLanes()
    var loadedFrom: TimeInterval? = nil
    var runTotals: [RunTotal] = []

    var lanes: [AgentLane] {
        get { agentLanes.lanes }
        set { agentLanes.lanes = newValue }
    }
    var hiddenAgents: Int {
        get { agentLanes.hiddenAgents }
        set { agentLanes.hiddenAgents = newValue }
    }
    var laneCount: Int { agentLanes.count }
}

/// Nur Strukturwerte: kein Dateiinhalt und keine an jetzt gebundene offene Phase im Cache.
struct HistoryBuilder: Equatable {
    static let window: TimeInterval = 3600
    static let maxPhases = 400
    static let minPhase: TimeInterval = 5
    static let waitCap: TimeInterval = 300
    static let staleAfter: TimeInterval = 600

    var loadedFrom: TimeInterval? = nil
    private(set) var phases: [Phase] = []
    private var lastEvent: TimeInterval? = nil
    private var lastEndedTurn = false
    private var lastModel: ModelAlias? = nil
    private var lastEffort: Effort? = nil
    private var lastPlanning = false
    private var lastPrompt: Int64? = nil

    mutating func add(_ record: ScanRecord, now: TimeInterval) {
        guard record.kind == .user || record.kind == .assistant,
              let time = record.time, !record.sidechain else { return }
        let timeClamped = min(max(time, lastEvent ?? time), now)
        let assistant = record.kind == .assistant
        let model = assistant ? record.model ?? lastModel : lastModel
        let effort = assistant && record.model != nil ? record.effort : lastEffort

        if let start = lastEvent, start < timeClamped {
            let state: PhaseState
            if assistant || record.toolResult {
                state = .working
            } else if record.isInput {
                state = lastEndedTurn ? .waiting : .paused
            } else {
                state = lastEndedTurn ? .delegated : .paused
            }
            let active = state == .working || state == .delegated
            var phase = Phase(start: start, end: timeClamped, state: state, model: model, effort: effort,
                              planning: active && lastPlanning, promptOffset: active ? lastPrompt : nil)
            if state == .waiting && timeClamped - start > Self.waitCap {
                phase.end = start + Self.waitCap
                append(phase)
                phase.start = phase.end
                phase.end = timeClamped
                phase.state = .paused
            }
            append(phase)
        }
        if assistant, let model = record.model {
            lastModel = model
            lastEffort = record.effort
        }
        if record.isInput {
            lastPlanning = record.plan == true
            lastPrompt = record.offset
        }
        lastEvent = timeClamped
        lastEndedTurn = assistant && record.endTurn
        phases.removeAll { $0.end < now - Self.window }
        if phases.count > Self.maxPhases { phases.removeFirst(phases.count - Self.maxPhases) }
    }

    private mutating func append(_ phase: Phase) {
        if let last = phases.last, last.joins(phase) {
            phases[phases.count - 1].end = phase.end
        } else {
            phases.append(phase)
        }
    }

    func history(runs: [AgentRun], now: TimeInterval) -> ChatHistory {
        var result = ChatHistory(phases: phases, lastEvent: lastEvent, lastEndedTurn: lastEndedTurn,
                                 lastModel: lastModel, lastEffort: lastEffort, lastPlanning: lastPlanning,
                                 lastPrompt: lastPrompt, loadedFrom: loadedFrom)
        result.phases = phases.compactMap { stored in
            guard stored.start < now, stored.end >= now - Self.window else { return nil }
            var phase = stored
            phase.end = min(phase.end, now)
            if phase.state == .delegated && !runs.contains(where: {
                $0.start < phase.end && ($0.end ?? .infinity) > phase.start
            }) {
                phase.state = .paused
                phase.planning = false
                phase.promptOffset = nil
            }
            return phase
        }
        // Kurze Abschnitte übernehmen die Merkmale des Vorgängers, am linken Rand des Nachfolgers.
        var index = 0
        while index < result.phases.count {
            if result.phases[index].end - result.phases[index].start < Self.minPhase {
                if index > 0 {
                    result.phases[index - 1].end = result.phases[index].end
                    result.phases.remove(at: index)
                    continue
                } else if result.phases.count > 1 {
                    result.phases[1].start = result.phases[0].start
                    result.phases.removeFirst()
                    continue
                }
            }
            index += 1
        }
        var merged: [Phase] = []
        for phase in result.phases {
            if let last = merged.last, last.joins(phase) {
                merged[merged.count - 1].end = phase.end
            } else {
                merged.append(phase)
            }
        }
        result.phases = merged

        var ends = [TimeInterval](repeating: -.infinity, count: HistoryLanes.maximumCount)
        let visibleRuns = runs.filter { $0.end == nil || ($0.end ?? 0) >= now - Self.window }
            .sorted { $0.start == $1.start ? $0.agentID < $1.agentID : $0.start < $1.start }
        for run in visibleRuns {
            guard let lane = ends.firstIndex(where: { $0 <= run.start }) else {
                result.hiddenAgents += 1
                continue
            }
            ends[lane] = run.end ?? .infinity
            let segments = run.segments.compactMap { stored -> LaneSegment? in
                let left = now - Self.window
                if let end = stored.end, end < left { return nil }
                var segment = stored
                segment.start = max(left, segment.start)
                if let end = segment.end { segment.end = min(end, now) }
                return segment
            }
            result.lanes.append(AgentLane(agentID: run.agentID, lane: lane + 1, start: run.start,
                                         end: run.end, running: run.running, model: run.model, effort: run.effort,
                                         tool: run.tool, segments: segments))
        }
        return result
    }
}

private extension Phase {
    func joins(_ next: Phase) -> Bool {
        end == next.start && state == next.state && model == next.model && effort == next.effort
            && planning == next.planning && promptOffset == next.promptOffset
    }
}

enum LiveState: Equatable { case working, waiting, idle }
struct ModelMinutes: Equatable {
    let model: ModelAlias
    let effort: Effort?
    let seconds: TimeInterval
}
struct HistorySummary: Equatable {
    var models: [ModelMinutes]
    var waited: TimeInterval
    var delegated: TimeInterval
    var paused: TimeInterval
}

enum HistoryRules {
    static func live(for chat: AgentChat) -> LiveState {
        if chat.activity == .waitingForUser || chat.activity == .asking { return .waiting }
        return chat.status == .busy ? .working : .idle
    }

    static func phases(_ history: ChatHistory, live: LiveState, agentsRunning: Bool,
                       now: TimeInterval) -> [Phase] {
        let left = now - HistoryBuilder.window
        var result: [Phase] = []
        if let loaded = history.loadedFrom, loaded > left {
            result.append(Phase(start: left, end: loaded, state: .notLoaded, model: nil, effort: nil,
                                planning: false, promptOffset: nil))
        }
        result += history.phases
        if let start = history.lastEvent, start < now {
            let state: PhaseState
            switch live {
            case .working: state = .working
            case .waiting: state = .waiting
            case .idle: state = agentsRunning ? .delegated : .paused
            }
            let active = state == .working || state == .delegated
            var open = Phase(start: start, end: now, state: state, model: history.lastModel,
                             effort: history.lastEffort, planning: active && history.lastPlanning,
                             promptOffset: active ? history.lastPrompt : nil)
            let cap: TimeInterval? = state == .working ? HistoryBuilder.staleAfter
                : state == .waiting ? HistoryBuilder.waitCap : nil
            if let cap, now - start > cap {
                open.end = start + cap
                result.append(open)
                open.start = open.end
                open.end = now
                open.state = state == .working ? .stale : .paused
                open.planning = false
                open.promptOffset = nil
            }
            result.append(open)
        }
        return result.compactMap { phase in
            var clipped = phase
            clipped.start = max(left, phase.start)
            clipped.end = min(now, phase.end)
            return clipped.start < clipped.end ? clipped : nil
        }
    }

    static func summary(_ phases: [Phase]) -> HistorySummary {
        var result = HistorySummary(models: [], waited: 0, delegated: 0, paused: 0)
        for phase in phases {
            let seconds = max(0, phase.end - phase.start)
            switch phase.state {
            case .working:
                let model = phase.model ?? .other
                if let index = result.models.firstIndex(where: { $0.model == model && $0.effort == phase.effort }) {
                    result.models[index] = ModelMinutes(model: model, effort: phase.effort,
                                                        seconds: result.models[index].seconds + seconds)
                } else {
                    result.models.append(ModelMinutes(model: model, effort: phase.effort, seconds: seconds))
                }
            case .waiting: result.waited += seconds
            case .delegated: result.delegated += seconds
            case .paused: result.paused += seconds
            case .stale, .notLoaded: break
            }
        }
        return result
    }
}

enum HistoryText {
    // Ein gemeinsamer Formatter; die Sperre hält auch Aufrufe mit verschiedenen Zeitzonen zusammen.
    private static let lock = NSLock()
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func clock(_ time: TimeInterval, zone: TimeZone = .current) -> String {
        lock.lock()
        defer { lock.unlock() }
        formatter.timeZone = zone
        return formatter.string(from: Date(timeIntervalSince1970: time))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        guard seconds >= 60 else { return "<1 min" }
        let minutes = Int((seconds / 60).rounded())
        guard minutes >= 60 else { return "\(minutes) min" }
        let rest = minutes % 60
        return "\(minutes / 60) h" + (rest == 0 ? "" : " \(rest) min")
    }

    static func span(_ start: TimeInterval, _ end: TimeInterval, running: Bool,
                     zone: TimeZone = .current) -> String {
        let time = running ? "since \(clock(start, zone: zone))"
            : "\(clock(start, zone: zone))–\(clock(end, zone: zone))"
        return "\(time) (\(duration(end - start)))"
    }

    /// Summenzeile ohne Stufe: je Modell eine Minutenangabe (gleiche Modelle mit verschiedenen Stufen
    /// werden zusammengezählt, Reihenfolge = erstes Auftreten). Die Stufe zeigt der Hover.
    static func summaryLine(_ summary: HistorySummary) -> String {
        var order: [ModelAlias] = []
        var seconds: [ModelAlias: TimeInterval] = [:]
        for entry in summary.models where entry.seconds > 0 {
            if seconds[entry.model] == nil { order.append(entry.model) }
            seconds[entry.model, default: 0] += entry.seconds
        }
        var parts = order.map { "\($0.display) \(duration(seconds[$0] ?? 0))" }
        for (name, seconds) in [("delegated", summary.delegated), ("waited for you", summary.waited), ("paused", summary.paused)] {
            if seconds > 0 { parts.append("\(name) \(duration(seconds))") }
        }
        return parts.isEmpty ? "No activity in the last hour" : parts.joined(separator: " · ")
    }

    /// Kürzere Summen behalten die Modellreihenfolge und zählen Stufen zusammen.
    static func summaryLines(_ summary: HistorySummary) -> [String] {
        let full = summaryLine(summary)
        var order: [ModelAlias] = []
        var seconds: [ModelAlias: TimeInterval] = [:]
        for entry in summary.models where entry.seconds > 0 {
            if seconds[entry.model] == nil { order.append(entry.model) }
            seconds[entry.model, default: 0] += entry.seconds
        }
        let ranked = order.enumerated().sorted {
            let lhs = seconds[$0.element, default: 0], rhs = seconds[$1.element, default: 0]
            return lhs == rhs ? $0.offset < $1.offset : lhs > rhs
        }.prefix(2).map(\.element)
        func compact(_ models: [ModelAlias], delegated: Bool) -> String {
            var parts: [String] = []
            if !models.isEmpty {
                parts.append(models.map { model in
                    let value = seconds[model, default: 0]
                    let minutes = value < 60 ? "<1" : String(Int((value / 60).rounded()))
                    return "\(model.display) \(minutes)"
                }.joined(separator: " · ") + " min")
            }
            if delegated && summary.delegated > 0 { parts.append("delegated \(duration(summary.delegated))") }
            if summary.waited > 0 { parts.append("waited \(duration(summary.waited))") }
            return parts.isEmpty ? full : parts.joined(separator: " · ")
        }
        return [full, compact(order, delegated: true),
                compact(order.filter { ranked.contains($0) }, delegated: false)]
    }

    static func agentLaneHeader(name: String, model: String?, effort: String?, seconds: TimeInterval) -> String {
        [name, model, effort, duration(seconds)].compactMap { $0 }.joined(separator: " · ")
    }

    static func runHover(_ lane: AgentLane, agent: SubagentInfo?, now: TimeInterval,
                         zone _: TimeZone = .current) -> [String] {
        let header = agentLaneHeader(name: lane.tool == .codex ? "Codex" : lane.tool.rawValue,
                                     model: agent?.model?.model, effort: agent?.model?.effort,
                                     seconds: (lane.end ?? now) - lane.start)
        let description = agent?.description
        return [header, description == "run" ? "" : (description ?? "")]
    }

    static func runSummaryLines(_ totals: [RunTotal]) -> [String] {
        guard !totals.isEmpty else { return Array(repeating: "No activity in the last hour", count: 3) }
        let full = totals.map { "\($0.name) \(duration($0.seconds))" }.joined(separator: " · ")
        func compact(_ entries: [RunTotal]) -> String {
            entries.map {
                let minutes = $0.seconds < 60 ? "<1" : String(Int(($0.seconds / 60).rounded()))
                return "\($0.name) \(minutes)"
            }.joined(separator: " · ") + " min"
        }
        let ranked = totals.indices.sorted {
            totals[$0].seconds == totals[$1].seconds ? $0 < $1 : totals[$0].seconds > totals[$1].seconds
        }.prefix(2)
        let top = totals.indices.filter { ranked.contains($0) }.map { totals[$0] }
        return [full, compact(totals), compact(top)]
    }

    static func phaseHeader(_ phase: Phase, zone: TimeZone = .current) -> String {
        let state: String
        switch phase.state {
        case .working: state = phase.planning ? "Planning" : "Working"
        case .waiting: state = "Waiting for you"
        case .delegated: state = "Delegated"
        case .paused: state = "Paused"
        case .stale, .notLoaded: state = "No activity"
        }
        return [phase.model?.display, phase.effort?.rawValue, state,
                "\(clock(phase.start, zone: zone))–\(clock(phase.end, zone: zone))", duration(phase.end - phase.start)]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
