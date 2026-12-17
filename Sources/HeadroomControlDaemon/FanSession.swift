import os
import Foundation
import ControlShared

struct FanRecord: Codable, Equatable {
    enum Phase: String, Codable { case prepared, switching, manual, changing, foreign }
    let version: Int
    let phase: Phase
    let confirmed: Int?
    let pending: Int?
    let priorTarget: Float?

    init(_ phase: Phase, confirmed: Int? = nil, pending: Int? = nil, priorTarget: Float? = nil) {
        version = 1
        self.phase = phase
        self.confirmed = confirmed
        self.pending = pending
        self.priorTarget = priorTarget
    }

    static func decode(_ data: Data) -> FanRecord? {
        // V1 boost could only have requested 7826. Neither legacy shape
        // authorizes touching a different (or unreadable) manual target.
        if data.isEmpty { return FanRecord(.manual, confirmed: 7826) }
        if data.count == 1 { return FanRecord(.switching, pending: 7826) }
        guard let record = try? JSONDecoder().decode(Self.self, from: data),
              record.version == 1,
              record.priorTarget.map({ record.phase == .switching && (0...20_000).contains($0) }) ?? true,
              [record.confirmed, record.pending].compactMap({ $0 }).allSatisfy((1...20_000).contains)
        else { return nil }
        switch (record.phase, record.confirmed, record.pending) {
        case (.prepared, nil, .some), (.switching, nil, .some), (.manual, .some, nil),
             (.changing, .some, .some), (.foreign, nil, nil): return record
        default: return nil
        }
    }

    func owns(_ target: Float) -> Bool {
        guard phase != .prepared, phase != .foreign else { return false }
        if phase == .switching { return priorTarget == target || pending.map { Float($0) } == target }
        return [confirmed, pending].compactMap { $0 }.contains { Float($0) == target }
    }
}

protocol Journal {
    func pending(_ fan: Fan) -> Bool
    func load(_ fan: Fan) -> FanRecord?
    func save(_ record: FanRecord, for fan: Fan) -> Bool
    func clear(_ fan: Fan)
}

struct DiskJournal: Journal {
    let directory: String

    init(directory: String = ControlPaths.directory) { self.directory = directory }
    func path(_ fan: Fan) -> String { ControlPaths.marker(fan.rawValue, in: directory) }

    func pending(_ fan: Fan) -> Bool { ControlPaths.pending(at: path(fan)) }

    func load(_ fan: Fan) -> FanRecord? {
        let fd = open(path(fan), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              (0...1024).contains(info.st_size) else { return nil }
        var data = Data(count: Int(info.st_size))
        if !data.isEmpty {
            let count = data.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            guard count == info.st_size else { return nil }
        }
        return FanRecord.decode(data)
    }

    func save(_ record: FanRecord, for fan: Fan) -> Bool {
        // Never truncate the live file. An interrupted update must leave
        // either the old or the new complete record, never a legacy marker.
        let destination = path(fan)
        let temporary = destination + ".new"
        let dir = open(directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { return false }
        defer { close(dir) }
        _ = unlink(temporary)
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd); unlink(temporary) }
        guard let data = try? JSONEncoder().encode(record),
              data.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == data.count,
              fsync(fd) == 0 else { return false }
        if record.phase == .prepared || record.phase == .switching {
            guard renamex_np(temporary, destination, UInt32(RENAME_EXCL)) == 0 else { return false }
        } else {
            guard pending(fan), rename(temporary, destination) == 0 else { return false }
        }
        // Installer acquires its lock before inspecting the same markers.
        return fsync(dir) == 0 && !ControlPaths.pending(at: directory + "/installing")
    }

    func clear(_ fan: Fan) { _ = unlink(path(fan)) }
}

