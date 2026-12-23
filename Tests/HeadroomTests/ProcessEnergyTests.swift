import AppKit
import XCTest
@testable import Headroom

final class ProcessEnergyTests: XCTestCase {
    private let id = ProcessIdentity(pid: 42, startedAtMicroseconds: 1)

    private func reading(_ energy: UInt64?, cpu: UInt64 = 0, identity: ProcessIdentity? = nil)
        -> ProcessEnergyTracker.Reading {
        .init(identity: identity ?? id, energyNJ: energy, cpuNanoseconds: cpu, v6Supported: energy != nil)
    }

    func testIntervalMathAndTimingGuards() {
        var tracker = ProcessEnergyTracker()
        let first = tracker.update(readings: [reading(1)], at: 1)
        XCTAssertFalse(first.isFresh)
        XCTAssertEqual(first.status, .measuring)
        XCTAssertTrue(first.rates.isEmpty)
        XCTAssertNil(first.intervalSeconds)
        let second = tracker.update(readings: [reading(21_000_000_001)], at: 4)
        XCTAssertTrue(second.isFresh)
        XCTAssertEqual(second.rates[id], 7)
        let fast = tracker.update(readings: [reading(9)], at: 4.49)
        XCTAssertFalse(fast.isFresh)
        XCTAssertEqual(fast.status, .ready)
        XCTAssertEqual(fast.rates, second.rates)
        XCTAssertEqual(fast.intervalSeconds, 3)
        XCTAssertEqual(tracker.update(readings: [reading(42_000_000_001)], at: 7.5).rates[id], 6)
        for time in [23.0, 10.0] {
            let restart = tracker.update(readings: [reading(1)], at: time)
            XCTAssertEqual(restart.status, .measuring)
            XCTAssertTrue(restart.rates.isEmpty)
            XCTAssertNil(restart.intervalSeconds)
        }
        XCTAssertEqual(tracker.update(readings: [reading(500_000_001)], at: 10.5).rates[id], 1)
        XCTAssertEqual(tracker.update(readings: [reading(500_000_001)], at: 25.5).rates[id], 0)
        tracker.reset()
        XCTAssertEqual(tracker.update(readings: [reading(1)], at: 26.5).status, .measuring)
    }

    func testHistoryIntervalIsOptInAndPropagatesFreshness() {
        var tracker = ProcessEnergyTracker()
        let maximum = ProcessEnergyTracker.historyMaximumInterval
        _ = tracker.update(readings: [reading(1)], at: 0)
        let measured = tracker.update(readings: [reading(45_000_000_001)], at: 45, maxInterval: maximum)
        XCTAssertEqual(measured.rates[id], 1)
        XCTAssertTrue(ProcessPowerSnapshot.decompose(measured, groups: [], systemTotal: nil).isFresh)
        let expired = tracker.update(readings: [reading(46_000_000_001)], at: 90.1, maxInterval: maximum)
        XCTAssertFalse(expired.isFresh)
        XCTAssertEqual(expired.status, .measuring)
    }

    func testReuseRollbackAndExitDuringShortInterval() {
        var tracker = ProcessEnergyTracker()
        let reused = ProcessIdentity(pid: id.pid, startedAtMicroseconds: 2)
        _ = tracker.update(readings: [reading(1)], at: 0)
        XCTAssertTrue(tracker.update(readings: [reading(.max, identity: reused)], at: 1).rates.isEmpty)
        XCTAssertTrue(tracker.update(readings: [reading(0, identity: reused)], at: 2).rates.isEmpty)
        let next = tracker.update(readings: [reading(2_000_000_000, identity: reused)], at: 3)
        XCTAssertEqual(next.rates, [reused: 2])
        XCTAssertTrue(tracker.update(readings: [], at: 3.1).rates.isEmpty)
        XCTAssertTrue(tracker.update(readings: [reading(.max, identity: reused)], at: 4).rates.isEmpty)
    }

