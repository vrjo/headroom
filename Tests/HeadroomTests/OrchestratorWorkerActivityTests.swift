import Foundation
import XCTest
@testable import Headroom

final class OrchestratorWorkerActivityTests: XCTestCase {
    private let now: TimeInterval = 1_800_000_000
    private let first = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    private let second = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
    private let third = UUID(uuidString: "00000000-0000-4000-8000-000000000003")!

    private func json(id: UUID? = nil, overriding fields: [String: Any] = [:]) throws -> Data {
        let payload: [String: Any] = [
            "version": 1, "run_id": (id ?? first).uuidString,
            "worktree": "/Users/example/.t3/worktrees/Projekt Eins/karte-7",
            "phase": "build", "provider": "claude", "model": "sonnet", "effort": "high",
            "started_at": now - 31.5, "updated_at": now - 1, "location": "mac", "fallback": false
        ]
        return try JSONSerialization.data(withJSONObject: payload.merging(fields) { _, value in value })
    }

    private func decode(_ fields: [String: Any] = [:]) throws -> OrchestratorWorkerStatus {
        try JSONDecoder().decode(OrchestratorWorkerStatus.self, from: json(overriding: fields))
    }

    private func withDirectory(_ test: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try test(directory)
    }

    private func write(_ id: UUID, in directory: URL, overriding fields: [String: Any] = [:]) throws -> URL {
        let file = directory.appendingPathComponent(id.uuidString + ".json")
        try json(id: id, overriding: fields).write(to: file)
        return file
    }

    func testDecodesBuildReviewAndGateLabels() throws {
        let build = try decode()
        XCTAssertEqual(build.id, first)
        XCTAssertEqual(build.activityLabel, "Claude Sonnet High baut")
        XCTAssertEqual(build.projectLabel, "Projekt Eins")
        XCTAssertEqual(build.worktreeLabel, "karte-7")
        XCTAssertEqual(build.elapsedSeconds(at: now), 31)
        XCTAssertNil(build.fallbackLabel)

        let review = try decode(["phase": "review", "provider": "codex", "model": "gpt-6.2-sol",
                                 "effort": "medium", "worktree": "/Users/example/Headroom",
                                 "location": "mbp", "fallback": true])
        XCTAssertEqual(review.activityLabel, "Codex Sol Medium prüft")
        XCTAssertEqual(review.projectLabel, "Headroom")
        XCTAssertEqual(review.location.label, "MacBook Pro")
        XCTAssertEqual(review.fallbackLabel, "Fallback")

        let gate = try decode(["phase": "gate", "provider": NSNull(), "model": NSNull(), "effort": NSNull()])
        XCTAssertEqual(gate.activityLabel, "Gate läuft")
        XCTAssertEqual(gate.location.label, "Mac")
    }

    func testRejectsMalformedFields() {
        let invalid: [[String: Any]] = [
            ["version": 2], ["run_id": "bad"], ["phase": "other"], ["location": "remote"],
            ["provider": "other"], ["provider": NSNull()], ["model": NSNull()], ["model": ""],
            ["effort": NSNull()], ["effort": 1], ["fallback": "false"],
            ["worktree": "Project/worktree"], ["worktree": "/Project/../worktree"],
            ["worktree": "/Project//worktree"], ["updated_at": now - 32], ["started_at": -1]
        ]
        for fields in invalid {
            XCTAssertThrowsError(try decode(fields), "Accepted malformed status: \(fields)")
        }
    }

    func testScoutAndCritiqueKeepWorkerDetails() throws {
        let scout = try decode(["phase": "scout", "provider": "agy", "model": "gemini-4-neon-high",
                                "effort": "high", "location": "mbp", "worker_pid": 89, "task_id": "task-1"])
        XCTAssertEqual(scout.activityLabel, "Antigravity Neon High sucht")
        XCTAssertEqual(scout.taskID, "task-1")
        XCTAssertEqual(scout.workerPID, 89)
        XCTAssertEqual(scout.subagent.tool, .agy)
        XCTAssertEqual(scout.subagent.host, "Pro")
        XCTAssertEqual(scout.subagent.workerRole, "Scout")
        XCTAssertEqual(scout.run.effort, .high)
        XCTAssertEqual(scout.run.workerName, "Scout")

        let critique = try decode(["phase": "critique", "ended_at": now - 1, "status": "completed"])
        XCTAssertEqual(critique.activityLabel, "Claude Sonnet High prüft Spec")
        XCTAssertEqual(critique.subagent.finishedAt, now - 1)
        XCTAssertEqual(critique.subagent.workerRole, "Critique")
        XCTAssertEqual(critique.status, "completed")
        XCTAssertFalse(critique.run.running)
    }

    func testHistoryUsesCompletionTimeAndExcludesLiveAndExpiredFiles() throws {
        try withDirectory { directory in
            _ = try write(first, in: directory, overriding: ["ended_at": now - 1])
            _ = try write(second, in: directory)
            _ = try write(third, in: directory, overriding: ["started_at": now - 60, "ended_at": now - 45])
            XCTAssertEqual(OrchestratorWorkerSnapshot.readHistory(directory: directory, now: now, window: 30)
                .workers.map(\.id), [first])
            XCTAssertEqual(OrchestratorWorkerSnapshot.read(directory: directory, now: now).workers.map(\.id), [second])
        }
    }