/// All operations, including power callbacks and timer events, run on the
/// service's serial queue. Only a fresh explicit begin can enter manual mode.
final class FanSession {
    private static let log = Logger(subsystem: "com.headroom.control", category: "fans")
    static let targetSettleSeconds = 4
    static let cutoff: Float = 85
    private let fans: FanSMC
    private let sensors: ThermalSensors
    private let journal: Journal
    private let now: () -> ContinuousClock.Instant
    private var deadline: ContinuousClock.Instant?
    private var settleDeadline: ContinuousClock.Instant?
    private var underSpeedDeadline: ContinuousClock.Instant?
    private var sleeping = false
    private var failure = ""
    // While alive we know whether a write was actually attempted. On restart
    // only the durable record can tell us which targets might be ours.
    private var ownership = [Fan: FanRecord]()
    // A switching intent alone cannot claim a new target before the Tg call.
    private var modeOnly = Set<Fan>()
    private(set) var owner: UUID?
    /// Active requested speed. Confirmed for both fans only when settleDeadline is nil.
    private(set) var rpm: Int?

    init(fans: FanSMC, sensors: ThermalSensors, journal: Journal,
         now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.fans = fans
        self.sensors = sensors
        self.journal = journal
        self.now = now
        restore()
    }

    var recovering: Bool {
        owner == nil && (!ownership.isEmpty || Fan.allCases.contains(where: journal.pending))
    }
    var needsMonitor: Bool { owner != nil || recovering }
    var message: String { recovering ? "Auto unconfirmed. Check other fan controls. " + failure : failure }
    var remaining: Int {
        guard let deadline else { return 0 }
        let delta = now().duration(to: deadline).components
        return max(0, Int(delta.seconds) + (delta.attoseconds > 0 ? 1 : 0))
    }

    func status(for client: UUID, accepted: Bool = true) -> FanStatusV2 {
        var result = FanStatusV2()
        result.accepted = accepted
        result.recovering = recovering
        result.remainingSeconds = remaining
        result.message = message
        if let state = fans.snapshot() {
            result.minimumRPM = state.range.lowerBound
            result.maximumRPM = state.range.upperBound
            result.actualRPM = state.readings.map(\.actual)
            if let rpm {
                guard matches(state, target: rpm), result.remainingSeconds > 0 else {
                    result.accepted = false
                    result.message = "Manual control unconfirmed."
                    return result
                }
                if settleDeadline != nil { result.settlingRPM = rpm }
                else { result.manualRPM = rpm }
                result.ownsLease = owner == client
            } else {
                result.automatic = state.automatic && !result.recovering
                if !state.automatic && !result.recovering {
                    result.message = "Another controller is using the fans."
                }
            }
        } else {
            result.accepted = false
            result.message = "Fan hardware unavailable. " + message
        }
        return result
    }

    private func cool() -> Bool {
        switch sensors.thermalState {
        case .nominal, .fair: break
        default: return false
        }
        guard let sample = sensors.sample(),
              [sample.cpu, sample.gpu].allSatisfy({ $0.isFinite && $0 > 10 && $0 < Self.cutoff })
        else { return false }
        return (.zero ... .seconds(1)).contains(sample.captured.duration(to: now()))
    }

    @discardableResult
    func begin(_ requested: Int, for client: UUID, observingSleep: Bool = true) -> Bool {
        guard owner == nil, !recovering else { return false }
        guard observingSleep, !sleeping, let state = fans.snapshot(), state.automatic else {
            return stop("Manual control requires two automatic fans and sleep monitoring.")
        }
        guard cool() else { return stop("Temperature protection active.") }
        let target = min(max(requested, state.range.lowerBound), state.range.upperBound)
        let limit = now() + .seconds(FanStatusV2.leaseSeconds)
        let switching = state.readings.map {
            FanRecord(.switching, pending: target, priorTarget: $0.target)
        }
        for fan in Fan.allCases {
            // Live rollback knows we haven't attempted md yet, even if fsync fails.
            ownership[fan] = FanRecord(.prepared, pending: target)
            guard journal.save(switching[fan.rawValue], for: fan) else {
                return stop("Fan \(fan.rawValue) switching journal failed.")
            }
        }
        guard let ready = fans.snapshot(), ready.automatic, ready.range.contains(target),
              ready.readings.map(\.target) == state.readings.map(\.target) else {
            return stop("Fan mode, target or limits changed during preparation.")
        }
        for fan in Fan.allCases {
            guard now() < limit else { return stop("Lease expired before fan \(fan.rawValue) activation.") }
            if let reason = fans.engageMode(fan, willWriteMode: {
                ownership[fan] = switching[fan.rawValue]
                modeOnly.insert(fan)
            }) {
                return stop("Fan \(fan.rawValue) \(reason).")
            }
        }
        return submit(target, intents: switching, limit: limit, client: client)
    }

