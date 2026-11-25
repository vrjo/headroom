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

// Zustand und Transport-Antworten werden ausschließlich auf dem Hauptfaden verarbeitet.
final class RemoteMonitor {
    static let idleInterval: TimeInterval = 15, dashboardInterval: TimeInterval = 5
    static let pinnedInterval: TimeInterval = 15
    static let watchdogLimit: TimeInterval = 8

    private let transport: RemoteTransport
    private let home: String
    private let environment: [String: String]
    private let sshDirectorySafe: () -> Bool
    private let clock: () -> Date
    private let startsTimer: Bool
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var pauseReasons: Set<String> = []
    private var itemsShown = false
    private var dashboardOpen = false
    private var pinned = false
    private var stopped = false
    private var paths: [String: String] = [:]
    private var startedMaster: Set<String> = []
    private var sequences: [String: UInt64] = [:]
    private struct Running {
        let number: UInt64
        let start: Date
        let handle: TransportHandle
    }
    private var running: [String: Running] = [:]
    private var timer: DispatchSourceTimer?
    private var timerInterval: TimeInterval?

    init(transport: RemoteTransport,
         home: String = NSHomeDirectory(),
         environment: [String: String] = ProcessInfo.processInfo.environment,
         sshDirectorySafe: @escaping () -> Bool,
         workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
         distributedCenter: NotificationCenter = DistributedNotificationCenter.default(),
         clock: @escaping () -> Date = Date.init,
         startsTimer: Bool = true, observesDisplayState: Bool = true) {
        self.transport = transport
        self.home = home
        self.environment = environment
        self.sshDirectorySafe = sshDirectorySafe
        self.clock = clock
        self.startsTimer = startsTimer
        observe(workspaceCenter, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification, reason: "sleep")
        if observesDisplayState {
            observe(workspaceCenter, NSWorkspace.screensDidSleepNotification,
                    NSWorkspace.screensDidWakeNotification, reason: "screen")
            observe(distributedCenter, Notification.Name("com.apple.screenIsLocked"),
                    Notification.Name("com.apple.screenIsUnlocked"), reason: "lock")
        }
    }

    deinit {
        timer?.cancel()
        for (center, token) in observers { center.removeObserver(token) }
        for query in running.values { query.handle.cancel() }
    }

    var onUpdate: (([RemoteHostState]) -> Void)?
    private(set) var states: [RemoteHostState] = []
    var interval: TimeInterval? {
        guard !stopped, !states.isEmpty, !isPaused, itemsShown || dashboardOpen || pinned || countRequested else { return nil }
        if dashboardOpen { return Self.dashboardInterval }
        return pinned ? Self.pinnedInterval : Self.idleInterval
    }
    var countRequested = false
    var wantsAgents: Bool { return dashboardOpen || pinned || countRequested }
    var isPaused: Bool { return !pauseReasons.isEmpty }

