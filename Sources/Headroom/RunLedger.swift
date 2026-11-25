import Foundation

struct ObservedRun: Equatable {
    let key: String
    let tool: AgentTool
    let ownerID: String
    let start: TimeInterval
    let pid: pid_t
    var argvModel: String? = nil
    var argvEffort: Effort? = nil
    var workerRole: String? = nil
}

struct RunEntry: Equatable {
    let key: String
    let tool: AgentTool
    var ownerID: String
    let start: TimeInterval
    let pid: pid_t
    var lastSeen: TimeInterval
    var end: TimeInterval? = nil
    var probe = RunFileProbe()
    var cursor: RolloutCursor? = nil
    var lastRead: TimeInterval? = nil
    var lastWorkAt: TimeInterval? = nil
    var argvModel: String? = nil
    var argvEffort: Effort? = nil
    var workerRole: String? = nil

    var claudeWorkerRole: String? {
        tool == .codex && ownerID.hasPrefix("claude:") ? workerRole : nil
    }
}

/// Reines Verzeichnis; Datei- und Prozesszugriffe bleiben beim Aufrufer.
struct RunLedger: Equatable {
    static let maxEntries = 64, keep: TimeInterval = 3600
    private(set) var entries: [String: RunEntry] = [:]

    private static func normalizedRole(_ role: String?) -> String? {
        guard let role = role?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return ["Build", "Review", "Diagnosis", "Research"].first {
            $0.caseInsensitiveCompare(role) == .orderedSame
        }
    }

    mutating func observe(_ runs: [ObservedRun], at time: TimeInterval) {
        let seen = Set(runs.map(\.key))
        for run in runs where entries[run.key] != nil {
            entries[run.key]?.end = nil
            entries[run.key]?.lastSeen = time
            entries[run.key]?.ownerID = run.ownerID
            if entries[run.key]?.argvModel == nil { entries[run.key]?.argvModel = run.argvModel }
            if entries[run.key]?.argvEffort == nil { entries[run.key]?.argvEffort = run.argvEffort }
            if entries[run.key]?.workerRole == nil { entries[run.key]?.workerRole = Self.normalizedRole(run.workerRole) }
        }
        for key in entries.keys where !seen.contains(key) {
            guard var entry = entries[key], entry.end == nil else { continue }
            if let turnEnd = entry.cursor?.builder.timeline.turns.last?.end,
               turnEnd >= entry.lastSeen, turnEnd <= time {
                entry.end = turnEnd
            } else {
                entry.end = time
            }
            entries[key] = entry
        }
        entries = entries.filter { _, entry in
            guard let end = entry.end else { return true }
            return time - end <= Self.keep
        }

        for run in runs where entries[run.key] == nil {
            // Bestehende laufende Einträge werden nie zugunsten eines neuen verdrängt.
            if entries.count >= Self.maxEntries {
                guard let oldest = entries.values.filter({ $0.end != nil }).min(by: {
                    ($0.end ?? .infinity, $0.key) < ($1.end ?? .infinity, $1.key)
                }) else { continue }
                entries.removeValue(forKey: oldest.key)
            }
            entries[run.key] = RunEntry(key: run.key, tool: run.tool, ownerID: run.ownerID,
                                       start: run.start, pid: run.pid, lastSeen: time,
                                       argvModel: run.argvModel, argvEffort: run.argvEffort,
                                       workerRole: Self.normalizedRole(run.workerRole))
        }
    }

    mutating func update(_ entry: RunEntry) {
        guard entries[entry.key] != nil else { return }
        var updated = entry
        if let work = entry.cursor?.builder.timeline.lastWorkAt {
            updated.lastWorkAt = work
        }
        entries[entry.key] = updated
    }

    func lastWork(owner: String, now: TimeInterval) -> TimeInterval? {
        entries.values.lazy.filter { $0.ownerID == owner }.compactMap { entry in
            let time = entry.lastWorkAt ?? entry.start
            return time <= now ? time : nil
        }.max()
    }

    private func owned(_ owner: String) -> [RunEntry] {
        entries.values.filter { $0.ownerID == owner && $0.tool == .codex }.sorted {
            ($0.start, $0.key) < ($1.start, $1.key)
        }
    }

    func runs(owner: String, now: TimeInterval) -> [AgentRun] {
        // K5: agy Stufe B bleibt auf Läufe unter Claude beschränkt, ohne Dateiauswertung.
        let entries = (owned(owner) + self.entries.values.filter {
            $0.ownerID == owner && $0.ownerID.hasPrefix("claude:") && $0.tool == .agy
        }).sorted { ($0.start, $0.key) < ($1.start, $1.key) }
        return entries.map { entry in
            if entry.tool == .agy {
                return AgentRun(agentID: entry.key, start: entry.start, end: entry.end, running: entry.end == nil,
                                model: nil, effort: nil, tool: .agy,
                                segments: [LaneSegment(start: entry.start, end: entry.end)], host: "local")
            }
            let segments = entry.cursor.map {
                $0.builder.segments(now: now, alive: entry.end == nil, end: entry.end, interactive: false).map { stored in
                    var segment = stored
                    if segment.model == nil {
                        segment.model = entry.argvModel
                        segment.effort = segment.effort ?? entry.argvEffort
                    }
                    return segment
                }
            } ?? [LaneSegment(start: entry.start, end: entry.end, effort: entry.argvEffort, model: entry.argvModel)]
            return AgentRun(agentID: entry.key, start: entry.start, end: entry.end, running: entry.end == nil,
                            model: nil, effort: entry.cursor?.builder.timeline.turns.last?.effort ?? entry.argvEffort,
                            tool: .codex, segments: segments, modelName: entry.argvModel,
                            workerName: entry.claudeWorkerRole, host: "local")
        }
    }

