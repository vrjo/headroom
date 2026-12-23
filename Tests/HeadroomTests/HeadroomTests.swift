import ChargeLimitCore
import SwiftUI
import XCTest
import Darwin
@testable import Headroom

// Each renderer can run first, or on its own, in a fresh test home.
extension SnapshotTests {
    override func setUpWithError() throws {
        try super.setUpWithError()
        if let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] {
            try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        }
    }
}

final class DisplayLogicTests: XCTestCase {
    @MainActor
    func testTemperatureHistoryRoundTripAndScale() throws {
        var sample = MemorySample(time: Date(), total: 1, appMemory: 0, wired: 0, compressed: 0,
                                  cachedFiles: 0, free: 1, fileBacked: 0, swapTotal: 0,
                                  swapUsed: 0, swapRate: 0, level: .normal)
        XCTAssertEqual(MonitorModel.thermalScale(for: []), 30...80)
        XCTAssertEqual(MonitorModel.thermalScale(for: [sample]), 30...80)

        sample.cpuTemperature = 62.25
        sample.gpuTemperature = 86.5
        let data = try JSONEncoder().encode([sample])
        let restored = try JSONDecoder().decode([MemorySample].self, from: data)
        XCTAssertEqual(restored.first?.cpuTemperature, sample.cpuTemperature)
        XCTAssertEqual(restored.first?.gpuTemperature, sample.gpuTemperature)
        XCTAssertEqual(MonitorModel.thermalScale(for: restored), 30...100)

        sample.cpuTemperature = 98
        sample.gpuTemperature = 24.5
        XCTAssertEqual(MonitorModel.thermalScale(for: restored + [sample]), 20...110)
        sample.cpuTemperature = 19.5
        sample.gpuTemperature = nil
        XCTAssertEqual(MonitorModel.thermalScale(for: [sample]), 10...80)
    }

    /// M4 legt die Stufentabelle in Kilohertz ab, M1 bis M3 in Hertz.
    func testFrequencyTableUnitIsDetectedFromTheData() {
        XCTAssertEqual(FrequencySampler.gigahertz([600_000, 4_512_000]), [0.6, 4.512])
        XCTAssertEqual(FrequencySampler.gigahertz([600_000_000, 3_204_000_000]), [0.6, 3.204])
        XCTAssertEqual(FrequencySampler.gigahertz([5, 7]), [])
    }

    /// macOS meldet „lädt“ weiter, während der Akku an einem zu kleinen Netzteil
    /// zuschießt. Die Messung muss gewinnen.
    func testDeficitOnACWinsOverChargingFlag() {
        var tracker = PowerDirection.Tracker()
        var flow = PowerFlow.gaining
        for _ in 0..<PowerDirection.deficitDwell {
            flow = tracker.flow(charging: true, onAC: true, dcIn: 29.5, systemTotal: 32.5)
        }
        XCTAssertEqual(flow, .losing)
        XCTAssertEqual(
            tracker.flow(charging: true, onAC: true, dcIn: 40, systemTotal: 20),
            .gaining
        )
    }

    func testLoadBandsUseHysteresisOnWayDown() {
        XCTAssertEqual(Band.level(for: 85, current: .normal), .critical)
        XCTAssertEqual(Band.level(for: 81, current: .critical), .critical)
        XCTAssertEqual(Band.level(for: 79, current: .critical), .warning)
        XCTAssertEqual(Band.level(for: 54, current: .warning), .normal)
    }

    func testMissingPowerValuesDoNotCreateBatteryDeficit() {
        var tracker = PowerDirection.Tracker()
        for _ in 0..<PowerDirection.deficitDwell {
            XCTAssertEqual(
                tracker.flow(charging: false, onAC: true, dcIn: nil, systemTotal: 20),
                .gaining
            )
        }
        XCTAssertEqual(
            tracker.flow(charging: false, onAC: false, dcIn: nil, systemTotal: nil),
            .losing
        )
    }

