import Foundation

struct AgentsCount: Equatable {
    var chats: Int
    var agents: Int
    var waiting: Int

    var text: String {
        var parts: [String] = []
        if chats > 0 {
            parts.append("\(chats) Chat" + (chats == 1 ? "" : "s") + (agents > 0 ? "" : " aktiv"))
        }
        if agents > 0 { parts.append("\(agents) Agent" + (agents == 1 ? "" : "en") + " aktiv") }
        if waiting > 0 {
            parts.append("\(waiting) " + (waiting == 1 ? "wartet" : "warten") + " auf dich")
        }
        return parts.isEmpty ? "Keine Agenten aktiv" : parts.joined(separator: " · ")
    }
}

/// Reine Zählung: Laufzeilen tragen Agenten, aber keinen zusätzlichen Hauptchat bei.
enum AgentsCounting {
    static let waitingWindow: TimeInterval = 300

    static func liveChat(_ chat: AgentChat, at now: TimeInterval) -> Bool {
        guard chat.kind != .leftRunning, chat.parentID == nil else { return false }
        if chat.status == .busy || chat.workingAgents > 0 { return true }
        guard let ended = chat.waitingSince else { return false }
        return ended <= now && now - ended < waitingWindow
    }

    static func deviceCounts(_ report: AgentReport, now: TimeInterval, localDevice: String = LocalDeviceIdentity.label) -> (local: Int, peer: Int) {
        let jobs = report.soloWorkers
        let peerAlias = AgentsLayout.peerAlias(localDevice: localDevice)
        let orchestrator = Dictionary(report.orchestratorWorkers.filter { $0.endedAt == nil }.map { ($0.id, $0) },
                                      uniquingKeysWith: { $0.updatedAt >= $1.updatedAt ? $0 : $1 })
        let ids = Set(jobs.flatMap { [$0.id, $0.job.id] } + orchestrator.values.map(\.agentID))
        let chats = report.chats.filter { liveChat($0, at: now) }
        let local = chats.reduce(0) { sum, chat in
            let native = max(0, chat.workingAgents - chat.subagents.filter { ids.contains($0.id) }.count)
            return sum + (chat.status == .busy && isChat(chat) ? 1 : 0) + native
        }
        let localJobs = jobs.filter { AgentsLayout.soloHost($0, localDevice: localDevice) == "local" }.count
        let peerJobs = jobs.filter { AgentsLayout.soloHost($0, localDevice: localDevice) == peerAlias }.count
        let peerWorkers = orchestrator.values.filter { $0.location.rawValue == peerAlias }.count
        let localWorkers = orchestrator.count - peerWorkers
        return (local + localJobs + localWorkers, peerJobs + peerWorkers)
    }

    private static func isChat(_ chat: AgentChat) -> Bool {
        chat.kind != .leftRunning && !chat.id.hasPrefix("codex-run:") && !chat.id.hasPrefix("agy-run:")
    }

    private static func isWorking(_ chat: AgentChat, hasActivity: () -> Bool) -> Bool {
        guard isChat(chat) else { return false }
        switch chat.kind {
        case .chat(.claude): return chat.status == .busy
        case .chat(.codex), .chat(.agy):
            return chat.status == .busy || (chat.status == nil && hasActivity())
        case .leftRunning: return false
        }
    }

    static func isWorkingChat(_ chat: AgentChat) -> Bool {
        isWorking(chat, hasActivity: { chat.activity != nil })
    }

    static func workingChats(_ report: AgentReport, names: [pid_t: String]) -> Int {
        report.chats.filter { chat in
            isWorking(chat, hasActivity: {
                AgentActivityRules.processActivity(names: chat.memberPIDs.compactMap { names[$0] }) != nil
            })
        }.count
    }

    static func header(local: [AgentChat], groups: [String: AgentGroup], remote: [RemoteAgentRow],
                       workers: [SoloWorker] = [], orchestratorWorkers: [OrchestratorWorkerStatus] = []) -> AgentsCount {
        let attachedIDs = Set(local.filter { $0.workingAgents > 0 }.flatMap { chat in
            chat.subagents.filter { $0.finishedAt == nil }.map(\.id)
        })
        let workerIDs = Set(orchestratorWorkers.filter { $0.endedAt == nil }.map(\.agentID))
        return AgentsCount(chats: local.filter(isWorkingChat).count + remote.filter { $0.agent.status == "busy" || $0.agent.status == nil }.count,
                    agents: local.reduce(0) { $0 + $1.workingAgents }
                        + remote.reduce(0) { $0 + ($1.agent.subagents ?? 0) }
                        + workers.filter { $0.job.ended == nil }.count
                        + workerIDs.subtracting(attachedIDs).count,
                    waiting: local.filter { isChat($0) && groups[$0.id] == .waiting }.count
                        + remote.filter { $0.agent.status == "waiting" }.count)
    }
}
