import XCTest
import Darwin
@testable import Headroom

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