    @discardableResult
    func update(_ requested: Int, for client: UUID) -> Bool {
        guard owner == client else { return false }
        if let settleDeadline {
            // Do not advance a transition, refresh a deadline or stack a third target.
            guard now() < settleDeadline, let state = fans.snapshot(), let rpm, remaining > 0,
                  matches(state, target: rpm) else { return false }
            return min(max(requested, state.range.lowerBound), state.range.upperBound) == rpm
        }
        tick()
        guard let previous = rpm, let deadline else { return false }
        guard let state = fans.snapshot() else { return stop("Fan readings unavailable.") }
        let target = min(max(requested, state.range.lowerBound), state.range.upperBound)
        guard target != previous else { return true }
        let change = FanRecord(.changing, confirmed: previous, pending: target)
        for fan in Fan.allCases {
            // Live ownership remains manual until this fan's Tg call.
            guard now() < deadline, journal.save(change, for: fan) else {
                return stop("Fan \(fan.rawValue) change journal failed.")
            }
        }
        return submit(target, intents: Fan.allCases.map { _ in change }, limit: deadline, client: client)
    }

    private func owns(_ fan: Fan, target: Float) -> Bool {
        guard let record = ownership[fan] else { return false }
        return modeOnly.contains(fan) ? record.priorTarget == target : record.owns(target)
    }

    private func latchForeign(_ fan: Fan) {
        modeOnly.remove(fan)
        let foreign = FanRecord(.foreign)
        ownership[fan] = foreign
        _ = journal.save(foreign, for: fan)
    }

    // A takeover may be visible for just one read. Never let a later matching
    // target reauthorize rollback, even if it arrives during stop().
    private func checkTarget(_ fan: Fan, target: Float) -> Bool {
        if owns(fan, target: target) { return true }
        if ownership[fan]?.phase != .foreign { latchForeign(fan) }
        return false
    }

    private func submit(_ target: Int, intents: [FanRecord], limit: ContinuousClock.Instant,
                        client: UUID) -> Bool {
        let manual = FanRecord(.manual, confirmed: target)
        for fan in Fan.allCases {
            let intent = intents[fan.rawValue]
            guard now() < limit else { return stop("Fan lease expired before target submission.") }
            guard let prior = intent.priorTarget ?? intent.confirmed.map(Float.init) else {
                return stop("Missing prior fan target.")
            }
            let result = fans.submitTarget(target, for: fan, prior: prior, expected: checkTarget) {
                modeOnly.remove(fan)
                ownership[fan] = intent
            }
            switch result {
            case .notAttempted:
                return stop("Fan \(fan.rawValue) mode, target or limits changed before submission.")
            case .failed(let reason):
                return stop("Fan \(fan.rawValue) \(reason).")
            case .submitted: break
            case .verified:
                // Narrow live rollback immediately. Defer disk I/O until both writes finish.
                ownership[fan] = manual
            }
        }
        owner = client
        deadline = limit
        rpm = target
        settleDeadline = now() + .seconds(Self.targetSettleSeconds)
        failure = ""
        for fan in Fan.allCases where ownership[fan] == manual {
            guard journal.load(fan) == intents[fan.rawValue], journal.save(manual, for: fan) else {
                return stop("Fan \(fan.rawValue) manual journal failed.")
            }
        }
        tick()
        return owner == client
    }

    private func matches(_ state: FanSnapshot, target: Int) -> Bool {
        guard state.range.contains(target) else { return false }
        return Fan.allCases.allSatisfy { fan in
            let reading = state.readings[fan.rawValue]
            guard reading.mode == 1, checkTarget(fan, target: reading.target),
                  let record = ownership[fan], journal.load(fan) == record else { return false }
            if record.phase == .manual { return record.confirmed == target }
            return settleDeadline != nil && record.pending == target
        }
    }

