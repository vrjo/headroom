import Foundation

struct GPUActivitySnapshot {
    enum Status { case inactive, measuring, ready, unavailable }
    var status: Status = .inactive
    var intervalSeconds: Double?
    var nanoseconds: [ProcessIdentity: UInt64] = [:]
    var groups: [AppGroup] = []
    var isFresh: Bool = false

    /// Fraction of observed queue time, not device utilization or electrical power.
    func share(of group: AppGroup) -> Double {
        let total = nanoseconds.values.reduce(0.0) { $0 + Double($1) }
        return total > 0 ? Double(group.gpuTimeNS) / total : 0
    }
}

struct GPUActivityTracker {
    typealias Client = GPUActivitySampler.Client
    private struct ClientBaseline {
        var identity: ProcessIdentity
        var client: Client
        var timestamp: Double
    }

    private var previous: [UInt64: ClientBaseline] = [:]
    private var lastMeasuredAt: Double?
    private var cached = GPUActivitySnapshot()

    mutating func update(_ clients: [Client], identities: [pid_t: ProcessIdentity],
                         at now: Double, maxInterval: TimeInterval = ProcessEnergyTracker.maximumInterval) -> GPUActivitySnapshot {
        guard now.isFinite, now > 0, maxInterval >= ProcessEnergyTracker.minimumInterval else {
            self = GPUActivityTracker()
            return .init(status: .unavailable)
        }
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

        if let last = lastMeasuredAt {
            let elapsed = now - last
            if elapsed >= 0, elapsed < ProcessEnergyTracker.minimumInterval {
                // Keep surviving baselines and cached contributions intact across short
                // refreshes; baseline newly arrived clients independently and drop departed ones.
                let survivingIDs = Set(current.keys)
                let departedIdentities = Set(previous.compactMap { id, baseline in
                    survivingIDs.contains(id) ? nil : baseline.identity
                })
                previous = previous.filter { survivingIDs.contains($0.key) }
                for (id, sample) in current {
                    if let existing = previous[id], existing.identity == sample.identity {
                        continue
                    }
                    previous[id] = ClientBaseline(identity: sample.identity, client: sample.client, timestamp: now)
                }
                if !departedIdentities.isEmpty {
                    let activeIdentities = Set(current.values.map(\.identity))
                    for departed in departedIdentities where !activeIdentities.contains(departed) {
                        cached.nanoseconds.removeValue(forKey: departed)
                    }
                    if cached.nanoseconds.isEmpty && cached.status == .ready {
                        cached.status = .measuring
                        cached.intervalSeconds = nil
                    }
                }
                cached.isFresh = false
                if let interval = cached.intervalSeconds, interval > maxInterval {
                    return .init(status: .measuring)
                }
                return cached
            }
        }

        let windowElapsed = now - (lastMeasuredAt ?? -.infinity)
        var nextPrevious: [UInt64: ClientBaseline] = [:]
        var nextSnapshot = GPUActivitySnapshot(status: .measuring)
        var measurements: [(identity: ProcessIdentity, delta: UInt64, clientElapsed: Double)] = []
        let validIntervals = ProcessEnergyTracker.minimumInterval...maxInterval

        for (id, sample) in current {
            nextPrevious[id] = ClientBaseline(identity: sample.identity, client: sample.client, timestamp: now)
            guard let old = previous[id], old.identity == sample.identity else { continue }
            let clientElapsed = now - old.timestamp
            guard validIntervals.contains(clientElapsed),
                  let delta = Self.delta(from: old.client, to: sample.client, start: old.timestamp,
                                         interval: clientElapsed) else { continue }
            measurements.append((sample.identity, delta, clientElapsed))
        }

        previous = nextPrevious
        lastMeasuredAt = now
        let measuredInterval = measurements.lazy.map(\.clientElapsed).max()
        if let interval = measuredInterval ?? (validIntervals.contains(windowElapsed) ? windowElapsed : nil) {
            // Clients arriving during a short refresh need the same time basis as survivors.
            for (identity, delta, clientElapsed) in measurements {
                var normalized = delta
                if clientElapsed != interval {
                    guard let scaled = UInt64(exactly: (Double(delta) * (interval / clientElapsed)).rounded()) else { continue }
                    normalized = scaled
                }
                let (total, overflow) = (nextSnapshot.nanoseconds[identity] ?? 0).addingReportingOverflow(normalized)
                if !overflow { nextSnapshot.nanoseconds[identity] = total }
            }
            if !nextSnapshot.nanoseconds.isEmpty {
                nextSnapshot.status = .ready
                nextSnapshot.isFresh = true
                nextSnapshot.intervalSeconds = interval
            }
        }
        cached = nextSnapshot
        return cached
    }

    // No persistent queue IDs. Match unchanged queues before pairing advancing
    // queues so an active queue overtaking an idle queue is never mispaired.
    private static func delta(from old: Client, to new: Client, start: Double, interval: Double) -> UInt64? {
        guard old.queues.count == new.queues.count else { return nil }
        let oldByAPI = Dictionary(grouping: old.queues, by: \.api)
        let newByAPI = Dictionary(grouping: new.queues, by: \.api)
        guard oldByAPI.keys == newByAPI.keys else { return nil }

        var total: UInt64 = 0
        for (api, oldQueues) in oldByAPI {
            guard var remainingNew = newByAPI[api], oldQueues.count == remainingNew.count else { return nil }
            var remainingOld: [GPUActivitySampler.Queue] = []
            for queue in oldQueues {
                if let exactIndex = remainingNew.firstIndex(where: {
                    $0.accumulatedNS == queue.accumulatedNS && $0.submittedNS == queue.submittedNS
                }) {
                    remainingNew.remove(at: exactIndex)
                } else {
                    remainingOld.append(queue)
                }
            }
            let sortedOld = remainingOld.sorted { ($0.accumulatedNS, $0.submittedNS) < ($1.accumulatedNS, $1.submittedNS) }
            let sortedNew = remainingNew.sorted { ($0.accumulatedNS, $0.submittedNS) < ($1.accumulatedNS, $1.submittedNS) }
            for (a, b) in zip(sortedOld, sortedNew) {
                guard b.accumulatedNS >= a.accumulatedNS else { return nil }
                let delta = b.accumulatedNS - a.accumulatedNS
                // lastSubmittedTime must be in the uptime nanosecond domain for
                // active work. A single queue cannot accrue multiple seconds per second.
                guard delta == 0 || (Double(b.submittedNS) >= (start - 0.1) * 1e9 &&
                                     Double(delta) <= (interval + 0.1) * 1e9) else { return nil }
                let (sum, overflow) = total.addingReportingOverflow(delta)
                guard !overflow else { return nil }
                total = sum
            }
        }
        return total
    }
}
