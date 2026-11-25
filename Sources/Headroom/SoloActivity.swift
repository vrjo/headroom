import Foundation
import Darwin

/// Phase of a Solo job as shown in the chat header badge.
enum SoloTaskPhase: String, CaseIterable {
    case plan, build, review, image, test

    var title: String {
        switch self {
        case .plan: return "Plan"
        case .build: return "Build"
        case .review: return "Review"
        case .image: return "Image"
        case .test: return "Test"
        }
    }

    /// Strict String-to-enum validation; foreign values yield nil.
    static func parse(_ raw: String?) -> SoloTaskPhase? {
        guard let raw else { return nil }
        return SoloTaskPhase(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    private static let legacySuffixes: [(marker: String, phase: SoloTaskPhase)] = [
        ("@visual-checkpoint", .image), ("@visual", .image), ("@design-review", .image),
        ("@plan", .plan),
        ("@reviews", .review), ("@richtung", .review), ("@astra-high", .review), ("@neon", .review),
        ("@arbeit", .build)
    ]
    private static let prefixPhases: [SoloTaskPhase] = [.plan, .build, .review, .image, .test]

    /// Phase of an older feed entry without a `phase` field. Only the card is inspected:
    /// known suffixes at a word boundary, then an exact `<phase>:` prefix. Never name or role.
    static func legacy(card: String) -> SoloTaskPhase? {
        let text = card.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for entry in legacySuffixes where text.hasSuffix(entry.marker) {
            if let before = text.dropLast(entry.marker.count).last, before.isLetter || before.isNumber { continue }
            return entry.phase
        }
        for phase in prefixPhases where text.hasPrefix(phase.rawValue + ":") {
            return phase
        }
        return nil
    }

    /// Legacy fallback for a generic card: the start of the already validated safe task label
    /// (Planung/Umsetzung/Review/Test). Uses only the label text, never the card/project fallback.
    static func legacy(taskLabel: String?) -> SoloTaskPhase? {
        guard let label = HistoryTaskLabel.fromFeed(taskLabel, card: "", project: "") else { return nil }
        switch label.split(separator: " ").first.map(String.init) ?? "" {
        case "Planung": return .plan
        case "Umsetzung": return .build
        case "Review": return .review
        case "Test": return .test
        default: return nil
        }
    }
}

/// What a review job reviews. Optional feed field `reviewTarget`; only these values are accepted.
enum SoloReviewTarget: String, CaseIterable {
    case design, build, plan, review, milestone

    /// Kurze Tätigkeitsbezeichnung für den Hover am Balken.
    var title: String {
        switch self {
        case .design: return "Designprüfung"
        case .build: return "Bauprüfung"
        case .plan: return "Planprüfung"
        case .review: return "Review-Abnahme"
        case .milestone: return "Meilensteinprüfung"
        }
    }

    /// Strict whitelist validation; foreign values yield nil.
    static func parse(_ raw: String?) -> SoloReviewTarget? {
        guard let raw else { return nil }
        return SoloReviewTarget(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}

/// Compact badge showing a job's phase and model/Codex level.
struct SoloTaskBadge: Equatable, Identifiable {
    let id: String
    let modelInfo: ModelInfo
    let phase: SoloTaskPhase
    /// Derived from the existing safe task label.
    let topic: String?
    let help: String?
}

/// Phase and review target for the timeline hover. They travel inside the existing segment task label,
/// so no further transport type is needed. A label without a separator is a plain, legacy label.
enum SoloHoverDetail {
    struct Parsed: Equatable {
        var label: String?
        var phase: SoloTaskPhase?
        var target: SoloReviewTarget?
    }

    private static let separator: Character = "\u{1F}"
    private static let activityWords: [String: SoloTaskPhase] = [
        "Planung": .plan, "Umsetzung": .build, "Anpassung": .build,
        "Review": .review, "Prüfung": .review, "Test": .test
    ]

    /// Without a known phase the label stays untouched. The target counts only for a review.
    static func carry(label: String?, phase: SoloTaskPhase?, target: SoloReviewTarget?) -> String? {
        guard let phase else { return label }
        var plain = label ?? ""
        if plain.contains(separator) { plain = "" }
        let kept = phase == .review ? target?.rawValue : nil
        return [plain, phase.rawValue, kept ?? ""].joined(separator: String(separator))
    }

    static func parse(_ carried: String?) -> Parsed {
        guard let carried else { return Parsed() }
        guard carried.contains(separator) else { return Parsed(label: carried) }
        let parts = carried.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else { return Parsed() }
        let phase = SoloTaskPhase(rawValue: parts[1])
        let target = phase == .review ? SoloReviewTarget(rawValue: parts[2]) : nil
        return Parsed(label: parts[0].isEmpty ? nil : parts[0], phase: phase, target: target)
    }

    /// Heading of the hover for a known phase.
    static func activity(_ phase: SoloTaskPhase, target: SoloReviewTarget?) -> String {
        if phase == .review, let target { return target.title }
        switch phase {
        case .plan: return "Planung"
        case .build: return "Umsetzung"
        case .review: return "Review"
        case .image: return "Bildsichtung"
        case .test: return "Test"
        }
    }

    /// Topic of a safe label. A leading activity word is dropped only when it matches the known phase.
    static func topic(label: String, phase: SoloTaskPhase) -> String? {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let words = trimmed.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = words.first, activityWords[String(first)] == phase else { return trimmed }
        guard words.count > 1 else { return nil }
        let rest = words[1].trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? nil : rest
    }
}

/// Short-lived controller events read by the agent sampler.
enum SoloActivity {
    struct Job: Decodable, Identifiable, Equatable {
        let id, project, card, role, model, effort, host: String
        let pid: Int32
        var parentThread: String?
        var started: Double?
        var ended: Double?
        /// Optional short activity and topic supplied by the producer in both live and archived jobs.
        var taskLabel: String?
        /// Optional phase supplied by the producer. Unknown or malformed values decode as nil.
        var phase: SoloTaskPhase?
        /// True when the feed contained a `phase` key whose value is not a valid phase.
        /// Such a job stays readable, but its badge is neutral (no legacy derivation).
        var phaseInvalid: Bool = false
        /// Optional review target supplied by the producer (design/build/plan/review/milestone).
        /// Unknown or malformed values decode as nil.
        var reviewTarget: SoloReviewTarget?

        var finishOrder: (Double, Double, String) { (ended ?? -.infinity, started ?? -.infinity, id) }

        func isLocal(to device: String) -> Bool {
            switch AgentText.clean(host).trimmingCharacters(in: .whitespacesAndNewlines) {
            case "local": return true
            case "mac", "Air": return device == "Air"
            case "mbp", "Pro": return device == "Pro"
            default: return false
            }
        }

        func isRunning(localDevice: String = LocalDeviceIdentity.label) -> Bool {
            guard ended == nil, pid > 0 else { return false }
            // The feed's end event is authoritative for workers on other machines.
            return !isLocal(to: localDevice) || kill(pid, 0) == 0 || errno == EPERM
        }

        var displayModel: String? {
            guard let display = ModelName.display(model) else {
                let cleaned = AgentText.clean(model).trimmingCharacters(in: .whitespacesAndNewlines)
                return cleaned.isEmpty ? nil : cleaned
            }
            if model.hasPrefix("gemini-"), let version = model.split(separator: "-").dropFirst().first {
                return "Gemini \(version) \(display)"
            }
            return display
        }
        var workerName: String { AgentText.clean(role).capitalized }

        /// Effective phase. The canonical feed phase is authoritative: the producer only sets
        /// `image` after images were actually handed over, so an explicit `review` stays Review
        /// even for an image-looking card. A present but invalid phase key yields nil (neutral).
        /// Only when the key is missing, the legacy marker of the card is used, then the start
        /// of a validated safe task label for generic cards.
        var taskPhase: SoloTaskPhase? {
            if let phase { return phase }
            guard !phaseInvalid else { return nil }
            return SoloTaskPhase.legacy(card: card) ?? SoloTaskPhase.legacy(taskLabel: taskLabel)
        }
    }

    private static func read(_ directory: URL) -> [Job] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap(readJob)
    }

    static func runtimeSummary(in history: URL, now: Date = .now) -> SoloRuntimeSummary {
        SoloRuntimeSummary(jobs: read(history), now: now)
    }

    private static func readJob(_ url: URL) -> Job? {
        guard let data = try? Data(contentsOf: url),
              let job = try? JSONDecoder().decode(Job.self, from: data),
              job.pid > 0 else { return nil }
        return job
    }

    static func phaseReceipts(home: String, parent: String, now: TimeInterval) -> [Job] {
        guard let id = UUID(uuidString: parent) else { return [] }
        let folder = URL(fileURLWithPath: home)
            .appendingPathComponent("Library/Application Support/Headroom/SoloChatPhases")
            .appendingPathComponent(id.uuidString.lowercased())
        return SoloTaskPhase.allCases.compactMap { phase in
            guard let job = readJob(folder.appendingPathComponent(phase.rawValue + ".json")),
                  job.parentThread.flatMap(UUID.init(uuidString:)) == id,
                  job.phase == phase, let end = job.ended, end.isFinite, end > 0, end <= now else { return nil }
            return job
        }
    }

    private static func recentlyFinished(_ job: Job, now: TimeInterval) -> Bool {
        job.ended.map { $0 > now - HistoryBuilder.window && $0 <= now } ?? false
    }

    static func active(in directory: URL, history: Bool = false,
                       now: TimeInterval = Date().timeIntervalSince1970) -> [Job] {
        read(directory).filter { history ? recentlyFinished($0, now: now) : $0.isRunning() }
            .sorted { $0.id < $1.id }
    }

    struct Snapshot: RandomAccessCollection {
        let visibleJobs: [Job]
        let finishedByParent: [String: [Job]]
        var lastFinishedPhases: [String: Job] { finishedByParent.compactMapValues(\.first) }

        var startIndex: Int { visibleJobs.startIndex }
        var endIndex: Int { visibleJobs.endIndex }
        subscript(index: Int) -> Job { visibleJobs[index] }
    }

    static func lastFinishedPhases(in jobs: some Sequence<Job>, now: TimeInterval) -> [String: Job] {
        finishedByParent(in: jobs, now: now).compactMapValues(\.first)
    }

    static func finishedByParent(in jobs: some Sequence<Job>, now: TimeInterval) -> [String: [Job]] {
        let finished = jobs.filter { $0.parentThread != nil && $0.taskPhase != nil && $0.ended.map { $0 <= now } == true }
            .sorted { $0.finishOrder > $1.finishOrder }
        return Dictionary(grouping: finished, by: { $0.parentThread ?? "" })
    }

    static func jobs(live: URL, history: URL?, now: TimeInterval,
                     localDevice: String = LocalDeviceIdentity.label) -> Snapshot {
        let current = read(live).filter { $0.isRunning(localDevice: localDevice) || (history != nil && recentlyFinished($0, now: now)) }
        // A stale live file can outlast its history window while the controller PID is still alive.
        let archive = history.map { directory in
            read(directory).filter { $0.ended.map { $0 <= now } == true }
        } ?? []
        let jobs = Dictionary((current + archive).map { ($0.id, $0) }, uniquingKeysWith: { current, next in
            (current.ended ?? -.infinity) > (next.ended ?? -.infinity) ? current : next
        })
        let visibleJobs = jobs.values.filter { $0.ended == nil || recentlyFinished($0, now: now) }
            .sorted { $0.id < $1.id }
        // Older jobs can still label a visible chat without extending the worker history window.
        return Snapshot(visibleJobs: visibleJobs, finishedByParent: finishedByParent(in: jobs.values, now: now))
    }
}

/// Tolerant decoding: the phase never makes a job unreadable. The initializer lives in an
/// extension so the memberwise initializer stays available.
extension SoloActivity.Job {
    private enum CodingKeys: String, CodingKey {
        case id, project, card, role, model, effort, host, pid, parentThread, started, ended, taskLabel, phase, reviewTarget
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        project = try container.decode(String.self, forKey: .project)
        card = try container.decode(String.self, forKey: .card)
        role = try container.decode(String.self, forKey: .role)
        model = try container.decode(String.self, forKey: .model)
        effort = try container.decode(String.self, forKey: .effort)
        host = try container.decode(String.self, forKey: .host)
        pid = try container.decode(Int32.self, forKey: .pid)
        parentThread = try container.decodeIfPresent(String.self, forKey: .parentThread)
        started = try container.decodeIfPresent(Double.self, forKey: .started)
        ended = try container.decodeIfPresent(Double.self, forKey: .ended)
        taskLabel = try container.decodeIfPresent(String.self, forKey: .taskLabel)
        let rawPhase: String? = try? container.decode(String.self, forKey: .phase)
        phase = SoloTaskPhase.parse(rawPhase)
        phaseInvalid = container.contains(.phase) && phase == nil
        let rawTarget: String? = try? container.decode(String.self, forKey: .reviewTarget)
        reviewTarget = SoloReviewTarget.parse(rawTarget)
    }
}

struct SoloWorker: Equatable, Identifiable {
    let job: SoloActivity.Job
    let parentName: String?

    var id: String { "solo:" + job.id }
    var host: String {
        let name = AgentText.clean(job.host).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Unbekannter Rechner" : name
    }
    var tool: AgentTool {
        switch job.role.lowercased() {
        case "sonnet", "opus": return .claude
        case "neon": return .agy
        default: return .codex
        }
    }
    var model: ModelInfo { ModelInfo(model: job.displayModel, effort: ModelName.effort(job.effort)) }
    var title: String { AgentText.clean("Solo · " + job.workerName + " · " + job.card) }
    var projectLabel: String { AgentText.clean(job.project) }
    var parentLabel: String? { parentName.map(AgentText.clean) }
    var parentContext: String {
        if let parentLabel { return "Hauptchat · " + parentLabel }
        if let id = job.parentThread { return "Unbekannter Hauptchat · " + String(AgentText.clean(id).suffix(8)) }
        return "Kein Hauptchat erfasst"
    }
    var parentHelp: String {
        [parentContext, job.parentThread.map(AgentText.clean)].compactMap { $0 }.joined(separator: " · ")
    }
    var parentURL: URL? {
        guard parentName != nil, let id = job.parentThread, UUID(uuidString: id) != nil else { return nil }
        return URL(string: "codex://threads/" + id)
    }
    var status: String {
        if job.ended != nil { return "Fertig" }
        return "Aktiv"
    }

    var subagent: SubagentInfo {
        SubagentInfo(id: id, type: job.workerName, description: AgentText.clean(job.card),
                     model: model, tool: tool, host: host, finishedAt: job.ended)
    }

    var taskLabel: String? {
        HistoryTaskLabel.fromFeed(job.taskLabel, card: job.card, project: job.project)
    }

    /// Segment label for the timeline. Carries the explicit feed phase and the review target for the hover.
    /// Legacy jobs without an explicit phase keep the plain safe label.
    var hoverLabel: String? {
        SoloHoverDetail.carry(label: taskLabel, phase: job.phase, target: job.reviewTarget)
    }

    /// Badge of an unfinished job with a known phase; nil otherwise.
    var taskBadge: SoloTaskBadge? {
        job.ended == nil ? phaseBadge : nil
    }

    var phaseBadge: SoloTaskBadge? {
        guard let phase = job.taskPhase else { return nil }
        let topic = taskLabel.flatMap { $0.isEmpty ? nil : $0 }
        return SoloTaskBadge(id: id, modelInfo: model, phase: phase, topic: topic,
                             help: topic.map { phase.title + " · " + $0 })
    }

    /// Badges of all running workers (not ended, process alive per the existing invariants),
    /// sorted stably by start time (unknown last), then id.
    static func runningTaskBadges(_ workers: [SoloWorker], localDevice: String) -> [SoloTaskBadge] {
        workers.filter { $0.job.ended == nil && $0.job.isRunning(localDevice: localDevice) }
            .sorted { lhs, rhs in
                let left = lhs.job.started ?? Double.infinity
                let right = rhs.job.started ?? Double.infinity
                return left != right ? left < right : lhs.job.id < rhs.job.id
            }
            .compactMap { $0.taskBadge }
    }

    var run: AgentRun? {
        guard let start = job.started, start.isFinite else { return nil }
        let effort = model.effort.flatMap(Effort.init(rawValue:))
        return AgentRun(agentID: id, start: start, end: job.ended, running: job.ended == nil,
                        model: ModelAlias.of(display: model.model), effort: effort, tool: tool,
                        segments: [LaneSegment(start: start, end: job.ended, effort: effort, model: model.model, taskLabel: hoverLabel)],
                        modelName: model.model, workerName: job.workerName, host: host)
    }

    func history(now: TimeInterval, running: Bool? = nil) -> ChatHistory {
        let alias = ModelAlias.of(display: model.model)
        let effort = model.effort.flatMap(Effort.init(rawValue:))
        var history = ChatHistory(lastModel: alias, lastModelName: model.model, lastEffort: effort)
        let end = min(job.ended ?? now, now)
        if let start = job.started, start.isFinite, start < end {
            history.phases = [Phase(start: start, end: end, state: .working, model: alias, effort: effort,
                                    planning: false, promptOffset: nil, modelName: model.model,
                                    isOpen: job.ended == nil && (running ?? job.isRunning()), taskLabel: hoverLabel)]
        }
        return history
    }
}
