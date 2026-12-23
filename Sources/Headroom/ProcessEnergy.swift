import AppKit

struct ProcessPowerChild: Identifiable {
    let process: ProcessEntry
    var id: ProcessIdentity { process.identity }
    var rawName: String { process.rawName }
    let energyNJ: UInt64?
    let cpuWatts: Double?
    let gpuTimeNS: UInt64?
}

struct ProcessPowerRow: Identifiable {
    let identity: ProcessIdentity
    var id: ProcessIdentity { identity }
    var pid: pid_t { identity.pid }
    let name: String
    let appName: String?
    var watts: Double
    let icon: NSImage?
    var groupID: String = ""
    var children: [ProcessPowerChild] = []
    var isEstimated = false
    var measuredCPUWatts: Double { children.reduce(0) { $0 + ($1.cpuWatts ?? 0) } }
    var gpuTimeNS: Double { children.reduce(0) { $0 + Double($1.gpuTimeNS ?? 0) } }
}

enum ProcessPowerStatus: Equatable {
    case inactive, measuring, ready, unavailable
}

/// Base and Other have no PID and cannot be expanded or terminated as apps.
enum PowerBreakdownRow {
    case base(Double)
    case app(ProcessPowerRow)
    case other(Double)

    var name: String {
        switch self {
        case .base: return "System / Display / Base (estimated)"
        case .app(let row): return row.name
        case .other: return "Other (estimated)"
        }
    }

    var watts: Double {
        switch self {
        case .base(let watts), .other(let watts): return watts
        case .app(let row): return row.watts
        }
    }
}

struct ProcessPowerSnapshot {
    var status: ProcessPowerStatus = .inactive
    var rows: [ProcessPowerRow] = []
    var measuredIntervalSeconds: Double? = nil
    var gpuIntervalSeconds: Double?
    var systemTotalWatts: Double?
    var baseWatts: Double?
    var isFresh: Bool = false
    var otherWatts: Double? { otherWatts(showing: rows.count) }

    func breakdown(appLimit: Int = .max) -> [PowerBreakdownRow] {
        let visible = rows.prefix(max(0, appLimit)).map(PowerBreakdownRow.app)
        guard let baseWatts, let other = otherWatts(showing: visible.count) else { return visible }
        return [.base(baseWatts)] + visible + [.other(other)]
    }

    /// Compact views must include all omitted rows in Other.
    func otherWatts(showing count: Int) -> Double? {
        guard let total = systemTotalWatts, let base = baseWatts else { return nil }
        return max(0, total - base - rows.prefix(max(0, count)).reduce(0) { $0 + $1.watts })
    }

    // Reserve Base first. CPU can only scale down, and GPU queue activity
    // can claim at most 1 W of what remains. Unattributed watts stay in Other.
    static func decompose(_ energy: ProcessEnergyTracker.UpdateResult, groups: [AppGroup],
                          gpu: GPUActivitySnapshot = .init(), systemTotal: Double?,
                          fixedBase: Double = 3) -> Self {
        let total = PowerSampler.validated(systemTotal, for: "PSTR")
        let base = total.map { min($0, fixedBase.isFinite ? max(0, fixedBase) : 0) }
        var snapshot = Self(status: energy.status, measuredIntervalSeconds: energy.intervalSeconds,
                            gpuIntervalSeconds: gpu.intervalSeconds, systemTotalWatts: total, baseWatts: base,
                            isFresh: energy.isFresh)
        let budget = (total ?? 0) - (base ?? 0)
        let cpuTotal = energy.rates.values.reduce(0, +)
        let cpuScale = total == nil ? 1 : (cpuTotal > 0 ? min(1, budget / cpuTotal) : 0)
        let gpuNS = gpu.nanoseconds.values.reduce(0.0) { $0 + Double($1) }
        let intervalNS = (gpu.intervalSeconds ?? 0) * 1e9
        var gpuBudget = 0.0
        if total != nil, gpu.status == .ready, gpuNS > 0, intervalNS.isFinite, intervalNS > 0 {
            let remaining = max(0, budget - cpuTotal * cpuScale)
            gpuBudget = min(remaining, min(1, gpuNS / intervalNS))
        }

        // Match the identity-keyed totals even if groups overlap.
        var seen = Set<ProcessIdentity>()
        for group in groups {
            var children: [ProcessPowerChild] = []
            for entry in group.processes {
                let id = entry.identity
                let cpu = energy.rates[id]
                let time = gpu.nanoseconds[id]
                guard cpu != nil || time != nil, seen.insert(id).inserted else { continue }
                children.append(.init(process: entry, energyNJ: energy.deltasNJ[id],
                                      cpuWatts: cpu, gpuTimeNS: time))
            }
            guard let lead = children.first else { continue }
            // Sum even sub-centiwatt helpers before thresholding. With no
            // PSTR there is no allocation: publish only measured CPU rates.
            var row = ProcessPowerRow(identity: lead.id, name: group.name, appName: nil,
                                      watts: 0, icon: group.icon, groupID: group.id,
                                      children: children, isEstimated: total != nil)
            let gpuWatts = gpuBudget > 0 ? gpuBudget * row.gpuTimeNS / gpuNS : 0
            row.watts = row.measuredCPUWatts * cpuScale + gpuWatts
            guard row.watts.isFinite, row.watts >= ProcessEnergyFormat.minimumVisibleWatts else { continue }
            snapshot.rows.append(row)
        }
        snapshot.rows.sort { $0.watts == $1.watts ? $0.pid < $1.pid : $0.watts > $1.watts }
        return snapshot
    }
}

