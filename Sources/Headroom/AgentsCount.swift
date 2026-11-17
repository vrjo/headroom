import Foundation

struct AgentsCount: Equatable {
    var chats: Int
    var agents: Int
    var waiting: Int

    var text: String {
        var parts: [String] = []
        if chats > 0 {
            parts.append("\(chats) chat" + (chats == 1 ? "" : "s") + (agents > 0 ? "" : " working"))
        }
        if agents > 0 { parts.append("\(agents) agent" + (agents == 1 ? "" : "s") + " working") }
        if waiting > 0 { parts.append("\(waiting) waiting for you") }
        return parts.isEmpty ? "No agents working" : parts.joined(separator: " · ")
    }
}

/// Reine Zählung: Laufzeilen tragen Agenten, aber keinen zusätzlichen Hauptchat bei.
enum AgentsCounting {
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

    static func header(local: [AgentChat], groups: [String: AgentGroup], remote: [RemoteAgentRow]) -> AgentsCount {
        AgentsCount(chats: local.filter(isWorkingChat).count + remote.filter { $0.agent.status == "busy" }.count,
                    agents: local.reduce(0) { $0 + $1.workingAgents }
                        + remote.reduce(0) { $0 + ($1.agent.subagents ?? 0) },
                    waiting: local.filter { isChat($0) && groups[$0.id] == .waiting }.count)
    }
}
