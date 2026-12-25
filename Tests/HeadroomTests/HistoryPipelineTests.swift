import AppKit
import XCTest
@testable import Headroom

final class HistoryPipelineTests: XCTestCase {
    private typealias Row = ActivityHistory.Row
    private let row = Row(id: "app", name: "Sample", value: 42)

    @MainActor
    func testBackgroundIntervalsAndVisibility() throws {
        let scanner = ProcessScanner()
        let history = ActivityHistory()
        history.minimumSpacing = 0
        let start = Date()
        let pid: pid_t = 200_001
        var record = kinfo_proc()
        record.kp_proc.p_pid = pid
        record.kp_proc.p_comm.0 = 120
        record.kp_eproc.e_ucred.cr_uid = getuid()
        var system = record
        system.kp_proc.p_pid = pid + 1
        system.kp_eproc.e_ucred.cr_uid = 0
        var failed = false
        scanner.readRecords = {
            if failed { throw POSIXError(.EIO) }
            return [record, system][...]
        }
        var now = 10.0
        var work = 1.0
        var gpuReads = 0
        var usageReads = 0
        scanner.uptime = { now }
        scanner.readV6 = { _ in
            usageReads += 1
            var usage = rusage_info_v6()
            usage.ri_phys_footprint = 64 << 20
            usage.ri_user_time = UInt64(work * 10_000_000)
            usage.ri_energy_nj = UInt64(work * 1e9)
            return usage
        }
        scanner.readGPU = {
            gpuReads += 1
            return [.init(registryID: 1, pid: pid, queues: [
                .init(api: "Metal", accumulatedNS: UInt64(work * 1e8), submittedNS: UInt64(now * 1e9))
            ])]
        }
        @discardableResult
        func scan(after seconds: Double, active: Bool = true, pstr: Double? = nil,
                  foreground: Bool = false) -> Date {
            now += seconds
            if active { work += seconds }
            let time = start.addingTimeInterval(now)
            let groups = scanner.scan(includeSystem: false, mergeByTeamID: false,
                                      context: .init(foreground: foreground, recordHistory: true,
                                                     systemTotal: pstr, refresh: { XCTFail("Hidden retry") }))
            XCTAssertEqual(scanner.lastGPUSnapshot.status, .inactive)
            XCTAssertEqual(scanner.lastPowerSnapshot.status, .inactive)
            XCTAssertEqual(scanner.systemStatsRequestCount, 0)
            history.recordScan(at: time, cpuGroups: scanner.lastMeasuredCPUFresh ? groups.filter { $0.cpu >= 0.5 } : nil,
                               gpu: scanner.lastHistoryGPUSnapshot, power: scanner.lastHistoryPowerSnapshot, coreCount: 8)
            if let group = groups.first, group.cpu > 0, scanner.lastMeasuredCPUFresh {
                XCTAssertEqual(history.rows(for: .cpu, at: time)?.first?.value, group.cpu / 8)
            }
            return time
        }
        scan(after: 0)
        XCTAssertFalse(scanner.lastMeasuredCPUFresh)
        XCTAssertEqual(history.count, 0)
        let background = scan(after: 30, pstr: 9)
        XCTAssertTrue(scanner.lastMeasuredCPUFresh)
        XCTAssertTrue(scanner.lastHistoryPowerSnapshot.isFresh)
        XCTAssertTrue(scanner.lastHistoryGPUSnapshot.isFresh)
        XCTAssertNotNil(history.rows(for: .cpu, at: background)?.first)
        let allocation = try XCTUnwrap(history.snapshot(for: .energy, at: background))
        XCTAssertEqual(allocation.powerMode, .estimatedSystemAllocation)
        XCTAssertEqual(allocation.intervalSeconds, 30)
        XCTAssertEqual(try XCTUnwrap(allocation.rows.first?.value), 1.1, accuracy: 1e-8)
        XCTAssertEqual(history.rows(for: .gpu, at: background)?.first?.value, 100)

        scan(after: 0.25)
        XCTAssertFalse(scanner.lastMeasuredCPUFresh)
        XCTAssertEqual(scanner.lastHistoryGPUSnapshot.status, .inactive)
        XCTAssertEqual(scanner.lastHistoryPowerSnapshot.status, .inactive)
        XCTAssertEqual(history.count, 1)
        let foreground = scan(after: 2.75, foreground: true)
        XCTAssertEqual(history.rows(for: .gpu, at: foreground), history.rows(for: .gpu, at: background))
        XCTAssertEqual(history.snapshot(for: .gpu, at: foreground)?.intervalSeconds, 3)
        let raw = try XCTUnwrap(history.snapshot(for: .energy, at: foreground))
        XCTAssertEqual(raw.powerMode, .measuredCPUOnly)
        XCTAssertEqual(raw.rows.first?.value, 1)

        let idle = scan(after: 30, active: false, pstr: .nan)
        for metric in [Metric.cpu, .gpu, .energy] {
            XCTAssertEqual(history.rows(for: metric, at: idle), [])
        }
        XCTAssertEqual(history.snapshot(for: .energy, at: idle)?.powerMode, .measuredCPUOnly)
        XCTAssertEqual(gpuReads, 5)
        XCTAssertEqual(usageReads, 5)

        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        scan(after: 3)
        XCTAssertEqual(history.count, 3)
        failed = true
        scan(after: 3)
        XCTAssertNotNil(scanner.lastScanError)
        failed = false
        scan(after: 3)
        XCTAssertEqual(history.count, 3)
        scan(after: 30)
        XCTAssertEqual(history.count, 4)
    }