    func testAvailabilityAndRecovery() {
        var tracker = ProcessEnergyTracker()
        XCTAssertEqual(tracker.update(readings: [reading(nil)], at: 0).status, .unavailable)
        XCTAssertEqual(tracker.update(readings: [reading(0, cpu: .max)], at: 1).status, .measuring)
        XCTAssertEqual(tracker.update(readings: [reading(0)], at: 2).status, .measuring)
        XCTAssertEqual(tracker.update(readings: [reading(0, cpu: 60_000_000)], at: 3).status, .measuring)
        let unsupported = tracker.update(readings: [reading(0, cpu: 120_000_000)], at: 4)
        XCTAssertEqual(unsupported.status, .unavailable)
        XCTAssertTrue(unsupported.rates.isEmpty)
        XCTAssertNil(unsupported.intervalSeconds)
        XCTAssertEqual(tracker.update(readings: [reading(1)], at: 5).status, .ready)
        let idle = tracker.update(readings: [reading(1)], at: 6)
        XCTAssertEqual(idle.status, .ready)
        XCTAssertEqual(idle.rates[id], 0)
    }

    func testEstimatedWatts() {
        for invalid in [-1.0, .nan, .infinity] {
            XCTAssertEqual(ProcessEnergyFormat.watts(invalid), "—")
        }
        for (value, label) in [(0.0, "<0.01 W"), (0.009, "<0.01 W"), (0.01, "≈0.01 W"),
                               (0.53, "≈0.53 W"), (0.99, "≈0.99 W"), (1, "≈1.0 W"),
                               (7, "≈7.0 W"), (9.99, "≈10.0 W"), (23.6, "≈23.6 W")] {
            XCTAssertEqual(ProcessEnergyFormat.watts(value), label)
        }
    }

    // Sandboxes können KERN_PROC_ALL sperren, obwohl die Einzelmessung
    // für den Testprozess und seine Kinder erlaubt ist.
    private func records(_ pids: [pid_t]) -> ArraySlice<kinfo_proc> {
        pids.map { pid in
            var record = kinfo_proc()
            record.kp_proc.p_pid = pid
            record.kp_eproc.e_ucred.cr_uid = getuid()
            record.kp_proc.p_comm.0 = 120
            return record
        }[...]
    }

    @MainActor
    func testLiveScannerAndV4Fallback() async throws {
        let scanner = ProcessScanner()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["10"]
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        if scanner.processRecords().isEmpty {
            let known = records([getpid(), child.processIdentifier])
            scanner.processRecords = { known }
        }
        let live = scanner.readV6
        scanner.readV6 = { _ in
            XCTFail("Unexpected V6 call")
            return nil
        }
        func scan(_ measure: Bool) -> [AppGroup] {
            scanner.scan(includeSystem: false, mergeByTeamID: false, measureEnergy: measure)
        }
        XCTAssertFalse(scan(false).isEmpty)
        XCTAssertEqual(scanner.lastPowerSnapshot.status, .inactive)
        scanner.readV6 = { _ in nil }
        XCTAssertFalse(scan(true).isEmpty)
        XCTAssertEqual(scanner.lastPowerSnapshot.status, .unavailable)
        scanner.readV6 = live
        let groups = scan(true)
        XCTAssertFalse(groups.isEmpty)
        XCTAssertFalse(groups.flatMap(\.processes).contains { $0.pid == getpid() })
        let supported = live(getpid())
        if supported == nil && scanner.lastPowerSnapshot.status == .unavailable { return }
        XCTAssertEqual(scanner.lastPowerSnapshot.status, .measuring)
        try await Task.sleep(nanoseconds: 600_000_000)
        _ = scan(true)
        let snapshot = scanner.lastPowerSnapshot
        if (live(getpid())?.ri_energy_nj ?? 0) > 0 {
            XCTAssertEqual(snapshot.status, .ready)
        }
        XCTAssertEqual(Set(snapshot.rows.map(\.pid)).count, snapshot.rows.count)
        XCTAssertTrue(snapshot.rows.allSatisfy { $0.watts >= 0.01 })
        scanner.resetEnergyTracking()
        XCTAssertEqual(scanner.lastPowerSnapshot.status, .inactive)
        XCTAssertTrue(scanner.lastPowerSnapshot.rows.isEmpty)
    }