    func testSnapshotExpiresAtTTLAndRejectsFutureUpdates() throws {
        try withDirectory { directory in
            _ = try write(first, in: directory, overriding: ["updated_at": now - 14.75])
            _ = try write(second, in: directory, overriding: ["updated_at": now - 15])
            _ = try write(third, in: directory, overriding: ["updated_at": now + 0.1])
            let snapshot = OrchestratorWorkerSnapshot.read(directory: directory, now: now)
            XCTAssertEqual(snapshot.now, now)
            XCTAssertEqual(snapshot.workers.map(\.id), [first])
        }
    }

    func testAttachedWorkerStaysStandaloneUntilItsExpandedParentRendersIt() throws {
        let air = try decode(["provider": "codex", "model": "gpt-6.2-sol", "effort": "medium"])
        let pro = try decode(["run_id": second.uuidString, "location": "mbp"])
        let ended = try decode(["run_id": third.uuidString, "ended_at": now - 1])
        let workers = [air, pro, ended]
        let parent = AgentChat(id: "agy-desktop:air", kind: .chat(.agy), project: nil, title: "Air chat",
                               status: .idle, rootPID: 0, rootStartMicroseconds: 0, memberPIDs: [],
                               footprint: 0, cpuPercent: 0, role: .main, runningAgents: 2,
                               subagents: [air.subagent, pro.subagent])
        let chatIDs = [first: parent.id, second: parent.id]

        func standalone(_ tab: AgentsTab, parentVisible: Bool, expanded: Set<String>) -> [UUID] {
            let matching = OrchestratorWorkerActivity.liveWorkers(workers, tab: tab, localDevice: "Air")
            let rows = AgentsLayout.rows(parentVisible ? [parent] : [], groups: [:], expanded: expanded, frozen: nil)
            return OrchestratorWorkerActivity.standaloneWorkers(matching, chatIDs: chatIDs, rows: rows,
                                                                expanded: expanded).map(\.id)
        }
        XCTAssertEqual(standalone(.all, parentVisible: true, expanded: []), [first, second])
        XCTAssertEqual(standalone(.all, parentVisible: true, expanded: [parent.id]), [])
        XCTAssertEqual(standalone(.all, parentVisible: false, expanded: [parent.id]), [first, second])
        XCTAssertEqual(OrchestratorWorkerActivity.standaloneWorkers(
            [air], chatIDs: chatIDs, rows: [.chat(parent)], expanded: [parent.id]).map(\.id), [first])
        XCTAssertEqual(standalone(.local, parentVisible: true, expanded: []), [first])
        XCTAssertEqual(standalone(.host("mbp"), parentVisible: false, expanded: [parent.id]), [second])

        let matchingPro = OrchestratorWorkerActivity.liveWorkers(workers, tab: .local, localDevice: "Pro")
        XCTAssertEqual(matchingPro.map(\.id), [second])
        let counts = AgentsLayout.toolCounts(local: [], remote: [], orchestratorWorkers: matchingPro)
        XCTAssertEqual(counts.first { $0.tool == .claude }?.count, 1)
        XCTAssertEqual(counts.first { $0.tool == .codex }?.count, 0)
    }

    func testPollingOrdersWorkersAndDropsRemovedOrInvalidEntries() throws {
        try withDirectory { directory in
            let remote = try write(third, in: directory, overriding: ["started_at": now - 60, "location": "mbp"])
            let invalidated = try write(second, in: directory)
            _ = try write(first, in: directory)
            let mismatched = UUID().uuidString + ".json"
            try json().write(to: directory.appendingPathComponent(mismatched))
            try json().write(to: directory.appendingPathComponent("status.json"))

            let initial = OrchestratorWorkerSnapshot.read(directory: directory, now: now)
            XCTAssertEqual(initial.workers.map(\.id), [third, first, second])
            XCTAssertEqual(initial.workers.filter { $0.location.matches(.all) }.map(\.id), [third, first, second])
            XCTAssertEqual(initial.workers.filter { $0.location.matches(.local, localDevice: "Air") }.map(\.id), [first, second])
            XCTAssertEqual(initial.workers.filter { $0.location.matches(.host("mac")) }.map(\.id), [first, second])
            XCTAssertEqual(initial.workers.filter { $0.location.matches(.host("mbp")) }.map(\.id), [third])
            XCTAssertTrue(initial.workers.filter { $0.location.matches(.host("other")) }.isEmpty)

            try FileManager.default.removeItem(at: remote)
            try Data("{".utf8).write(to: invalidated)
            let next = OrchestratorWorkerSnapshot.read(directory: directory, now: now + 1)
            XCTAssertEqual(next.workers.map(\.id), [first])
            XCTAssertEqual(next.workers.first?.elapsedSeconds(at: next.now), 32)

            let missing = OrchestratorWorkerSnapshot.read(directory: directory.appendingPathComponent("missing"), now: now)
            XCTAssertTrue(missing.workers.isEmpty)
        }
    }
}