    func agents(owner: String) -> (running: [SubagentInfo], past: [SubagentInfo]) {
        let entries = (owned(owner) + self.entries.values.filter {
            $0.ownerID == owner && $0.ownerID.hasPrefix("claude:") && $0.tool == .agy
        }).sorted { ($0.start, $0.key) < ($1.start, $1.key) }
        func agent(_ entry: RunEntry) -> SubagentInfo {
            var model: ModelInfo?
            if entry.tool == .codex {
                let turn = entry.cursor?.builder.timeline.turns.last
                let display = turn?.model ?? entry.argvModel
                let effort = turn?.effort ?? entry.argvEffort
                if display != nil || effort != nil {
                    model = ModelInfo(model: display, effort: effort?.rawValue)
                }
            }
            return SubagentInfo(id: entry.key, type: entry.tool.rawValue, description: "run",
                                model: model, tool: entry.tool, workerRole: entry.claudeWorkerRole)
        }
        let running = entries.filter { $0.end == nil }.map(agent)
        let past = entries.filter { $0.end != nil }.sorted {
            if $0.end != $1.end { return ($0.end ?? 0) > ($1.end ?? 0) }
            return $0.key < $1.key
        }.map(agent)
        return (running, past)
    }

    func standaloneHistory(owner: String, now: TimeInterval) -> ChatHistory? {
        let runs = runs(owner: owner, now: now)
        guard !runs.isEmpty else { return nil }
        let windowStart = now - Self.keep
        // Stabile Zeitreihenfolge bestimmt auch das erste Auftreten eines Modellnamens.
        let segments = runs.flatMap { run in run.segments.map { (run, $0) } }
            .enumerated().compactMap { order, entry -> (order: Int, segment: LaneSegment, source: String, isOpen: Bool)? in
                let (run, stored) = entry
                var segment = stored
                segment.start = max(segment.start, windowStart)
                segment.end = min(segment.end ?? now, now)
                guard segment.start < (segment.end ?? now) else { return nil }
                return (order, segment, run.agentID, run.running && stored.end == nil)
            }.sorted {
                ($0.segment.start, $0.order) < ($1.segment.start, $1.order)
            }

        var totals: [RunTotal] = []
        for entry in segments where entry.segment.state == .working {
            let segment = entry.segment
            let name = segment.model ?? "Codex"
            let seconds = (segment.end ?? now) - segment.start
            if let index = totals.firstIndex(where: { $0.name == name }) {
                totals[index] = RunTotal(name: name, seconds: totals[index].seconds + seconds)
            } else {
                totals.append(RunTotal(name: name, seconds: seconds))
            }
        }

        let boundaries = Set(segments.flatMap { [$0.segment.start, $0.segment.end ?? now] }).sorted()
        var phases: [Phase] = []
        for (start, end) in zip(boundaries, boundaries.dropFirst()) {
            let overlapping = segments.filter { $0.segment.start < end && ($0.segment.end ?? now) > start }
            let working = overlapping.filter { $0.segment.state == .working }
            let state: PhaseState
            let effort: Effort?
            let modelName: String?
            let prompt: RolloutPrompt?
            if !working.isEmpty {
                state = .working
                let strongest = working.max {
                    guard let rhs = $1.segment.effort else { return false }
                    return $0.segment.effort.map { $0 < rhs } ?? true
                }
                effort = strongest?.segment.effort
                modelName = strongest?.segment.model
                if working.count == 1, let strongest, let offset = strongest.segment.rolloutPromptOffset {
                    prompt = RolloutPrompt(sourceID: strongest.source, offset: offset)
                } else {
                    prompt = nil
                }
            } else if overlapping.contains(where: { $0.segment.state == .stale }) {
                state = .stale
                effort = nil
                modelName = overlapping.first(where: { $0.segment.state == .stale })?.segment.model
                prompt = nil
            } else {
                continue
            }
            let isOpen = state == .working && end == now && working.contains(where: \.isOpen)
            if let last = phases.last, last.end == start, last.state == state, last.effort == effort,
               last.modelName == modelName, last.rolloutPrompt == prompt, last.isOpen == isOpen {
                phases[phases.count - 1].end = end
            } else {
                phases.append(Phase(start: start, end: end, state: state, model: nil, effort: effort,
                                    planning: false, promptOffset: nil, modelName: modelName, rolloutPrompt: prompt, isOpen: isOpen))
            }
        }
        return ChatHistory(phases: phases, lastModelName: segments.last?.segment.model, lastEffort: segments.last?.segment.effort,
                           agentLanes: runs.count > 1 ? HistoryBuilder().history(runs: runs, now: now).agentLanes
                               : HistoryLanes(),
                           loadedFrom: windowStart, runTotals: totals)
    }
}