    func testSustainedAdapterDeficitChangesOnlyAfterDwell() {
        var tracker = PowerDirection.Tracker()
        for _ in 1..<PowerDirection.deficitDwell {
            XCTAssertEqual(
                tracker.flow(charging: false, onAC: true, dcIn: 10, systemTotal: 20),
                .gaining
            )
        }
        XCTAssertEqual(
            tracker.flow(charging: false, onAC: true, dcIn: 10, systemTotal: 20),
            .losing
        )
        XCTAssertEqual(
            tracker.flow(charging: false, onAC: true, dcIn: 20, systemTotal: 20),
            .gaining
        )
    }

    func testSensorHoldRejectsNonFiniteReading() {
        var hold = SensorHold()
        XCTAssertEqual(hold.update(12), 12)
        XCTAssertEqual(hold.update(.nan), 12)
    }

    func testRoundedReadoutRejectsUnrepresentableValue() {
        XCTAssertEqual(Watts.settle(.greatestFiniteMagnitude, shown: 42), 42)
    }
}

final class TimelineTests: XCTestCase {
    @MainActor
    func testGroupingChangeDoesNotCreateFalseEventOrDelta() {
        let recorder = TimelineRecorder()
        recorder.minimumSpacing = 0
        recorder.window = 600
        let base = Date()

        recorder.record([group(bytes: 100 * 1024 * 1024)], context: "plain", at: base)
        recorder.record(
            [group(bytes: 400 * 1024 * 1024)],
            context: "merged",
            at: base.addingTimeInterval(1)
        )
        XCTAssertTrue(recorder.events.isEmpty)

        let state = recorder.state(
            at: base.addingTimeInterval(1),
            liveIDs: ["sample"],
            liveContext: "merged"
        )
        XCTAssertEqual(state?.rows.first?.delta, 0)
        XCTAssertEqual(state?.rows.first?.isGone, false)

        // Aus einem anderen Kontext aufgezeichnet: „beendet“ lässt sich dann nicht sagen.
        let foreign = recorder.state(
            at: base.addingTimeInterval(1),
            liveIDs: [],
            liveContext: "plain"
        )
        XCTAssertEqual(foreign?.rows.first?.isGone, false)

        recorder.record(
            [group(bytes: 700 * 1024 * 1024)],
            context: "merged",
            at: base.addingTimeInterval(2)
        )
        XCTAssertEqual(recorder.events.count, 1)
    }

    @MainActor
    private func group(bytes: UInt64) -> AppGroup {
        let identity = ProcessIdentity(pid: 99_999, startedAtMicroseconds: 1)
        let entry = ProcessEntry(
            identity: identity,
            name: "Sample",
            path: "/tmp/sample",
            footprint: bytes,
            cpuPercent: 0,
            uid: getuid(),
            ppid: 1,
            killable: true
        )
        return AppGroup(
            id: "sample",
            name: "Sample",
            bundleURL: nil,
            processes: [entry],
            icon: nil
        )
    }
}

final class LeakRadarTests: XCTestCase {
    /// Die Zusammenfassung nach Hersteller ändert, was eine Gruppe ist — ihre Reihen
    /// dürfen sich nicht vermischen.
    @MainActor
    func testVendorContextsDoNotShareAHistorySeries() {
        let radar = LeakRadar(fileURL: temporaryFile())
        let first = group(bytes: 100 * 1024 * 1024)
        radar.record([first], context: "team:false")
        let second = group(bytes: 400 * 1024 * 1024)
        radar.record([second], context: "team:true")

        XCTAssertEqual(radar.history(for: second).map(\.bytes), [400 * 1024 * 1024])
    }

    /// Ob Systemprozesse mit erhoben werden, ändert die eigenen Programme nicht. Ältere
    /// Punkte mit vollem Kontext gehören weiter zur selben Reihe.
    @MainActor
    func testSystemFlagDoesNotSplitAHistorySeries() {
        XCTAssertTrue(LeakRadar.sameContext("system:true-team:false", "team:false"))
        XCTAssertTrue(LeakRadar.sameContext("system:false-team:false", "team:false"))
        XCTAssertFalse(LeakRadar.sameContext("system:false-team:true", "team:false"))
    }

