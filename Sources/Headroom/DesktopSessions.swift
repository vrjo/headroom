import Foundation
import Darwin

/// Match open rollout descriptors to indexed user/child threads, then reuse Headroom's
/// incremental scanner. The open descriptor alone says nothing about a turn's state.
struct DesktopSessions {
    private var cursors: [String: RolloutCursor] = [:]
    private var recentChildren: [CodexThreads.Entry] = []
    private var openChildren: [CodexThreads.Entry] = []
    private var recentParents: [String: TimeInterval] = [:]
    private var openPaths: Set<String> = []
    private var promptPaths: [String: [String: String]] = [:]

    func promptPreview(owner: String, prompt: RolloutPrompt) -> String? {
        guard let path = promptPaths[owner]?[prompt.sourceID], let cursor = cursors[path] else { return nil }
        return cursor.promptPreview(path: path, offset: prompt.offset)
    }

    private static func tracksModelSwitches(_ entry: CodexThreads.Entry) -> Bool {
        guard entry.parent.isEmpty, let id = UUID(uuidString: entry.id) else { return false }
        return entry.path.lowercased().hasSuffix("-\(id.uuidString.lowercased()).jsonl")
    }

    mutating func sample(paths: Set<String>, home: String, now: TimeInterval, parentThreads: Set<String> = [],
                         soloJobs: [SoloActivity.Job] = [], localDevice: String = LocalDeviceIdentity.label)
        -> (chats: [AgentChat], parentNames: [String: String], separateJobs: [SoloActivity.Job],
            lastWorkByChat: [String: TimeInterval]) {
        sample(paths: paths, home: home, now: now, parentThreads: parentThreads,
               soloJobs: SoloActivity.Snapshot(visibleJobs: soloJobs,
                   finishedByParent: SoloActivity.finishedByParent(in: soloJobs, now: now)),
               localDevice: localDevice)
    }

