import Foundation
import HeadroomQueryCore

/// Im Builder ist delegated zunächst ein Kandidat; Agentenläufe entscheiden erst bei der Ausgabe.
enum PhaseState: Equatable { case working, waiting, delegated, paused, stale, notLoaded }

struct RolloutPrompt: Equatable {
    let sourceID: String
    let offset: Int64
}

struct Phase: Equatable {
    var start: TimeInterval
    var end: TimeInterval
    var state: PhaseState
    var model: ModelAlias?
    var effort: Effort?
    var planning: Bool
    var promptOffset: Int64?
    var modelName: String? = nil
    var rolloutPrompt: RolloutPrompt? = nil
    var isOpen = false
    var taskLabel: String? = nil

    var workingLaneSegment: LaneSegment {
        LaneSegment(start: start, end: isOpen ? nil : end, effort: effort, model: modelName, taskLabel: taskLabel)
    }
}

struct LaneSegment: Equatable {
    enum State: Equatable { case working, waiting, stale }
    var start: TimeInterval
    var end: TimeInterval?
    var state: State = .working
    var effort: Effort? = nil
    var model: String? = nil
    var rolloutPromptOffset: Int64? = nil
    var taskLabel: String? = nil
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
    var modelName: String? = nil
    var workerName: String? = nil
    var host: String? = nil
}

struct AgentLane: Equatable {
    let agentID: String
    var lane: Int
    let start: TimeInterval
    var end: TimeInterval?
    var running: Bool
    let model: ModelAlias?
    let effort: Effort?
    var tool: AgentTool = .claude
    var segments: [LaneSegment] = []
    var modelName: String? = nil
    var workerName: String? = nil
    var host: String? = nil
}

extension AgentLane {
    var displayModel: String { modelName ?? model?.display ?? "Unknown model" }
    var hostLabel: String { AgentsLayout.deviceName(host ?? "local") }
    var isPro: Bool { hostLabel == "Pro" }

    var trackLabel: String {
        let role = workerName ?? (tool == .claude ? "Agent" : tool == .codex ? "Codex" : "agy")
        return HistoryText.trackLabel(role: role, model: modelName ?? model?.display, effort: effort?.rawValue,
                                      worker: agentID.hasPrefix("solo:"))
    }

    var trackDetails: String {
        HistoryText.trackDetails(role: workerName ?? "Agent", host: hostLabel, model: displayModel, effort: effort?.rawValue)
    }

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
    var lanes: [AgentLane] = []

    var count: Int {
        lanes.lazy.map(\.lane).max() ?? 0
    }
}

struct ChatHistory: Equatable {
    var phases: [Phase] = []
    var lastEvent: TimeInterval? = nil
    var lastEndedTurn = false
    var lastModel: ModelAlias? = nil
    var lastModelName: String? = nil
    var lastEffort: Effort? = nil
    var lastPlanning = false
    var lastPrompt: Int64? = nil
    var lastInputAt: TimeInterval? = nil
    var agentLanes = HistoryLanes()
    var loadedFrom: TimeInterval? = nil
    var runTotals: [RunTotal] = []
    var modelSwitches: [ModelSwitch] = []

