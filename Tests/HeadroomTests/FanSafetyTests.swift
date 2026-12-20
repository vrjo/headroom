import ChargeLimitCore
import SwiftUI
import XCTest
@testable import Headroom

final class FanSafetyTests: XCTestCase {
    private func mac179() -> FanDriver {
        let driver = FanDriver()
        for prefix in ["F0", "F1"] {
            driver.float(prefix + "Mn", 2317)
            driver.float(prefix + "Mx", 7826)
            driver.values[prefix + "md"] = ("ui8 ", [0])
            driver.attributes[prefix + "Ac"] = 0x84
            driver.attributes[prefix + "Mn"] = 0x84
            driver.attributes[prefix + "Mx"] = 0x85
            driver.attributes[prefix + "md"] = 0xd0
        }
        return driver
    }

    func testMac179ReadOnlyFloorEvenWithWritableMode() throws {
        let driver = mac179()
        let reader = driver.open()
        let minimum = try XCTUnwrap(reader.info("F0Mn"))
        XCTAssertEqual(minimum.attributes, 0x84)
        XCTAssertFalse(minimum.isWritable)
        XCTAssertFalse(try XCTUnwrap(reader.info("F0Mx")).isWritable)
        XCTAssertTrue(try XCTUnwrap(reader.info("F0md")).isWritable)
        XCTAssertFalse(SMCReader.Info(size: 4, type: "flt ").isWritable)
        XCTAssertFalse(FanControlSafetyGate.supportsSafeAutoFloor(
            minimum: minimum, autoMode: true, verifiedAppleRamp: true))

        driver.requests.removeAll()
        let sampler = driver.sampler()
        let sample = sampler.sample()
        XCTAssertEqual(sample.controlPolicy, .readOnlyAutoManaged)
        XCTAssertEqual(sample.capabilities.count, 2)
        for fan in sample.capabilities {
            XCTAssertEqual(fan.minRPM, 2317)
            XCTAssertEqual(fan.maxRPM, 7826)
            XCTAssertEqual(fan.autoMode, true)
            XCTAssertFalse(fan.supportsSafeAutoFloor)
            XCTAssertEqual(fan.controlPolicy, .readOnlyAutoManaged)
        }
        for key in ["F0Mn", "F1Mn", "F0Mx", "F1Mx", "F0md", "F1md"] {
            XCTAssertEqual(driver.requests.filter { $0.hasSuffix(key) }, ["9 " + key, "5 " + key])
        }
        driver.requests.removeAll()
        _ = sampler.sample()
        XCTAssertEqual(driver.requests, ["5 F0Ac", "5 F1Ac"])
    }

    func testUnverifiedRampAndUnknownModeFailClosed() throws {
        let driver = mac179()
        driver.attributes["F0Mn"] = 0xc4
        let writable = try XCTUnwrap(driver.open().info("F0Mn"))
        XCTAssertTrue(writable.isWritable)
        XCTAssertFalse(FanControlSafetyGate.supportsSafeAutoFloor(minimum: writable, autoMode: true))
        for mode: Bool? in [false, nil] {
            XCTAssertFalse(FanControlSafetyGate.supportsSafeAutoFloor(
                minimum: writable, autoMode: mode, verifiedAppleRamp: true))
        }
        let sampler = driver.sampler()
        XCTAssertFalse(try XCTUnwrap(sampler.sample().capabilities.first).supportsSafeAutoFloor)
        driver.values["F0md"] = ("ui8 ", [1])
        driver.values["F1md"] = ("ui8 ", [2])
        sampler.reset()
        let updated = sampler.sample()
        XCTAssertEqual(updated.capabilities.map(\.autoMode), [false, nil])
        XCTAssertTrue(updated.capabilities.allSatisfy { !$0.supportsSafeAutoFloor })
        XCTAssertEqual(updated.controlPolicy, .readOnlyAutoManaged)
    }

    func testLiveFanRefreshUpdatesMutableModeAndTreatsFailedReadAsUnknown() {
        let driver = mac179()
        driver.float("F0Ac", 2800)
        let sampler = driver.sampler()
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
        let initial = sampler.sample(at: t0)
        XCTAssertEqual(initial.autoMode, true)

        // Another utility switches fan 0 to manual control: live refresh must reflect it.
        driver.values["F0md"] = ("ui8 ", [1])
        let manual = sampler.refresh(at: t0.addingTimeInterval(2), current: initial, historyDue: false, live: true)
        XCTAssertEqual(manual?.autoMode, false)

        // Failed mode read must report unknown (nil), never stale "Apple Auto".
        driver.failedReads.insert("F0md")
        let unknown = sampler.refresh(at: t0.addingTimeInterval(4), current: manual, historyDue: false, live: true)
        XCTAssertNil(unknown?.autoMode)
    }