    @MainActor
    func testSteadyGrowthIsALeak() {
        let radar = LeakRadar(fileURL: temporaryFile())
        let start = Date().addingTimeInterval(-30 * 60)
        for minute in 0...30 {
            let bytes = UInt64(200 + 2 * minute) * 1024 * 1024
            radar.record([group(bytes: bytes)], context: "team:false", at: start.addingTimeInterval(Double(minute) * 60))
        }
        XCTAssertNotNil(radar.verdict(for: group(bytes: 260 * 1024 * 1024)))
    }

    /// Eine einzelne Stufe passt gut auf eine Gerade, ist aber kein Leck.
    @MainActor
    func testSingleStepIsNotALeak() {
        let radar = LeakRadar(fileURL: temporaryFile())
        let start = Date().addingTimeInterval(-30 * 60)
        for minute in 0...30 {
            let bytes = UInt64(minute < 15 ? 200 : 400) * 1024 * 1024
            radar.record([group(bytes: bytes)], context: "team:false", at: start.addingTimeInterval(Double(minute) * 60))
        }
        XCTAssertNil(radar.verdict(for: group(bytes: 400 * 1024 * 1024)))
    }

    private func temporaryFile() -> URL {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("headroom-leak-radar-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }

    @MainActor
    private func group(bytes: UInt64) -> AppGroup {
        let entry = ProcessEntry(
            identity: ProcessIdentity(pid: 99_998, startedAtMicroseconds: 1),
            name: "Sample",
            path: "/tmp/sample",
            footprint: bytes,
            cpuPercent: 0,
            uid: getuid(),
            ppid: 1,
            killable: true
        )
        return AppGroup(
            id: "sample",
            name: "Sample",
            bundleURL: nil,
            processes: [entry],
            icon: nil
        )
    }
}

final class ProcessSafetyTests: XCTestCase {
    func testCurrentIdentityMatchesKernelSnapshot() {
        let pid = getpid()
        var record = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        XCTAssertEqual(sysctl(&mib, 4, &record, &size, nil, 0), 0)
        XCTAssertTrue(ProcessIdentity(record: record).isCurrent(expectedUID: getuid()))
    }

    @MainActor
    func testStaleIdentityCannotTerminateReusedPID() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        defer {
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }

        let stale = ProcessIdentity(
            pid: child.processIdentifier,
            startedAtMicroseconds: 0
        )
        let entry = ProcessEntry(
            identity: stale,
            name: "sleep",
            path: "/bin/sleep",
            footprint: 1,
            cpuPercent: 0,
            uid: getuid(),
            ppid: getpid(),
            killable: true
        )

        XCTAssertFalse(ProcessScanner().terminate(entry, style: .forced))
        XCTAssertTrue(child.isRunning)
    }
}

// The existing onboarding fixture supplies a simulated installer and client.
// Give it an explicit supported OS even on pre-27 test hosts.
extension ChargeLimitController {
    convenience init(client: any ChargeLimitClient, installer: ChargeLimitInstallation, defaults: UserDefaults) {
        self.init(client: client, installer: installer, defaults: defaults, supportsActivation: true)
    }
}

@MainActor
private final class LimitClientStub: ChargeLimitClient {
    var installation: ChargeLimitInstaller.Status = .ready
    var cancelInstall = false
    var checks = 0
    var prompts = 0
    var reads = 0
    var writes: [Int?] = []
    var generations: [UInt64] = []
    var state = ChargeLimitHelperState(generation: 0, lifecycle: .idle, targetPercent: nil, battLimit: .init())
    var onApply: ((ChargeLimitHelperReply) async -> ChargeLimitHelperReply)?

    var notifyChange: (@MainActor @Sendable () -> Void)?
    var unreachable = false
    var pendingRestore = false
    var standaloneRestores = 0
    var onRead: (() -> Void)?
    let defaults = UserDefaults(suiteName: "Headroom.LimitTests." + UUID().uuidString)!

    func controller(supported: Bool = true, revalidation: Duration = .seconds(60)) -> ChargeLimitController {
        let installer = ChargeLimitInstallation(checkStatus: { await self.check() },
                                                installOrUpdate: { try await self.install() },
                                                repair: { try await self.install() },
                                                restoreExisting: { await self.restoreStandalone() })
        return ChargeLimitController(client: self, installer: installer, pollInterval: .milliseconds(10),
                                     defaults: defaults, supportsActivation: supported,
                                     revalidationInterval: revalidation) { [weak self] handler in
            self?.notifyChange = handler
            return { [weak self] in self?.notifyChange = nil }
        }
    }

