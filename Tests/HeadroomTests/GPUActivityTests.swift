import XCTest
@testable import Headroom

final class GPUActivityTests: XCTestCase {
    private let id = ProcessIdentity(pid: 42, startedAtMicroseconds: 1)
    private func client(_ registryID: UInt64, _ values: [UInt64], submitted: UInt64 = 10_000_000_000)
        -> GPUActivitySampler.Client {
        .init(registryID: registryID, pid: id.pid, queues: values.map {
            .init(api: "Metal", accumulatedNS: $0, submittedNS: submitted)
        })
    }

    func testAGXDictionaryValidation() {
        func parse(_ value: Any, owner: String = "pid 42, Application") -> GPUActivitySampler.Client? {
            GPUActivitySampler.decode(registryID: 8, creator: owner, usage: [
                ["API": "Metal", "accumulatedGPUTime": value, "lastSubmittedTime": 10_000_000_000]
            ])
        }
        XCTAssertEqual(parse(123), client(8, [123]))
        for value in [true, -1, 1.5, "100", Double.nan, NSNull()] as [Any] {
            XCTAssertNil(parse(value))
        }
        for owner in ["42", "pid -1, x", "pid 0, x", "pid 42x, x", "pid 2147483648, x"] {
            XCTAssertNil(parse(1, owner: owner))
        }
        XCTAssertNil(GPUActivitySampler.decode(registryID: 1, creator: "pid 42, x", usage: []))
    }

    func testDedupReorderingChurnAndRollback() {
        var tracker = GPUActivityTracker()
        let owners = [id.pid: id]
        let first = client(1, [1, 100])
        XCTAssertEqual(tracker.update([first, first, client(2, [20])], identities: owners, at: 10).status, .measuring)
        let next = client(1, [110, 5])
        let combined = tracker.update([next, next, client(2, [22])], identities: owners, at: 11)
        XCTAssertEqual(combined.nanoseconds, [id: 16])
        XCTAssertEqual(combined.intervalSeconds, 1)
        let changed = tracker.update([client(1, [200], submitted: 12_000_000_000),
                                      client(2, [30], submitted: 12_000_000_000)], identities: owners, at: 12)
        XCTAssertEqual(changed.nanoseconds, [id: 8])
        let reset = tracker.update([client(1, [10]), client(3, [500])], identities: owners, at: 13)
        XCTAssertEqual(reset.status, .measuring)
        XCTAssertTrue(reset.nanoseconds.isEmpty)
        let reused = ProcessIdentity(pid: id.pid, startedAtMicroseconds: 2)
        XCTAssertTrue(tracker.update([client(1, [30])], identities: [id.pid: reused], at: 14).nanoseconds.isEmpty)
        XCTAssertEqual(tracker.update([], identities: owners, at: 15).status, .unavailable)
    }

    func testInvalidUnitsMissingOwnerStaleAndImplausibleTimes() {
        var tracker = GPUActivityTracker()
        let owners = [id.pid: id]
        XCTAssertEqual(tracker.update([client(1, [1])], identities: [:], at: 10).status, .unavailable)
        XCTAssertEqual(tracker.update([client(1, [1], submitted: .max)], identities: owners, at: 10).status, .unavailable)
        _ = tracker.update([client(1, [1], submitted: 10_000)], identities: owners, at: 10)
        XCTAssertTrue(tracker.update([client(1, [2], submitted: 11_000)], identities: owners, at: 11).nanoseconds.isEmpty)
        let spike = client(1, [2_000_000_002], submitted: 12_000_000_000)
        XCTAssertTrue(tracker.update([spike], identities: owners, at: 12).nanoseconds.isEmpty)
        XCTAssertEqual(tracker.update([spike], identities: owners, at: 30).status, .measuring)
    }

    @MainActor
    func testScannerOnlyReadsVisibleGPUOrPower() {
        let scanner = ProcessScanner()
        scanner.processRecords = { [] }
        var calls = 0
        scanner.readGPU = { calls += 1; return [] }
        for context in [ProcessScanner.ScanContext(), .init(showPower: true, showGPU: true), .init(foreground: true)] {
            _ = scanner.scan(includeSystem: false, mergeByTeamID: false, context: context)
            XCTAssertEqual(scanner.lastGPUSnapshot.status, .inactive)
        }
        XCTAssertEqual(calls, 0)
        for context in [ProcessScanner.ScanContext(foreground: true, showGPU: true),
                        .init(foreground: true, showPower: true)] {
            _ = scanner.scan(includeSystem: false, mergeByTeamID: false, context: context)
            XCTAssertEqual(scanner.lastGPUSnapshot.status, .unavailable)
        }
        XCTAssertEqual(calls, 2)
        _ = scanner.scan(includeSystem: false, mergeByTeamID: false, context: .init(recordHistory: true))
        XCTAssertEqual(calls, 3)
        XCTAssertEqual(scanner.lastGPUSnapshot.status, .inactive)
        XCTAssertEqual(scanner.lastPowerSnapshot.status, .inactive)
    }

