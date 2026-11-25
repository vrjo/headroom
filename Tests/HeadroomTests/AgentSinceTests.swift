import Foundation
import XCTest
@testable import Headroom

final class AgentSinceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func chat(_ status: AgentStatus = .idle, activity: AgentActivity? = nil,
                      kind: AgentChat.Kind = .chat(.claude)) -> AgentChat {
        var chat = AgentChat(id: "a", kind: kind, project: nil, title: "Task", status: status,
                             rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1],
                             footprint: 0, cpuPercent: 0)
        chat.activity = activity
        return chat
    }

    func testFirstSightingHasNoSince() {
        for first in [chat(), chat(.busy), chat(activity: .waitingForUser)] {
            var memory = AgentGroupMemory()
            _ = memory.groups(for: [first], now: now)
            XCTAssertTrue(memory.since.isEmpty)
        }
    }

    func testGroupChangeSetsSince() {
        var memory = AgentGroupMemory()
        _ = memory.groups(for: [chat()], now: now)
        let changed = now.addingTimeInterval(60)
        _ = memory.groups(for: [chat(.busy)], now: changed)
        XCTAssertEqual(memory.since["a"], changed)
        _ = memory.groups(for: [], now: changed)
        XCTAssertTrue(memory.since.isEmpty)
        _ = memory.groups(for: [chat(.busy)], now: changed)
        XCTAssertTrue(memory.since.isEmpty)
    }

    func testHoldDoesNotResetSince() {
        var memory = AgentGroupMemory()
        _ = memory.groups(for: [chat()], now: now)
        let changed = now.addingTimeInterval(1)
        _ = memory.groups(for: [chat(.busy)], now: changed)
        XCTAssertEqual(memory.groups(for: [chat()], now: changed.addingTimeInterval(9))["a"], .working)
        XCTAssertEqual(memory.since["a"], changed)
        let idleAt = changed.addingTimeInterval(10)
        XCTAssertEqual(memory.groups(for: [chat()], now: idleAt)["a"], .idle)
        XCTAssertEqual(memory.since["a"], idleAt)
    }

    func testTextFormats() {
        XCTAssertNil(AgentsLayout.sinceText(minutes: nil))
        XCTAssertEqual(AgentsLayout.sinceText(minutes: 0), "seit <1 Min.")
        XCTAssertEqual(AgentsLayout.sinceText(minutes: 6), "seit 6 Min.")
        XCTAssertEqual(AgentsLayout.sinceText(minutes: 60), "seit 1 Std.")
        XCTAssertEqual(AgentsLayout.sinceText(minutes: 65), "seit 1 Std. 5 Min.")
        XCTAssertEqual(AgentsLayout.detail(chat(.busy, activity: .testing), cores: 8, sinceMinutes: 6),
                       "Testet · seit 6 Min.")
    }

    func testIdleShowsNothing() {
        var memory = AgentGroupMemory()
        _ = memory.groups(for: [chat(.busy)], now: now)
        let groups = memory.groups(for: [chat()], now: now.addingTimeInterval(60))
        XCTAssertTrue(AgentsLayout.sinceMinutes(since: memory.since, groups: groups,
                                              now: now.addingTimeInterval(420)).isEmpty)
        XCTAssertEqual(AgentsLayout.detail(chat(kind: .leftRunning), cores: 8, sinceMinutes: 6),
                       "Läuft weiter · kein Chat verbunden")
    }

    func testChangeAfterHeldReportHasNoSince() {
        var memory = AgentGroupMemory()
        _ = memory.groups(for: [chat()], now: now)
        _ = memory.groups(for: [chat(.busy)], now: now.addingTimeInterval(1))
        let resumed = now.addingTimeInterval(1201)
        XCTAssertEqual(memory.groups(for: [chat(activity: .waitingForUser)], now: resumed, resumed: true)["a"], .waiting)
        XCTAssertNil(memory.since["a"])
        XCTAssertNil(AgentsLayout.sinceText(minutes: AgentsLayout.sinceMinutes(
            since: memory.since, groups: ["a": .waiting], now: resumed)["a"]))
    }

    func testUnchangedAfterHeldReportKeepsSince() {
        var memory = AgentGroupMemory()
        _ = memory.groups(for: [chat()], now: now)
        let changed = now.addingTimeInterval(1)
        _ = memory.groups(for: [chat(.busy)], now: changed)
        let resumed = changed.addingTimeInterval(360)
        _ = memory.groups(for: [chat(.busy)], now: resumed, resumed: true)
        XCTAssertEqual(memory.since["a"], changed)
        XCTAssertEqual(AgentsLayout.sinceMinutes(since: memory.since, groups: ["a": .working], now: resumed), ["a": 6])
    }
}