    private func restoreStandalone() { standaloneRestores += 1 }

    private func check() -> ChargeLimitInstaller.Status {
        checks += 1
        return installation
    }

    private func install() throws {
        prompts += 1
        if cancelInstall { throw CancellationError() }
        installation = .ready
        unreachable = false
    }

    func report(_ lifecycle: JournalLifecycleState, target: Int = 60, actual: Int? = nil,
                generation: UInt64 = 1, override: Bool = false) {
        let records = actual.map { [BattLimitRecord(terminated: false, drain: true, isEOC: false,
            noChargeToFull: true, owner: 0, reason: "manualChargeLimit", soc: $0)] } ?? []
        state = .init(generation: generation, lifecycle: lifecycle,
                      targetPercent: lifecycle == .idle ? nil : target,
                      battLimit: .init(records: records), externalOverrideDetected: override)
    }

    func readState() async -> ChargeLimitHelperReply {
        reads += 1
        onRead?()
        if unreachable { return .init(error: .operationFailed) }
        return .init(state: state)
    }

    func applyLimit(percent: Int, generation: UInt64) async -> ChargeLimitHelperReply {
        writes.append(percent)
        generations.append(generation)
        report(.active, target: percent, actual: percent, generation: generation)
        let reply = ChargeLimitHelperReply(state: state)
        return await onApply?(reply) ?? reply
    }

    func disable(generation: UInt64) async -> ChargeLimitHelperReply {
        writes.append(nil)
        generations.append(generation)
        report(pendingRestore ? .restoring : .idle, generation: generation)
        return .init(state: state)
    }
}

final class ChargeLimitControllerTests: XCTestCase {
    func testBatteryDetailsOnlyOnBatteryTabWithHardware() {
        for metric in Metric.allCases {
            XCTAssertFalse(metric.showsBatteryDetails(available: false))
            XCTAssertEqual(metric.showsBatteryDetails(available: true), metric == .battery)
        }
    }

    @MainActor
    func testUnsupportedOSBlocksSetupAndEditsButCanDisable() async {
        let client = LimitClientStub()
        client.installation = .missing
        let limit = client.controller(supported: false)
        limit.setVisible(true)
        await limit.operation?.value
        XCTAssertEqual(limit.statusText, "Requires macOS 27")
        XCTAssertFalse(limit.shouldShowOnboarding)
        XCTAssertFalse(limit.canRestore)
        XCTAssertFalse(limit.canEdit)
        limit.authorizeHelperInOneStep()
        limit.adjustTargetFromAccessibility(77)
        limit.toggle()
        await limit.operation?.value
        XCTAssertEqual(limit.previewPercent, 60)
        XCTAssertTrue(client.writes.isEmpty)
        client.report(.active, target: 80, actual: 80)
        client.installation = .ready
        limit.refresh()
        await limit.operation?.value
        XCTAssertTrue(limit.canRestore)
        limit.adjustTargetFromAccessibility(55)
        limit.toggle()
        await limit.operation?.value
        XCTAssertEqual(client.writes, [nil])
        XCTAssertFalse(limit.isEnabled)
        client.installation = .needsUpdate
        limit.refresh()
        await limit.operation?.value
        limit.authorizeHelperInOneStep()
        XCTAssertTrue(limit.canRestore)
        limit.toggle()
        await limit.operation?.value
        XCTAssertEqual(client.standaloneRestores, 1)
        XCTAssertEqual(client.prompts, 0)
        XCTAssertFalse(limit.canRestore)
    }

