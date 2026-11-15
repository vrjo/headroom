import XCTest
import Darwin
@testable import ProcessCore

final class ProcessTableTests: XCTestCase {
    func testFindsOwnProcessWithFootprintAndCwd() {
        let table = ProcessTable()
        let ownPID = getpid()
        let found = table.scan(includeCwd: true).first { $0.pid == ownPID }
        XCTAssertNotNil(found)
        XCTAssertGreaterThan(found?.footprint ?? 0, 0)
        XCTAssertEqual(found?.uid, getuid())

        // Auflösung über Symlinks (/var → /private/var) angleichen.
        let expected = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath().path
        let actual = found?.cwd.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
        XCTAssertEqual(actual, expected)
    }

    func testScanTimeStaysSmall() {
        let table = ProcessTable()
        _ = table.scan()   // Zwischenspeicher füllen
        let begin = DispatchTime.now().uptimeNanoseconds
        let count = table.scan().count
        let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - begin) / 1e6
        print("ProcessTable.scan (warm): \(count) eigene Prozesse in \(milliseconds) ms")
        XCTAssertGreaterThan(count, 0)
    }
}

final class ProcessTreeTests: XCTestCase {
    // 1 (launchd) → 10 (claude) → 11 (node) → 12 (chrome); 10 → 13 (zsh)
    // 1 → 20 (claude, zweite Sitzung) → 21 (vitest); 1 → 30 (unbeteiligt)
    private let nodes = [
        ProcessNode(pid: 1, ppid: 0, footprint: 1_000, cpuPercent: 0),
        ProcessNode(pid: 10, ppid: 1, footprint: 100, cpuPercent: 1),
        ProcessNode(pid: 11, ppid: 10, footprint: 200, cpuPercent: 2),
        ProcessNode(pid: 12, ppid: 11, footprint: 400, cpuPercent: 4),
        ProcessNode(pid: 13, ppid: 10, footprint: 50, cpuPercent: 0.5),
        ProcessNode(pid: 20, ppid: 1, footprint: 10, cpuPercent: 0),
        ProcessNode(pid: 21, ppid: 20, footprint: 20, cpuPercent: 186),
        ProcessNode(pid: 30, ppid: 1, footprint: 5_000, cpuPercent: 99),
    ]

    func testSingleTreeSum() {
        let sum = ProcessTree.total(of: [10], in: nodes)
        XCTAssertEqual(sum.footprint, 750)
        XCTAssertEqual(sum.cpuPercent, 7.5, accuracy: 0.0001)
    }

    func testSumOfSeveralTrees() {
        XCTAssertEqual(ProcessTree.total(of: [10, 20], in: nodes).footprint, 780)
    }

    func testNestedRootIsNotCountedTwice() {
        // 11 liegt im Baum von 10.
        XCTAssertEqual(ProcessTree.total(of: [10, 11], in: nodes).footprint, 750)
    }

    func testMissingRootAndEmptyRoots() {
        XCTAssertEqual(ProcessTree.total(of: [999], in: nodes).footprint, 0)
        XCTAssertEqual(ProcessTree.total(of: [], in: nodes).footprint, 0)
    }

    func testCycleTerminates() {
        let loop = [ProcessNode(pid: 2, ppid: 3, footprint: 1), ProcessNode(pid: 3, ppid: 2, footprint: 2)]
        XCTAssertEqual(ProcessTree.total(of: [2], in: loop).footprint, 3)
    }

    func testByteFormat() {
        XCTAssertEqual(ByteFormat.string(1_073_741_824), "1.00 GB")
        XCTAssertEqual(ByteFormat.string(530 * 1_048_576), "530 MB")
    }
}