    @MainActor
    func testGroupedChildrenIgnoreFootprintAndXPCAccounting() async throws {
        let scanner = ProcessScanner()
        let children = [Process(), Process()]
        defer { for child in children where child.isRunning { child.terminate() } }
        for child in children {
            child.executableURL = URL(fileURLWithPath: "/bin/sleep")
            child.arguments = ["10"]
            try child.run()
        }
        let pids = children.map(\.processIdentifier).sorted()
        let known = records([getpid()] + pids)
        scanner.processRecords = { known }
        var second = false
        scanner.readV6 = { pid in
            var usage = rusage_info_v6()
            if second {
                usage.ri_energy_nj = pid == getpid() ? 2_000_000_000 : (pids.contains(pid) ? 1_000_000_000 : 1)
                usage.ri_billed_energy = 8_000_000_000
                usage.ri_serviced_energy = 4_000_000_000
            }
            return usage
        }
        _ = scanner.scan(includeSystem: false, mergeByTeamID: false, measureEnergy: true)
        try await Task.sleep(nanoseconds: 600_000_000)
        second = true
        let groups = scanner.scan(includeSystem: false, mergeByTeamID: true, measureEnergy: true)
        XCTAssertTrue(groups.isEmpty)
        let snapshot = scanner.lastPowerSnapshot
        XCTAssertEqual(snapshot.rows.count, 2)
        let helpers = try XCTUnwrap(snapshot.rows.first { $0.name == "sleep" })
        XCTAssertEqual(helpers.children.map { $0.id.pid }, pids)
        XCTAssertEqual(helpers.children.map(\.energyNJ), [1_000_000_000, 1_000_000_000])
        let interval = try XCTUnwrap(snapshot.measuredIntervalSeconds)
        let own = try XCTUnwrap(snapshot.rows.first { $0.pid == getpid() })
        XCTAssertEqual(own.watts * interval, 2, accuracy: 1e-9)
        _ = scanner.scan(includeSystem: false, mergeByTeamID: false)
        XCTAssertEqual(scanner.lastPowerSnapshot.status, .inactive)
    }

    @MainActor
    func testVisibilityAndWake() async throws {
        // Das gemeinsame Modell schreibt Verlauf und Einstellungen beim Start.
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else {
            throw XCTSkip("Use an isolated CFFIXED_USER_HOME for MonitorModel.")
        }
        _ = NSApplication.shared
        let model = MonitorModel.shared
        let original = model.metric
        defer { model.metric = original }
        model.metric = .energy
        XCTAssertFalse(model.isMeasuringProcessPower)
        model.popoverOpened()
        for page in [Page.settings, .explanation] {
            XCTAssertTrue(model.isMeasuringProcessPower)
            model.page = page
            XCTAssertFalse(model.isMeasuringProcessPower)
            XCTAssertEqual(model.processPower.status, .inactive)
            // A normal page change preserves warm counters. Force a cold window
            // while hidden so the first visible scan must establish a baseline.
            let scans = model.processScanCount
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            XCTAssertEqual(model.processScanCount, scans)
            XCTAssertEqual(model.processPower.status, .inactive)
            model.page = .main
            XCTAssertEqual(model.processScanCount, scans + 1)
            XCTAssertTrue([.measuring, .unavailable].contains(model.processPower.status))
            XCTAssertFalse(model.processPower.isFresh)
            XCTAssertTrue(model.processPower.rows.isEmpty)
        }
        model.metric = .battery
        XCTAssertEqual(model.processPower.status, .inactive)
        model.metric = .energy
        model.overrideProcessPowerForSnapshots(ProcessPowerSnapshot(status: .ready))
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        await Task.yield()
        XCTAssertTrue([.measuring, .unavailable].contains(model.processPower.status))
        model.popoverClosed()
        XCTAssertFalse(model.isMeasuringProcessPower)
        XCTAssertEqual(model.processPower.status, .inactive)
    }
    private func process(_ pid: pid_t, app: String = "Sample") -> ProcessEntry {
        .init(identity: .init(pid: pid, startedAtMicroseconds: 1), name: "Helper",
              path: "/Apps/\(app).app/Contents/MacOS/Helper", footprint: 0,
              cpuPercent: 0, uid: getuid(), ppid: 1, killable: true, executableName: "Raw-\(pid)")
    }

