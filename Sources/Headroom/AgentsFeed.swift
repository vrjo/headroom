import Foundation
import Combine
import os

/// Nur die angezeigte Genauigkeit der Kopfwerte zählt für einen neuen Zustand.
struct AgentsHeadValues: Equatable {
    let ramStep: Int?
    let computeStep: Int?
    let computePercent: Double?
    let usedBytes: UInt64
    let totalBytes: UInt64
    let watts: Int?
    let cores: Int

    init(ramStep: Int? = nil, computeStep: Int? = nil, computePercent: Double? = nil,
         usedBytes: UInt64 = 0, totalBytes: UInt64 = 0, watts: Int? = nil, cores: Int = 1) {
        self.ramStep = ramStep
        self.computeStep = computeStep
        self.computePercent = computePercent.map { $0 > 0 && $0 < 0.5 ? 0.25 : $0.rounded() }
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
    var reserve = AgentsSurfaceReserves()
    var groups: [String: AgentGroup] = [:]
    var expanded: Set<String> = []
    var armedID: String?
    var listCeiling: Double = .greatestFiniteMagnitude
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
    private(set) var publishCount = 0

    func publish(_ next: AgentsFeedState) {
        guard next != state else { return }
        publishCount += 1
        Self.logger.notice("publish")
        state = next
    }
}