    @MainActor
    func testCurveUsesLiveChannelsOwnRangeAndMode() {
        let driver = mac179()
        driver.float("F1Mn", 1000)
        driver.float("F1Mx", 7000)
        driver.values["F1md"] = ("ui8 ", [1])
        let sampler = driver.sampler()
        let stopped = FanOrientationCurve(reading: sampler.sample())
        XCTAssertNil(stopped.zone)
        XCTAssertNil(stopped.position)
        XCTAssertEqual(stopped.modeLabel, "Apple Auto")
        for (rpm, position, zone): (Float, Double, FanOrientationCurve.Zone) in [
            (500, 0, .quiet), (1000, 0, .quiet), (3000, 1.0 / 3, .cool),
            (4000, 0.5, .cool), (5000, 2.0 / 3, .load), (7000, 1, .load), (7100, 1, .load)
        ] {
            driver.float("F1Ac", rpm)
            let curve = FanOrientationCurve(reading: sampler.sample())
            XCTAssertEqual(curve.position, position)
            XCTAssertEqual(curve.zone, zone)
            XCTAssertEqual(curve.modeLabel, "Auto off")
        }
        driver.failedReads = ["F1Ac"]
        driver.float("F0Ac", 2317)
        let partial = FanOrientationCurve(reading: sampler.sample())
        XCTAssertTrue(partial.reading.isPartial)
        XCTAssertEqual(partial.position, 0)
        XCTAssertEqual(partial.modeLabel, "Apple Auto")
        driver.failedReads.insert("F0Ac")
        XCTAssertNil(FanOrientationCurve(reading: sampler.sample()).position)
    }

    @MainActor
    func testPartialMac179CurveFitsThePopover() {
        _ = NSApplication.shared
        let driver = mac179()
        driver.float("F1Ac", 5150)
        driver.failedReads = ["F0Ac"]
        let curve = FanOrientationCurve(reading: driver.sampler().sample())
        let view = NSHostingView(rootView: curve.frame(width: 348))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.fittingSize.width, 348)
        XCTAssertGreaterThan(view.fittingSize.height, 40)
        XCTAssertLessThanOrEqual(view.fittingSize.height, 72)
    }

    @MainActor
    func testBadRangeNeverBorrowsSiblingBoundsOrDropsLiveSpeed() {
        for high: Float in [0, 2317, .nan, 20001] {
            let driver = mac179()
            driver.float("F0Ac", 3400)
            driver.float("F0Mx", high)
            driver.values["F0md"] = ("ui8 ", [0, 0])
            let reading = driver.sampler().sample()
            XCTAssertEqual(reading.peak, 3400)
            XCTAssertNil(reading.minRPM)
            XCTAssertNil(reading.maxRPM)
            XCTAssertNil(reading.autoMode)
            XCTAssertEqual(reading.capabilities.last?.maxRPM, 7826)
            let curve = FanOrientationCurve(reading: reading)
            XCTAssertNil(curve.zone)
            XCTAssertEqual(curve.modeLabel, "Mode unknown")
        }
    }
}

@MainActor
private final class OnboardingHelper: ChargeLimitClient {
    var status: ChargeLimitInstaller.Status = .missing
    var cancelled = false
    var completesInstall = true
    var reachable = true
    var repairsReachability = true
    var prompts = 0
    var repairPrompts = 0
    var reads = 0
    var writes = 0
    let suite = "Headroom.OnboardingTests.\(UUID().uuidString)"

    func controller() -> ChargeLimitController {
        let installation = ChargeLimitInstallation(
            checkStatus: { await self.status },
            installOrUpdate: { try await self.install() },
            repair: { try await self.repair() }
        )
        return ChargeLimitController(client: self, installer: installation,
                                     defaults: UserDefaults(suiteName: suite)!)
    }

    private func install() throws {
        prompts += 1
        if cancelled { throw CancellationError() }
        if completesInstall { status = .ready }
    }

    private func repair() throws {
        repairPrompts += 1
        prompts += 1
        if cancelled { throw CancellationError() }
        if repairsReachability { reachable = true }
    }

    func readState() async -> ChargeLimitHelperReply {
        reads += 1
        guard reachable else { return .init(error: .operationFailed) }
        return .init(state: .init(generation: 0, lifecycle: .idle, targetPercent: nil, battLimit: .init()))
    }

