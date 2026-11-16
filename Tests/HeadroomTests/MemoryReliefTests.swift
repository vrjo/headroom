import XCTest
@testable import Headroom

final class MemoryReliefTests: XCTestCase {
    private var queue: [(delay: TimeInterval, work: () -> Void)] = []
    private var relieved = 0

    private func makeRelief() -> MemoryRelief {
        MemoryRelief(
            relieve: { [unowned self] in relieved += 1 },
            enqueue: { [unowned self] delay, work in queue.append((delay, work)) }
        )
    }

    func testScheduledReliefRunsOnceAfterDelay() {
        let relief = makeRelief()
        relief.schedule(after: 3)
        XCTAssertEqual(queue.map(\.delay), [3])
        XCTAssertTrue(relief.pending)
        XCTAssertEqual(relieved, 0)
        queue[0].work()
        XCTAssertEqual(relieved, 1)
        XCTAssertFalse(relief.pending)
        queue[0].work()
        XCTAssertEqual(relieved, 1, "dieselbe Planung darf nicht zweimal freigeben")
    }

    func testNewScheduleReplacesWaitingOne() {
        let relief = makeRelief()
        relief.schedule(after: 30)
        relief.schedule(after: 3)
        queue[0].work()
        XCTAssertEqual(relieved, 0, "die ältere Planung ist ersetzt")
        queue[1].work()
        XCTAssertEqual(relieved, 1)
    }

    func testCancelPreventsRelief() {
        let relief = makeRelief()
        relief.schedule(after: 3)
        relief.cancel()
        XCTAssertFalse(relief.pending)
        queue[0].work()
        XCTAssertEqual(relieved, 0)
    }

    func testCancelThenScheduleStillWorks() {
        let relief = makeRelief()
        relief.schedule(after: 3)
        relief.cancel()
        relief.schedule(after: 3)
        queue[0].work()
        XCTAssertEqual(relieved, 0)
        queue[1].work()
        XCTAssertEqual(relieved, 1)
    }

    func testRealReliefIsCallableWithoutCrash() {
        let relief = MemoryRelief()
        let exp = expectation(description: "relieved")
        relief.schedule(after: 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { exp.fulfill() }
        wait(for: [exp], timeout: 2)
        XCTAssertFalse(relief.pending)
    }
}