    @MainActor
    func testOpeningPowerDoesNotPublishLongCachedHistoryIntervals() throws {
        let scanner = ProcessScanner()
        var record = kinfo_proc()
        record.kp_proc.p_pid = 200_001
        record.kp_proc.p_comm.0 = 120
        record.kp_eproc.e_ucred.cr_uid = getuid()
        scanner.readRecords = { [record][...] }
        var now = 10.0
        scanner.uptime = { now }
        scanner.readV6 = { _ in
            var usage = rusage_info_v6()
            usage.ri_energy_nj = UInt64(now * 1e9)
            return usage
        }
        scanner.readGPU = {
            [.init(registryID: 1, pid: record.kp_proc.p_pid, queues: [
                .init(api: "Metal", accumulatedNS: UInt64(now * 1e8), submittedNS: UInt64(now * 1e9))
            ])]
        }
        func scan(at time: Double, visible: Bool) {
            now = time
            _ = scanner.scan(includeSystem: false, mergeByTeamID: false,
                             context: .init(foreground: visible, showPower: visible, recordHistory: true))
        }
        scan(at: 10, visible: false)
        scan(at: 40, visible: false)
        XCTAssertEqual(scanner.lastHistoryPowerSnapshot.measuredIntervalSeconds, 30)
        XCTAssertEqual(scanner.lastHistoryGPUSnapshot.intervalSeconds, 30)
        scan(at: 40.1, visible: true)
        XCTAssertEqual(scanner.lastPowerSnapshot.status, .measuring)
        XCTAssertEqual(scanner.lastGPUSnapshot.status, .measuring)
        XCTAssertFalse(scanner.lastHistoryPowerSnapshot.isFresh)
        XCTAssertFalse(scanner.lastHistoryGPUSnapshot.isFresh)

        scan(at: 43, visible: true)
        XCTAssertTrue(scanner.lastPowerSnapshot.isFresh)
        XCTAssertTrue(scanner.lastGPUSnapshot.isFresh)
        XCTAssertEqual(scanner.lastPowerSnapshot.measuredIntervalSeconds, 3)
        XCTAssertEqual(scanner.lastGPUSnapshot.intervalSeconds, 3)
        scan(at: 43.1, visible: false)
        XCTAssertEqual(scanner.lastPowerSnapshot.status, .inactive)
        XCTAssertEqual(scanner.lastGPUSnapshot.status, .inactive)
        scan(at: 43.2, visible: true)
        XCTAssertEqual(scanner.lastPowerSnapshot.status, .ready)
        XCTAssertEqual(scanner.lastGPUSnapshot.status, .ready)
        XCTAssertEqual(try XCTUnwrap(scanner.lastPowerSnapshot.rows.first?.watts), 1)
        XCTAssertFalse(scanner.lastPowerSnapshot.isFresh)
        XCTAssertFalse(scanner.lastGPUSnapshot.isFresh)
        XCTAssertEqual(scanner.lastHistoryPowerSnapshot.status, .inactive)
        XCTAssertEqual(scanner.lastHistoryGPUSnapshot.status, .inactive)
    }

    @MainActor
    func testWakeBeforeFirstForegroundScanInvalidatesBackgroundBaselines() {
        let scanner = ProcessScanner()
        var record = kinfo_proc()
        record.kp_proc.p_pid = 200_001
        record.kp_proc.p_comm.0 = 120
        record.kp_eproc.e_ucred.cr_uid = getuid()
        scanner.processRecords = { [record][...] }
        var now = 10.0
        scanner.uptime = { now }
        scanner.readV6 = { _ in
            var usage = rusage_info_v6()
            usage.ri_energy_nj = UInt64(now * 1e9)
            return usage
        }
        scanner.readGPU = {
            [.init(registryID: 1, pid: record.kp_proc.p_pid, queues: [
                .init(api: "Metal", accumulatedNS: 1, submittedNS: 1)
            ])]
        }
        func scan() {
            _ = scanner.scan(includeSystem: false, mergeByTeamID: false, context: .init(recordHistory: true))
        }
        scan()
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        now += 1
        scan()
        XCTAssertFalse(scanner.lastMeasuredCPUFresh)
        XCTAssertFalse(scanner.lastHistoryGPUSnapshot.isFresh)
        XCTAssertFalse(scanner.lastHistoryPowerSnapshot.isFresh)
        now += 30
        scan()
        XCTAssertTrue(scanner.lastMeasuredCPUFresh)
        XCTAssertTrue(scanner.lastHistoryGPUSnapshot.isFresh)
        XCTAssertTrue(scanner.lastHistoryPowerSnapshot.isFresh)
    }

