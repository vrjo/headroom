import Foundation

struct SoloRuntimeSummary {
    struct Group: Hashable {
        let model: String
        let effort: String?
        let role: SoloTaskPhase
    }

    struct Row: Identifiable {
        let id: Group
        let count: Int
        let median: TimeInterval

        var modelAndEffort: String { [id.model, id.effort?.capitalized].compactMap { $0 }.joined(separator: " · ") }
    }

    let window: ClosedRange<Date>?
    let rows: [Row]

    init(jobs: [SoloActivity.Job] = [], now: Date = .now) {
        var durations: [Group: [TimeInterval]] = [:]
        var endTimes: [Date] = []
        var seen: Set<String> = []
        for job in jobs.sorted(by: { $0.finishOrder > $1.finishOrder }) {
            guard let start = job.started, let end = job.ended, start.isFinite, start > 0,
                  start < end, end <= now.timeIntervalSince1970,
                  let label = job.displayModel, let role = job.taskPhase,
                  seen.insert(job.id).inserted else { continue }
            let model = Self.modelLabel(for: job.model, display: label)
            let effort = ModelName.effort(job.effort) ?? ModelName.trailingEffort(job.model)
            let group = Group(model: model, effort: effort, role: role)
            durations[group, default: []].append(end - start)
            endTimes.append(Date(timeIntervalSince1970: end))
        }
        window = endTimes.min().flatMap { first in endTimes.max().map { first ... $0 } }
        rows = durations.map { group, values in
            let ordered = values.sorted()
            let median = (ordered[(ordered.count - 1) / 2] + ordered[ordered.count / 2]) / 2
            return Row(id: group, count: ordered.count, median: median)
        }.sorted {
            ($0.id.role.rawValue, $0.modelAndEffort) < ($1.id.role.rawValue, $1.modelAndEffort)
        }
    }

    private static func modelLabel(for raw: String, display: String) -> String {
        guard raw.hasPrefix("gpt-"), ModelName.display(raw) != nil,
              let version = raw.split(separator: "-").dropFirst().first else { return display }
        return "\(display) \(version)"
    }
}
