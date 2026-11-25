import Darwin
import Foundation
import SwiftUI

struct OrchestratorWorkerStatus: Decodable, Equatable, Identifiable, Sendable {
    enum Phase: String, Decodable, Sendable {
        case scout, critique, build, review, gate

        var role: String { rawValue.capitalized }

        var activity: String {
            switch self {
            case .scout: return "sucht"
            case .critique: return "prüft Spec"
            case .build: return "baut"
            case .review: return "prüft"
            case .gate: return "läuft"
            }
        }
    }

    enum Provider: String, Decodable, Sendable {
        case codex, claude, agy, antigravity, gemini

        var label: String {
            switch self {
            case .agy, .antigravity: return "Antigravity"
            default: return rawValue.capitalized
            }
        }

        var tool: AgentTool {
            switch self {
            case .codex: return .codex
            case .claude: return .claude
            case .agy, .antigravity, .gemini: return .agy
            }
        }
    }

    enum Location: String, Decodable, Sendable {
        case mac, mbp

        var label: String { self == .mac ? "Mac" : "MacBook Pro" }

        func matches(_ tab: AgentsTab, localDevice: String = LocalDeviceIdentity.label) -> Bool {
            switch tab {
            case .all: return true
            case .local: return rawValue != AgentsLayout.peerAlias(localDevice: localDevice)
            case .host(let alias): return alias == rawValue
            }
        }
    }

    let id: UUID
    let worktree: String
    let location: Location
    let startedAt: TimeInterval
    let updatedAt: TimeInterval
    let fallback: Bool
    let activityLabel: String
    let phase: Phase
    let provider: Provider?
    let modelLabel: String?
    let effortLabel: String?
    let endedAt: TimeInterval?
    let status: String?
    let taskID: String?
    let workerPID: pid_t?

