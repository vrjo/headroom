import XCTest
@testable import Headroom

final class MonitorLifecycleTests: XCTestCase {
    @MainActor
    private func resetSharedScannerAfterTest() {
        MonitorModel.shared.popoverClosed()
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
    }

    // MARK: - Single-Instance Startup Ownership

    func testSingleInstanceOwnershipNewerWinsAndSimultaneousBreaksTieDeterministically() {
        let t1 = Date(timeIntervalSince1970: 1000)
        let t2 = Date(timeIntervalSince1970: 1005)
        let older = SingleInstanceOwnership.Candidate(pid: 100, launchDate: t1)
        let newer = SingleInstanceOwnership.Candidate(pid: 200, launchDate: t2)

        XCTAssertEqual(
            SingleInstanceOwnership.evaluate(current: newer, peers: [older, newer]),
            .takeOwnership(terminatePIDs: [100])
        )
        XCTAssertEqual(
            SingleInstanceOwnership.evaluate(current: older, peers: [older, newer]),
            .yieldToNewer(ownerPID: 200)
        )

        // Exact same launchDate: higher PID wins, lower PID yields — never mutual termination.
        let tieLow = SingleInstanceOwnership.Candidate(pid: 300, launchDate: t1)
        let tieHigh = SingleInstanceOwnership.Candidate(pid: 301, launchDate: t1)
        XCTAssertEqual(
            SingleInstanceOwnership.evaluate(current: tieHigh, peers: [tieLow, tieHigh]),
            .takeOwnership(terminatePIDs: [300])
        )
        XCTAssertEqual(
            SingleInstanceOwnership.evaluate(current: tieLow, peers: [tieLow, tieHigh]),
            .yieldToNewer(ownerPID: 301)
        )

        // Missing launchDate loses to known launchDate; two missing dates break tie by PID.
        let unknown = SingleInstanceOwnership.Candidate(pid: 999, launchDate: nil)
        XCTAssertEqual(
            SingleInstanceOwnership.evaluate(current: older, peers: [older, unknown]),
            .takeOwnership(terminatePIDs: [999])
        )
        XCTAssertEqual(
            SingleInstanceOwnership.evaluate(current: unknown, peers: [older, unknown]),
            .yieldToNewer(ownerPID: 100)
        )
    }

    // MARK: - Per-Metric ResizeGrabber Height Persistence

    @MainActor
    func testPerMetricListHeightsLoadAndMigrateLegacyRAMHeight() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(420.0, forKey: "listHeight")
        let migrated = MonitorModel.loadListHeights(from: defaults)
        XCTAssertEqual(migrated[.ram], 420)
        XCTAssertNil(migrated[.cpu])

