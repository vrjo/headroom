import Darwin
import XCTest
@testable import Headroom

final class ScanProjectionTests: XCTestCase {
    private func record(_ pid: pid_t, name: UInt8, system: Bool = false) -> kinfo_proc {
        var record = kinfo_proc()
        record.kp_proc.p_pid = pid
        record.kp_proc.p_comm.0 = Int8(name)
        record.kp_eproc.e_ucred.cr_uid = system ? (getuid() == 0 ? 1 : 0) : getuid()
        return record
    }

    @MainActor
    func testSystemCPUIsAcknowledgedOnlyAtItsObservationTime() throws {
        try withIsolatedMonitor { model, scanner in
            let root = record(230_001, name: 114, system: true)
            let user = record(230_002, name: 117)
            var uptime = 10.0
            scanner.uptime = { uptime }
            scanner.readRecords = { [root, user][...] }
            scanner.readV6 = { _ in
                var usage = rusage_info_v6()
                usage.ri_user_time = UInt64(uptime * 10_000_000)
                usage.ri_phys_footprint = 64 << 20
                return usage
            }
            var deliver: ((Date) -> Void)?
            scanner.runSystemStats = { request, completion in
                deliver = { time in
                    completion(.init(request: request, observedAt: time, observedUptime: 11,
                                     parsed: [230_001: (128 << 20, 85)]))
                }
            }
            model.showEverything = true
            let observed = Date()
            let count = model.activityHistory.count
            uptime = 12
            try XCTUnwrap(deliver)(observed)
            model.refreshProcesses()
            XCTAssertNil(scanner.lastSystemCPUObservation)
            let system = try XCTUnwrap(model.activityHistory.snapshot(for: .cpu, at: observed, maxDistance: 0))
            XCTAssertTrue(system.systemCPUOnly)
            XCTAssertEqual(system.rows.map(\.name), ["r"])
            XCTAssertEqual(system.rows.first?.value, model.cpuShare(try XCTUnwrap(model.groups.first)))
            let regular = try XCTUnwrap(model.activityHistory.snapshot(for: .cpu, at: Date()))
            XCTAssertGreaterThan(regular.observedTime, observed)
            XCTAssertEqual(regular.rows.map(\.name), ["u"])
            XCTAssertEqual(model.activityHistory.count, count + 2)
            XCTAssertEqual(model.visibleGroups.map(\.name), ["r", "u"])
            model.showEverything = false
            XCTAssertEqual(model.visibleGroups.map(\.name), ["u"])
            model.showEverything = true
            XCTAssertEqual(model.activityHistory.count, count + 2)

            scanner.invalidateSamples()
            model.refreshProcesses()
            model.activityHistory.recordBreak(at: Date())
            try XCTUnwrap(deliver)(observed)
            model.refreshProcesses()
            let pending = try XCTUnwrap(scanner.lastSystemCPUObservation)
            model.refreshProcesses()
            XCTAssertEqual(scanner.lastSystemCPUObservation?.requestID, pending.requestID)
            XCTAssertFalse(scanner.lastMeasuredSystemCPUFresh)
            XCTAssertNil(model.activityHistory.snapshot(for: .cpu, at: Date()))
        }
    }

    @MainActor
    func testFailureDisarmsGroupAndProcessAndBlocksNewRequests() throws {
        try withIsolatedMonitor { model, scanner in
            // Only our own disposable children can become real, armed targets.
            var children: [Process] = []
            defer {
                for child in children where child.isRunning { child.terminate() }
            }
            @MainActor func childEntry() throws -> ProcessEntry {
                let child = Process()
                child.executableURL = URL(fileURLWithPath: "/bin/sleep")
                child.arguments = ["15"]
                try child.run()
                children.append(child)
                let id = try XCTUnwrap(CloseEverything.currentIdentity(for: child.processIdentifier))
                return ProcessEntry(identity: id, name: "sleep", path: "/bin/sleep", footprint: 64 << 20,
                                    cpuPercent: 0, uid: getuid(), ppid: getpid(), killable: true)
            }
            let group = AppGroup(id: "test-group", name: "A", processes: [try childEntry()])
            let entry = try childEntry()
            let other = AppGroup(id: "test-process", name: "B", processes: [entry])
            model.finishProcessScan([group, other], at: Date())
            model.terminate(group, forced: false)
            model.terminate(entry, in: other, forced: false)
            XCTAssertTrue(model.isForceArmed(group))
            XCTAssertTrue(model.isForceArmed(entry))
            model.confirmingQuitAll = true
            scanner.readRecords = { throw POSIXError(.EPERM) }
            model.refreshProcesses()
            XCTAssertFalse(model.confirmingQuitAll)
            XCTAssertFalse(model.isForceArmed(group))
            XCTAssertFalse(model.isForceArmed(entry))

            let live = try childEntry()
            let target = AppGroup(id: "test-live", name: "C", processes: [live])
            model.terminate(target, forced: false)
            model.terminate(live, in: target, forced: false)
            XCTAssertTrue(model.forceArmed.isEmpty)
            XCTAssertTrue(model.forceArmedProcesses.isEmpty)
            XCTAssertTrue(live.identity.isCurrent(expectedUID: getuid()))
        }
    }

