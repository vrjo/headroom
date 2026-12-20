import XCTest
@testable import Headroom

final class ProcessAttributionTests: XCTestCase {
    private func entry(_ pid: pid_t, _ name: String, path: String = "", parent: pid_t = 1,
                       start: Int64 = 10, cpu: Double = 25) -> ProcessEntry {
        ProcessEntry(identity: .init(pid: pid, startedAtMicroseconds: start), name: name,
                     path: path, footprint: 50, cpuPercent: cpu, uid: 501, ppid: parent,
                     killable: pid > 1, gpuTimeNS: 100, executableName: name)
    }

    @MainActor
    func testSharedGroupingPrecedenceAndVendor() throws {
        let pipeline = ProcessAttribution()
        let input = [
            entry(10, "A", path: "/Apps/A.app/Contents/MacOS/A"),
            entry(11, "B", path: "/Apps/B.app/Contents/MacOS/B"),
            entry(12, "Embedded", path: "/Apps/A.app/Contents/Helper.app/Contents/MacOS/E", parent: 11),
            entry(13, "Responsible", parent: 11),
            entry(14, "Child", parent: 15),
            entry(15, "Parent", parent: 10)
        ]
        let groups = pipeline.groups(input, mergeByTeamID: false, responsible: { $0 == 13 ? 10 : 0 })
        XCTAssertEqual(groups.count, 2)
        let a = try XCTUnwrap(groups.first { $0.name == "A" })
        XCTAssertEqual(a.processes.map(\.pid), [10, 12, 13, 14, 15])
        XCTAssertEqual(a.cpu, 125)
        XCTAssertEqual(a.total, 250)
        XCTAssertEqual(a.gpuTimeNS, 500)
        let merged = pipeline.groups(input, mergeByTeamID: true, teamID: { _ in "DEV" })
        XCTAssertEqual(merged.map(\.id), ["team:DEV"])
        XCTAssertEqual(merged.first?.memberIDs, groups.map(\.id).sorted())
        XCTAssertEqual(merged.first?.processes.count, 6)
        let single = pipeline.groups([input[0]], mergeByTeamID: true, teamID: { _ in "DEV" })
        XCTAssertEqual(single.first?.id, merged.first?.id)
        XCTAssertEqual(single.first?.memberIDs, [a.id])
    }

    @MainActor
    func testCyclesRolesRawNamesAndOwnerExit() throws {
        let pipeline = ProcessAttribution()
        let group = pipeline.groups([entry(3, "helper", parent: 4), entry(4, "helper", parent: 3),
                                     entry(0, "kernel_task"), entry(99, "WindowServer")],
                                    mergeByTeamID: false)
        XCTAssertEqual(group.count, 3)
        XCTAssertEqual(group.first?.processes.count, 2)
        for raw in ["WindowServer", "kernel_task"] {
            let role = try XCTUnwrap(group.first { $0.processes.first?.rawName == raw })
            XCTAssertNotEqual(role.name, raw)
            XCTAssertTrue(role.name.contains(" "))
        }
        let helper = entry(9, "worker")
        let app = entry(8, "Owner", path: "/Apps/Owner.app/Contents/MacOS/Owner", start: 10)
        XCTAssertEqual(pipeline.groups([helper, app], mergeByTeamID: false, responsible: { _ in 8 }).count, 1)
        XCTAssertEqual(pipeline.groups([helper], mergeByTeamID: false).first?.id, "cmd:worker")
        // PID 8 is recycled for a completely different app after Owner exits: helper must NOT inherit it.
        let recycled = entry(8, "Other", path: "/Apps/Other.app/Contents/MacOS/Other", start: 99)
        let afterReuse = pipeline.groups([helper, recycled], mergeByTeamID: false, responsible: { _ in 0 })
        XCTAssertEqual(afterReuse.count, 2)
        XCTAssertTrue(afterReuse.contains { $0.id == "cmd:worker" })
        XCTAssertTrue(afterReuse.contains { $0.name == "Other" && $0.processes.map(\.pid) == [8] })
    }

    @MainActor
    func testMonotonicCPUAndRunawaysResetOnRelaunch() {
        let scanner = ProcessScanner()
        let busy = entry(5, "busy", cpu: 100)
        XCTAssertEqual(scanner.cpuPercent(busy.id, nanoseconds: 0, at: 1), 0)
        XCTAssertEqual(scanner.cpuPercent(busy.id, nanoseconds: 2_000_000_000, at: 2), 200)
        XCTAssertEqual(scanner.cpuPercent(busy.id, nanoseconds: 2_100_000_000, at: 2.1), 200)
        XCTAssertEqual(scanner.cpuPercent(busy.id, nanoseconds: 3_000_000_000, at: 3), 100)
        var groups = ProcessAttribution().groups([busy], mergeByTeamID: false)
        var tracker = RunawayTracker()
        tracker.update(&groups, at: 5)
        tracker.update(&groups, at: 184.99)
        XCTAssertFalse(groups[0].isRunaway)
        tracker.update(&groups, at: 185)
        XCTAssertTrue(groups[0].isRunaway)
        groups[0].processes = [entry(5, "busy", start: 20, cpu: 100)]
        tracker.update(&groups, at: 186)
        XCTAssertEqual(groups[0].highCPUSeconds, 0)
        groups[0].processes = [entry(5, "busy", start: 20)]
        tracker.update(&groups, at: 400)
        XCTAssertFalse(groups[0].isRunaway)
    }

    func testTopKeysRejectRecycledPIDAndExec() {
        let original = entry(7, "sys", path: "/bin/sys")
        let stats = [ProcessExecution(original): 123]
        XCTAssertNil(stats[ProcessExecution(entry(7, "sys", path: "/bin/sys", start: 11))])
        XCTAssertNil(stats[ProcessExecution(entry(7, "sys", path: "/other/sys"))])
        XCTAssertNil(stats[ProcessExecution(entry(7, "different"))])
        XCTAssertEqual(stats[ProcessExecution(original)], 123)
    }

    @MainActor
    func testEnumerationFailureIsDistinctFromEmpty() {
        let scanner = ProcessScanner()
        scanner.readGPU = { [] }
        scanner.readRecords = { throw POSIXError(.EPERM) }
        XCTAssertTrue(scanner.scan(includeSystem: false, mergeByTeamID: false, measureEnergy: true).isEmpty)
        XCTAssertEqual(scanner.lastScanError, EPERM)
        XCTAssertEqual(scanner.lastPowerSnapshot.status, .unavailable)
        scanner.processRecords = { [] }
        XCTAssertTrue(scanner.scan(includeSystem: false, mergeByTeamID: false, measureEnergy: true).isEmpty)
        XCTAssertNil(scanner.lastScanError)
        XCTAssertEqual(scanner.lastPowerSnapshot.status, .measuring)
    }
}