    @discardableResult
    func heartbeat(for client: UUID) -> Bool {
        guard owner == client else { return false }
        tick()
        guard owner == client else { return false }
        deadline = now() + .seconds(FanStatusV2.leaseSeconds)
        return true
    }

    func tick() {
        guard let deadline, let rpm else {
            if recovering { restore() }
            return
        }
        guard now() < deadline else { stop("Fan lease expired."); return }
        guard cool() else { stop("Temperature protection active."); return }
        guard let state = fans.snapshot(), matches(state, target: rpm)
        else { stop("Fan settings changed or unavailable."); return }
        if let settleDeadline {
            // Preserve the original Float values for hardware verification.
            let readings = Fan.allCases.map { fan in
                let value = state.readings[fan.rawValue]
                return "\(fan.key("md"))=\(value.mode) \(fan.key("Tg"))=\(value.target) \(fan.key("Ac"))=\(value.actual)"
            }.joined(separator: " ")
            Self.log.info("Target \(rpm) RPM: \(readings, privacy: .public)")
            let manual = FanRecord(.manual, confirmed: rpm)
            // A late first observation cannot prove confirmation inside the window.
            let pending = Fan.allCases.filter { ownership[$0] != manual }
            if !pending.isEmpty && now() >= settleDeadline {
                let first = state.readings[0].target, second = state.readings[1].target
                stop("Fan target readback timed out (F0Tg=\(first), F1Tg=\(second), expected \(rpm)).")
                return
            }
            for fan in pending where state.readings[fan.rawValue].target == Float(rpm) {
                ownership[fan] = manual
                guard journal.save(manual, for: fan), journal.load(fan) == manual else {
                    stop("Fan \(fan.rawValue) manual journal failed.")
                    return
                }
            }
            if Fan.allCases.allSatisfy({ ownership[$0] == manual }) {
                self.settleDeadline = nil
            }
        }
        if state.readings.allSatisfy({ $0.actual >= Float(rpm) * 0.85 }) {
            underSpeedDeadline = nil
        } else if let underSpeedDeadline {
            if now() >= underSpeedDeadline { stop("Could not confirm both fan speeds."); return }
        } else {
            underSpeedDeadline = now() + .seconds(15)
        }
        if now() >= deadline { stop("Fan lease expired.") }
    }

    @discardableResult
    func auto(for client: UUID) -> Bool {
        guard owner == nil || owner == client else { return false }
        stop("")
        return !recovering && fans.hasTwoFans && Fan.allCases.allSatisfy { fans.mode($0) == 0 }
    }

    @discardableResult
    private func stop(_ reason: String) -> Bool {
        owner = nil
        deadline = nil
        settleDeadline = nil
        rpm = nil
        underSpeedDeadline = nil
        if !reason.isEmpty { Self.log.error("\(reason, privacy: .public)") }
        failure = reason
        restore()
        return false
    }

    private func restore() {
        for fan in Fan.allCases where ownership[fan] != nil || journal.pending(fan) {
            guard fans.hasTwoFans, let mode = fans.mode(fan) else { continue }
            let result: FanSMC.RestoreResult
            if mode == 0 {
                result = .restored
            } else {
                if ownership[fan] == nil { ownership[fan] = journal.load(fan) }
                guard let record = ownership[fan], record.phase != .foreign,
                      let target = fans.target(fan) else { continue }
                // Either read may catch a takeover. A delayed transition between
                // two values we own is safe to restore on this same attempt.
                result = owns(fan, target: target)
                    ? fans.restoreAuto(fan) { owns(fan, target: $0) }
                    : .foreign(target)
            }
            switch result {
            case .restored:
                modeOnly.remove(fan)
                ownership[fan] = nil
                journal.clear(fan)
            case .foreign:
                latchForeign(fan)
            case .retry: continue
            }
        }
    }

    func disconnect(_ client: UUID) { if owner == client { stop("") } }
    func sleep() { sleeping = true; stop("") }
    func wake() { stop(""); sleeping = false }
    func terminate() { stop("") }
}