    var lanes: [AgentLane] {
        get { agentLanes.lanes }
        set { agentLanes.lanes = newValue }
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
    private var lastInputAt: TimeInterval? = nil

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
            lastInputAt = timeClamped
        }
        lastEvent = timeClamped
        lastEndedTurn = assistant && record.endTurn
        phases.removeAll { $0.end < now - Self.window }
        if phases.count > Self.maxPhases { phases.removeFirst(phases.count - Self.maxPhases) }
    }

    private func inSameTurn(_ earlier: Phase, _ later: Phase) -> Bool {
        guard let lastInputAt else { return true }
        return (earlier.start < lastInputAt) == (later.start < lastInputAt)
    }

    private mutating func append(_ phase: Phase) {
        if let last = phases.last, inSameTurn(last, phase), last.joins(phase) {
            phases[phases.count - 1].end = phase.end
        } else {
            phases.append(phase)
        }
    }

    func history(runs: [AgentRun], now: TimeInterval) -> ChatHistory {
        var result = ChatHistory(phases: phases, lastEvent: lastEvent, lastEndedTurn: lastEndedTurn,
                                 lastModel: lastModel, lastEffort: lastEffort, lastPlanning: lastPlanning,
                                 lastPrompt: lastPrompt, lastInputAt: lastInputAt, loadedFrom: loadedFrom)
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
                if index > 0, result.phases[index - 1].promptOffset == result.phases[index].promptOffset,
                   inSameTurn(result.phases[index - 1], result.phases[index]) {
                    result.phases[index - 1].end = result.phases[index].end
                    result.phases.remove(at: index)
                    continue
                } else if index == 0, result.phases.count > 1,
                          result.phases[0].promptOffset == result.phases[1].promptOffset,
                          inSameTurn(result.phases[0], result.phases[1]) {
                    result.phases[1].start = result.phases[0].start
                    result.phases.removeFirst()
                    continue
                }
            }
            index += 1
        }
        var merged: [Phase] = []
        for phase in result.phases {
            if let last = merged.last, inSameTurn(last, phase), last.joins(phase) {
                merged[merged.count - 1].end = phase.end
            } else {
                merged.append(phase)
            }
        }
        result.phases = merged

        result.lanes = Self.workerLanes(runs, now: now)
        return result
    }

    private struct WorkerProfile: Hashable {
        let tool: AgentTool
        let model: String?
        let effort: Effort?
        let host: String?
    }

    static func workerLanes(_ runs: [AgentRun], now: TimeInterval, window: TimeInterval = Self.window) -> [AgentLane] {
        let left = now - window
        var slices: [AgentRun] = []
        for run in runs {
            if run.segments.isEmpty {
                if run.end ?? now > left, run.start < min(run.end ?? now, now) { slices.append(run) }
                continue
            }
            for stored in run.segments {
                var segment = stored
                segment.start = max(left, stored.start)
                segment.end = (stored.end ?? run.end).map { min($0, now) }
                guard max(left, segment.start) < min(segment.end ?? now, now) else { continue }
                let model = segment.model ?? run.modelName
                let effort = segment.effort ?? (segment.model == nil ? run.effort : nil)
                segment.effort = effort
                slices.append(AgentRun(agentID: run.agentID, start: stored.start, end: segment.end,
                    running: run.running, model: ModelAlias.of(display: model) ?? run.model,
                    effort: effort, tool: run.tool, segments: [segment], modelName: model, workerName: run.workerName,
                    host: run.host))
            }
        }
        slices.sort { ($0.start, $0.agentID) < ($1.start, $1.agentID) }
        func profile(_ run: AgentRun) -> WorkerProfile {
            WorkerProfile(tool: run.tool, model: (run.modelName ?? run.model?.display)?.lowercased(),
                          effort: run.effort, host: run.host)
        }
        let groups = Dictionary(grouping: slices, by: profile)
        var seen: Set<WorkerProfile> = []
        var result: [AgentLane] = []
        var offset = 0
        for key in slices.map(profile) where seen.insert(key).inserted {
            var ends: [TimeInterval] = []
            var assignments: [[String: Int]] = []
            for run in groups[key] ?? [] {
                let index = ends.firstIndex { $0 <= run.start } ?? ends.count
                let end = run.end ?? .infinity
                if index == ends.count {
                    ends.append(end)
                    assignments.append([:])
                } else {
                    ends[index] = end
                }
                if let existing = assignments[index][run.agentID],
                   !result[existing].segments.isEmpty, !run.segments.isEmpty {
                    result[existing].end = run.end
                    result[existing].running = run.running && run.end == nil
                    result[existing].segments += run.segments
                } else {
                    assignments[index][run.agentID] = result.count
                    result.append(AgentLane(agentID: run.agentID, lane: offset + index + 1, start: run.start,
                        end: run.end, running: run.running && run.end == nil, model: run.model, effort: run.effort,
                        tool: run.tool, segments: run.segments, modelName: run.modelName, workerName: run.workerName,
                        host: run.host))
                }
            }
            offset += ends.count
        }
        return result
    }
}

private extension Phase {
    func joins(_ next: Phase, continuingCurrentTurn: Bool = false) -> Bool {
        end == next.start && state == next.state && model == next.model && effort == next.effort
            && modelName == next.modelName && planning == next.planning && promptOffset == next.promptOffset
            && rolloutPrompt == next.rolloutPrompt && taskLabel == next.taskLabel
            && (continuingCurrentTurn || isOpen == next.isOpen)
    }
}