    func testHistoryMaximumAndFreshness() {
        var tracker = GPUActivityTracker()
        let owners = [id.pid: id]
        let limit = ProcessEnergyTracker.historyMaximumInterval
        let idle = [client(1, [1])]
        XCTAssertFalse(tracker.update(idle, identities: owners, at: 10, maxInterval: limit).isFresh)
        let measured = tracker.update(idle, identities: owners, at: 55, maxInterval: limit)
        XCTAssertTrue(measured.isFresh)
        XCTAssertEqual(measured.intervalSeconds, 45)
        let cached = tracker.update(idle, identities: owners, at: 55.1, maxInterval: limit)
        XCTAssertEqual(cached.status, .ready)
        XCTAssertFalse(cached.isFresh)
        let expired = tracker.update(idle, identities: owners, at: 101, maxInterval: limit)
        XCTAssertEqual(expired.status, .measuring)
        XCTAssertFalse(expired.isFresh)
    }

    func testLiveReaderAllowsUnsupportedHardware() {
        let clients = GPUActivitySampler().read()
        XCTAssertTrue(clients.allSatisfy { $0.registryID != 0 && $0.pid > 0 && !$0.queues.isEmpty })
    }

    @MainActor
    func testScannerSharesOneGroupAcrossAllMetrics() throws {
        let scanner = ProcessScanner()
        let pids: [pid_t] = [200_001, 200_002]
        scanner.processRecords = {
            pids.map { pid in
                var record = kinfo_proc()
                record.kp_proc.p_pid = pid
                record.kp_proc.p_comm.0 = 120
                record.kp_eproc.e_ucred.cr_uid = getuid()
                return record
            }[...]
        }
        var now = 10.0
        scanner.uptime = { now }
        scanner.readV6 = { _ in
            var usage = rusage_info_v6()
            usage.ri_phys_footprint = 512
            usage.ri_user_time = UInt64(now * 10_000_000)
            usage.ri_energy_nj = UInt64(now * 6_000_000)
            return usage
        }
        scanner.readGPU = {
            pids.map { pid in
                .init(registryID: UInt64(pid), pid: pid, queues: [
                    .init(api: "Metal", accumulatedNS: UInt64(now * 100_000_000), submittedNS: UInt64(now * 1e9))
                ])
            }
        }
        let context = ProcessScanner.ScanContext(foreground: true, showPower: true, systemTotal: 7)
        _ = scanner.scan(includeSystem: false, mergeByTeamID: false, context: context)
        now += 1
        let groups = scanner.scan(includeSystem: false, mergeByTeamID: false, context: context)
        XCTAssertEqual(groups.count, 1)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.total, 1024)
        XCTAssertGreaterThan(group.cpu, 0)
        XCTAssertEqual(group.gpuTimeNS, 200_000_000)
        XCTAssertEqual(scanner.lastGPUSnapshot.groups.map(\.id), [group.id])
        XCTAssertEqual(scanner.lastGPUSnapshot.share(of: group), 1)
        let power = try XCTUnwrap(scanner.lastPowerSnapshot.rows.first)
        XCTAssertEqual(power.groupID, group.id)
        XCTAssertEqual(power.children.map(\.gpuTimeNS), [100_000_000, 100_000_000])
        XCTAssertEqual(power.children.map(\.energyNJ), [6_000_000, 6_000_000])
        XCTAssertEqual(power.watts, 0.212, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(scanner.lastPowerSnapshot.otherWatts), 3.788, accuracy: 1e-10)
    }

    func testActiveQueueOvertakingIdleQueueMeasuresExactDelta() {
        var tracker = GPUActivityTracker()
        let identity = ProcessIdentity(pid: 42, startedAtMicroseconds: 1_000)
        let identities: [pid_t: ProcessIdentity] = [42: identity]
        // Queue A at 100ms (active), Queue B at 200ms (idle, older submission at 5s)
        let t1 = GPUActivitySampler.Client(registryID: 1, pid: 42, queues: [
            .init(api: "Metal", accumulatedNS: 100_000_000, submittedNS: 10_000_000_000),
            .init(api: "Metal", accumulatedNS: 200_000_000, submittedNS: 5_000_000_000)
        ])
        XCTAssertEqual(tracker.update([t1], identities: identities, at: 10).status, .measuring)
        // Queue A overtakes Queue B to 300ms (submitted at 11s); Queue B stays idle at 200ms (submitted at 5s)
        let t2 = GPUActivitySampler.Client(registryID: 1, pid: 42, queues: [
            .init(api: "Metal", accumulatedNS: 300_000_000, submittedNS: 11_000_000_000),
            .init(api: "Metal", accumulatedNS: 200_000_000, submittedNS: 5_000_000_000)
        ])
        let ready = tracker.update([t2], identities: identities, at: 11)
        XCTAssertEqual(ready.status, .ready)
        XCTAssertEqual(ready.nanoseconds[identity], 200_000_000)
    }

    func testShortRefreshNormalizesEqualClientRatesToEqualShares() {
        var tracker = GPUActivityTracker()
        let other = ProcessIdentity(pid: 43, startedAtMicroseconds: 1)
        let owners = [id.pid: id, other.pid: other]
        func sample(_ owner: ProcessIdentity, _ ns: UInt64, at time: Double) -> GPUActivitySampler.Client {
            .init(registryID: UInt64(owner.pid), pid: owner.pid, queues: [
                .init(api: "Metal", accumulatedNS: ns, submittedNS: UInt64(time * 1e9))
            ])
        }

        _ = tracker.update([sample(id, 0, at: 11)], identities: owners, at: 11)
        _ = tracker.update([sample(id, 200_000_000, at: 11.4), sample(other, 0, at: 11.4)],
                           identities: owners, at: 11.4)
        let snapshot = tracker.update([sample(id, 500_000_000, at: 12), sample(other, 300_000_000, at: 12)],
                                      identities: owners, at: 12)
        XCTAssertEqual(snapshot.status, .ready)
        XCTAssertEqual(snapshot.intervalSeconds, 1)
        XCTAssertEqual(snapshot.nanoseconds, [id: 500_000_000, other: 500_000_000])
        for owner in [id, other] {
            let name = String(owner.pid)
            let entry = ProcessEntry(identity: owner, name: name, path: "", footprint: 0, cpuPercent: 0,
                                     uid: 0, ppid: 0, killable: false, gpuTimeNS: snapshot.nanoseconds[owner])
            let group = AppGroup(id: name, name: name, processes: [entry])
            XCTAssertEqual(snapshot.share(of: group), 0.5)
        }
    }

    func testShortRefreshWithClientArrivalAndDeparturePreservesSurvivingMeasurement() {
        var tracker = GPUActivityTracker()
        let idA = ProcessIdentity(pid: 10, startedAtMicroseconds: 100)
        let idB = ProcessIdentity(pid: 20, startedAtMicroseconds: 200)
        let identities: [pid_t: ProcessIdentity] = [10: idA, 20: idB]
        let clientA1 = GPUActivitySampler.Client(registryID: 1, pid: 10, queues: [
            .init(api: "Metal", accumulatedNS: 100_000_000, submittedNS: 10_000_000_000)
        ])
        let clientA2 = GPUActivitySampler.Client(registryID: 1, pid: 10, queues: [
            .init(api: "Metal", accumulatedNS: 300_000_000, submittedNS: 11_000_000_000)
        ])
        let clientB1 = GPUActivitySampler.Client(registryID: 2, pid: 20, queues: [
            .init(api: "Metal", accumulatedNS: 50_000_000, submittedNS: 11_200_000_000)
        ])
        _ = tracker.update([clientA1], identities: identities, at: 10)
        let ready = tracker.update([clientA2], identities: identities, at: 11)
        XCTAssertEqual(ready.status, .ready)
        XCTAssertEqual(ready.nanoseconds[idA], 200_000_000)

        // 200ms later a new client B arrives: cached measurement for A must be preserved.
        let arrived = tracker.update([clientA2, clientB1], identities: identities, at: 11.2)
        XCTAssertEqual(arrived.status, .ready)
        XCTAssertEqual(arrived.nanoseconds[idA], 200_000_000)

        // 100ms later client B departs: cached measurement for A must still be preserved.
        let departed = tracker.update([clientA2], identities: identities, at: 11.3)
        XCTAssertEqual(departed.status, .ready)
        XCTAssertEqual(departed.nanoseconds[idA], 200_000_000)
    }
}