    @MainActor
    func testUpdateAndEnableAdoptExistingLimitAndPersistOnlyReadback() async {
        for installation in [ChargeLimitInstaller.Status.needsUpdate, .ready] {
            let client = LimitClientStub()
            client.installation = installation
            client.report(.active, target: 80, actual: 80, generation: 101)
            let limit = client.controller()
            if installation == .needsUpdate {
                limit.refresh()
                await limit.operation?.value
                XCTAssertEqual(limit.statusText, "Helper update required")
                limit.authorizeHelperInOneStep()
            } else {
                // Enable before passive discovery finishes.
                limit.toggle()
            }
            await limit.operation?.value
            XCTAssertEqual(client.reads, 1)
            XCTAssertTrue(client.writes.isEmpty)
            XCTAssertTrue(limit.isEnabled)
            XCTAssertEqual(limit.previewPercent, 80)
            let restarted = client.controller()
            XCTAssertEqual(restarted.targetPercent, 80)
            XCTAssertTrue(restarted.isEnabled)
            restarted.toggle()
            await restarted.operation?.value
            XCTAssertEqual(client.writes, [nil])
            XCTAssertFalse(client.controller().isEnabled)
            XCTAssertEqual(client.controller().targetPercent, 80)
        }
    }

    @MainActor
    func testInitialEnableWithUnregisteredDaemonAdoptsOwnedTargetAfterRepair() async {
        let client = LimitClientStub()
        client.unreachable = true
        client.report(.active, target: 80, actual: 80)
        let limit = client.controller()
        limit.toggle()
        await limit.operation?.value
        XCTAssertEqual(client.prompts, 1)
        XCTAssertEqual(client.reads, 2)
        XCTAssertTrue(client.writes.isEmpty)
        XCTAssertFalse(limit.needsUpdate)
        XCTAssertTrue(limit.isEnabled)
        XCTAssertEqual(limit.previewPercent, 80)
    }

    @MainActor
    func testRepairAfterLostConnectionRequiresNewApplyAction() async {
        let client = LimitClientStub()
        let limit = client.controller()
        client.report(.active, target: 80, actual: 80)
        limit.refresh()
        await limit.operation?.value
        client.unreachable = true
        limit.adjustTargetFromAccessibility(70)
        await limit.operation?.value
        XCTAssertEqual(limit.statusText, "Helper update required")
        XCTAssertEqual(client.prompts, 0)
        XCTAssertTrue(client.writes.isEmpty)
        limit.authorizeHelperInOneStep()
        await limit.operation?.value
        XCTAssertEqual(client.prompts, 1)
        XCTAssertTrue(client.writes.isEmpty)
        XCTAssertTrue(limit.hasPendingEdit)
        XCTAssertEqual(limit.previewPercent, 70)
        XCTAssertEqual(client.controller().targetPercent, 80)
        limit.applyEdit()
        await limit.operation?.value
        XCTAssertEqual(client.writes, [70])
        XCTAssertFalse(limit.hasPendingEdit)
    }

    @MainActor
    func testRestoreRemainsAvailableOnNeedsUpdateWithoutDefaultsCache() async {
        let client = LimitClientStub()
        client.installation = .needsUpdate
        let limit = client.controller(supported: true)
        limit.setVisible(true)
        await limit.operation?.value
        XCTAssertTrue(limit.needsUpdate)
        XCTAssertTrue(limit.canRestore)
        limit.restore()
        await limit.operation?.value
        XCTAssertEqual(client.standaloneRestores, 1)
        XCTAssertFalse(limit.needsUpdate)
        XCTAssertEqual(limit.status, .off)
    }

    @MainActor
    func testExternalDivergenceReReadsAndReleasesWritingLock() async {
        let client = LimitClientStub()
        let limit = client.controller(supported: true)
        client.report(.active, target: 60, actual: 60)
        limit.setVisible(true)
        await limit.operation?.value
        let readsBefore = client.reads

        client.onApply = { [weak client] _ in
            client?.report(.active, target: 60, actual: 75, override: true)
            return .init(error: .externalDivergence)
        }
        limit.beginDrag()
        limit.updatePreview(70)
        limit.endDrag()
        limit.applyEdit()
        await limit.operation?.value

        XCTAssertGreaterThan(client.reads, readsBefore)
        XCTAssertNotNil(client.notifyChange)
        // `writing` was released cleanly, so `hasPendingEdit` is true and a subsequent edit succeeds.
        XCTAssertTrue(limit.hasPendingEdit)
        client.onApply = nil
        limit.beginDrag()
        limit.updatePreview(75)
        limit.endDrag()
        await limit.operation?.value
        XCTAssertEqual(client.writes, [70, 75])
        XCTAssertFalse(limit.hasPendingEdit)
    }

