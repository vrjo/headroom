import Darwin
import XCTest
@testable import Headroom

final class SystemCPUHistoryTests: XCTestCase {
    func testTopRequiresSecondTableAndFiniteNonnegativeValues() {
        let first = """
        Processes: 2 total
        PID     MEM     %CPU
        501     22M     19
        502     10M     99
        """
        XCTAssertTrue(ProcessScanner.parseTopRound2(first).isEmpty)
        let second = """

        Processes: 7 total
         PID\tMEM\t%CPU
        0       0B      18.5
        502     2M+     120.5
        503     3K-     0
        504     1G      NaN
        505     1M      inf
        506     1M      -1
        507     2M      1e500
        """
        let parsed = ProcessScanner.parseTopRound2(first + second)
        XCTAssertEqual(parsed.keys.sorted(), [0, 502, 503])
        XCTAssertEqual(parsed[0]?.cpu, 18.5)
        XCTAssertEqual(parsed[502]?.memory, 2 << 20)
        XCTAssertEqual(parsed[502]?.cpu, 120.5)
        XCTAssertEqual(parsed[503]?.cpu, 0)
        XCTAssertEqual(parsed[503]?.memory, 3 << 10)
        XCTAssertTrue(ProcessScanner.parseTopRound2(first + "\nPID MEM %CPU\n502 10M NaN").isEmpty)
    }

    /// Drive the real scan and delivery paths without launching top or sleeping.
    @MainActor
    private final class Fixture {
        let scanner = ProcessScanner()
        let history = ActivityHistory()
        var now = 0.0
        let pid: pid_t = 210_002
        let uid: uid_t = getuid() == 0 ? 1 : 0
        var requests: [SystemCPUObservation.Request] = []
        var completions: [@MainActor @Sendable (SystemCPUObservation) -> Void] = []

        init() {
            var record = kinfo_proc()
            record.kp_proc.p_pid = pid
            record.kp_proc.p_comm.0 = 114 // r
            record.kp_eproc.e_ucred.cr_uid = uid
            scanner.readRecords = { [record][...] }
            scanner.readGPU = { [] }
            scanner.uptime = { [unowned self] in self.now }
            scanner.runSystemStats = { [unowned self] request, completion in
                self.requests.append(request)
                self.completions.append(completion)
            }
        }

        func time(_ seconds: Double) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }

        @discardableResult
        func scan(_ seconds: Double, foreground: Bool = true) -> [AppGroup] {
            now = seconds
            return scanner.scan(includeSystem: true, mergeByTeamID: false,
                                systemStatsMaxAge: foreground ? 10 : 300,
                                context: .init(foreground: foreground, recordHistory: true))
        }

        func deliver(_ index: Int, observed: Double, at delivery: Double, cpu: Double = 80) {
            now = delivery
            completions[index](.init(request: requests[index], observedAt: time(observed),
                                     observedUptime: observed, parsed: [pid: (64 << 20, cpu)]))
        }