    @MainActor
    func testAggregateBeforeThresholdAndPreserveNanojoules() throws {
        let helpers = [process(42), process(43), process(44, app: "Tiny")]
        let groups = ProcessAttribution().groups(helpers, mergeByTeamID: false)
        var tracker = ProcessEnergyTracker()
        _ = tracker.update(readings: helpers.map { reading(1, identity: $0.id) }, at: 1)
        let result = tracker.update(readings: helpers.map { reading(6_000_001, identity: $0.id) }, at: 2)
        let raw = ProcessPowerSnapshot.decompose(result, groups: groups, systemTotal: nil)
        XCTAssertEqual(raw.rows.count, 1)
        let row = try XCTUnwrap(raw.rows.first)
        XCTAssertFalse(row.isEstimated)
        XCTAssertEqual(row.watts, 0.012, accuracy: 1e-12)
        XCTAssertEqual(ProcessEnergyFormat.watts(row.watts), "≈0.01 W")
        XCTAssertEqual(row.children.map(\.cpuWatts), [0.006, 0.006])
        XCTAssertEqual(row.children.map(\.energyNJ), [6_000_000, 6_000_000])
        XCTAssertEqual(row.children.map(\.rawName), ["Raw-42", "Raw-43"])
        let split = ProcessPowerSnapshot.decompose(result, groups: groups, systemTotal: 3.018)
        XCTAssertEqual(split.rows.count, 1)
        XCTAssertEqual(try XCTUnwrap(split.rows.first?.watts), 0.012, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(split.otherWatts), 0.006, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(split.otherWatts(showing: 0)), 0.018, accuracy: 1e-12)
    }

    @MainActor
    func testPSTRBudgetGPUShareCompactAndRawFallback() throws {
        let a = process(42)
        let b = process(43, app: "GPU")
        let groups = ProcessAttribution().groups([a, b], mergeByTeamID: false)
        let result = ProcessEnergyTracker.UpdateResult(status: .ready, rates: [a.id: 1.5], intervalSeconds: 1,
                                                        deltasNJ: [a.id: 1_500_000_000])
        let gpu = GPUActivitySnapshot(status: .ready, intervalSeconds: 1, nanoseconds: [b.id: 500_000_000])
        let split = ProcessPowerSnapshot.decompose(result, groups: groups, gpu: gpu, systemTotal: 11)
        XCTAssertEqual(split.rows.map(\.watts), [1.5, 0.5])
        XCTAssertTrue(split.rows.allSatisfy(\.isEstimated))
        XCTAssertEqual(split.rows.first?.measuredCPUWatts, 1.5)
        XCTAssertEqual(split.rows.last?.children.first?.gpuTimeNS, 500_000_000)
        XCTAssertNil(split.rows.last?.children.first?.cpuWatts)
        XCTAssertEqual(split.baseWatts, 3)
        XCTAssertEqual(split.otherWatts, 6)
        XCTAssertEqual(split.otherWatts(showing: 1), 6.5)
        let compact = split.breakdown(appLimit: 1)
        XCTAssertEqual(compact.map(\.name), ["System / Display / Base (estimated)", "Sample", "Other (estimated)"])
        XCTAssertEqual(compact.map(\.watts), [3, 1.5, 6.5])
        XCTAssertEqual(split.breakdown().reduce(0) { $0 + $1.watts }, 11)
        let idle = ProcessPowerSnapshot.decompose(.init(status: .ready, rates: [a.id: 0], intervalSeconds: 1),
                                                  groups: groups, systemTotal: 15)
        XCTAssertEqual(idle.otherWatts, 12)
        for value: Double? in [nil, .nan, .infinity, -.infinity, -1, 2001] {
            let raw = ProcessPowerSnapshot.decompose(result, groups: groups, gpu: gpu, systemTotal: value)
            XCTAssertNil(raw.systemTotalWatts)
            XCTAssertNil(raw.baseWatts)
            XCTAssertNil(raw.otherWatts)
            XCTAssertEqual(raw.breakdown().map(\.watts), [1.5])
            XCTAssertEqual(raw.rows.map(\.identity), [a.id])
            XCTAssertEqual(raw.rows.first?.isEstimated, false)
        }
    }

