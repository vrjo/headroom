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
        XCTAssertEqual(first.status, .measuring)
        XCTAssertTrue(first.rates.isEmpty)
        XCTAssertNil(first.intervalSeconds)
        let second = tracker.update(readings: [reading(21_000_000_001)], at: 4)
        XCTAssertEqual(second.rates[id], 7)
        let fast = tracker.update(readings: [reading(9)], at: 4.49)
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
    func testIndividualRowsIgnoreFootprintGroupingAndXPCAccounting() async throws {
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
        XCTAssertEqual(snapshot.rows.map(\.pid), [getpid()] + pids)
        let interval = try XCTUnwrap(snapshot.measuredIntervalSeconds)
        let own = try XCTUnwrap(snapshot.rows.first)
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
            model.page = .main
            XCTAssertTrue([.measuring, .unavailable].contains(model.processPower.status))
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
}