        defaults.set(["ram": 360.0, "cpu": 500.0, "energy": 20.0, "gpu": 9999.0], forKey: "listHeightsByMetric")
        let loaded = MonitorModel.loadListHeights(from: defaults)
        XCTAssertEqual(loaded[.ram], 360)
        XCTAssertEqual(loaded[.cpu], 500)
        XCTAssertEqual(loaded[.energy], MonitorModel.minimumListHeight)
        XCTAssertEqual(loaded[.gpu], MonitorModel.maximumListHeight)
    }

    // MARK: - Live MonitorModel Lifecycle (Isolated CFFIXED_USER_HOME)

    @MainActor
    func testThermalTimerStopsOnHiddenPagesAndClose() throws {
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else {
            throw XCTSkip("Use an isolated CFFIXED_USER_HOME for MonitorModel.")
        }
        let model = MonitorModel.shared
        let originalMetric = model.metric
        let originalPage = model.page
        defer {
            model.metric = originalMetric
            model.page = originalPage
            resetSharedScannerAfterTest()
        }

        model.metric = .thermal
        model.page = .main
        XCTAssertFalse(model.isThermalTimerActive)

        model.popoverOpened()
        XCTAssertTrue(model.isMeasuringThermalLive)
        XCTAssertTrue(model.isThermalTimerActive)

        // Switching to Settings or Explanation MUST stop the 0.5s thermal timer immediately.
        model.page = .settings
        XCTAssertFalse(model.isMeasuringThermalLive)
        XCTAssertFalse(model.isThermalTimerActive)

        model.page = .explanation
        XCTAssertFalse(model.isThermalTimerActive)

        // Returning to main on .thermal restarts it.
        model.page = .main
        XCTAssertTrue(model.isThermalTimerActive)

        // Switching away from .thermal stops it.
        model.metric = .ram
        XCTAssertFalse(model.isThermalTimerActive)

        // Closing panel while on .thermal stops it.
        model.metric = .thermal
        XCTAssertTrue(model.isThermalTimerActive)
        model.popoverClosed()
        XCTAssertFalse(model.isThermalTimerActive)
    }

    @MainActor
    func testGPUActivityIsStrictlyVisibilityGated() throws {
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else {
            throw XCTSkip("Use an isolated CFFIXED_USER_HOME for MonitorModel.")
        }
        let model = MonitorModel.shared
        let originalMetric = model.metric
        defer {
            model.metric = originalMetric
            resetSharedScannerAfterTest()
        }

        // History scans must never publish hidden live activity.
        model.metric = .gpu
        let count = model.processScanCount
        model.refreshProcesses()
        XCTAssertEqual(model.processScanCount, count + 1)
        XCTAssertFalse(model.needsSystemProcesses && !model.showEverything)
        XCTAssertFalse(model.isMeasuringProcessPower)
        XCTAssertEqual(model.processPower.status, .inactive)
        XCTAssertFalse(model.isMeasuringGPUActivity)
        XCTAssertEqual(model.gpuActivity.status, .inactive)

        model.popoverOpened()
        XCTAssertTrue(model.isMeasuringGPUActivity)
        XCTAssertTrue([.measuring, .ready, .unavailable].contains(model.gpuActivity.status))

        // Switching to Settings stops GPU tracking.
        model.page = .settings
        XCTAssertFalse(model.isMeasuringGPUActivity)
        XCTAssertEqual(model.gpuActivity.status, .inactive)

        // Switching to RAM stops GPU tracking.
        model.page = .main
        model.metric = .ram
        XCTAssertFalse(model.isMeasuringGPUActivity)
        XCTAssertEqual(model.gpuActivity.status, .inactive)

        // Power tab also enables GPU activity for Power decomposition.
        model.metric = .energy
        XCTAssertTrue(model.isMeasuringGPUActivity)

        // Closing panel resets GPU activity to inactive.
        model.popoverClosed()
        XCTAssertFalse(model.isMeasuringGPUActivity)
        XCTAssertEqual(model.gpuActivity.status, .inactive)
    }

    @MainActor
    func testPanelOpenCoalescesClosedMetricChanges() throws {
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else {
            throw XCTSkip("Use an isolated CFFIXED_USER_HOME for MonitorModel.")
        }
        let model = MonitorModel.shared
        let originalMetric = model.metric
        defer {
            model.metric = originalMetric
            resetSharedScannerAfterTest()
        }

        // Changing metric while panel is closed must NOT trigger redundant process scans.
        let beforeClosedChanges = model.processScanCount
        model.metric = .cpu
        model.metric = .ram
        model.metric = .battery
        XCTAssertEqual(model.processScanCount, beforeClosedChanges)

        // Opening the panel triggers a single scan.
        model.popoverOpened()
        XCTAssertEqual(model.processScanCount, beforeClosedChanges + 1)
    }

    @MainActor
    func testPerMetricResizeGrabberHeightsAndWiringDefaults() throws {
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else {
            throw XCTSkip("Use an isolated CFFIXED_USER_HOME for MonitorModel.")
        }
        let model = MonitorModel.shared
        let originalMetric = model.metric
        let originalSpan = model.batteryHistorySpan
        defer {
            model.metric = originalMetric
            model.batteryHistorySpan = originalSpan
        }

        // P3: BatteryHistorySpan defaults to 24h and persists.
        XCTAssertEqual(model.batteryHistorySpan, .hours24)
        model.batteryHistorySpan = .days3
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "batteryHistorySpan"), BatteryHistorySpan.days3.rawValue)

        // P4: MetricOrder synced to canonical 7-metric order.
        XCTAssertEqual(model.metricOrder.count, Metric.allCases.count)
        XCTAssertEqual(Set(model.metricOrder), Set(Metric.allCases))

        // P5: Read-only fan control policy exposed cleanly.
        XCTAssertEqual(model.fanControlPolicy, .readOnlyAutoManaged)

        // Per-metric ResizeGrabber heights stay independent across tabs.
        model.metric = .ram
        model.setListHeight(310, for: .ram)
        model.metric = .battery
        model.setListHeight(490, for: .battery)
        model.metric = .thermal
        model.setListHeight(410, for: .thermal)
        model.persistListHeight()

        model.metric = .ram
        XCTAssertEqual(model.listHeight, 310)
        model.metric = .battery
        XCTAssertEqual(model.listHeight, 490)
        model.metric = .thermal
        XCTAssertEqual(model.listHeight, 410)

        // Non-RAM panels are not artificially capped by RAM row count.
        XCTAssertEqual(model.naturalListHeight(for: .battery), MonitorModel.maximumListHeight)
        XCTAssertEqual(model.naturalListHeight(for: .thermal), MonitorModel.maximumListHeight)
        XCTAssertEqual(model.naturalListHeight(for: .fans), MonitorModel.maximumListHeight)
    }

    @MainActor
    func testReturningFromSettingsToGPUOrEnergyScansExactlyOnce() throws {
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else {
            throw XCTSkip("Use an isolated CFFIXED_USER_HOME for MonitorModel.")
        }
        let model = MonitorModel.shared
        let originalMetric = model.metric
        let originalPage = model.page
        model.popoverOpened()
        defer {
            model.page = originalPage
            model.metric = originalMetric
            model.popoverClosed()
            resetSharedScannerAfterTest()
        }

        for metric: Metric in [.gpu, .energy] {
            model.metric = metric
            model.page = .settings
            let beforeReturn = model.processScanCount
            model.page = .main
            XCTAssertEqual(
                model.processScanCount,
                beforeReturn + 1,
                "Returning from Settings to \(metric) must perform exactly one process scan"
            )
        }
    }
}