    private enum CodingKeys: String, CodingKey {
        case version, worktree, phase, provider, model, effort, location, fallback, status
        case id = "run_id"
        case startedAt = "started_at"
        case updatedAt = "updated_at"
        case endedAt = "ended_at"
        case taskID = "task_id"
        case workerPID = "worker_pid"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard try values.decode(Int.self, forKey: .version) == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: values,
                                                   debugDescription: "Unsupported worker status version")
        }
        id = try values.decode(UUID.self, forKey: .id)
        worktree = try values.decode(String.self, forKey: .worktree)
        location = try values.decode(Location.self, forKey: .location)
        startedAt = try values.decode(TimeInterval.self, forKey: .startedAt)
        updatedAt = try values.decode(TimeInterval.self, forKey: .updatedAt)
        fallback = try values.decode(Bool.self, forKey: .fallback)
        phase = try values.decode(Phase.self, forKey: .phase)
        provider = try values.decodeIfPresent(Provider.self, forKey: .provider)
        endedAt = try values.decodeIfPresent(TimeInterval.self, forKey: .endedAt)
        status = try values.decodeIfPresent(String.self, forKey: .status)
        taskID = try values.decodeIfPresent(String.self, forKey: .taskID)
        workerPID = try values.decodeIfPresent(pid_t.self, forKey: .workerPID)
        let model = try values.decodeIfPresent(String.self, forKey: .model)
        let effort = try values.decodeIfPresent(String.self, forKey: .effort)
        modelLabel = model.flatMap { ModelName.display($0) ?? ModelName.rolloutID($0, display: nil) }
        effortLabel = effort.flatMap { ModelName.effort($0) ?? ($0 == "ultra" ? $0 : nil) }

        // Remote worktrees need not exist on this Mac. Validate the path lexically.
        let components = worktree.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard worktree.hasPrefix("/"), worktree.rangeOfCharacter(from: .controlCharacters) == nil,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw DecodingError.dataCorruptedError(forKey: .worktree, in: values,
                                                   debugDescription: "Expected a canonical absolute worktree path")
        }
        guard startedAt.isFinite, updatedAt.isFinite, startedAt >= 0, updatedAt >= startedAt else {
            throw DecodingError.dataCorruptedError(forKey: .updatedAt, in: values,
                                                   debugDescription: "Invalid worker timestamps")
        }
        if let endedAt, !endedAt.isFinite || endedAt < startedAt {
            throw DecodingError.dataCorruptedError(forKey: .endedAt, in: values,
                                                   debugDescription: "Invalid worker end time")
        }
        if phase == .gate, (model == nil || modelLabel != nil), (effort == nil || effortLabel != nil) {
            activityLabel = "Gate läuft"
        } else if phase != .gate, let provider, let modelLabel, let effortLabel {
            activityLabel = "\(provider.label) \(modelLabel) \(effortLabel.capitalized) \(phase.activity)"
        } else {
            throw DecodingError.dataCorruptedError(forKey: .phase, in: values,
                                                   debugDescription: "Invalid model, effort or provider for worker phase")
        }
    }

    private var pathComponents: [Substring] { worktree.split(separator: "/") }

    var projectLabel: String {
        let parts = pathComponents
        if parts.count >= 4, parts[parts.count - 4] == ".t3", parts[parts.count - 3] == "worktrees" {
            return String(parts[parts.count - 2])
        }
        return worktreeLabel
    }

    var worktreeLabel: String { pathComponents.last.map(String.init) ?? worktree }
    var fallbackLabel: String? { fallback ? "Fallback" : nil }
    var workerRole: String { phase.role }
    var tool: AgentTool { provider?.tool ?? .agy }
    var agentID: String { id.uuidString }
    var host: String { AgentsLayout.deviceName(location.rawValue) }

    var subagent: SubagentInfo {
        let model = ModelInfo(model: modelLabel, effort: effortLabel)
        return SubagentInfo(id: agentID, type: workerRole, description: activityLabel,
                            model: model, tool: tool, host: host,
                            finishedAt: endedAt, workerRole: workerRole)
    }

    var run: AgentRun {
        let effort = effortLabel.flatMap(Effort.init(rawValue:))
        return AgentRun(agentID: agentID, start: startedAt, end: endedAt, running: endedAt == nil,
                        model: ModelAlias.of(display: modelLabel), effort: effort, tool: tool,
                        segments: [LaneSegment(start: startedAt, end: endedAt, effort: effort,
                                               model: modelLabel, taskLabel: activityLabel)],
                        modelName: modelLabel, workerName: workerRole, host: host)
    }

    func elapsedSeconds(at now: TimeInterval) -> TimeInterval {
        max(0, now - startedAt).rounded(.down)
    }
}

struct OrchestratorWorkerSnapshot: Sendable {
    static let ttl: TimeInterval = 15
    let now: TimeInterval
    let workers: [OrchestratorWorkerStatus]

    static func read(directory: URL, now: TimeInterval? = nil) -> Self {
        let sampledAt = now ?? Date().timeIntervalSince1970
        return read(directory: directory, now: sampledAt) { worker in
            worker.endedAt == nil && worker.updatedAt <= sampledAt && sampledAt - worker.updatedAt < ttl
        }
    }

    static func readHistory(directory: URL, now: TimeInterval, window: TimeInterval = HistoryBuilder.window) -> Self {
        read(directory: directory, now: now) { worker in
            guard let end = worker.endedAt else { return false }
            return end <= now && now - end <= window
        }
    }