enum ProcessEnergyFormat {
    static let minimumVisibleWatts: Double = 0.01
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    static func watts(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "—" }
        guard value >= minimumVisibleWatts else { return "<0.01 W" }
        return String(format: value < 1 ? "≈%.2f W" : "≈%.1f W", locale: posixLocale, value)
    }
}

struct ProcessEnergyTracker {
    struct Reading {
        let identity: ProcessIdentity
        let energyNJ: UInt64?
        let cpuNanoseconds: UInt64
        let v6Supported: Bool
    }

    struct UpdateResult {
        let status: ProcessPowerStatus
        let rates: [ProcessIdentity: Double]
        let intervalSeconds: Double?
        var deltasNJ: [ProcessIdentity: UInt64] = [:]
        var isFresh: Bool = false
    }

    static let minimumInterval: TimeInterval = 0.5
    static let maximumInterval: TimeInterval = 15.0
    static let historyMaximumInterval: TimeInterval = 45.0
    static let busyCPUThreshold: Double = 0.05

    private var baselines: [ProcessIdentity: Reading] = [:]
    private var lastTimestamp: Double?
    private var cachedResult = UpdateResult(status: .measuring, rates: [:], intervalSeconds: nil)
    private var zeroEnergyBusyIntervals = 0
    private var confirmedEnergyHardware = false

    mutating func reset() {
        self = ProcessEnergyTracker()
    }

    mutating func update(readings: [Reading], at monotonicSeconds: Double,
                         maxInterval: TimeInterval = Self.maximumInterval) -> UpdateResult {
        guard monotonicSeconds.isFinite else {
            reset()
            return cachedResult
        }
        if !readings.isEmpty && !readings.contains(where: \.v6Supported) {
            reset()
            return UpdateResult(status: .unavailable, rates: [:], intervalSeconds: nil)
        }

        let elapsed = lastTimestamp.map { monotonicSeconds - $0 } ?? .infinity
        if elapsed >= 0 && elapsed < Self.minimumInterval {
            // Zwischenaufrufe dürfen das Messfenster nicht verkürzen, aber auch
            // keine inzwischen beendeten Prozesse weiter anzeigen.
            let alive = Set(readings.filter { $0.energyNJ != nil }.map(\.identity))
            baselines = baselines.filter { alive.contains($0.key) }
            let rates = cachedResult.rates.filter { alive.contains($0.key) }
            let lostAll = cachedResult.status == .ready && rates.isEmpty
            cachedResult = UpdateResult(
                status: lostAll ? .measuring : cachedResult.status, rates: rates,
                intervalSeconds: lostAll ? nil : cachedResult.intervalSeconds,
                deltasNJ: cachedResult.deltasNJ.filter { alive.contains($0.key) }
            )
            // Opening Power just after a background scan changes the allowed
            // interval. Keep the baseline but don't publish a long history rate.
            if let interval = cachedResult.intervalSeconds, interval > maxInterval {
                return UpdateResult(status: .measuring, rates: [:], intervalSeconds: nil)
            }
            return cachedResult
        }

        // Vollständiger Austausch entfernt auch Prozesse ohne aktuellen Zähler.
        let previous = baselines
        baselines = [:]
        for reading in readings where reading.energyNJ != nil {
            baselines[reading.identity] = reading
        }
        lastTimestamp = monotonicSeconds
        cachedResult = UpdateResult(status: .measuring, rates: [:], intervalSeconds: nil)
        guard elapsed.isFinite, elapsed >= Self.minimumInterval, elapsed <= maxInterval else {
            zeroEnergyBusyIntervals = 0
            return cachedResult
        }

        var rates: [ProcessIdentity: Double] = [:]
        var deltas: [ProcessIdentity: UInt64] = [:]
        var totalCPUDeltaNS = 0.0
        let intervalNS = elapsed * 1_000_000_000
        for (identity, current) in baselines {
            guard let before = previous[identity], let start = before.energyNJ,
                  let end = current.energyNJ, end >= start else { continue }
            let watts = Double(end - start) / intervalNS
            rates[identity] = watts
            deltas[identity] = end - start
            if current.cpuNanoseconds >= before.cpuNanoseconds {
                totalCPUDeltaNS += Double(current.cpuNanoseconds - before.cpuNanoseconds)
            }
        }

        // Manche Kernel akzeptieren V6, liefern aber stets null. Erst unter
        // nachweisbarer Last lässt sich das von echtem Leerlauf unterscheiden.
        guard !rates.isEmpty else {
            zeroEnergyBusyIntervals = 0
            return cachedResult
        }
        if confirmedEnergyHardware || rates.keys.contains(where: { (baselines[$0]?.energyNJ ?? 0) > 0 }) {
            confirmedEnergyHardware = true
            zeroEnergyBusyIntervals = 0
            cachedResult = UpdateResult(status: .ready, rates: rates, intervalSeconds: elapsed,
                                        deltasNJ: deltas, isFresh: true)
        } else if totalCPUDeltaNS / intervalNS >= Self.busyCPUThreshold {
            zeroEnergyBusyIntervals += 1
            if zeroEnergyBusyIntervals >= 2 {
                cachedResult = UpdateResult(status: .unavailable, rates: [:], intervalSeconds: nil)
            }
        }
        return cachedResult
    }
}

/// One foreground retry per cold measurement window. A regular scan may
/// deliver the first valid interval before the delayed refresh runs.
@MainActor
final class ProcessEnergyFollowUp {
    private var task: Task<Void, Never>?
    private var attempted = false

    func schedule(_ refresh: @escaping @MainActor () -> Void) {
        guard !attempted else { return }
        attempted = true
        task = Task {
            do { try await Task.sleep(nanoseconds: 600_000_000) } catch { return }
            guard !Task.isCancelled else { return }
            refresh()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        attempted = false
    }

    deinit { task?.cancel() }
}
