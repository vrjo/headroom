import AppKit
import Foundation
import HeadroomQueryCore

enum RemoteStatus: Equatable { case unknown, ok, stale, offline }

struct RemoteHostState: Equatable {
    let alias: String
    var status: RemoteStatus = .unknown
    var snapshot: RemoteSnapshot? = nil
    var failure: RemoteFailure? = nil
    var consecutiveFailures = 0
    var everSucceeded = false
    var reuseOff = false
}

// K1c: vollständige Schnittstelle, Verhalten folgt in K4.
final class RemoteMonitor {
    static let idleInterval: TimeInterval = 15, dashboardInterval: TimeInterval = 5
    static let watchdogLimit: TimeInterval = 8

    init(transport: RemoteTransport,
         home: String = NSHomeDirectory(),
         environment: [String: String] = ProcessInfo.processInfo.environment,
         sshDirectorySafe: @escaping () -> Bool,
         workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
         distributedCenter: NotificationCenter = DistributedNotificationCenter.default(),
         clock: @escaping () -> Date = Date.init,
         startsTimer: Bool = true) {}

    var onUpdate: (([RemoteHostState]) -> Void)?
    private(set) var states: [RemoteHostState] = []
    var interval: TimeInterval? { return nil }
    var wantsAgents: Bool { return false }
    var isPaused: Bool { return false }
    func configure(hosts: [String], paths: [String: String]) {}
    func setDemand(itemsShown: Bool, dashboardOpen: Bool) {}
    func tick() {}
    func shutdown() {}
    static func reduce(_ state: RemoteHostState, _ result: Result<RemoteSnapshot, RemoteFailure>) -> RemoteHostState {
        return state
    }
    static func causeText(_ failure: RemoteFailure, alias: String, everSucceeded: Bool) -> String { return "" }
}