    func testNearestMetricSpacingBreaksAndRollback() throws {
        let history = ActivityHistory()
        let start = Date()
        func t(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        history.recordBreak(at: t(0))
        history.recordScan(at: t(1), cpu: [row, .init(id: "bad", name: "", value: .nan),
                                            .init(id: "bad", name: "", value: -1)])
        history.recordScan(at: t(2), cpu: [], gpu: ([], 0))
        history.recordScan(at: t(3), gpu: ([row], 3))
        history.recordScan(at: t(4), power: ([], nil, .measuredCPUOnly))
        history.recordScan(at: t(11), cpu: [])
        XCTAssertNil(history.snapshot(for: .cpu, at: t(-1)))
        XCTAssertNil(history.rows(for: .cpu, at: t(2)))
        XCTAssertNil(history.rows(for: .gpu, at: t(2)))
        let tie = try XCTUnwrap(history.snapshot(for: .cpu, at: t(6)))
        XCTAssertEqual(tie.requestedTime, t(6))
        XCTAssertEqual(tie.observedTime, t(1))
        XCTAssertEqual(tie.distance, 5)
        XCTAssertEqual(tie.rows, [row])
        XCTAssertEqual(history.snapshot(for: .gpu, at: t(4))?.observedTime, t(3))
        XCTAssertEqual(history.snapshot(for: .energy, at: t(39))?.rows, [])
        XCTAssertNil(history.snapshot(for: .energy, at: t(39.1)))
        XCTAssertNil(history.snapshot(for: .cpu, at: t(6), maxDistance: 4))
        XCTAssertTrue(history.inspectionSnapshot(for: .cpu, at: nil).allowsQuit)
        XCTAssertFalse(history.inspectionSnapshot(for: .cpu, at: t(60)).allowsQuit)
        history.recordBreak(at: t(12))
        XCTAssertNil(history.snapshot(for: .cpu, at: t(13)))
        history.recordScan(at: t(13), gpu: ([], 3))
        XCTAssertNil(history.snapshot(for: .gpu, at: t(11)))
        history.recordBreak(at: t(14))
        history.recordScan(at: t(15), cpu: [])
        history.recordScan(at: t(10), cpu: [row])
        XCTAssertNil(history.rows(for: .cpu, at: t(15)))
        XCTAssertNil(history.rows(for: .gpu, at: t(13)))
        XCTAssertNil(history.snapshot(for: .gpu, at: t(11)))
        XCTAssertEqual(history.snapshot(for: .cpu, at: t(15))?.observedTime, t(10))
    }

    func testAllSpansAtForegroundBackgroundAndMixedCadences() {
        let end = Date()
        for span in HistorySpan.allCases {
            for cadence in [3, 30, 0] {
                let history = ActivityHistory()
                history.window = span.seconds + 60
                history.minimumSpacing = min(span.pointInterval, 29)
                let start = end.addingTimeInterval(-span.seconds)
                var elapsed = 0
                while elapsed <= Int(span.seconds) {
                    let step = cadence > 0 ? cadence : (elapsed % 120 < 60 ? 3 : 30)
                    let time = start.addingTimeInterval(Double(elapsed))
                    history.recordScan(at: time, cpu: [row], gpu: ([], Double(step)),
                                       power: ([], Double(step), .measuredCPUOnly))
                    elapsed += step
                }
                for metric in [Metric.cpu, .gpu, .energy] {
                    XCTAssertNotNil(history.rows(for: metric, at: start))
                    XCTAssertNotNil(history.snapshot(for: metric, at: end))
                }
                if span == .min240 {
                    XCTAssertGreaterThan(history.count, 450)
                    history.window = 3660
                    XCTAssertNil(history.snapshot(for: .cpu, at: start))
                    history.window = span.seconds + 60
                    XCTAssertNil(history.snapshot(for: .cpu, at: start))
                }
            }
        }
    }

    func testActivityPersistenceLaunchBoundaryAndQuarantine() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("activity.json")
        let history = ActivityHistory(fileURL: url)
        let now = Date()
        let old = now.addingTimeInterval(-12_000)
        let recent = now.addingTimeInterval(-10)
        let future = now.addingTimeInterval(60)
        history.window = 14_460
        history.recordScan(at: old, cpu: [row])
        history.recordBreak(at: recent.addingTimeInterval(-2))
        history.recordScan(at: recent, gpu: ([], 30), power: ([row], 30, .estimatedSystemAllocation))
        history.save()
        history.recordScan(at: future, cpu: [])
        history.save(synchronously: true)

        let restored = ActivityHistory(fileURL: url)
        restored.load()
        restored.window = 14_460
        XCTAssertEqual(restored.rows(for: .cpu, at: old), [row])
        XCTAssertEqual(restored.snapshot(for: .energy, at: recent), history.snapshot(for: .energy, at: recent))
        XCTAssertEqual(restored.rows(for: .gpu, at: recent), [])
        XCTAssertNil(restored.snapshot(for: .gpu, at: recent.addingTimeInterval(-3)))
        XCTAssertNil(restored.snapshot(for: .gpu, at: Date()))
        XCTAssertNil(restored.rows(for: .cpu, at: future))
        restored.recordScan(at: Date(), cpu: [row])
        XCTAssertNil(restored.snapshot(for: .cpu, at: now))
        restored.handleClockRollback(to: recent)
        XCTAssertNil(restored.snapshot(for: .cpu, at: now))
        restored.save(synchronously: true)
        let data = try Data(contentsOf: url)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["schemaVersion"] as? Int, 1)
        object["schemaVersion"] = 2
        let newer = try JSONSerialization.data(withJSONObject: object)
        try newer.write(to: url)
        restored.load()
        restored.save(synchronously: true)
        XCTAssertEqual(try Data(contentsOf: url), newer)
        let incompatible = Data(#"{"schemaVersion":2,"segments":[]}"#.utf8)
        try incompatible.write(to: url)
        restored.load()
        restored.save(synchronously: true)
        XCTAssertEqual(try Data(contentsOf: url), incompatible)
        let invalid = Data("invalid".utf8)
        try invalid.write(to: url)
        restored.load()
        XCTAssertEqual(try Data(contentsOf: url.appendingPathExtension("corrupt")), invalid)
        restored.save(synchronously: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        // A directory in place of a file is an I/O failure, distinct from corrupt JSON.
        let unreadable = directory.appendingPathComponent("unreadable")
        try FileManager.default.createDirectory(at: unreadable, withIntermediateDirectories: false)
        let blocked = ActivityHistory(fileURL: unreadable)
        blocked.load()
        try FileManager.default.removeItem(at: unreadable)
        blocked.save(synchronously: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: unreadable.path))
    }
}