    @MainActor
    func testRestorationCannotBeCancelledBySliderOrAccessibility() async {
        let client = LimitClientStub()
        let limit = client.controller()
        limit.toggle()
        await limit.operation?.value
        client.pendingRestore = true
        limit.beginDrag()
        limit.toggle()
        XCTAssertTrue(limit.isRestoring)
        limit.adjustTargetFromAccessibility(71)
        limit.endDrag()
        await limit.operation?.value
        XCTAssertTrue(limit.isRestoring)
        XCTAssertFalse(limit.desiredEnabled)
        XCTAssertTrue(limit.isEnabled)
        limit.beginDrag()
        limit.updatePreview(77)
        limit.endDrag()
        limit.adjustTargetFromAccessibility(75)
        limit.toggle()
        await limit.operation?.value
        XCTAssertEqual(limit.previewPercent, 60)
        XCTAssertEqual(client.writes, [60, nil])
        client.report(.idle, generation: client.state.generation)
        limit.refresh()
        await limit.operation?.value
        XCTAssertFalse(limit.isRestoring)
        XCTAssertFalse(limit.isEnabled)
    }

    @MainActor
    func testVisibleChangesAndFallbackRevalidateOnlyActiveLimit() async {
        let client = LimitClientStub()
        let limit = client.controller()
        client.report(.active, actual: 60)
        limit.setVisible(true)
        await limit.operation?.value
        client.report(.active, actual: 75, override: true)
        XCTAssertNotNil(client.notifyChange)
        client.notifyChange?()
        await limit.operation?.value
        XCTAssertEqual(limit.statusText, "macOS override")
        client.report(.active, actual: 60)
        limit.updateBattery(.init(available: true, charge: 60, onAC: true))
        await limit.operation?.value
        XCTAssertEqual(limit.statusText, "Holding at 60 %")
        let delayed = client.notifyChange
        limit.setVisible(false)
        XCTAssertNil(client.notifyChange)
        delayed?()
        limit.updateBattery(.init(available: true, charge: 60, onAC: false))
        await limit.operation?.value
        XCTAssertEqual(client.reads, 3)

        let fallback = client.controller(revalidation: .zero)
        let reread = expectation(description: "visible fallback")
        client.onRead = { [weak client] in
            if client?.reads == 5 {
                client?.report(.idle)
                reread.fulfill()
            }
        }
        fallback.setVisible(true)
        await fulfillment(of: [reread], timeout: 2)
        await fallback.operation?.value
        XCTAssertEqual(fallback.status, .off)
        XCTAssertNil(client.notifyChange)
        fallback.updateBattery(.init(available: true, charge: 60, onAC: true))
        await fallback.operation?.value
        XCTAssertEqual(client.reads, 5)
        XCTAssertTrue(client.writes.isEmpty)
    }

    @MainActor
    func testPassiveOpenAndCancelledEnable() async {
        let client = LimitClientStub()
        client.installation = .missing
        let limit = client.controller()
        XCTAssertFalse(limit.isEnabled)
        XCTAssertEqual(limit.targetPercent, 60)
        XCTAssertEqual(limit.previewPercent, 60)
        XCTAssertEqual(client.checks, 0)
        limit.setVisible(true)
        await limit.operation?.value
        XCTAssertEqual(client.checks, 1)
        XCTAssertEqual(limit.status, .off)
        XCTAssertEqual(client.reads, 0)
        XCTAssertEqual(client.prompts, 0)

        limit.beginDrag()
        limit.updatePreview(35)
        limit.endDrag()
        XCTAssertEqual(limit.targetPercent, 50)
        XCTAssertTrue(client.writes.isEmpty)
        XCTAssertEqual(client.prompts, 0)
        client.cancelInstall = true
        limit.toggle()
        await limit.operation?.value
        XCTAssertFalse(limit.isEnabled)
        XCTAssertFalse(limit.installing)
        XCTAssertEqual(limit.status, .off)
        XCTAssertEqual(client.prompts, 1)
        XCTAssertTrue(client.writes.isEmpty)

        client.installation = .needsUpdate
        client.cancelInstall = false
        limit.refresh()
        await limit.operation?.value
        XCTAssertEqual(client.prompts, 1)
        XCTAssertEqual(client.reads, 0)
        limit.toggle()
        await limit.operation?.value
        XCTAssertEqual(client.prompts, 2)
        XCTAssertTrue(client.writes.isEmpty)
        XCTAssertFalse(limit.isEnabled)
        limit.toggle()
        await limit.operation?.value
        XCTAssertEqual(client.writes, [50])
        XCTAssertTrue(limit.isEnabled)
    }