    @MainActor
    func testCappedPowerBudgets() throws {
        let a = process(42)
        let b = process(43, app: "GPU")
        let groups = ProcessAttribution().groups([a, b], mergeByTeamID: false)
        for total in [0.0, 0.1, 2, 3, 3.001, 3.02, 4, 5, 9, 800, 2000] {
            let base = min(total, 3)
            for cpu in [0.0, 0.006, 1, 2, 100] {
                let energy = ProcessEnergyTracker.UpdateResult(status: .ready, rates: [a.id: cpu], intervalSeconds: 1)
                let cpuShare = min(cpu, total - base)
                for busy in [0.0, 0.5, 1, 3] {
                    let gpu = GPUActivitySnapshot(status: .ready, intervalSeconds: 1,
                                                  nanoseconds: [b.id: UInt64(busy * 1e9)])
                    let sample = ProcessPowerSnapshot.decompose(energy, groups: groups, gpu: gpu, systemTotal: total)
                    let context = "total=\(total) cpu=\(cpu) busy=\(busy)"
                    let gpuShare = min(1, busy, total - base - cpuShare)
                    let cpuWatts = sample.rows.first { $0.id == a.id }?.watts ?? 0
                    let gpuWatts = sample.rows.first { $0.id == b.id }?.watts ?? 0
                    XCTAssertEqual(sample.baseWatts, base, context)
                    XCTAssertEqual(cpuWatts, cpuShare < 0.01 ? 0 : cpuShare, accuracy: 1e-10, context)
                    XCTAssertEqual(gpuWatts, gpuShare < 0.01 ? 0 : gpuShare, accuracy: 1e-10, context)
                    XCTAssertEqual(try XCTUnwrap(sample.otherWatts), total - base - cpuWatts - gpuWatts,
                                   accuracy: 1e-10, context)
                    for limit in 0...2 {
                        let watts = sample.breakdown(appLimit: limit).map(\.watts)
                        XCTAssertTrue(watts.allSatisfy { $0.isFinite && $0 >= 0 }, context)
                        XCTAssertEqual(watts.reduce(0, +), total, accuracy: 1e-10, context)
                    }
                }
            }
        }
    }

    @MainActor
    func testOverlappingGroupsCountEachIdentityOnce() {
        let a = process(42)
        let groups = ProcessAttribution().groups([a], mergeByTeamID: false)
        let energy = ProcessEnergyTracker.UpdateResult(status: .ready, rates: [a.id: 1], intervalSeconds: 1)
        let sample = ProcessPowerSnapshot.decompose(energy, groups: groups + groups, systemTotal: 9)
        XCTAssertEqual(sample.breakdown().map(\.watts), [3, 1, 5])
    }

    func testReadyRequiresSurvivingValidDelta() {
        var tracker = ProcessEnergyTracker()
        _ = tracker.update(readings: [reading(1)], at: 1)
        XCTAssertEqual(tracker.update(readings: [reading(2)], at: 2).status, .ready)
        XCTAssertEqual(tracker.update(readings: [], at: 2.1).status, .measuring)
        XCTAssertEqual(tracker.update(readings: [reading(3)], at: 3).status, .measuring)
        XCTAssertEqual(tracker.update(readings: [reading(1)], at: 4).status, .measuring)
        XCTAssertEqual(tracker.update(readings: [reading(3)], at: .nan).status, .measuring)
    }

    @MainActor
    func testWarmForegroundReopenAndExpiry() {
        let scanner = ProcessScanner()
        let known = records([getpid()])
        scanner.processRecords = { known }
        scanner.readGPU = { [] }
        var time = 10.0
        scanner.uptime = { time }
        scanner.readV6 = { _ in
            var usage = rusage_info_v6()
            usage.ri_energy_nj = UInt64(time * 1e9)
            return usage
        }
        func scan(power: Bool) {
            _ = scanner.scan(includeSystem: false, mergeByTeamID: false,
                             context: .init(foreground: true, showPower: power, systemTotal: 9))
        }
        scan(power: false)
        scanner.resetEnergyTracking()
        time += 1
        scan(power: true)
        XCTAssertEqual(scanner.lastPowerSnapshot.status, .ready)
        XCTAssertEqual(scanner.lastPowerSnapshot.rows.first?.watts, 1)
        XCTAssertEqual(scanner.lastPowerSnapshot.otherWatts, 5)
        scanner.resetEnergyTracking()
        time += 0.1
        scan(power: true)
        XCTAssertEqual(scanner.lastPowerSnapshot.rows.first?.children.first?.energyNJ, 1_000_000_000)
        scanner.resetEnergyTracking()
        time += 16
        scan(power: true)
        XCTAssertEqual(scanner.lastPowerSnapshot.status, .measuring)
        XCTAssertTrue(scanner.lastPowerSnapshot.rows.isEmpty)
    }

    @MainActor
    func testSingleColdFollowUpAndCancellation() async throws {
        let scanner = ProcessScanner()
        scanner.processRecords = { [] }
        scanner.readGPU = { [] }
        var calls = 0
        let context = ProcessScanner.ScanContext(foreground: true, showPower: true, refresh: { calls += 1 })
        func scan() { _ = scanner.scan(includeSystem: false, mergeByTeamID: false, context: context) }
        scan()
        scan()
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(calls, 1)
        scan()
        scanner.resetEnergyTracking()
        scan()
        scanner.resetEnergyTracking()
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(calls, 1)
    }
}
