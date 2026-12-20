import Foundation

struct GPUActivitySnapshot {
    enum Status { case inactive, measuring, ready, unavailable }
    var status: Status = .inactive
    var intervalSeconds: Double?
    var nanoseconds: [ProcessIdentity: UInt64] = [:]
    var groups: [AppGroup] = []

    /// Fraction of observed queue time, not device utilization or electrical power.
    func share(of group: AppGroup) -> Double {
        let total = nanoseconds.values.reduce(0.0) { $0 + Double($1) }
        return total > 0 ? Double(group.gpuTimeNS) / total : 0
    }
}

struct GPUActivityTracker {
    typealias Client = GPUActivitySampler.Client
    private var previous: [UInt64: (identity: ProcessIdentity, client: Client)] = [:]
    private var timestamp: Double?
    private var cached = GPUActivitySnapshot()

    mutating func update(_ clients: [Client], identities: [pid_t: ProcessIdentity],
                         at now: Double) -> GPUActivitySnapshot {
        guard now.isFinite, now > 0 else {
            self = GPUActivityTracker()
            return .init(status: .unavailable)
        }
        let elapsed = now - (timestamp ?? -.infinity)
        var current: [UInt64: (identity: ProcessIdentity, client: Client)] = [:]
        for client in clients {
            guard let identity = identities[client.pid],
                  !client.queues.isEmpty, client.queues.allSatisfy({
                      Double($0.submittedNS) <= now * 1e9 && Double($0.accumulatedNS) <= now * 1e9
                  }) else { continue }
            current[client.registryID] = (identity, client)
        }
        guard !current.isEmpty else {
            self = GPUActivityTracker()
            return .init(status: .unavailable)
        }
        if elapsed >= 0, elapsed < ProcessEnergyTracker.minimumInterval,
           current.keys == previous.keys,
           current.allSatisfy({ previous[$0.key]?.identity == $0.value.identity }) {
            return cached
        }
        defer { previous = current; timestamp = now }
        cached = .init(status: .measuring)
        guard (ProcessEnergyTracker.minimumInterval...ProcessEnergyTracker.maximumInterval).contains(elapsed)
        else { return cached }

        for (id, sample) in current {
            guard let old = previous[id], old.identity == sample.identity,
                  let delta = Self.delta(from: old.client, to: sample.client, start: now - elapsed,
                                         interval: elapsed) else { continue }
            let (total, overflow) = (cached.nanoseconds[sample.identity] ?? 0).addingReportingOverflow(delta)
            if !overflow { cached.nanoseconds[sample.identity] = total }
        }
        if !cached.nanoseconds.isEmpty {
            cached.status = .ready
            cached.intervalSeconds = elapsed
        }
        return cached
    }

    // No persistent queue IDs. Reordering cannot change the sum. Rebaseline only
    // the affected client on queue churn, counter reset or an unknown time scale.
    private static func delta(from old: Client, to new: Client, start: Double, interval: Double) -> UInt64? {
        guard old.queues.count == new.queues.count else { return nil }
        func ordered(_ queues: [GPUActivitySampler.Queue]) -> [GPUActivitySampler.Queue] {
            queues.sorted { ($0.api, $0.accumulatedNS) < ($1.api, $1.accumulatedNS) }
        }
        var total: UInt64 = 0
        for (a, b) in zip(ordered(old.queues), ordered(new.queues)) {
            guard a.api == b.api, b.accumulatedNS >= a.accumulatedNS else { return nil }
            let delta = b.accumulatedNS - a.accumulatedNS
            // lastSubmittedTime must be in the uptime nanosecond domain for
            // active work. A single queue cannot accrue multiple seconds per second.
            guard delta == 0 || (Double(b.submittedNS) >= (start - 0.1) * 1e9 &&
                                 Double(delta) <= (interval + 0.1) * 1e9) else { return nil }
            let (sum, overflow) = total.addingReportingOverflow(delta)
            guard !overflow else { return nil }
            total = sum
        }
        return total
    }
}
