import XCTest
@testable import Headroom

final class MonitorLifecycleTests: XCTestCase {
    @MainActor
    func testCPURowExpansionDoesNotLoadRAMHistory() throws {
        try withIsolatedMonitor { model, _ in
            let group = AppGroup(id: "cpu-test", name: "CPU", processes: [])
            model.metric = .cpu
            model.finishProcessScan([group], at: Date())
            model.toggleExpansion(group)
            XCTAssertTrue(model.expanded.contains(group.id))
            XCTAssertNil(model.detailSeries[group.id])
            model.toggleExpansion(group)
            XCTAssertFalse(model.expanded.contains(group.id))
        }
    }

    @MainActor
    func testTemperatureReadoutSurvivesOneCompleteMiss() throws {
        try withIsolatedMonitor { model, _ in
            let original = model.showTemperature
            defer { model.showTemperature = original }
            model.showTemperature = true
            for _ in 0..<SensorHold.misses { model.updateTemperatureReadout(.init()) }
            XCTAssertNil(model.menuBar.temperature)
            model.updateTemperatureReadout(.init(available: true, cpuMax: 51, gpuMax: 43))
            let first = model.menuBar.temperature
            XCTAssertEqual(first?.cpu, 51)
            XCTAssertEqual(first?.gpu, 43)
            model.updateTemperatureReadout(.init())
            XCTAssertEqual(model.menuBar.temperature, first)
            model.updateTemperatureReadout(.init(available: true, cpuMax: 63, gpuMax: 54))
            XCTAssertEqual(model.menuBar.temperature?.cpu, 63)
            XCTAssertEqual(model.menuBar.temperature?.gpu, 54)
            for _ in 0..<SensorHold.misses { model.updateTemperatureReadout(.init()) }
            XCTAssertNil(model.menuBar.temperature)
        }
    }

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

        // Unified ResizeGrabber height stays constant across all tabs.
        model.metric = .ram
        model.setListHeight(360, for: .ram)
        model.persistListHeight()

        for tab in Metric.allCases {
            model.metric = tab
            XCTAssertEqual(model.listHeight, 360)
        }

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

    @MainActor
    func testUnifiedResizeCeilingIgnoresTransientRowCountAndFloatingWindowClampsToScreen() {
        XCTAssertEqual(
            ResizeGrabber.unifiedCeiling(screenCeiling: nil),
            MonitorModel.maximumListHeight
        )
        XCTAssertEqual(
            ResizeGrabber.unifiedCeiling(screenCeiling: 500),
            500
        )
        XCTAssertEqual(
            ResizeGrabber.unifiedCeiling(screenCeiling: 80),
            MonitorModel.minimumListHeight
        )

        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Panel moved near bottom of screen and then expanded to 580pt (Settings/Explanation)
        let offBottom = NSRect(x: 1100, y: -120, width: 384, height: 580)
        let clamped = FloatingWindow.clampedFrame(offBottom, within: screen, margin: 8)
        XCTAssertGreaterThanOrEqual(clamped.minY, screen.minY + 8)
        XCTAssertLessThanOrEqual(clamped.maxX, screen.maxX - 8)
        XCTAssertEqual(clamped.size, offBottom.size)

        // Panel taller than a compact visible screen is shrunk to fit fully inside usable bounds
        let smallScreen = NSRect(x: 0, y: 0, width: 1024, height: 560)
        let clampedSmall = FloatingWindow.clampedFrame(offBottom, within: smallScreen, margin: 8)
        XCTAssertGreaterThanOrEqual(clampedSmall.minY, smallScreen.minY + 8)
        XCTAssertLessThanOrEqual(clampedSmall.maxY, smallScreen.maxY - 8)
        XCTAssertEqual(clampedSmall.height, 544)
        XCTAssertEqual(FloatingWindow.clampedSecondaryHeight(preferred: 580, screenHeight: 560, margin: 8), 544)

        // WCAG AA contrast check (>= 4.5:1) for Nebula.mute (white 0.50) composited over Nebula.void
        func relativeLuminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
            func linear(_ c: Double) -> Double {
                c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }
        let bg = (r: 0.043, g: 0.043, b: 0.067)
        let alpha = 0.50
        let fg = (r: bg.r * (1 - alpha) + alpha, g: bg.g * (1 - alpha) + alpha, b: bg.b * (1 - alpha) + alpha)
        let contrast = (relativeLuminance(fg.r, fg.g, fg.b) + 0.05) / (relativeLuminance(bg.r, bg.g, bg.b) + 0.05)
        XCTAssertGreaterThanOrEqual(contrast, 4.5)

        // Reduce Motion zeroes out hover animation duration
        XCTAssertEqual(DotHoverPreviewController.effectiveDuration(configured: 0.25, reduceMotion: true), 0)
        XCTAssertEqual(DotHoverPreviewController.effectiveDuration(configured: 0.25, reduceMotion: false), 0.25)
    }

    @MainActor
    func testLoginItemStatusReportsApprovalAndErrorsWithoutClearingWish() throws {
        try withIsolatedMonitor { model, _ in
            let original = model.launchAtLogin
            defer { model.launchAtLogin = original }
            model.launchAtLogin = true
            model.updateLoginItemProblem(status: .requiresApproval, registrationError: nil)
            XCTAssertTrue(model.launchAtLogin)
            XCTAssertTrue(model.loginItemNeedsApproval)
            XCTAssertNotNil(model.loginItemProblem)

            model.updateLoginItemProblem(status: .enabled, registrationError: nil)
            XCTAssertFalse(model.loginItemNeedsApproval)
            XCTAssertNil(model.loginItemProblem)

            // Disabling while macOS still reports enabled/requiresApproval or unregister failed must surface a warning
            model.launchAtLogin = false
            model.updateLoginItemProblem(status: .enabled, registrationError: nil)
            XCTAssertTrue(model.loginItemNeedsApproval)
            XCTAssertNotNil(model.loginItemProblem)

            model.updateLoginItemProblem(status: .requiresApproval, registrationError: "Operation not permitted")
            XCTAssertTrue(model.loginItemNeedsApproval)
            XCTAssertNotNil(model.loginItemProblem)

            model.updateLoginItemProblem(status: .notRegistered, registrationError: nil)
            XCTAssertFalse(model.loginItemNeedsApproval)
            XCTAssertNil(model.loginItemProblem)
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