    @MainActor
    func testDragAndKeyboardSubmitOnlyChangedTargets() async {
        let client = LimitClientStub()
        let limit = client.controller()
        limit.updateBattery(.init(available: true, charge: 70, onAC: true))
        limit.toggle()
        XCTAssertEqual(limit.statusText, "Applying 60 % (macOS ~1 min)…")
        await limit.operation?.value
        XCTAssertEqual(limit.status, .draining(targetPercent: 60))
        limit.beginDrag()
        for value in 61...75 { limit.adjustTargetFromAccessibility(value) }
        XCTAssertEqual(limit.previewPercent, 75)
        XCTAssertEqual(limit.targetPercent, 60)
        XCTAssertEqual(client.writes, [60])
        limit.endDrag()
        await limit.operation?.value
        XCTAssertEqual(limit.status, .charging(targetPercent: 75))
        limit.beginDrag()
        limit.updatePreview(74)
        limit.updatePreview(75)
        limit.endDrag()
        await limit.operation?.value
        XCTAssertEqual(client.writes, [60, 75])

        client.installation = .needsUpdate
        limit.adjustTargetFromAccessibility(81)
        await limit.operation?.value
        XCTAssertEqual(client.prompts, 0)
        XCTAssertTrue(limit.needsUpdate)
        limit.authorizeHelperInOneStep()
        await limit.operation?.value
        XCTAssertEqual(client.prompts, 1)
        XCTAssertEqual(client.writes, [60, 75])
        XCTAssertTrue(limit.hasPendingEdit)
        limit.applyEdit()
        await limit.operation?.value
        XCTAssertEqual(limit.previewPercent, 80)
        limit.toggle()
        await limit.operation?.value
        XCTAssertEqual(client.writes, [60, 75, 80, nil])
        XCTAssertTrue(zip(client.generations, client.generations.dropFirst()).allSatisfy(<))
        XCTAssertEqual(limit.status, .off)
        XCTAssertFalse(limit.isEnabled)
    }

    @MainActor
    func testStatusAndHeaderRespectVerifiedLimitsOnly() async {
        let client = LimitClientStub()
        let limit = client.controller()
        _ = NSApplication.shared
        let line = NSHostingView(rootView: EnergyPanel.chargeLimitStatusLine(for: limit).frame(width: 348))
        func checkLine(_ text: String, lineNumber: UInt = #line) {
            XCTAssertEqual(limit.statusText, text, line: lineNumber)
            line.rootView = EnergyPanel.chargeLimitStatusLine(for: limit).frame(width: 348)
            line.layoutSubtreeIfNeeded()
            XCTAssertEqual(line.fittingSize, NSSize(width: 348, height: 16), line: lineNumber)
        }
        var battery = BatterySampler.Reading(available: true, charge: 70, isCharging: true,
                                              onAC: true, minutesRemaining: 65, amperage: -200)
        limit.updateBattery(battery)
        checkLine("Off")
        XCTAssertEqual(limit.batterySubtitle(for: battery), "Battery assisting")
        client.report(.active, actual: 60)
        limit.refresh()
        await limit.operation?.value
        checkLine("Draining to 60 %")
        XCTAssertEqual(limit.batterySubtitle(for: battery), limit.statusText)
        XCTAssertEqual(battery.state, "Battery assisting")
        battery.amperage = 200
        for (charge, text) in [(55.0, "Charging to 60 %"), (60.0, "Holding at 60 %")] {
            battery.charge = charge
            limit.updateBattery(battery)
            checkLine(text)
            XCTAssertEqual(limit.batterySubtitle(for: battery), text)
            XCTAssertEqual(battery.minutesRemaining, 65)
        }
        battery.onAC = false
        battery.isCharging = false
        limit.updateBattery(battery)
        checkLine("On battery")
        XCTAssertEqual(limit.batterySubtitle(for: battery), "Discharging · 1:05 h")

        battery.onAC = true
        battery.isCharging = true
        limit.updateBattery(battery)
        for (lifecycle, text) in [(JournalLifecycleState.applying, "Applying 60 % (macOS ~1 min)…"), (.active, "Unverified"),
                                  (.active, "macOS override"), (.restoreFailed, "Restore failed"), (.idle, "Off")] {
            client.report(lifecycle, override: text == "macOS override")
            limit.refresh()
            await limit.operation?.value
            checkLine(text)
            XCTAssertEqual(limit.isEnabled, lifecycle != .idle)
            XCTAssertEqual(limit.batterySubtitle(for: battery), "Charging · 1:05 h")
            var deficit = battery
            deficit.amperage = -200
            XCTAssertEqual(limit.batterySubtitle(for: deficit), "Battery assisting")
        }
    }