    private func observe(_ center: NotificationCenter, _ pause: Notification.Name,
                         _ resume: Notification.Name, reason: String) {
        for (name, pauses) in [(pause, true), (resume, false)] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.setPaused(pauses, reason: reason)
            }
            observers.append((center, token))
        }
    }

    func setDisplayPaused(_ paused: Bool) {
        setPaused(paused, reason: "display")
    }

    private func setPaused(_ paused: Bool, reason: String) {
        guard !stopped else { return }
        let wasPaused = isPaused
        if paused {
            pauseReasons.insert(reason)
        } else {
            pauseReasons.remove(reason)
        }
        guard wasPaused != isPaused else { return }
        if isPaused {
            // Remove queries before cancellation so late completions are ignored.
            let queries = running
            running.removeAll()
            for query in queries.values { query.handle.cancel() }
        }
        updateTimer()
        if !isPaused { tick() }
    }

    private func updateTimer() {
        let next = interval
        guard next != timerInterval else { return }
        timer?.cancel()
        timer = nil
        timerInterval = next
        guard startsTimer, let next = next else { return }
        let source = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "com.headroom.remote", qos: .utility))
        source.schedule(deadline: .now(), repeating: next, leeway: .seconds(5))
        source.setEventHandler { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.tick() }
        }
        timer = source
        source.resume()
    }

    func configure(hosts: [String], paths: [String: String]) {
        guard !stopped else { return }
        var seen = Set<String>()
        let hosts = Array(hosts.filter { RemoteHostList.isValidAlias($0) && seen.insert($0).inserted }
            .prefix(RemoteHostList.maxHosts))
        for state in states where !hosts.contains(state.alias) {
            running.removeValue(forKey: state.alias)?.handle.cancel()
            if startedMaster.remove(state.alias) != nil,
               let exit = SSHCommand.exitMaster(alias: state.alias, home: home, environment: environment) {
                _ = transport.run(exit, timeout: 2) { _ in }
            }
        }
        self.paths = RemoteHostList.paths(stored: paths)
        states = hosts.map { alias in
            var state = states.first { $0.alias == alias } ?? RemoteHostState(alias: alias)
            state.reuseOff = !SSHCommand.connectionReuse(home: home)
            return state
        }
        updateTimer()
        onUpdate?(states)
    }

    func setDemand(itemsShown: Bool, dashboardOpen: Bool, pinned: Bool = false) {
        self.itemsShown = itemsShown
        self.dashboardOpen = dashboardOpen
        self.pinned = pinned
        updateTimer()
    }

    func tick() {
        guard interval != nil else { return }
        for index in states.indices {
            let alias = states[index].alias
            if let query = running[alias] {
                guard clock().timeIntervalSince(query.start) > Self.watchdogLimit else { continue }
                running.removeValue(forKey: alias)
                query.handle.cancel()
                states[index] = Self.reduce(states[index], .failure(.timeout))
                onUpdate?(states)
            }
            guard sshDirectorySafe() else {
                states[index] = Self.reduce(states[index], .failure(.unsafeSSHDirectory))
                onUpdate?(states)
                continue
            }
            guard let invocation = SSHCommand.query(alias: alias,
                remotePath: paths[alias] ?? RemoteHostList.defaultRemotePath, agents: wantsAgents,
                home: home, environment: environment) else {
                states[index] = Self.reduce(states[index], .failure(.failed))
                onUpdate?(states)
                continue
            }
            let number = (sequences[alias] ?? 0) &+ 1
            sequences[alias] = number
            let start = clock()
            if !states[index].reuseOff { startedMaster.insert(alias) }
            let handle = transport.run(invocation, timeout: QueryLimits.clientTimeout) { [weak self] result in
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, !self.stopped, self.running[alias]?.number == number,
                          let index = self.states.firstIndex(where: { $0.alias == alias }) else { return }
                    self.running.removeValue(forKey: alias)
                    let outcome = QueryDecode.outcome(exitCode: result.exitCode, timedOut: result.timedOut,
                        truncated: result.truncated, stdout: result.stdout, receivedAt: self.clock())
                    self.states[index] = Self.reduce(self.states[index], outcome)
                    self.onUpdate?(self.states)
                }
            }
            running[alias] = Running(number: number, start: start, handle: handle)
        }
    }

    func shutdown() {
        guard !stopped else { return }
        stopped = true
        updateTimer()
        for query in running.values { query.handle.cancel() }
        running.removeAll()
        let group = DispatchGroup()
        let deadline = DispatchTime.now() + 2
        for alias in startedMaster {
            guard let exit = SSHCommand.exitMaster(alias: alias, home: home, environment: environment) else { continue }
            group.enter()
            // Direkt verlassen: der Hauptfaden wartet hier und darf keine Completion zustellen müssen.
            _ = transport.run(exit, timeout: 2) { _ in group.leave() }
        }
        startedMaster.removeAll()
        _ = group.wait(timeout: deadline)
    }

    static func reduce(_ state: RemoteHostState, _ result: Result<RemoteSnapshot, RemoteFailure>) -> RemoteHostState {
        var next = state
        switch result {
        case .success(let snapshot):
            next.snapshot = snapshot
            next.status = .ok
            next.consecutiveFailures = 0
            next.everSucceeded = true
            next.failure = nil
        case .failure(let failure):
            next.consecutiveFailures += 1
            next.failure = failure
            next.status = failure == .unsafeSSHDirectory || next.consecutiveFailures >= 2 ? .offline : .stale
        }
        return next
    }

    static func causeText(_ failure: RemoteFailure, alias: String, everSucceeded: Bool) -> String {
        let name = AgentsLayout.deviceName(alias)
        switch failure {
        case .notRunning: return "Headroom läuft nicht auf \(name)"
        case .notInstalled: return "headroom-query nicht gefunden – Pfad prüfen"
        case .unreachable:
            return "\(name) nicht erreichbar" + (everSucceeded ? "" : " – einmal ssh \(alias) im Terminal ausführen")
        case .timeout: return "\(name) hat nicht rechtzeitig geantwortet"
        case .badResponse: return "Antwort von \(name) konnte nicht gelesen werden"
        case .badVersion: return "Headroom auf \(name) aktualisieren"
        case .serverError: return "\(name) hat die Anfrage abgelehnt"
        case .failed: return "Abfrage fehlgeschlagen"
        case .unsafeSSHDirectory: return "~/.ssh muss dir gehören und darf für andere nicht schreibbar sein"
        }
    }
}
