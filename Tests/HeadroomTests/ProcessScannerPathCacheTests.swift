import XCTest
@testable import Headroom

final class ProcessScannerPathCacheTests: XCTestCase {
    func testCachesPathsByProcessIdentityAndEvictsExitedProcesses() {
        var cache = ProcessPathCache()
        let original = ProcessIdentity(pid: 37, startedAtMicroseconds: 100)
        let reused = ProcessIdentity(pid: 37, startedAtMicroseconds: 200)
        let survivor = ProcessIdentity(pid: 38, startedAtMicroseconds: 100)
        var lookups: [pid_t] = []
        func lookup(_ pid: pid_t) -> String {
            lookups.append(pid)
            return "/path/\(lookups.count)"
        }

        XCTAssertEqual(cache.path(for: original, lookup: lookup), "/path/1")
        XCTAssertEqual(cache.path(for: original, lookup: lookup), "/path/1")
        XCTAssertEqual(cache.path(for: reused, lookup: lookup), "/path/2")
        XCTAssertEqual(cache.path(for: survivor, lookup: lookup), "/path/3")
        cache.retain([reused, survivor])
        XCTAssertEqual(cache.path(for: reused, lookup: lookup), "/path/2")
        XCTAssertEqual(cache.path(for: survivor, lookup: lookup), "/path/3")
        XCTAssertEqual(cache.path(for: original, lookup: lookup), "/path/4")
        XCTAssertEqual(lookups, [37, 37, 38, 37])
    }
}