    @MainActor
    func testOlderRepliesCannotUndoDisable() async throws {
        let client = LimitClientStub()
        let limit = client.controller()
        var resume: CheckedContinuation<Void, Never>?
        client.onApply = { reply in
            await withCheckedContinuation { resume = $0 }
            return reply
        }
        limit.toggle()
        let pending = limit.operation
        for _ in 0..<100 where resume == nil { try await Task.sleep(for: .milliseconds(1)) }
        let continuation = try XCTUnwrap(resume)
        limit.toggle()
        await limit.operation?.value
        continuation.resume()
        await pending?.value
        XCTAssertEqual(limit.status, .off)
        client.report(.active, actual: 60, generation: try XCTUnwrap(client.generations.first))
        limit.refresh()
        await limit.operation?.value
        XCTAssertEqual(limit.status, .off)
        XCTAssertFalse(limit.isEnabled)
    }

    @MainActor
    func testPendingPollStopsOnConfirmationOrHide() async throws {
        let client = LimitClientStub()
        let limit = client.controller()
        limit.updateBattery(.init(available: true, charge: 60, onAC: true))
        client.report(.applying)
        limit.setVisible(true)
        await limit.operation?.value
        XCTAssertEqual(limit.statusText, "Applying 60 % (macOS ~1 min)…")
        client.report(.active, actual: 60)
        for _ in 0..<100 where client.reads < 2 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(limit.status, .holding(targetPercent: 60))
        try await Task.sleep(for: .milliseconds(35))
        XCTAssertEqual(client.reads, 2)
        client.report(.restoring, actual: 60)
        limit.refresh()
        await limit.operation?.value
        XCTAssertEqual(limit.statusText, "Restoring…")
        limit.setVisible(false)
        try await Task.sleep(for: .milliseconds(35))
        XCTAssertEqual(client.reads, 3)
        client.report(.idle)
        limit.setVisible(true)
        await limit.operation?.value
        XCTAssertEqual(limit.status, .off)
        XCTAssertEqual(client.prompts, 0)
    }

    func testChargeHealthCurvePeaksInSweetSpotAndDropsAtExtremes() {
        let peak = EnergyPanel.ChargeHealthCurve.healthScore(at: 50)
        XCTAssertEqual(peak, 1.0, accuracy: 0.001)
        XCTAssertGreaterThan(EnergyPanel.ChargeHealthCurve.healthScore(at: 40), 0.94)
        XCTAssertGreaterThan(EnergyPanel.ChargeHealthCurve.healthScore(at: 60), 0.94)
        XCTAssertLessThan(EnergyPanel.ChargeHealthCurve.healthScore(at: 80), 0.60)
        XCTAssertLessThan(EnergyPanel.ChargeHealthCurve.healthScore(at: 100), 0.25)
        XCTAssertLessThan(EnergyPanel.ChargeHealthCurve.healthScore(at: 0), 0.25)
    }
}
