import XCTest
@testable import Headroom

final class ClaudeWorkerRoleDisplayTests: XCTestCase {
    private let owner = "claude:1:2"

    private func run(_ role: String? = nil, owner: String = "claude:1:2") -> ObservedRun {
        ObservedRun(key: "run", tool: .codex, ownerID: owner, start: 10, pid: 1,
                    argvModel: "Sol", argvEffort: .medium, workerRole: role)
    }

    func testLedgerToTitleAndTrack() throws {
        for role in ["Build", "Review", "Diagnosis", "Research"] {
            var ledger = RunLedger()
            ledger.observe([run(" \(role.lowercased()) ")], at: 11)
            let agent = try XCTUnwrap(ledger.agents(owner: owner).running.first)
            let title = AgentsLayout.agentTitle(agent)
            XCTAssertEqual(title.name, role)
            XCTAssertEqual(title.rest, "Codex Sol medium")
            let runs = ledger.runs(owner: owner, now: 11)
            let lane = try XCTUnwrap(HistoryBuilder.workerLanes(runs, now: 11).first)
            XCTAssertTrue(lane.trackDetails.contains(" · \(role) · Sol · Medium"))
        }
    }

    func testRolePersistsAcrossRefreshAndCompletion() {
        var ledger = RunLedger()
        ledger.observe([run()], at: 11)
        ledger.observe([run("Review")], at: 12)
        ledger.observe([run()], at: 13)
        XCTAssertEqual(ledger.agents(owner: owner).running.first?.workerRole, "Review")
        ledger.observe([], at: 14)
        XCTAssertEqual(ledger.agents(owner: owner).past.first?.workerRole, "Review")
        XCTAssertEqual(ledger.runs(owner: owner, now: 14).first?.workerName, "Review")
    }

    func testGenericAndNativeTitles() throws {
        for observed in [run(), run("Please build"), run("Build", owner: "codex-run:1:2")] {
            var ledger = RunLedger()
            ledger.observe([observed], at: 11)
            let agent = try XCTUnwrap(ledger.agents(owner: observed.ownerID).running.first)
            let title = AgentsLayout.agentTitle(agent)
            XCTAssertEqual(title.name, "Codex")
            XCTAssertEqual(title.rest, "Sol medium")
        }
        let native = SubagentInfo(id: "agent", type: "Explore", description: "Review")
        XCTAssertEqual(AgentsLayout.agentTitle(native).name, "Explore")
    }
}
