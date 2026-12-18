import AppKit

struct ProcessPowerRow: Identifiable {
    let identity: ProcessIdentity
    var id: ProcessIdentity { identity }
    var pid: pid_t { identity.pid }
    let name: String
    let appName: String?
    let watts: Double
    let icon: NSImage?
}

enum ProcessPowerStatus: Equatable {
    case inactive, measuring, ready, unavailable
}

struct ProcessPowerSnapshot {
    var status: ProcessPowerStatus = .inactive
    var rows: [ProcessPowerRow] = []
    var measuredIntervalSeconds: Double? = nil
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
    }

    static let minimumInterval: TimeInterval = 0.5
    static let maximumInterval: TimeInterval = 15.0
    static let busyCPUThreshold: Double = 0.05

    private var baselines: [ProcessIdentity: Reading] = [:]
    private var lastTimestamp: Double?
    private var cachedResult = UpdateResult(status: .measuring, rates: [:], intervalSeconds: nil)
    private var zeroEnergyBusyIntervals = 0
    private var confirmedEnergyHardware = false

    mutating func reset() {
        self = ProcessEnergyTracker()
    }

    mutating func update(readings: [Reading], at monotonicSeconds: Double) -> UpdateResult {
        if !readings.isEmpty && !readings.contains(where: \.v6Supported) {
            reset()
            return UpdateResult(status: .unavailable, rates: [:], intervalSeconds: nil)
        }

        let elapsed = lastTimestamp.map { monotonicSeconds - $0 } ?? .infinity
        if elapsed >= 0 && elapsed < Self.minimumInterval {
            // Zwischenaufrufe dürfen das Messfenster nicht verkürzen, aber auch
            // keine inzwischen beendeten Prozesse weiter anzeigen.
            let alive = Set(readings.map(\.identity))
            baselines = baselines.filter { alive.contains($0.key) }
            cachedResult = UpdateResult(
                status: cachedResult.status,
                rates: cachedResult.rates.filter { alive.contains($0.key) },
                intervalSeconds: cachedResult.intervalSeconds
            )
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
        guard (Self.minimumInterval...Self.maximumInterval).contains(elapsed) else {
            zeroEnergyBusyIntervals = 0
            return cachedResult
        }

        var rates: [ProcessIdentity: Double] = [:]
        var totalCPUDeltaNS = 0.0
        let intervalNS = elapsed * 1_000_000_000
        for (identity, current) in baselines {
            guard let before = previous[identity], let start = before.energyNJ,
                  let end = current.energyNJ, end >= start else { continue }
            let watts = Double(end - start) / intervalNS
            if watts.isFinite && watts >= 0 { rates[identity] = watts }
            if current.cpuNanoseconds >= before.cpuNanoseconds {
                totalCPUDeltaNS += Double(current.cpuNanoseconds - before.cpuNanoseconds)
            }
        }

        // Manche Kernel akzeptieren V6, liefern aber stets null. Erst unter
        // nachweisbarer Last lässt sich das von echtem Leerlauf unterscheiden.
        if confirmedEnergyHardware || readings.contains(where: { ($0.energyNJ ?? 0) > 0 }) {
            confirmedEnergyHardware = true
            zeroEnergyBusyIntervals = 0
            cachedResult = UpdateResult(status: .ready, rates: rates, intervalSeconds: elapsed)
        } else if !rates.isEmpty && totalCPUDeltaNS / intervalNS >= Self.busyCPUThreshold {
            zeroEnergyBusyIntervals += 1
            if zeroEnergyBusyIntervals >= 2 {
                cachedResult = UpdateResult(status: .unavailable, rates: [:], intervalSeconds: nil)
            }
        }
        return cachedResult
    }
}