    func applyLimit(percent: Int, generation: UInt64) async -> ChargeLimitHelperReply {
        writes += 1
        return .init(state: .init(generation: generation, lifecycle: .active, targetPercent: percent,
                                  battLimit: .init()))
    }

    func disable(generation: UInt64) async -> ChargeLimitHelperReply {
        XCTFail("Unexpected restore during onboarding")
        return .init(error: .operationFailed)
    }
}

final class ChargeLimitOnboardingTests: XCTestCase {
    func testMatchingLaunchDaemonNeedsNoAdministratorEvenOnDirectInstall() throws {
        typealias Paths = ChargeLimitXPCConstants
        let payload = ChargeLimitInstaller.Payload(source: "/bundle/HeadroomLimitHelper", binary: Data([42]),
            policy: .init(uid: 501, bundleID: Paths.bundleID, executablePath: "/bundle/Headroom",
                          teamID: nil, cdHash: Data(repeating: 3, count: 20)))
        let modes: [String: mode_t] = [
            Paths.binaryPath: S_IFREG | 0o755, Paths.plistPath: S_IFREG | 0o644,
            Paths.supportDirectory: S_IFDIR | 0o755, Paths.authPath: S_IFREG | 0o600,
            Paths.journalPath: S_IFREG | 0o600
        ]
        let installed = [Paths.binaryPath: payload.binary, Paths.plistPath: try payload.plist()]
        let installer = ChargeLimitInstaller(payload: { payload }, metadata: { path in
            modes[path].map { .init(uid: 0, gid: 0, mode: $0, links: 1) }
        }, contents: { try XCTUnwrap(installed[$0]) }, runAdministrator: { _ in
            XCTFail("An installed, verified LaunchDaemon must not prompt again")
        })
        XCTAssertEqual(installer.checkStatus(), .ready)
        try installer.installOrUpdate()
    }

    @MainActor
    func testOnePromptNoLimitChangeAndReadyAcrossRestart() async {
        let helper = OnboardingHelper()
        defer { UserDefaults.standard.removePersistentDomain(forName: helper.suite) }
        let controller = helper.controller()
        XCTAssertEqual(controller.onboardingState, .checking)
        XCTAssertFalse(controller.shouldShowOnboarding)
        controller.setVisible(true)
        await controller.operation?.value
        XCTAssertEqual(controller.onboardingState, .available)
        XCTAssertTrue(controller.shouldShowOnboarding)
        XCTAssertEqual(helper.prompts, 0)
        controller.authorizeHelperInOneStep()
        XCTAssertEqual(controller.onboardingState, .authorizing)
        XCTAssertTrue(controller.installing)
        controller.authorizeHelperInOneStep()
        controller.refresh()
        controller.toggle()
        await controller.operation?.value
        XCTAssertEqual(controller.onboardingState, .ready)
        XCTAssertFalse(controller.shouldShowOnboarding)
        XCTAssertFalse(controller.installing)
        XCTAssertFalse(controller.isEnabled)
        XCTAssertEqual(helper.writes, 0)
        XCTAssertEqual(helper.reads, 1)
        XCTAssertEqual(helper.prompts, 1)

        let restarted = helper.controller()
        XCTAssertFalse(restarted.shouldShowOnboarding)
        restarted.setVisible(true)
        await restarted.operation?.value
        XCTAssertEqual(restarted.onboardingState, .ready)
        XCTAssertEqual(helper.reads, 2)
        restarted.authorizeHelperInOneStep()
        restarted.toggle()
        await restarted.operation?.value
        XCTAssertEqual(helper.writes, 1)
        XCTAssertEqual(helper.prompts, 1)
    }

    @MainActor
    func testDismissalPersistsWithoutGrantingPermission() async {
        let helper = OnboardingHelper()
        defer { UserDefaults.standard.removePersistentDomain(forName: helper.suite) }
        let controller = helper.controller()
        controller.refresh()
        await controller.operation?.value
        controller.dismissOnboarding()
        XCTAssertEqual(controller.onboardingState, .dismissed)
        let restarted = helper.controller()
        restarted.refresh()
        await restarted.operation?.value
        XCTAssertEqual(restarted.onboardingState, .dismissed)
        XCTAssertFalse(restarted.shouldShowOnboarding)
        XCTAssertEqual(helper.prompts, 0)
        XCTAssertEqual(helper.reads, 0)
        restarted.toggle()
        await restarted.operation?.value
        XCTAssertEqual(helper.prompts, 1)
        XCTAssertEqual(helper.writes, 1)
        XCTAssertEqual(restarted.onboardingState, .ready)
    }

