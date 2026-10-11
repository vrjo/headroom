import XCTest
import Darwin
@testable import ChargeLimitShared
@testable import Headroom

final class ChargeLimitPolicyTests: XCTestCase {
    func testOverridesOpenGateWithoutBatteryReading() {
        XCTAssertEqual(
            ChargeLimitPolicy.desiredPause(
                enabled: false, fullChargeOverride: false, percent: nil,
                limit: 80, wasPaused: true
            ),
            false
        )
        XCTAssertEqual(
            ChargeLimitPolicy.desiredPause(
                enabled: true, fullChargeOverride: true, percent: nil,
                limit: 80, wasPaused: true
            ),
            false
        )
    }

    func testMissingReadingDoesNotInventEnabledDecision() {
        XCTAssertNil(
            ChargeLimitPolicy.desiredPause(
                enabled: true, fullChargeOverride: false, percent: nil,
                limit: 80, wasPaused: false
            )
        )
    }

    func testSleepUsesOnlyAProvenGate() {
        XCTAssertFalse(
            ChargeLimitPolicy.desiredPauseDuringSleep(
                enabled: true, fullChargeOverride: false, proven: false, limit: 80
            )
        )
        XCTAssertTrue(
            ChargeLimitPolicy.desiredPauseDuringSleep(
                enabled: true, fullChargeOverride: false, proven: true, limit: 80
            )
        )
        XCTAssertFalse(
            ChargeLimitPolicy.desiredPauseDuringSleep(
                enabled: true, fullChargeOverride: true, proven: true, limit: 80
            )
        )
    }

    /// Bei 100 % gibt es nichts zu überschreiten — das Gatter bleibt im Schlaf offen.
    func testSleepAtFullLimitKeepsCharging() {
        XCTAssertFalse(
            ChargeLimitPolicy.desiredPauseDuringSleep(
                enabled: true, fullChargeOverride: false, proven: true,
                limit: ChargeLimit.maximumLimit
            )
        )
    }

    func testThresholdAndHysteresis() {
        XCTAssertEqual(desired(percent: 80, wasPaused: false), true)
        XCTAssertEqual(desired(percent: 79, wasPaused: true), true)
        XCTAssertEqual(desired(percent: 79, wasPaused: false), false)
        XCTAssertEqual(desired(percent: 78, wasPaused: true), false)
    }

    func testStateClampsUntrustedLimit() {
        let low = ChargeLimitState(dictionary: ["limit": NSNumber(value: -1)])
        let high = ChargeLimitState(dictionary: ["limit": NSNumber(value: 999)])
        XCTAssertEqual(low.limit, ChargeLimit.minimumLimit)
        XCTAssertEqual(high.limit, ChargeLimit.maximumLimit)
    }

    private func desired(percent: Int, wasPaused: Bool) -> Bool? {
        ChargeLimitPolicy.desiredPause(
            enabled: true, fullChargeOverride: false, percent: percent,
            limit: 80, wasPaused: wasPaused
        )
    }
}

final class DisplayLogicTests: XCTestCase {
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