enum LiveState: Equatable { case working, waiting, idle }
struct ModelMinutes: Equatable {
    let model: ModelAlias
    let effort: Effort?
    let seconds: TimeInterval
    var modelName: String? = nil
}
struct HistorySummary: Equatable {
    var models: [ModelMinutes]
    var waited: TimeInterval
    var delegated: TimeInterval
    var paused: TimeInterval
}

enum HistoryRules {
    static func splitGeminiExecutionRow(phases: [Phase], lanes: [AgentLane], fallbackModel: String?,
                                       fallbackEffort: String?) -> (mainPhases: [Phase], mainModel: String?,
                                                                    mainEffort: String?, lanes: [AgentLane]) {
        func isHydrogenWork(_ phase: Phase) -> Bool {
            phase.state == .working && HistoryText.shortModelName(phase.modelName) == "Hydrogen"
        }

        let hydrogen = phases.filter(isHydrogenWork)
        guard let first = hydrogen.first, let last = hydrogen.last,
              let neon = phases.last(where: {
                  $0.state == .working && HistoryText.shortModelName($0.modelName) == "Neon"
              }) else {
            return (phases, fallbackModel, fallbackEffort, lanes)
        }

        let running = hydrogen.contains(where: \.isOpen)
        let hydrogenLane = AgentLane(agentID: "agy-hydrogen", lane: 1, start: first.start,
                                     end: running ? nil : last.end, running: running, model: last.model,
                                     effort: last.effort, tool: .agy, segments: hydrogen.map(\.workingLaneSegment),
                                     modelName: last.modelName, workerName: "Hydrogen", host: "local")
        let shifted = lanes.map { lane in
            var lane = lane
            lane.lane += 1
            return lane
        }
        return (phases.filter { !isHydrogenWork($0) }, neon.modelName, neon.effort?.rawValue, [hydrogenLane] + shifted)
    }