    @MainActor
    func testFailedEnumerationAcrossTabsFiltersAndRecovery() throws {
        for error in [POSIXErrorCode.EIO, .EPERM] {
            try withIsolatedMonitor { model, scanner in
                let a = record(230_010, name: 97)
                let b = record(230_011, name: 98)
                var uptime = 10.0
                var failed = false
                scanner.uptime = { uptime }
                scanner.readRecords = {
                    if failed { throw POSIXError(error) }
                    return [a, b][...]
                }
                scanner.readV6 = { pid in
                    var usage = rusage_info_v6()
                    usage.ri_phys_footprint = pid == 230_010 ? 128 << 20 : 64 << 20
                    usage.ri_user_time = UInt64(uptime * (pid == 230_010 ? 5_000_000 : 20_000_000))
                    return usage
                }
                // Start a fresh RAM segment regardless of the previous test's spacing.
                model.finishProcessScan(nil, at: Date())
                model.popoverOpened()
                uptime += 3
                model.refreshProcesses()
                let held = Date()
                let app = try XCTUnwrap(model.visibleGroups.first)
                XCTAssertEqual(model.visibleGroups.map(\.name), ["a", "b"])
                XCTAssertEqual(model.pressureAlertLeader?.id, app.id)
                XCTAssertTrue(model.canTerminate(app))
                model.confirmingQuitAll = true
                failed = true
                if error == .EPERM {
                    model.togglePin(.historical(held, held))
                    model.metric = .cpu
                    XCTAssertTrue(model.pinned)
                    model.metric = .ram
                    XCTAssertEqual(model.timeline?.rows.first?.name, "a")
                    model.releaseTimeline()
                } else {
                    model.refreshProcesses()
                }
                let gap = Date()
                let count = model.activityHistory.count

                @MainActor func checkFailure() {
                    XCTAssertEqual(scanner.lastScanError, error.rawValue)
                    XCTAssertTrue(model.liveProcessesUnavailable)
                    XCTAssertEqual(model.activityHistory.count, count)
                    XCTAssertEqual(model.groups.map(\.name), ["a", "b"])
                    XCTAssertTrue(model.visibleGroups.isEmpty)
                    XCTAssertNil(model.pressureAlertLeader)
                    XCTAssertFalse(model.allowsProcessActions)
                    XCTAssertFalse(model.canTerminate(app))
                    XCTAssertFalse(model.confirmingQuitAll)
                    model.confirmingQuitAll = true
                    XCTAssertFalse(model.confirmingQuitAll)
                    XCTAssertTrue(model.forceArmed.isEmpty)
                    XCTAssertTrue(model.forceArmedProcesses.isEmpty)
                }

                for metric: Metric in [.ram, .cpu, .gpu, .energy, .ram] {
                    model.metric = metric
                    checkFailure()
                    model.showEverything.toggle()
                    checkFailure()
                    model.mergeByTeamID.toggle()
                    checkFailure()
                    if metric == .gpu { XCTAssertEqual(model.gpuActivity.status, .unavailable) }
                    if metric == .energy { XCTAssertEqual(model.processPower.status, .unavailable) }
                }
                model.togglePin(.historical(held, held))
                XCTAssertEqual(model.timeline?.rows.map(\.name), ["a", "b"])
                model.metric = .cpu
                XCTAssertTrue(model.pinned)
                XCTAssertFalse(model.liveProcessesUnavailable)
                guard case .historical(_, let cpu) = model.activityInspectionSnapshot(for: .cpu) else {
                    return XCTFail("Missing held CPU history")
                }
                XCTAssertEqual(cpu.rows.first?.name, "b")
                model.metric = .ram
                XCTAssertEqual(model.timeline?.rows.first?.isGone, false)
                model.releaseTimeline()
                model.popoverClosed()
                let scans = model.processScanCount
                model.metric = .cpu
                checkFailure()
                model.metric = .ram
                checkFailure()
                XCTAssertEqual(model.processScanCount, scans)
                model.showEverything = false
                let beforeRecovery = Date()
                failed = false
                uptime += 3
                model.refreshProcesses()
                XCTAssertTrue(model.canTerminate(app))
                XCTAssertEqual(model.pressureAlertLeader?.id, app.id)
                XCTAssertEqual(model.visibleGroups.map(\.name), ["a", "b"])
                uptime += 3
                model.refreshProcesses()
                model.metric = .cpu
                XCTAssertEqual(model.visibleGroups.map(\.name), ["b", "a"])
                XCTAssertNotNil(model.activityHistory.snapshot(for: .cpu, at: Date()))
                model.metric = .ram
                for missing in [gap, beforeRecovery] {
                    model.inspect(.historical(missing, missing))
                    XCTAssertNil(model.timeline)
                    XCTAssertNil(model.activityHistory.snapshot(for: .cpu, at: missing))
                }
                model.releaseTimeline()
                scanner.readRecords = { [] }
                model.refreshProcesses()
                XCTAssertFalse(model.lastProcessScanFailed)
                XCTAssertTrue(model.groups.isEmpty)
                XCTAssertTrue(model.visibleGroups.isEmpty)
            }
        }
    }
}