extension HistoryPipelineTests {
    private func group(userBytes: UInt64 = 64 << 20, root: Bool = false) -> AppGroup {
        func entry(pid: pid_t, bytes: UInt64, own: Bool) -> ProcessEntry {
            .init(identity: .init(pid: pid, startedAtMicroseconds: 1), name: "Helper", path: "",
                  footprint: bytes, cpuPercent: 0, uid: own ? getuid() : 0, ppid: 1, killable: own)
        }
        var members = [entry(pid: 200_001, bytes: userBytes, own: true)]
        if root { members.append(entry(pid: 200_002, bytes: 512 << 20, own: false)) }
        return AppGroup(id: "mixed", name: "Sample", processes: members)
    }

    func testPressureAndLeakRadarQuarantineCorruptFilesBeforeTrimming() throws {
        let manager = FileManager.default
        let dir = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: dir) }
        let pressure = dir.appendingPathComponent("pressure.json")
        let history = dir.appendingPathComponent("history.json")
        let corrupt = Data("{broken".utf8)
        for file in [pressure, history] { try corrupt.write(to: file) }

        var file = HistoryFile(pressure)
        XCTAssertNil(file.load([ChartHistoryPoint].self))
        let radar = LeakRadar(fileURL: history)
        radar.retention = 900
        file.save([MemorySample]())
        radar.record([group()], context: "test")
        radar.flush()
        for url in [pressure, history] {
            XCTAssertEqual(try Data(contentsOf: url.appendingPathExtension("corrupt")), corrupt)
            XCTAssertNotEqual(try Data(contentsOf: url), corrupt)
        }
        XCTAssertEqual(try HistoryFile.read([ChartHistoryPoint].self, from: pressure)?.count, 0)
        XCTAssertEqual(LeakRadar(fileURL: history).history(for: group()).count, 1)
    }

    func testPressureAndLeakRadarReadErrorsBlockEveryLaterSave() throws {
        let manager = FileManager.default
        let dir = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: dir) }
        let pressure = dir.appendingPathComponent("pressure.json")
        let history = dir.appendingPathComponent("history.json")
        // Reading a directory fails even under elevated test runners. Make the
        // paths writable after loading so a missing guard would overwrite them.
        for url in [pressure, history] { try manager.createDirectory(at: url, withIntermediateDirectories: true) }
        var file = HistoryFile(pressure)
        XCTAssertNil(file.load([ChartHistoryPoint].self))
        let radar = LeakRadar(fileURL: history)
        let original = Data("unread original".utf8)
        for url in [pressure, history] {
            try manager.removeItem(at: url)
            try original.write(to: url)
        }
        for span in HistorySpan.allCases {
            radar.retention = span.seconds
            file.save([MemorySample]())
        }
        radar.record([group()], context: "test")
        for _ in 0..<2 {
            file.save([MemorySample]())
            radar.flush()
        }
        for url in [pressure, history] { XCTAssertEqual(try Data(contentsOf: url), original) }
    }

    func testTimelineBreakResetsComparisonsAndSpacing() throws {
        let recorder = TimelineRecorder()
        let now = Date()
        recorder.record([group()], context: "same", at: now)
        let boundary = now.addingTimeInterval(1)
        recorder.recordBreak(at: boundary)
        XCTAssertNil(recorder.state(at: boundary, liveIDs: [], liveContext: "same"))
        let later = now.addingTimeInterval(2)
        recorder.record([group(userBytes: 512 << 20)], context: "same", at: later)
        let state = try XCTUnwrap(recorder.state(at: later, liveIDs: [], liveContext: "same"))
        XCTAssertEqual(state.time, later)
        XCTAssertEqual(state.rows.first?.delta, 0)
        XCTAssertTrue(recorder.events.isEmpty)
        recorder.recordBreak(at: boundary)
        XCTAssertNil(recorder.state(at: later, liveIDs: [], liveContext: "same"))
    }

    @MainActor
    private func isolatedModel() throws -> MonitorModel {
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] else {
            throw XCTSkip("MonitorModel requires an isolated home.")
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        guard support.resolvingSymlinksInPath().path.hasPrefix(URL(fileURLWithPath: home).resolvingSymlinksInPath().path + "/")
        else { throw XCTSkip("MonitorModel requires an isolated home.") }
        _ = NSApplication.shared
        return MonitorModel.shared
    }

    @MainActor
    func testClosedModelRecordsAtScanCompletionAndPreservesGroupsOnError() throws {
        let model = try isolatedModel()
        let scanner = ProcessScanner()
        let original = model.showEverything
        let start = Date()
        defer {
            model.releaseTimeline()
            model.handleClockRollback(to: start)
            model.showEverything = original
            model.refreshProcesses()
        }
        model.showEverything = false
        XCTAssertFalse(model.isMainSurfaceVisible)
        var record = kinfo_proc()
        let pid: pid_t = 200_001
        record.kp_proc.p_pid = pid
        record.kp_proc.p_comm.0 = 120
        record.kp_eproc.e_ucred.cr_uid = getuid()
        scanner.readRecords = { [record][...] }
        var now = 10.0
        scanner.uptime = { now }
        scanner.readV6 = { _ in
            var usage = rusage_info_v6()
            usage.ri_phys_footprint = 64 << 20
            usage.ri_user_time = UInt64(now * 10_000_000)
            usage.ri_energy_nj = UInt64(now * 1e9)
            return usage
        }
        scanner.readGPU = {
            [.init(registryID: 1, pid: pid, queues: [
                .init(api: "Metal", accumulatedNS: UInt64(now * 1e8), submittedNS: UInt64(now * 1e9))
            ])]
        }
        model.activityHistory.recordBreak(at: start)
        let count = model.activityHistory.count
        model.refreshProcesses(using: scanner)
        XCTAssertEqual(model.activityHistory.count, count)
        now += 30
        let before = Date()
        model.refreshProcesses(using: scanner)
        let after = Date()
        let app = try XCTUnwrap(model.groups.first)
        XCTAssertEqual(model.activityHistory.count, count + 1)
        XCTAssertEqual(model.gpuActivity.status, .inactive)
        XCTAssertEqual(model.processPower.status, .inactive)
        XCTAssertEqual(scanner.systemStatsRequestCount, 0)
        model.inspect(.historical(after, after))
        for metric in [Metric.cpu, .gpu, .energy] {
            guard case .historical(after, let snapshot) = model.activityInspectionSnapshot(for: metric) else {
                return XCTFail("Missing history for \(metric)")
            }
            XCTAssertTrue((before...after).contains(snapshot.observedTime))
            if metric == .cpu { XCTAssertEqual(snapshot.rows.first?.value, model.cpuShare(app)) }
            if metric == .gpu { XCTAssertEqual(snapshot.rows.first?.value, 100) }
            if metric == .energy { XCTAssertEqual(snapshot.intervalSeconds, 30) }
        }
        scanner.readRecords = { throw POSIXError(.EIO) }
        model.refreshProcesses(using: scanner)
        XCTAssertEqual(model.groups.first?.id, app.id)
        XCTAssertEqual(model.activityHistory.count, count + 1)
        XCTAssertNil(model.activityHistory.snapshot(for: .cpu, at: Date()))
        scanner.readRecords = { [record][...] }
        now += 30
        model.refreshProcesses(using: scanner)
        XCTAssertEqual(model.activityHistory.count, count + 1)
        now += 30
        model.refreshProcesses(using: scanner)
        XCTAssertEqual(model.activityHistory.count, count + 2)
    }

    @MainActor
    func testCachedSystemCPUNotRerecordedAcrossBackgroundScans() throws {
        let scanner = ProcessScanner()
        var now = 100.0
        scanner.uptime = { now }
        var userRecord = kinfo_proc()
        userRecord.kp_proc.p_pid = 210_001
        userRecord.kp_proc.p_comm.0 = 117 // "u"
        userRecord.kp_eproc.e_ucred.cr_uid = getuid()
        var rootRecord = kinfo_proc()
        rootRecord.kp_proc.p_pid = 210_002
        rootRecord.kp_proc.p_comm.0 = 114 // "r"
        rootRecord.kp_eproc.e_ucred.cr_uid = 0
        scanner.readRecords = { [userRecord, rootRecord][...] }
        scanner.readGPU = { [] }
        scanner.readV6 = { _ in
            var usage = rusage_info_v6()
            usage.ri_phys_footprint = 32 << 20
            usage.ri_user_time = UInt64(now * 20_000_000)
            usage.ri_energy_nj = UInt64(now * 1e9)
            return usage
        }
        let rootEntry = ProcessEntry(
            identity: ProcessIdentity(record: rootRecord),
            name: "r", path: "", footprint: 0, cpuPercent: 0, uid: 0, ppid: 0, killable: false, executableName: "r"
        )
        scanner.seedSystemStatsForTesting([210_002: (memory: 64 << 20, cpu: 85.0)],
                                          executions: [ProcessExecution(rootEntry)])
        let ctx = ProcessScanner.ScanContext(foreground: false, recordHistory: true)
        // Scan 1: consumes freshly seeded system stats; user CPU is baseline-only.
        let scan1 = scanner.scan(includeSystem: true, mergeByTeamID: false, systemStatsMaxAge: 300, context: ctx)
        XCTAssertFalse(scanner.lastMeasuredCPUFresh)
        XCTAssertTrue(scanner.lastMeasuredSystemCPUFresh)
        let fresh1 = try XCTUnwrap(ProcessScanner.freshCPUGroups(
            from: scan1, userFresh: scanner.lastMeasuredCPUFresh, systemFresh: scanner.lastMeasuredSystemCPUFresh
        ))
        XCTAssertEqual(fresh1.map(\.name), ["r"])

        // Scan 2 (30 s later): user CPU is fresh, cached system stats are unchanged -> must NOT be re-recorded.
        now += 30
        let scan2 = scanner.scan(includeSystem: true, mergeByTeamID: false, systemStatsMaxAge: 300, context: ctx)
        XCTAssertTrue(scanner.lastMeasuredCPUFresh)
        XCTAssertFalse(scanner.lastMeasuredSystemCPUFresh)
        let fresh2 = try XCTUnwrap(ProcessScanner.freshCPUGroups(
            from: scan2, userFresh: scanner.lastMeasuredCPUFresh, systemFresh: scanner.lastMeasuredSystemCPUFresh
        ))
        XCTAssertEqual(fresh2.map(\.name), ["u"])
        XCTAssertFalse(fresh2.contains { $0.name == "r" })
    }

    @MainActor
    func testRAMMembershipBelowThresholdAndEnumerationFailure() throws {
        let model = try isolatedModel()
        let original = (model.metric, model.showEverything)
        let now = Date()
        defer {
            model.releaseTimeline()
            model.handleClockRollback(to: now)
            model.metric = original.0
            model.showEverything = original.1
            model.refreshProcesses()
        }
        model.showEverything = false
        model.metric = .ram
        let first = now.addingTimeInterval(40)
        let cpu = first.addingTimeInterval(40)
        let closed = cpu.addingTimeInterval(40)
        // The settings change above may have recorded the host's actual apps.
        // Start a new segment after a known, different successful enumeration.
        model.finishProcessScan([group(userBytes: 512 << 20)], at: now.addingTimeInterval(30))
        model.finishProcessScan(nil, at: first.addingTimeInterval(-1))
        model.finishProcessScan([group()], at: first)
        model.metric = .cpu
        model.finishProcessScan([group(root: true)], at: cpu)
        model.metric = .ram
        model.finishProcessScan([group()], at: closed)
        for time in [first, cpu, closed] {
            model.inspect(.historical(time, time))
            let state = try XCTUnwrap(model.timeline)
            XCTAssertEqual(state.time, time)
            XCTAssertEqual(state.rows.first?.bytes, 64 << 20)
            XCTAssertEqual(state.rows.first?.delta, 0)
            XCTAssertEqual(state.rows.first?.isGone, false)
        }
        model.finishProcessScan([group(userBytes: 1)], at: closed.addingTimeInterval(40))
        XCTAssertEqual(model.timeline?.rows.first?.isGone, false)
        model.finishProcessScan([], at: closed.addingTimeInterval(80))
        XCTAssertEqual(model.timeline?.rows.first?.isGone, true)
        let failure = closed.addingTimeInterval(120)
        model.finishProcessScan(nil, at: failure)
        XCTAssertEqual(model.timeline?.rows.first?.isGone, false)
        model.inspect(.historical(failure, failure))
        XCTAssertNil(model.timeline)
        guard case .unobserved(failure) = model.ramTimelineInspection else { return XCTFail() }
        let recovery = failure.addingTimeInterval(30)
        model.finishProcessScan([group()], at: recovery)
        guard case .unobserved(failure) = model.ramTimelineInspection else {
            return XCTFail("Recovery filled a failed scan")
        }
        model.inspect(.historical(failure.addingTimeInterval(25), failure.addingTimeInterval(25)))
        XCTAssertNil(model.timeline)
        model.finishProcessScan(nil, at: recovery.addingTimeInterval(1))
        XCTAssertEqual(model.groups.first?.id, "mixed")
        model.inspect(.historical(recovery, recovery))
        XCTAssertEqual(model.timeline?.rows.first?.delta, 0)
        XCTAssertEqual(model.timeline?.rows.first?.isGone, false)
    }

    @MainActor
    func testInspectionProtectsLiveChildAndClearsPendingQuit() async throws {
        let model = try isolatedModel()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["15"]
        try child.run()
        defer {
            model.releaseTimeline()
            if child.isRunning { child.terminate() }
        }
        let identity = try XCTUnwrap(CloseEverything.currentIdentity(for: child.processIdentifier))
        let entry = ProcessEntry(identity: identity, name: "sleep", path: "/bin/sleep",
                                 footprint: 0, cpuPercent: 0, uid: getuid(), ppid: getpid(), killable: true)
        let app = AppGroup(id: "test-child", name: "sleep", processes: [entry])
        let time = Date()
        model.finishProcessScan([app], at: time)
        model.inspect(.historical(time, time))
        model.clickQuit(app, forced: .explicitForce)
        model.terminate(app, intent: .explicitForce)
        model.togglePin(.unobserved(time))
        model.clickQuit(app, entry: entry, forced: .explicitForce)
        model.terminate(entry, in: app, intent: .explicitForce)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(child.isRunning)
        XCTAssertTrue(identity.isCurrent(expectedUID: getuid()))

        model.releaseTimeline()
        model.terminate(entry, in: app, intent: .graceful)
        XCTAssertTrue(model.isForceArmed(entry))
        model.confirmingQuitAll = true
        model.inspect(.unobserved(time))
        XCTAssertFalse(model.isForceArmed(entry))
        XCTAssertFalse(model.confirmingQuitAll)
    }

    @MainActor
    func testSystemHitKeepsTimeAcrossSensorGaps() throws {
        try withIsolatedMonitor { model, _ in
            let start = Date().addingTimeInterval(60)
            func time(_ offset: Double) -> Date { start.addingTimeInterval(offset) }
            for offset in [0, 4, 8, 12, 16, 20, 120, 124] {
                var point = model.sample
                point.time = time(Double(offset))
                point.cpuPercent = offset == 124 ? 42 : Double(offset) / 2
                point.chartGPUPercent = [0, 16].contains(offset) ? 0 : nil
                point.fanBreakBefore = offset == 20
                model.appendHistory(point)
            }
            let points = model.history
            let axis = ChartAxis(endingAt: time(124), span: 124)
            func hit(_ x: CGFloat) -> Inspection<Date> {
                axis.inspection(x, width: 124, range: points.indices, gap: 15,
                                restart: { points[$0].startsChartSegment },
                                date: { points[$0].time }).resolve { $0 }
            }
            for (x, offset) in [(124.0, 124.0), (3, 4), (8, 8), (13, 12), (121, 120)] {
                model.metric = .gpu
                model.togglePin(hit(x))
                let expected = time(offset)
                guard case .unobserved(expected) = model.chartInspection else { return XCTFail() }
                model.metric = .cpu
                guard case .historical(expected, _) = model.chartInspection else {
                    return XCTFail("Missing GPU reading hid the recorded CPU value at +\(offset)s")
                }
                let index = try XCTUnwrap(model.pinnedIndex)
                XCTAssertEqual(model.history[index].cpuPercent, offset == 124 ? 42 : offset / 2)
                XCTAssertFalse(model.allowsProcessActions)
                model.metric = .gpu
                guard case .unobserved(expected) = model.chartInspection else { return XCTFail() }
                model.releaseTimeline()
            }
            model.togglePin(hit(16))
            guard case .historical(time(16), _) = model.chartInspection else { return XCTFail() }
            model.releaseTimeline()
            for x: CGFloat in [18, 70] {
                model.togglePin(hit(x))
                for tab in [Metric.cpu, .ram, .gpu] {
                    model.metric = tab
                    guard case .unobserved(time(x)) = model.chartInspection else { return XCTFail() }
                    XCTAssertNil(model.pinnedIndex)
                    XCTAssertFalse(model.allowsProcessActions)
                }
                model.releaseTimeline()
            }
            model.togglePin(hit(124))
            model.handleClockRollback(to: time(120))
            model.appendHistory(try XCTUnwrap(points.last))
            model.metric = .cpu
            guard case .unobserved(time(124)) = model.chartInspection else { return XCTFail() }
            XCTAssertNil(model.pinnedIndex)
        }
    }

    @MainActor
    func testHoldAcrossSystemTabsWithoutOpeningList() throws {
        let model = try isolatedModel()
        let original = (model.metric, model.programsExpanded)
        let now = Date()
        defer {
            model.releaseTimeline()
            model.handleClockRollback(to: now)
            model.metric = original.0
            model.programsExpanded = original.1
        }
        model.metric = .ram
        model.programsExpanded = false
        var sample = model.sample
        let time = now.addingTimeInterval(60)
        sample.time = time
        sample.cpuPercent = nil
        sample.chartGPUPercent = nil
        sample.watts = nil
        sample.cpuTemperature = nil
        sample.gpuTemperature = nil
        sample.fan1RPM = nil
        sample.fan2RPM = nil
        model.appendHistory(sample)
        model.finishProcessScan([group()], at: time)
        model.togglePin(at: model.history.count - 1)
        XCTAssertFalse(model.programsExpanded)
        for tab in [Metric.cpu, .gpu, .energy, .thermal, .fans, .ram] {
            model.metric = tab
            XCTAssertTrue(model.pinned)
            XCTAssertFalse(model.allowsProcessActions)
            XCTAssertEqual(model.pinnedIndex, model.history.count - 1)
            XCTAssertFalse(model.programsExpanded)
            if tab != .ram {
                guard case .unobserved(time) = model.chartInspection else {
                    return XCTFail("No sensor reading should be substituted on \(tab)")
                }
                XCTAssertNil(model.timeline)
            }
        }
        guard case .historical(time, let timeline) = model.ramTimelineInspection else {
            return XCTFail("Returning to RAM must rebind the held sample")
        }
        XCTAssertEqual(timeline.rows.first?.id, group().id)
        model.metric = .battery
        model.togglePin(.historical(time, time))
        model.inspect(.unobserved(time))
        XCTAssertFalse(model.pinned)
        XCTAssertTrue(model.inspection.allowsQuit)
        model.metric = .ram
        model.inspect(.historical(time, time))
        model.metric = .thermal
        XCTAssertTrue(model.inspection.allowsQuit)
        XCTAssertNil(model.timeline)
    }

    @MainActor
    func testHeldGapSurvivesWindowHandoffUntilLastSurfaceCloses() throws {
        try withIsolatedMonitor { model, _ in
            model.popoverOpened()
            let time = Date().addingTimeInterval(-30)
            model.togglePin(.unobserved(time))
            model.popoverOpened()
            model.popoverClosed()
            model.metric = .gpu
            model.inspect(.live)
            guard case .unobserved(time) = model.inspection else { return XCTFail() }
            XCTAssertTrue(model.pinned)
            XCTAssertFalse(model.allowsProcessActions)
            model.popoverClosed()
            XCTAssertFalse(model.pinned)
            XCTAssertNil(model.timeline)
            XCTAssertTrue(model.inspection.allowsQuit)
            model.popoverOpened()
            XCTAssertFalse(model.pinned)
            XCTAssertTrue(model.allowsProcessActions)
        }
    }

    @MainActor
    func testStepFromGapInBothDirectionsAndRebindMissingReadings() throws {
        let model = try isolatedModel()
        let original = model.metric
        let now = Date()
        defer {
            model.releaseTimeline()
            model.handleClockRollback(to: now)
            model.metric = original
        }
        model.metric = .ram
        let earlier = now.addingTimeInterval(60)
        let gap = now.addingTimeInterval(70)
        let later = now.addingTimeInterval(170)
        for (time, bytes) in [(earlier, UInt64(64 << 20)), (later, UInt64(128 << 20))] {
            var sample = model.sample
            sample.time = time
            sample.cpuPercent = time == later ? nil : 42
            sample.fanBreakBefore = time == later
            model.appendHistory(sample)
            model.finishProcessScan([group(userBytes: bytes)], at: time)
        }
        let last = model.history.count - 1
        XCTAssertFalse(model.canStepInspection(by: -1))
        model.stepInspection(by: 1)
        XCTAssertTrue(model.inspection.allowsQuit)
        model.togglePin(.unobserved(gap))
        for tab in [Metric.cpu, .gpu, .energy, .thermal, .fans, .ram] {
            model.metric = tab
            guard case .unobserved(gap) = model.inspection else { return XCTFail() }
            XCTAssertFalse(model.allowsProcessActions)
            XCTAssertTrue(model.canStepInspection(by: -1))
            XCTAssertTrue(model.canStepInspection(by: 1))
            XCTAssertNil(model.timeline)
            XCTAssertNil(model.pinnedIndex)
        }
        for offset in [0, -2, 2, Int.min, Int.max] {
            XCTAssertFalse(model.canStepInspection(by: offset))
            model.stepInspection(by: offset)
            guard case .unobserved(gap) = model.inspection else { return XCTFail() }
        }
        model.stepInspection(by: -1)
        XCTAssertEqual(model.pinnedIndex, last - 1)
        XCTAssertEqual(model.timeline?.rows.first?.bytes, 64 << 20)
        model.metric = .cpu
        guard case .historical(earlier, _) = model.chartInspection else { return XCTFail() }
        model.stepInspection(by: 1)
        guard case .unobserved(later) = model.chartInspection else { return XCTFail() }
        XCTAssertFalse(model.canStepInspection(by: 1))
        model.stepInspection(by: 1)
        XCTAssertEqual(model.pinnedIndex, last)
        XCTAssertFalse(model.allowsProcessActions)
        model.metric = .ram
        XCTAssertEqual(model.timeline?.rows.first?.bytes, 128 << 20)
        model.releaseTimeline()
        model.togglePin(.unobserved(gap))
        model.stepInspection(by: 1)
        XCTAssertEqual(model.pinnedIndex, last)
        model.releaseTimeline()
        model.togglePin(at: 0)
        XCTAssertFalse(model.canStepInspection(by: -1))
        model.stepInspection(by: -1)
        XCTAssertEqual(model.pinnedIndex, 0)
    }

    @MainActor
    func testPinSurvivesRotationEvictionGapAndRollbackReadOnly() throws {
        let model = try isolatedModel()
        let original = (model.metric, model.historySpan, model.programsExpanded)
        let now = Date()
        defer {
            model.releaseTimeline()
            model.handleClockRollback(to: now)
            model.metric = original.0
            model.historySpan = original.1
            model.programsExpanded = original.2
        }
        model.metric = .ram
        model.historySpan = .min15
        let app = group()
        let entry = try XCTUnwrap(app.processes.first)
        model.finishProcessScan([app], at: now)
        XCTAssertTrue(model.canTerminate(app))
        func assertReadOnly() {
            XCTAssertFalse(model.allowsProcessActions)
            XCTAssertFalse(model.canTerminate(app))
            model.confirmingQuitAll = true
            XCTAssertFalse(model.confirmingQuitAll)
            model.clickQuit(app, forced: .graceful)
            model.terminate(app, intent: .explicitForce)
            model.terminate(entry, in: app, intent: .explicitForce)
            XCTAssertFalse(model.isForceArmed(app))
            XCTAssertFalse(model.isForceArmed(entry))
        }
        func append(_ offset: Double) -> Date {
            var point = model.sample
            point.time = now.addingTimeInterval(offset)
            model.appendHistory(point)
            return point.time
        }
        let first = append(1)
        let selected = append(2)
        model.confirmingQuitAll = true
        model.inspect(index: model.history.count - 1)
        XCTAssertFalse(model.confirmingQuitAll)
        assertReadOnly()
        model.togglePin(at: model.history.count - 1)
        XCTAssertEqual(model.programsExpanded, original.2)
        model.inspect(.live)
        XCTAssertEqual(model.history[try XCTUnwrap(model.pinnedIndex)].time, selected)
        for offset in 3...451 { _ = append(Double(offset)) }
        XCTAssertEqual(model.pinnedIndex, 0)
        _ = append(452)
        XCTAssertTrue(model.pinned)
        XCTAssertNil(model.pinnedIndex)
        XCTAssertNil(model.timeline)
        guard case .unobserved(selected) = model.inspection else { return XCTFail() }
        assertReadOnly()
        XCTAssertFalse(model.canStepInspection(by: -1))
        XCTAssertTrue(model.canStepInspection(by: 1))
        model.stepInspection(by: 1)
        XCTAssertEqual(model.pinnedIndex, 0)
        assertReadOnly()
        model.releaseTimeline()
        let last = append(453)
        model.togglePin(.historical(last, last))
        model.handleClockRollback(to: now.addingTimeInterval(452))
        XCTAssertTrue(model.pinned)
        XCTAssertNil(model.pinnedIndex)
        guard case .unobserved(last) = model.inspection else { return XCTFail() }
        assertReadOnly()
        model.togglePin(.live)
        model.activityHistory.recordScan(at: first, cpu: [row])
        model.inspect(.historical(first, first))
        guard case .historical(first, let snapshot) = model.activityInspectionSnapshot(for: .cpu) else {
            return XCTFail()
        }
        XCTAssertEqual(snapshot.rows, [row])
        model.togglePin(.unobserved(first))
        guard case .unobserved(first) = model.activityInspectionSnapshot(for: .cpu),
              case .unobserved(first) = model.ramTimelineInspection else { return XCTFail() }
        assertReadOnly()
        model.releaseTimeline()
        XCTAssertTrue(model.allowsProcessActions)
        XCTAssertTrue(model.ramTimelineInspection.allowsQuit)
        XCTAssertTrue(model.activityInspectionSnapshot(for: .cpu).allowsQuit)
    }
}