/// Exercise the singleton's actual property observers and timers without
/// reading host processes or leaving synthetic counters in the next test.
@MainActor
func withIsolatedMonitor(_ test: (MonitorModel, ProcessScanner) throws -> Void) throws {
    guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
          FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .resolvingSymlinksInPath().path.hasPrefix(URL(fileURLWithPath: home).resolvingSymlinksInPath().path + "/")
    else { throw XCTSkip("MonitorModel requires an isolated CFFIXED_USER_HOME.") }
    _ = NSApplication.shared
    let model = MonitorModel.shared
    let scanner = model.scanner
    let original = (model.metric, model.page, model.showEverything, model.mergeByTeamID, model.programsExpanded)
    let records = scanner.readRecords
    let usage = scanner.readV6
    let gpu = scanner.readGPU
    let uptime = scanner.uptime
    let system = scanner.runSystemStats
    let resolved = scanner.onTeamIDsResolved
    let start = Date()
    defer {
        model.popoverClosed()
        model.releaseTimeline()
        model.handleClockRollback(to: start)
        scanner.readRecords = records
        scanner.readV6 = usage
        scanner.readGPU = gpu
        scanner.uptime = uptime
        scanner.runSystemStats = system
        scanner.onTeamIDsResolved = resolved
        (model.metric, model.page, model.showEverything, model.mergeByTeamID, model.programsExpanded) = original
    }
    scanner.invalidateSamples()
    scanner.onTeamIDsResolved = nil
    scanner.readRecords = { [] }
    scanner.readGPU = { [] }
    scanner.runSystemStats = { _, _ in XCTFail("Unexpected top request") }
    model.releaseTimeline()
    model.page = .main
    model.metric = .ram
    model.showEverything = false
    model.mergeByTeamID = false
    try test(model, scanner)
}
