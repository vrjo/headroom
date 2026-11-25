import Foundation
import Combine
import os

struct AgentDeviceLoad: Equatable {
    let cpuPercent: Double?
    let gpuPercent: Double?

    init?(cpu: Double?, gpu: Double?) {
        cpuPercent = cpu.flatMap { $0.isFinite ? Self.displayedPercent($0) : nil }
        gpuPercent = gpu.flatMap { $0.isFinite ? Self.displayedPercent($0) : nil }
        guard cpuPercent != nil || gpuPercent != nil else { return nil }
    }

    private static func displayedPercent(_ percent: Double) -> Double {
        let bounded = min(max(percent, 0), 100)
        return bounded > 0 && bounded < 0.5 ? 0.25 : bounded.rounded()
    }

    var cpuLabel: String { "CPU \(Self.readingLabel(cpuPercent))" }
    var gpuLabel: String { "GPU \(Self.readingLabel(gpuPercent))" }

    static let missingCPULabel = "CPU —"
    static let missingGPULabel = "GPU —"
    static let help = "CPU utilization across all cores. GPU utilization is measured separately for the device."

    private static func readingLabel(_ percent: Double?) -> String {
        percent.map(Share.label) ?? "—"
    }
}

/// Nur die angezeigte Genauigkeit der Kopfwerte zählt für einen neuen Zustand.
struct AgentsHeadValues: Equatable {
    let ramStep: Int?
    let cpuStep: Int?
    let deviceLoad: AgentDeviceLoad?
    let usedBytes: UInt64
    let totalBytes: UInt64
    let watts: Int?
    let cores: Int

    init(ramStep: Int? = nil, cpuStep: Int? = nil, cpuPercent: Double? = nil,
         gpuPercent: Double? = nil, usedBytes: UInt64 = 0, totalBytes: UInt64 = 0,
         watts: Int? = nil, cores: Int = 1) {
        self.ramStep = ramStep
        self.cpuStep = cpuStep
        deviceLoad = AgentDeviceLoad(cpu: cpuPercent, gpu: gpuPercent)
        let gib = 1_073_741_824.0
        self.usedBytes = UInt64((Double(usedBytes) / gib * 10).rounded() * gib / 10)
        self.totalBytes = totalBytes
        self.watts = watts
        self.cores = cores
    }
}

/// Vollständiger Anzeigezustand; Berichtszeilen behalten ihre Messgenauigkeit.
struct AgentsFeedState: Equatable {
    var head = AgentsHeadValues()
    var report: AgentReport?
    var reserve = AgentsReserve()
    var groups: [String: AgentGroup] = [:]
    var expanded: Set<String> = []
    var armedID: String?
    var listCeiling: Double = .greatestFiniteMagnitude
    var popoverHeightCeiling: CGFloat = .greatestFiniteMagnitude
    var agentsTab = "all"
    var remoteHosts: [String] = []
    var remoteStates: [RemoteHostState] = []
    var keepExpanded = false
    var sinceMinutes: [String: Int] = [:]
    var historyNow: TimeInterval? = nil
    var promptOnHover: Bool = false
}

@MainActor
final class AgentsFeed: ObservableObject {
    private static let logger = Logger(subsystem: "com.headroom.app", category: "feed")

    // K10 begrenzt Neuzeichnen nur im Board; PopoverView beobachtet weiterhin das ganze Modell.
    @Published private(set) var state = AgentsFeedState()
    @Published private(set) var isVisible: Bool = false
    private(set) var publishCount = 0

    func setVisible(_ visible: Bool) {
        guard isVisible != visible else { return }
        isVisible = visible
    }

    func publish(_ next: AgentsFeedState) {
        guard next != state else { return }
        publishCount += 1
        Self.logger.notice("publish")
        state = next
    }
}
