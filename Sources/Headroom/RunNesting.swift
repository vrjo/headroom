import Foundation

/// Faltet zugeordnete Läufe nach der Messung in ihren Hauptchat.
enum RunNesting {
    static func nest(_ report: AgentReport) -> AgentReport {
        var result = report
        let parents = Dictionary(result.chats.enumerated().map { ($0.element.id, $0.offset) },
                                 uniquingKeysWith: { first, _ in first })
        var removed = Set<String>()
        // Die Reihenfolge innerhalb einer Laufgruppe bleibt erhalten; Codex steht vor agy.
        let runs = report.chats.filter { $0.parentID != nil }.sorted {
            let left = $0.kind == .chat(.codex) ? 0 : 1
            let right = $1.kind == .chat(.codex) ? 0 : 1
            return (left, $0.id) < (right, $1.id)
        }
        for run in runs {
            guard let parentID = run.parentID, let index = parents[parentID] else { continue }
            result.chats[index].runCount += run.runningAgents
            result.chats[index].subagents += run.subagents
            result.chats[index].footprint += run.footprint
            result.chats[index].cpuPercent += run.cpuPercent
            result.chats[index].childCPUPercent += run.cpuPercent
            result.chats[index].memberPIDs = Array(Set(result.chats[index].memberPIDs + run.memberPIDs)).sorted()
            removed.insert(run.id)
        }
        result.chats.removeAll { removed.contains($0.id) }
        result.chats.sort { ($0.footprint, $1.id) > ($1.footprint, $0.id) }
        return result
    }
}