    private static func read(directory: URL, now: TimeInterval,
                             including: (OrchestratorWorkerStatus) -> Bool) -> Self {
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return Self(now: now, workers: []) }
        defer { close(descriptor) }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let decoder = JSONDecoder()
        var workers: [UUID: OrchestratorWorkerStatus] = [:]
        for file in files.sorted() {
            guard !Task.isCancelled else { break }
            guard file.hasSuffix(".json"), let id = UUID(uuidString: String(file.dropLast(5))),
                  let data = readReceipt(file, at: descriptor),
                  let worker = try? decoder.decode(OrchestratorWorkerStatus.self, from: data),
                  worker.id == id, including(worker) else { continue }
            // UUID spelling is case insensitive, even on a case-sensitive volume.
            if let previous = workers[worker.id], previous.updatedAt >= worker.updatedAt { continue }
            workers[worker.id] = worker
        }
        return Self(now: now, workers: workers.values.sorted {
            $0.startedAt == $1.startedAt ? $0.id.uuidString < $1.id.uuidString : $0.startedAt < $1.startedAt
        })
    }

    private static func readReceipt(_ name: String, at directory: Int32) -> Data? {
        let limit = 65_536
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard let file = FileIdentity.of(descriptor: fd), file.regular, file.size <= limit,
              let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: limit + 1),
              data.count <= limit else { return nil }
        return data
    }
}

struct OrchestratorWorkerActivity: View {
    let workers: [OrchestratorWorkerStatus]
    var isVisible = true

    /// Elapsed seconds only need a coarse refresh; a 1 s tick would wake the whole board every second.
    nonisolated static let tickInterval: TimeInterval = 5

    nonisolated static func liveWorkers(_ workers: [OrchestratorWorkerStatus], tab: AgentsTab,
                                        localDevice: String = LocalDeviceIdentity.label) -> [OrchestratorWorkerStatus] {
        workers.filter { $0.endedAt == nil && $0.location.matches(tab, localDevice: localDevice) }
    }

    nonisolated static func standaloneWorkers(_ workers: [OrchestratorWorkerStatus], chatIDs: [UUID: String],
                                              rows: [AgentRow], expanded: Set<String>) -> [OrchestratorWorkerStatus] {
        let displayedAgents = Set(rows.compactMap { row -> String? in
            guard case .agent(let chatID, let agent) = row, expanded.contains(chatID) else { return nil }
            return agent.id
        })
        let displayedChats = Set(rows.compactMap { row -> String? in
            guard case .chat(let chat) = row else { return nil }
            return chat.id
        })
        return workers.filter { worker in
            guard let chatID = chatIDs[worker.id], displayedChats.contains(chatID), expanded.contains(chatID) else {
                return true
            }
            return !displayedAgents.contains(worker.agentID)
        }
    }

    var body: some View {
        if !workers.isEmpty {
            if isVisible {
                TimelineView(.periodic(from: .now, by: Self.tickInterval)) { timeline in
                    rows(now: timeline.date.timeIntervalSince1970)
                }
            } else {
                rows(now: Date().timeIntervalSince1970)
            }
        }
    }

    private func rows(now: TimeInterval) -> some View {
        VStack(spacing: 0) {
            ForEach(workers) { worker in
                row(worker, now: now)
            }
        }
    }

    private func row(_ worker: OrchestratorWorkerStatus, now: TimeInterval) -> some View {
        let elapsed = worker.elapsedSeconds(at: now)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(worker.activityLabel)
                    .font(.system(size: 12))
                    .foregroundStyle(Nebula.ink)
                HStack(spacing: 4) {
                    project(worker)
                    Text("· \(worker.location.label)").fixedSize()
                }
                .font(.system(size: 10))
                .foregroundStyle(Nebula.body)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(elapsed, format: .number) s")
                    .monospacedDigit()
                    .accessibilityLabel(Text("\(elapsed, format: .number) Sekunden"))
                if let fallback = worker.fallbackLabel {
                    Text(fallback)
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(Nebula.body)
            .fixedSize()
        }
        .padding(.horizontal, 8)
        .frame(minHeight: CGFloat(AgentsLayout.rowHeight))
        .help(Text(verbatim: worker.worktree))
        .accessibilityElement(children: .combine)
    }

    private func project(_ worker: OrchestratorWorkerStatus) -> some View {
        ViewThatFits(in: .horizontal) {
            if worker.projectLabel != worker.worktreeLabel {
                Text("\(worker.projectLabel) · \(worker.worktreeLabel)").fixedSize(horizontal: true, vertical: false)
            }
            Text(worker.projectLabel)
        }
    }
}