        func record(_ groups: [AppGroup]) -> Bool {
            scanner.recordSystemCPU(in: history, from: groups, at: time(now), coreCount: 4)
        }
    }

    @MainActor
    func testInvalidationRejectsOldCompletionBeforeDuringAndAfterNewRequest() throws {
        for order in 0...2 {
            let f = Fixture()
            f.scan(0)
            f.scanner.invalidateSamples()
            if order == 0 { f.deliver(0, observed: 1, at: 1, cpu: 999) }
            XCTAssertTrue(f.scan(2).isEmpty)
            XCTAssertEqual(f.requests.count, 2)
            let current = try XCTUnwrap(f.requests.last)
            XCTAssertNotEqual(f.requests[0].id, current.id)
            XCTAssertGreaterThan(current.epoch, f.requests[0].epoch)
            if order == 1 {
                f.deliver(0, observed: 1, at: 3, cpu: 999)
                XCTAssertTrue(f.scan(3).isEmpty)
                XCTAssertEqual(f.requests.count, 2, "Old completion must not clear the pending request")
            }
            f.deliver(1, observed: 4, at: 4)
            if order == 2 { f.deliver(0, observed: 1, at: 5, cpu: 999) }
            let groups = f.scan(6)
            XCTAssertEqual(groups.first?.cpu, 80)
            XCTAssertEqual(f.scanner.lastSystemCPUObservation?.requestID, current.id)
            XCTAssertTrue(f.record(groups))
            XCTAssertNil(f.history.rows(for: .cpu, at: f.time(1)))
            XCTAssertEqual(f.history.rows(for: .cpu, at: f.time(4))?.first?.value, 20)
            f.scanner.invalidateSamples()
            XCTAssertNil(f.scanner.lastSystemCPUObservation)
            XCTAssertTrue(f.scan(7).isEmpty)
            XCTAssertEqual(f.requests.count, 3)
            XCTAssertGreaterThan(try XCTUnwrap(f.requests.last).epoch, current.epoch)
        }
    }

    @MainActor
    func testDuplicateCompletionCannotReplaceNewRequestInSameEpoch() throws {
        let f = Fixture()
        f.scan(0)
        f.deliver(0, observed: 1, at: 1)
        XCTAssertTrue(f.record(f.scan(2)))
        f.scan(12)
        XCTAssertEqual(f.requests.count, 2)
        let next = try XCTUnwrap(f.requests.last)
        XCTAssertEqual(next.epoch, f.requests[0].epoch)
        XCTAssertNotEqual(next.id, f.requests[0].id)
        f.deliver(0, observed: 1, at: 12, cpu: 999)
        XCTAssertEqual(f.scan(12).first?.cpu, 80)
        f.deliver(1, observed: 13, at: 13, cpu: 40)
        XCTAssertTrue(f.record(f.scan(14)))
        XCTAssertEqual(f.history.rows(for: .cpu, at: f.time(13))?.first?.value, 10)
        XCTAssertEqual(f.history.count, 2)
    }

    @MainActor
    func testDelayedDeliveryRetriesOnlyUntilAcceptedAtObservationTime() throws {
        let f = Fixture()
        f.scan(0)
        f.deliver(0, observed: 1, at: 8)
        let groups = f.scan(8)
        let observation = try XCTUnwrap(f.scanner.lastSystemCPUObservation)
        XCTAssertEqual(observation.observedAt, f.time(1))
        XCTAssertEqual(observation.observedUptime, 1)
        let blocked = ActivityHistory()
        blocked.recordBreak(at: f.time(2))
        XCTAssertFalse(f.scanner.recordSystemCPU(in: blocked, from: groups, at: f.time(8), coreCount: 4))
        XCTAssertEqual(blocked.count, 0)
        XCTAssertTrue(f.record(f.scan(8)))
        XCTAssertFalse(f.record(groups))
        XCTAssertFalse(f.record(f.scan(9)))
        XCTAssertEqual(f.history.count, 1)
        XCTAssertEqual(f.history.rows(for: .cpu, at: f.time(1))?.first?.value, 20)
        XCTAssertNil(f.history.rows(for: .cpu, at: f.time(8)))
    }

    @MainActor
    func testHandoverUsesObservationUptimeAndCurrentVisibility() {
        for foreground in [true, false] {
            let limit = foreground ? 10.0 : 30.0
            for age in [limit, limit + 0.01] {
                let f = Fixture()
                f.scan(0, foreground: foreground)
                f.deliver(0, observed: 1, at: 1 + age)
                let groups = f.scan(1 + age, foreground: foreground)
                XCTAssertEqual(groups.first?.cpu, 80, "Live cache has a separate lifetime")
                XCTAssertEqual(f.scanner.lastMeasuredSystemCPUFresh, age <= limit)
                XCTAssertEqual(f.record(groups), age <= limit)
                XCTAssertEqual(f.history.count, age <= limit ? 1 : 0)
            }
        }

        let f = Fixture()
        f.scan(0, foreground: false)
        f.deliver(0, observed: 1, at: 1)
        let reopened = f.scan(200)
        XCTAssertEqual(f.requests.count, 2)
        XCTAssertNil(f.scanner.lastSystemCPUObservation)
        XCTAssertFalse(f.record(reopened))
        XCTAssertEqual(f.history.count, 0)
    }

    @MainActor
    func testReusedPIDOrChangedExecutableNeverInheritsStats() {
        for change in ["start", "path", "name", "uid"] {
            let f = Fixture()
            let entry = ProcessEntry(
                identity: .init(pid: f.pid, startedAtMicroseconds: change == "start" ? 1 : 0),
                name: "r", path: change == "path" ? "/old/r" : "", footprint: 0, cpuPercent: 0,
                uid: change == "uid" ? f.uid + 1 : f.uid, ppid: 0, killable: false,
                executableName: change == "name" ? "x" : "r"
            )
            f.scanner.seedSystemStatsForTesting([f.pid: (4096, 90)], executions: [ProcessExecution(entry)])
            let groups = f.scan(1)
            XCTAssertTrue(groups.isEmpty, change)
            XCTAssertFalse(f.scanner.lastMeasuredSystemCPUFresh, change)
            XCTAssertNil(f.scanner.lastSystemCPUObservation, change)
            XCTAssertFalse(f.record(groups), change)
        }
    }

    @MainActor
    func testThirtyMinuteSpacingCollisionKeepsAllRegularMetrics() {
        let f = Fixture()
        f.history.window = 1860
        f.history.minimumSpacing = 4
        for tick in [0.0, 3, 6, 9] {
            if tick == 3 { f.deliver(0, observed: 2, at: 2) }
            let groups = f.scan(tick)
            let rows = [ActivityHistory.Row(id: "user", name: "User", value: tick)]
            f.history.recordScan(at: f.time(tick), cpu: rows, gpu: (rows, 3),
                                 power: (rows, 3, .measuredCPUOnly))
            XCTAssertEqual(f.record(groups), tick == 3)
            if tick >= 3 {
                XCTAssertEqual(f.history.rows(for: .cpu, at: f.time(2))?.first?.value, 20)
            }
        }
        XCTAssertEqual(f.requests.count, 1)
        XCTAssertEqual(f.history.count, 3)
        for metric in [Metric.cpu, .gpu, .energy] {
            for tick in [0.0, 6] {
                XCTAssertEqual(f.history.rows(for: metric, at: f.time(tick))?.first?.value, tick)
            }
            for tick in [3.0, 9] { XCTAssertNil(f.history.rows(for: metric, at: f.time(tick))) }
        }
        XCTAssertNil(f.history.rows(for: .gpu, at: f.time(2)))
        XCTAssertNil(f.history.rows(for: .energy, at: f.time(2)))
    }
}
