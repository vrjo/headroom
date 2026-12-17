import Combine
import ControlShared
import Foundation

struct FanReading {
    let time: Date
    let first: Int?
    let second: Int?

    static let warningRange = 1000...7000
    static let defaultWarning = 3000

    var peak: Int? { [first, second].compactMap { $0 }.max() }

    func readout(threshold: Int) -> FanReadout? {
        peak.map { FanReadout(rpm: $0, warning: $0 >= threshold) }
    }
}

struct FanReadout: Equatable {
    let rpm: Int
    let warning: Bool
}

/// Read tachometers only. Never renumber a fan when another reading is absent.
final class FanTachometers {
    private let reader = SMCReader()
    private lazy var keys = Set(["F0Ac", "F1Ac"].filter {
        guard let info = reader.info($0) else { return false }
        return info.type == "flt " && info.size == 4
    })

    private func speed(_ key: String) -> Int? {
        guard keys.contains(key), let rpm = reader.float(key),
              (0...20000).contains(rpm) else { return nil }
        return Int(rpm.rounded())
    }

    func sample() -> FanReading {
        FanReading(time: Date(), first: speed("F0Ac"), second: speed("F1Ac"))
    }
}


extension FanStatusV2 {
    var bounds: ClosedRange<Int>? {
        guard let low = minimumRPM, let high = maximumRPM, low > 0, high > low else { return nil }
        return low...high
    }

    var confirmedManual: Int? {
        guard accepted, ownsLease, !automatic, !recovering, remainingSeconds > 0,
              settlingRPM == nil, let manualRPM, bounds?.contains(manualRPM) == true else { return nil }
        return manualRPM
    }

    var confirmedSettling: Int? {
        guard accepted, ownsLease, !automatic, !recovering, remainingSeconds > 0,
              manualRPM == nil, let settlingRPM, bounds?.contains(settlingRPM) == true else { return nil }
        return settlingRPM
    }

    var confirmedAuto: Bool {
        automatic && !recovering && !ownsLease && manualRPM == nil && settlingRPM == nil
    }
}

struct FanSlider {
    private(set) var preview: Int?

    static func preset(in bounds: ClosedRange<Int>) -> Int {
        min(bounds.upperBound, max(bounds.lowerBound, 5000))
    }

    mutating func drag(_ value: Double, in bounds: ClosedRange<Int>) {
        preview = min(bounds.upperBound, max(bounds.lowerBound, Int(value.rounded())))
    }

    mutating func release() -> Int? {
        defer { preview = nil }
        return preview
    }
}

@MainActor
final class FanController: ObservableObject {
    static let shared = FanController(service: ControlService())
    private let service: FanService
    private var loop: Task<Void, Never>?
    private var refresh: Task<Void, Never>?
    private var generation = 0 {
        didSet {
            refresh?.cancel()
            refresh = nil
        }
    }
    private var stopped = false
    private var heartbeatDue = false
    @Published private(set) var status: FanStatusV2?
    @Published private(set) var indicator: String?
    @Published private(set) var pending: FanRequest?
    @Published private(set) var configuring = false
    @Published private(set) var notice = ""
    var installed: Bool { service.installed }
    var pendingRPM: Int? {
        switch pending {
        case .begin(let rpm), .update(let rpm): return rpm
        default: return nil
        }
    }

    var busy: Bool {
        configuring || status?.confirmedSettling != nil ||
            (pending != nil && pending != .heartbeat && pending != .status)
    }
    var canConfigure: Bool { !stopped && !busy && !service.pending && (indicator == nil || status == nil) }

    init(service: FanService) { self.service = service }

    func start(interval: Duration = .seconds(FanStatusV2.heartbeatSeconds)) {
        guard loop == nil, !stopped else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                do { try await Task.sleep(for: interval) } catch { return }
            }
        }
    }

    @discardableResult
    func tick() -> Task<Void, Never>? {
        guard !stopped, !configuring else { return nil }
        let leased = status?.confirmedManual != nil || status?.confirmedSettling != nil
        // Neither target updates nor settling status requests renew the lease.
        if case .update = pending { heartbeatDue = true }
        if leased && pending == .status { heartbeatDue = true }
        guard pending == nil else { return nil }
        if leased { return submit(.heartbeat) }
        guard installed || service.pending || indicator != nil else {
            if status != nil { status = nil }
            return nil
        }
        return submit(.status)
    }

    @discardableResult
    func manual(_ rpm: Int) -> Task<Void, Never>? {
        guard !stopped, !busy, installed, let status, status.bounds?.contains(rpm) == true,
              status.confirmedManual != rpm else { return nil }
        if status.confirmedManual != nil { return submit(.update(rpm)) }
        guard status.confirmedAuto else { return nil }
        return submit(.begin(rpm))
    }

    @discardableResult
    func releaseToAuto() -> Task<Void, Never>? {
        guard !stopped, !configuring, pending != .releaseToAuto,
              indicator != nil || service.pending else { return nil }
        return submit(.releaseToAuto)
    }

    // Reserve the generation synchronously, including before a queued write starts.
    private func submit(_ action: FanRequest) -> Task<Void, Never> {
        generation += 1
        let ticket = generation
        if action == .heartbeat || action == .releaseToAuto { heartbeatDue = false }
        if case .update = action, pending == .heartbeat { heartbeatDue = true }
        pending = action
        if case .begin = action { indicator = "Manual…" }
        if action == .releaseToAuto {
            status = nil
            indicator = "Recovery"
        }
        return Task {
            guard generation == ticket else { return }
            let result = await service.request(action)
            guard generation == ticket else { return }
            pending = nil
            let renew = heartbeatDue
            heartbeatDue = false
            status = result
            guard let result else {
                indicator = "Recovery"
                notice = "Helper unavailable. Automatic cooling unconfirmed."
                return
            }
            notice = result.message
            if result.confirmedAuto { indicator = nil }
            else if result.confirmedManual != nil || result.confirmedSettling != nil {
                let settling = result.confirmedSettling != nil
                indicator = settling ? "Manual…" : "Manual"
                if renew { tick() }
                else if settling {
                    refresh = Task { [weak self] in
                        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                        guard let self, self.generation == ticket, !self.stopped else { return }
                        _ = self.submit(.status)
                    }
                }
            } else { indicator = "Recovery" }
        }
    }

    func configure(install: Bool) async {
        guard canConfigure else { return }
        configuring = true
        generation += 1
        pending = nil
        service.disconnect()
        status = nil
        let error = await ControlInstallation.authorize(install: install)
        configuring = false
        guard !stopped else { return }
        notice = error
        if error.isEmpty {
            indicator = nil
            if install { tick() }
        }
    }

    func shutdown() async {
        guard !stopped else { return }
        stopped = true
        loop?.cancel()
        loop = nil
        generation += 1
        pending = nil
        if indicator != nil || service.pending {
            let result = await service.request(.releaseToAuto)
            indicator = result?.confirmedAuto == true ? nil : "Recovery"
        }
        status = nil
        service.disconnect()
    }
}