    mutating func sample(paths: Set<String>, home: String, now: TimeInterval, parentThreads: Set<String> = [],
                         soloJobs: SoloActivity.Snapshot, localDevice: String = LocalDeviceIdentity.label)
        -> (chats: [AgentChat], parentNames: [String: String], separateJobs: [SoloActivity.Job],
            lastWorkByChat: [String: TimeInterval]) {
        let index = URL(fileURLWithPath: home + "/.codex/state_5.sqlite")
        let left = now - HistoryBuilder.window
        func retainChild(_ child: CodexThreads.Entry) -> Bool {
            guard let timeline = cursors[child.path]?.builder.timeline else { return false }
            if let end = timeline.turns.last?.end { return end > left }
            return timeline.lastWorkAt.map { AgentsLayout.isRecentWork($0, now: now) } == true
        }
        recentChildren = recentChildren.filter(retainChild)
        recentParents = recentParents.filter { $0.value > left }
        let jobsByParent = Dictionary(grouping: soloJobs.compactMap { job -> SoloWorker? in
            let worker = SoloWorker(job: job, parentName: nil)
            guard job.parentThread != nil else { return nil }
            return worker
        }, by: { $0.job.parentThread ?? "" })
        let namedParents = parentThreads.union(soloJobs.compactMap(\.parentThread))
        let historyParents = namedParents.union(recentChildren.map(\.parent))
            .union(openChildren.map(\.parent)).union(recentParents.keys)
        let entries = CodexThreads.load(nil, index: index, openPaths: paths, historyParents: historyParents) ?? []
        let currentChildren = entries.filter { !$0.parent.isEmpty }
        let currentChildIDs = Set(currentChildren.map(\.id))
        let justClosed = openChildren.filter { !currentChildIDs.contains($0.id) }
        let missingParents = Set(currentChildren.map(\.parent)).subtracting(entries.map(\.id))
        let additionalParents = CodexThreads.load(nil, index: index, openPaths: [], historyParents: missingParents) ?? []
        let retainedPaths = paths.union(recentChildren.map(\.path)).union(justClosed.map(\.path))
            .union(entries.lazy.filter { historyParents.contains($0.id) }.map(\.path))
        cursors = cursors.filter { retainedPaths.contains($0.key) }
        for entry in entries + justClosed {
            let needsClosedParent = entry.parent.isEmpty && jobsByParent[entry.id] != nil
                && (cursors[entry.path] == nil || !entry.isInteractive)
            guard paths.contains(entry.path) || openPaths.contains(entry.path) || needsClosedParent else { continue }
            guard let file = RunFile.open(entry.path, kind: .codexRollout, root: home + "/.codex/sessions") else { continue }
            defer { close(file.descriptor) }
            let trackModelSwitches = Self.tracksModelSwitches(entry)
            var budget = cursors[entry.path]?.loaded == true ? 512 * 1024 : 2 * 1024 * 1024
            if var cursor = cursors[entry.path],
               (cursor.builder.modelHistory != nil) == trackModelSwitches,
               RolloutReader.advance(&cursor, descriptor: file.descriptor, identity: file.identity,
                                     size: file.size, now: now, budget: &budget) != .rebuild {
                cursors[entry.path] = cursor
            } else {
                cursors[entry.path] = RolloutReader.build(descriptor: file.descriptor, identity: file.identity,
                    size: file.size, processStart: 0, now: now, trackModelSwitches: trackModelSwitches, budget: &budget)
            }
        }
        openPaths = paths
        openChildren = currentChildren
        let observedChildIDs = currentChildIDs.union(justClosed.map(\.id))
        let allChildren = currentChildren + justClosed + recentChildren.filter { !observedChildIDs.contains($0.id) }
        recentChildren = allChildren.filter(retainChild)
        let parents = (entries + additionalParents).filter { $0.parent.isEmpty }
        let parentNames = Dictionary(parents.filter { namedParents.contains($0.id) }
            .map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        var attachedJobs: Set<String> = []
        var lastWorkByChat: [String: TimeInterval] = [:]
        promptPaths.removeAll(keepingCapacity: true)
        let chats: [AgentChat] = parents.compactMap { entry in
            let builder = cursors[entry.path]?.builder
            let turn = builder?.timeline.turns.last
            let parentWork = builder?.timeline.lastWorkAt.flatMap { $0 <= now ? $0 : nil }
            var lastWorkAt = parentWork
            let children = allChildren.filter { $0.parent == entry.id }
            var running: [SubagentInfo] = []
            var runs: [AgentRun] = []
            var completed: [SubagentInfo] = []
            for child in children {
                guard let worker = cursors[child.path]?.builder, let last = worker.timeline.turns.last else { continue }
                if let work = worker.timeline.lastWorkAt, work <= now, work > (lastWorkAt ?? -.infinity) {
                    lastWorkAt = work
                }
                let active = paths.contains(child.path) && last.end == nil
                    && now - (worker.timeline.lastLine ?? last.start) <= RunTimelineBuilder.staleAfter
                let indexedModel = ModelName.display(child.model) ?? (child.model.isEmpty ? nil : AgentText.clean(child.model))
                let model = ModelInfo(model: last.model ?? indexedModel, effort: last.effort?.rawValue ?? ModelName.effort(child.effort))
                let agent = SubagentInfo(id: child.id, type: "Codex", description: AgentText.clean(child.nickname),
                                         model: model, tool: .codex, host: localDevice, finishedAt: last.end)
                if active { running.append(agent) }
                else if let end = last.end, end > left { completed.append(agent) }
                let segments = worker.segments(now: now, alive: true, end: nil, interactive: false)
                runs.append(AgentRun(agentID: child.id, start: segments.first?.start ?? last.start, end: last.end,
                                     running: active, model: nil, effort: Effort(rawValue: child.effort),
                                     tool: .codex, segments: segments, modelName: indexedModel,
                                     workerName: child.nickname.isEmpty ? nil : AgentText.clean(child.nickname),
                                     host: agent.host))
            }
            let nativeChildRunning = !running.isEmpty
            for worker in jobsByParent[entry.id] ?? [] {
                if let work = worker.job.ended ?? worker.job.started, work <= now, work > (lastWorkAt ?? -.infinity) {
                    lastWorkAt = work
                }
                if worker.job.ended != nil {
                    completed.append(worker.subagent)
                } else if AgentsLayout.soloHost(worker, localDevice: localDevice) == "local" {
                    attachedJobs.insert(worker.job.id)
                    running.append(worker.subagent)
                }
                if let run = worker.run { runs.append(run) }
            }
            let parentOpen = paths.contains(entry.path)
            let freshActivity = now - (builder?.timeline.lastLine ?? 0) <= RunTimelineBuilder.staleAfter
            let busy = (parentOpen && turn != nil && turn?.end == nil && freshActivity) || nativeChildRunning
            let waiting = entry.isInteractive && parentOpen && turn?.aborted == false && !busy && running.isEmpty
                && turn?.end.map { now - $0 < AgentsCounting.waitingWindow } == true
            let recentParentWork = parentWork.flatMap { AgentsLayout.isRecentWork($0, now: now) ? $0 : nil }
            // Historie eines beobachteten, geschlossenen Hauptchats behalten.
            // Ein offener Hauptchat ohne frische Arbeit wird beim Schließen nicht neu gezeigt.
            let retainedEnd = !parentOpen && (recentParents[entry.id] != nil || recentParentWork != nil)
                ? turn?.end.flatMap { $0 > left && $0 <= now ? $0 : nil } : nil
            recentParents[entry.id] = retainedEnd ?? recentParentWork
            guard busy || waiting || !running.isEmpty || !completed.isEmpty
                    || jobsByParent[entry.id] != nil || retainedEnd != nil
                    || lastWorkAt.map({ AgentsLayout.isRecentWork($0, now: now) }) == true else { return nil }
            let chatID = "desktop:" + entry.id
            var sources = [chatID: entry.path]
            for child in children { sources[child.id] = child.path }
            promptPaths[chatID] = sources
            var chat = AgentChat(id: chatID, kind: .chat(.codex),
                project: AgentProject(path: entry.project, name: URL(fileURLWithPath: entry.project).lastPathComponent),
                title: entry.displayName,
                status: busy ? .busy : .idle, rootPID: 0, rootStartMicroseconds: 0,
                memberPIDs: [], footprint: 0, cpuPercent: 0)
            chat.role = .main
            let indexedModel = ModelName.display(entry.model) ?? (entry.model.isEmpty ? nil : AgentText.clean(entry.model))
            let indexedEffort = Effort(rawValue: entry.effort)
            let lastModel = turn?.model ?? indexedModel
            let lastEffort = turn?.effort ?? indexedEffort
            // The Desktop selection can change while a turn is still running.
            let selectedEffort = entry.isInteractive ? indexedEffort ?? lastEffort : lastEffort
            chat.model = ModelInfo(model: lastModel, effort: selectedEffort?.rawValue)
            chat.activity = busy ? .working : (waiting ? .waitingForUser : .idle)
            chat.desktopURL = entry.url
            chat.desktopIsInteractive = entry.isInteractive
            chat.waitingSince = waiting ? turn?.end : nil
            lastWorkByChat[chat.id] = lastWorkAt
            chat.runningAgents = running.count
            chat.subagents = running
            chat.pastAgents = completed
            // Alle laufenden Jobs dieses Parents, auch separat gerenderte Remote-Worker.
            chat.soloTaskBadges = SoloWorker.runningTaskBadges(jobsByParent[entry.id] ?? [], localDevice: localDevice)
            var shownPhases = Set(chat.soloTaskBadges.map(\.phase))
            let finished = (soloJobs.finishedByParent[entry.id] ?? [])
                + SoloActivity.phaseReceipts(home: home, parent: entry.id, now: now)
            for job in finished.sorted(by: { $0.finishOrder > $1.finishOrder }) {
                if let badge = SoloWorker(job: job, parentName: nil).phaseBadge,
                   shownPhases.insert(badge.phase).inserted {
                    chat.soloTaskBadges.append(badge)
                }
            }
            var history = HistoryBuilder().history(runs: runs, now: now)
            history.lastModelName = lastModel
            history.lastModel = ModelAlias.of(display: history.lastModelName)
            history.lastEffort = lastEffort
            history.phases = (builder?.segments(now: now, alive: parentOpen, end: nil,
                                                interactive: entry.isInteractive) ?? []).map {
                let end = $0.end ?? now
                let model = $0.model ?? indexedModel
                return Phase(start: $0.start, end: end,
                      state: $0.state == .working ? .working : ($0.state == .waiting ? .waiting : .stale),
                      model: ModelAlias.of(display: model), effort: $0.effort ?? ($0.model == nil ? indexedEffort : nil),
                      planning: false, promptOffset: nil, modelName: model,
                      rolloutPrompt: $0.rolloutPromptOffset.map { RolloutPrompt(sourceID: chatID, offset: $0) },
                      isOpen: $0.end == nil && $0.state == .working && $0.start < end)
            }
            history.lastEndedTurn = turn?.end != nil
            if Self.tracksModelSwitches(entry), let models = builder?.modelHistory {
                history.modelSwitches = models.switches(now: now)
            }
            chat.history = history
            return chat
        }
        return (chats, parentNames, soloJobs.filter { $0.ended == nil && !attachedJobs.contains($0.id) }, lastWorkByChat)
    }
}