    @MainActor
    func testFailedAuthorizationCanRetryWithoutAssumingSuccess() async {
        let helper = OnboardingHelper()
        defer { UserDefaults.standard.removePersistentDomain(forName: helper.suite) }
        helper.status = .needsUpdate
        helper.cancelled = true
        let controller = helper.controller()
        controller.refresh()
        await controller.operation?.value
        XCTAssertTrue(controller.shouldShowOnboarding)
        controller.authorizeHelperInOneStep()
        await controller.operation?.value
        XCTAssertEqual(controller.onboardingState, .failed)
        XCTAssertFalse(controller.installing)
        XCTAssertTrue(controller.shouldShowOnboarding)
        helper.cancelled = false
        helper.completesInstall = false
        controller.authorizeHelperInOneStep()
        await controller.operation?.value
        XCTAssertEqual(controller.onboardingState, .failed)
        XCTAssertEqual(helper.reads, 0)
        XCTAssertEqual(helper.writes, 0)
        XCTAssertEqual(helper.prompts, 2)
        let restarted = helper.controller()
        restarted.refresh()
        await restarted.operation?.value
        XCTAssertTrue(restarted.shouldShowOnboarding)

        // Installation finished elsewhere before the user clicked.
        helper.status = .ready
        restarted.authorizeHelperInOneStep()
        await restarted.operation?.value
        XCTAssertEqual(restarted.onboardingState, .ready)
        XCTAssertEqual(helper.prompts, 2)
        XCTAssertEqual(helper.reads, 1)
        XCTAssertEqual(helper.writes, 0)
    }

    @MainActor
    func testExistingInstallationSuppressesBannerButNeverSubstitutesForStatus() async {
        let helper = OnboardingHelper()
        defer { UserDefaults.standard.removePersistentDomain(forName: helper.suite) }
        helper.status = .ready
        let controller = helper.controller()
        controller.setVisible(true)
        await controller.operation?.value
        XCTAssertFalse(controller.shouldShowOnboarding)
        XCTAssertEqual(controller.onboardingState, .ready)
        helper.status = .missing
        let restarted = helper.controller()
        restarted.setVisible(true)
        await restarted.operation?.value
        XCTAssertEqual(restarted.onboardingState, .dismissed)
        XCTAssertFalse(restarted.shouldShowOnboarding)
        XCTAssertEqual(helper.reads, 1)
        XCTAssertEqual(helper.prompts, 0)
    }

    @MainActor
    func testMatchingFilesWithUnregisteredDaemonRepairsBeforeMarkingReady() async {
        let helper = OnboardingHelper()
        defer { UserDefaults.standard.removePersistentDomain(forName: helper.suite) }
        // Files match on disk, but LaunchDaemon was never registered (XPC unreachable).
        helper.status = .ready
        helper.reachable = false
        let controller = helper.controller()
        controller.refresh()
        await controller.operation?.value
        // Refresh must NOT mark onboarding ready while XPC is unreachable.
        XCTAssertEqual(controller.onboardingState, .available)
        XCTAssertTrue(controller.shouldShowOnboarding)

        // Explicit authorization repairs the missing service and verifies handshake.
        controller.authorizeHelperInOneStep()
        await controller.operation?.value
        XCTAssertEqual(helper.repairPrompts, 1)
        XCTAssertEqual(controller.onboardingState, .ready)
        XCTAssertFalse(controller.shouldShowOnboarding)

        // If repair still leaves the daemon unreachable, onboarding must stay failed.
        let broken = OnboardingHelper()
        defer { UserDefaults.standard.removePersistentDomain(forName: broken.suite) }
        broken.status = .ready
        broken.reachable = false
        broken.repairsReachability = false
        let brokenController = broken.controller()
        brokenController.authorizeHelperInOneStep()
        await brokenController.operation?.value
        XCTAssertEqual(broken.repairPrompts, 1)
        XCTAssertEqual(brokenController.onboardingState, .failed)
        XCTAssertTrue(brokenController.shouldShowOnboarding)

        // Enable (toggle) with matching files and unregistered daemon must also repair before writing.
        let toggleHelper = OnboardingHelper()
        defer { UserDefaults.standard.removePersistentDomain(forName: toggleHelper.suite) }
        toggleHelper.status = .ready
        toggleHelper.reachable = false
        let toggleController = toggleHelper.controller()
        toggleController.toggle()
        await toggleController.operation?.value
        XCTAssertEqual(toggleHelper.repairPrompts, 1)
        XCTAssertEqual(toggleHelper.writes, 1)
        XCTAssertEqual(toggleController.onboardingState, .ready)
        XCTAssertTrue(toggleController.isEnabled)
    }
}