    static func live(for chat: AgentChat) -> LiveState {
        if chat.activity == .waitingForUser || chat.activity == .asking { return .waiting }
        if chat.status == .busy { return .working }
        if AgentsLayout.isStandaloneRun(chat), chat.history?.phases.last?.isOpen == true { return .working }
        return .idle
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
        if let start = history.lastEvent, start <= now {
            let state: PhaseState
            switch live {
            case .working: state = .working
            case .waiting: state = .waiting
            case .idle: state = agentsRunning ? .delegated : .paused
            }
            let active = state == .working || state == .delegated
            var open = Phase(start: start, end: now, state: state, model: history.lastModel,
                             effort: history.lastEffort, planning: active && history.lastPlanning,
                             promptOffset: active ? history.lastPrompt : nil, modelName: history.lastModelName,
                             isOpen: state == .working && !history.lastEndedTurn)
            let cap: TimeInterval? = state == .working ? HistoryBuilder.staleAfter
                : state == .waiting ? HistoryBuilder.waitCap : nil
            if let cap, now - start > cap {
                open.end = start + cap
                open.isOpen = false
                result.append(open)
                open.start = open.end
                open.end = now
                open.state = state == .working ? .stale : .paused
                open.planning = false
                open.promptOffset = nil
            }
            if open.isOpen, let input = history.lastInputAt, let last = result.last,
               last.start >= input, last.joins(open, continuingCurrentTurn: true) {
                // The interval can be empty when now equals the last event. Only mark the existing slot open.
                result[result.count - 1].end = open.end
                result[result.count - 1].isOpen = open.isOpen
            } else if open.start < open.end {
                result.append(open)
            }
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
                if let index = result.models.firstIndex(where: { $0.model == model && $0.effort == phase.effort && $0.modelName == phase.modelName }) {
                    result.models[index] = ModelMinutes(model: model, effort: phase.effort,
                                                        seconds: result.models[index].seconds + seconds, modelName: phase.modelName)
                } else {
                    result.models.append(ModelMinutes(model: model, effort: phase.effort, seconds: seconds, modelName: phase.modelName))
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

    static func modelSwitch(_ change: ModelSwitch, zone: TimeZone = .current) -> String {
        "\(clock(change.time, zone: zone))  🔄 \(change.from) → \(change.to)"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        guard seconds >= 60 else { return "<1 Min." }
        let minutes = Int((seconds / 60).rounded())
        guard minutes >= 60 else { return "\(minutes) Min." }
        let rest = minutes % 60
        return "\(minutes / 60) Std." + (rest == 0 ? "" : " \(rest) Min.")
    }

    static func span(_ start: TimeInterval, _ end: TimeInterval, running: Bool,
                     zone: TimeZone = .current) -> String {
        let time = running ? "seit \(clock(start, zone: zone))"
            : "\(clock(start, zone: zone))–\(clock(end, zone: zone))"
        return "\(time) (\(duration(end - start)))"
    }

    /// Summenzeile ohne Stufe: je Modell eine Minutenangabe (gleiche Modelle mit verschiedenen Stufen
    /// werden zusammengezählt, Reihenfolge = erstes Auftreten). Die Stufe zeigt der Hover.
    static func summaryLine(_ summary: HistorySummary) -> String {
        var order: [String] = []
        var seconds: [String: TimeInterval] = [:]
        for entry in summary.models where entry.seconds > 0 {
            let name = entry.modelName ?? entry.model.display
            if seconds[name] == nil { order.append(name) }
            seconds[name, default: 0] += entry.seconds
        }
        var parts = order.map { "\($0) \(duration(seconds[$0] ?? 0))" }
        for (name, seconds) in [("delegiert", summary.delegated), ("auf dich gewartet", summary.waited), ("pausiert", summary.paused)] {
            if seconds > 0 { parts.append("\(name) \(duration(seconds))") }
        }
        return parts.isEmpty ? "Keine Aktivität in der letzten Stunde" : parts.joined(separator: " · ")
    }

    /// Kürzere Summen behalten die Modellreihenfolge und zählen Stufen zusammen.
    static func summaryLines(_ summary: HistorySummary) -> [String] {
        let full = summaryLine(summary)
        var order: [String] = []
        var seconds: [String: TimeInterval] = [:]
        for entry in summary.models where entry.seconds > 0 {
            let name = entry.modelName ?? entry.model.display
            if seconds[name] == nil { order.append(name) }
            seconds[name, default: 0] += entry.seconds
        }
        let ranked = order.enumerated().sorted {
            let lhs = seconds[$0.element, default: 0], rhs = seconds[$1.element, default: 0]
            return lhs == rhs ? $0.offset < $1.offset : lhs > rhs
        }.prefix(2).map(\.element)
        func compact(_ models: [String], delegated: Bool) -> String {
            var parts: [String] = []
            if !models.isEmpty {
                parts.append(models.map { model in
                    let value = seconds[model, default: 0]
                    let minutes = value < 60 ? "<1" : String(Int((value / 60).rounded()))
                    return "\(model) \(minutes)"
                }.joined(separator: " · ") + " Min.")
            }
            if delegated && summary.delegated > 0 { parts.append("delegiert \(duration(summary.delegated))") }
            if summary.waited > 0 { parts.append("gewartet \(duration(summary.waited))") }
            return parts.isEmpty ? full : parts.joined(separator: " · ")
        }
        return [full, compact(order, delegated: true),
                compact(order.filter { ranked.contains($0) }, delegated: false)]
    }

    static func shortModelName(_ model: String?) -> String? {
        guard let model else { return nil }
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" })
        if parts.first?.lowercased() == "gemini" {
            if let family = parts.dropFirst().first(where: { part in
                let isVersion = part.allSatisfy { $0.isNumber || $0 == "." }
                let isEffort = Effort(rawValue: part.lowercased()) != nil
                return !isVersion && !isEffort
            }) {
                let text = String(family)
                return text == text.lowercased() ? text.capitalized : text
            }
            return "Gemini"
        }
        return trimmed.split(whereSeparator: \.isWhitespace).first.map(String.init)
    }

    static func trackLabel(role: String, model: String?, effort: String?, worker: Bool = false) -> String {
        let shortModel = shortModelName(model)
        let title: String
        if worker {
            let namedGeminiFamilies = ["Neon", "Hydrogen", "Argon"]
            if let shortModel, namedGeminiFamilies.contains(shortModel) {
                title = shortModel
            } else {
                title = role
            }
        } else if role == "Main" {
            title = "Main " + (shortModel ?? "")
        } else {
            title = shortModel ?? role
        }
        let shortEffort: String?
        switch effort.flatMap(Effort.init(rawValue:)) {
        case .low: shortEffort = "L"
        case .medium: shortEffort = "M"
        case .high: shortEffort = "H"
        case .xhigh: shortEffort = "xH"
        case .max: shortEffort = "Max"
        case nil: shortEffort = nil
        }
        return [title.trimmingCharacters(in: .whitespaces), shortEffort].compactMap { $0 }.joined(separator: " ")
    }

    static func effortLabel(_ effort: String, capitalized: Bool = false) -> String {
        if effort == Effort.xhigh.rawValue { return "xH" }
        return capitalized ? effort.capitalized : effort
    }

    static func trackDetails(role: String, host: String, model: String?, effort: String?) -> String {
        let model = model ?? "Unbekanntes Modell"
        return [host, role, role.caseInsensitiveCompare(model) == .orderedSame ? nil : model,
                effort.map { effortLabel($0, capitalized: true) } ?? "Unbekannte Stufe"].compactMap { $0 }.joined(separator: " · ")
    }

    static func agentLaneHeader(name: String, model: String?, effort: String?, seconds: TimeInterval,
                                status: String? = nil) -> String {
        [name, model, effort.map { effortLabel($0) }, status, duration(seconds)].compactMap { $0 }.joined(separator: " · ")
    }

    static func runHover(_ lane: AgentLane, agent: SubagentInfo?, now: TimeInterval,
                         phase: Phase? = nil, zone _: TimeZone = .current) -> [String] {
        let header = agentLaneHeader(name: lane.workerName ?? (lane.tool == .codex ? "Codex" : lane.tool.rawValue),
                                     model: phase.map { $0.modelName ?? $0.model?.display ?? lane.displayModel }
                                         ?? lane.modelName ?? agent?.model?.model ?? lane.model?.display,
                                     effort: phase.map { $0.effort?.rawValue ?? "Unbekannt" } ?? agent?.model?.effort ?? lane.effort?.rawValue,
                                     seconds: phase.map { $0.end - $0.start } ?? (lane.end ?? now) - lane.start,
                                     status: phase.map(phaseStatus))
        let description = agent?.description
        return [header, description == "run" ? "" : (description ?? "")]
    }

    static func runSummaryLines(_ totals: [RunTotal]) -> [String] {
        guard !totals.isEmpty else { return Array(repeating: "Keine Aktivität in der letzten Stunde", count: 3) }
        let full = totals.map { "\($0.name) \(duration($0.seconds))" }.joined(separator: " · ")
        func compact(_ entries: [RunTotal]) -> String {
            entries.map {
                let minutes = $0.seconds < 60 ? "<1" : String(Int(($0.seconds / 60).rounded()))
                return "\($0.name) \(minutes)"
            }.joined(separator: " · ") + " Min."
        }
        let ranked = totals.indices.sorted {
            totals[$0].seconds == totals[$1].seconds ? $0 < $1 : totals[$0].seconds > totals[$1].seconds
        }.prefix(2)
        let top = totals.indices.filter { ranked.contains($0) }.map { totals[$0] }
        return [full, compact(totals), compact(top)]
    }

    static func phaseStatus(_ phase: Phase) -> String {
        switch phase.state {
        case .working: return phase.planning ? "Plant" : "Aktiv"
        case .waiting: return "Wartet auf dich"
        case .delegated: return "Delegiert"
        case .paused: return "Pausiert"
        case .stale, .notLoaded: return "Keine Aktivität"
        }
    }

    static func phaseHeader(_ phase: Phase, zone: TimeZone = .current,
                            trackModel: String? = nil, trackEffort: String? = nil) -> String {
        let model = phase.modelName ?? phase.model?.display
        let effort = phase.effort?.rawValue
        return [model?.lowercased() == trackModel?.lowercased() ? nil : model,
                effort == trackEffort ? nil : effort.map { effortLabel($0) }, phaseStatus(phase),
                "\(clock(phase.start, zone: zone))–\(clock(phase.end, zone: zone))", duration(phase.end - phase.start)]
            .compactMap { $0 }.joined(separator: " · ")
    }

}
