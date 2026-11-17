import Foundation

struct ObservedRun: Equatable {
    let key: String
    let tool: AgentTool
    let ownerID: String
    let start: TimeInterval
    let pid: pid_t
    var argvModel: String? = nil
    var argvEffort: Effort? = nil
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
    var argvModel: String? = nil
    var argvEffort: Effort? = nil
}

/// Reines Verzeichnis; Datei- und Prozesszugriffe bleiben beim Aufrufer.
struct RunLedger: Equatable {
    static let maxEntries = 64, keep: TimeInterval = 3600
    private(set) var entries: [String: RunEntry] = [:]

    mutating func observe(_ runs: [ObservedRun], at time: TimeInterval) {
        let seen = Set(runs.map(\.key))
        for run in runs where entries[run.key] != nil {
            entries[run.key]?.end = nil
            entries[run.key]?.lastSeen = time
            entries[run.key]?.ownerID = run.ownerID
            if entries[run.key]?.argvModel == nil { entries[run.key]?.argvModel = run.argvModel }
            if entries[run.key]?.argvEffort == nil { entries[run.key]?.argvEffort = run.argvEffort }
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
                                       argvModel: run.argvModel, argvEffort: run.argvEffort)
        }
    }

    mutating func update(_ entry: RunEntry) {
        guard entries[entry.key] != nil else { return }
        entries[entry.key] = entry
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
                                segments: [LaneSegment(start: entry.start, end: entry.end)])
            }
            let segments = entry.cursor.map {
                $0.builder.segments(now: now, alive: entry.end == nil, end: entry.end, interactive: false)
            } ?? [LaneSegment(start: entry.start, end: entry.end, effort: entry.argvEffort, model: entry.argvModel)]
            return AgentRun(agentID: entry.key, start: entry.start, end: entry.end, running: entry.end == nil,
                            model: nil, effort: entry.cursor?.builder.timeline.turns.last?.effort ?? entry.argvEffort,
                            tool: .codex, segments: segments)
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
                                model: model, tool: entry.tool)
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
        let segments = runs.flatMap(\.segments).enumerated().compactMap { index, stored -> (Int, LaneSegment)? in
            var segment = stored
            segment.start = max(segment.start, windowStart)
            segment.end = min(segment.end ?? now, now)
            guard segment.start < (segment.end ?? now) else { return nil }
            return (index, segment)
        }.sorted {
            if $0.1.start != $1.1.start { return $0.1.start < $1.1.start }
            return $0.0 < $1.0
        }.map { $0.1 }

        var totals: [RunTotal] = []
        for segment in segments where segment.state == .working {
            let name = segment.model ?? "Codex"
            let seconds = (segment.end ?? now) - segment.start
            if let index = totals.firstIndex(where: { $0.name == name }) {
                totals[index] = RunTotal(name: name, seconds: totals[index].seconds + seconds)
            } else {
                totals.append(RunTotal(name: name, seconds: seconds))
            }
        }

        let boundaries = Set(segments.flatMap { [$0.start, $0.end ?? now] }).sorted()
        var phases: [Phase] = []
        for (start, end) in zip(boundaries, boundaries.dropFirst()) {
            let overlapping = segments.filter { $0.start < end && ($0.end ?? now) > start }
            let working = overlapping.filter { $0.state == .working }
            let state: PhaseState
            let effort: Effort?
            if !working.isEmpty {
                state = .working
                effort = working.compactMap(\.effort).max()
            } else if overlapping.contains(where: { $0.state == .stale }) {
                state = .stale
                effort = nil
            } else {
                continue
            }
            if let last = phases.last, last.end == start, last.state == state, last.effort == effort {
                phases[phases.count - 1].end = end
            } else {
                phases.append(Phase(start: start, end: end, state: state, model: nil, effort: effort,
                                    planning: false, promptOffset: nil))
            }
        }
        return ChatHistory(phases: phases,
                           agentLanes: runs.count > 1 ? HistoryBuilder().history(runs: runs, now: now).agentLanes
                               : HistoryLanes(),
                           loadedFrom: windowStart, runTotals: totals)
    }
}
