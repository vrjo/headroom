import Darwin
import Foundation
import XCTest
@testable import Headroom

final class SoloActivityTests: XCTestCase {
    func testActiveReturnsOnlyValidJSONJobForRunningProcess() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let model = "gpt-6.2-sol"
        let pid = getpid()

        func writeJob(id: String, pid: Int32, fileName: String, ended: Double? = nil,
                      parent: String? = nil, phase: String? = nil) throws {
            var job: [String: Any] = [
                "id": id,
                "project": "Headroom",
                "card": "activity-tests",
                "role": "sol",
                "model": model,
                "effort": "low",
                "host": "mbp",
                "pid": pid
            ]
            job["ended"] = ended
            job["parentThread"] = parent
            job["phase"] = phase
            try JSONSerialization.data(withJSONObject: job)
                .write(to: directory.appendingPathComponent(fileName))
        }

        try writeJob(id: "active", pid: pid, fileName: "active.json")
        try writeJob(id: "finished", pid: pid, fileName: "finished.json", ended: Date().timeIntervalSince1970 - 10)
        try Data("{".utf8).write(to: directory.appendingPathComponent("malformed.json"))
        try writeJob(id: "temporary", pid: pid, fileName: "temporary.tmp")
        try writeJob(id: "negative-pid", pid: -1, fileName: "negative-pid.json")

        let jobs = SoloActivity.active(in: directory)

        XCTAssertEqual(jobs.map(\.id), ["active"])
        let job = try XCTUnwrap(jobs.first)
        XCTAssertEqual(job.model, model)
        XCTAssertEqual(job.host, "mbp")
        XCTAssertEqual(SoloActivity.active(in: directory, history: true).map(\.id), ["finished"])

        let now = Date().timeIntervalSince1970
        try writeJob(id: "active", pid: pid, fileName: "active-finished.json", ended: now - 1)
        try writeJob(id: "expired", pid: pid, fileName: "expired-live.json", parent: "parent", phase: "build")
        try writeJob(id: "expired", pid: pid, fileName: "expired.json", ended: now - HistoryBuilder.window,
                     parent: "parent", phase: "build")
        try writeJob(id: "future", pid: pid, fileName: "future.json", ended: now + 1,
                     parent: "parent", phase: "test")
        let combined = SoloActivity.jobs(live: directory, history: directory, now: now)
        XCTAssertEqual(combined.map(\.id), ["active", "finished"])
        XCTAssertEqual(combined.first?.ended, now - 1)
        XCTAssertEqual(combined.lastFinishedPhases.mapValues(\.id), ["parent": "expired"])
        XCTAssertEqual(combined.lastFinishedPhases["parent"]?.taskPhase, .build)
    }

    func testLastFinishedPhasesUseLatestKnownPhaseForEachExactParent() {
        func job(_ id: String, _ parent: String?, _ phase: SoloTaskPhase?, ended: TimeInterval?) -> SoloActivity.Job {
            var job = makeJob(id, ended: ended, phase: phase)
            job.parentThread = parent
            return job
        }
        let jobs = [
            job("old", "first", .plan, ended: 20),
            job("new", "first", .test, ended: 30),
            job("tie", "first", .review, ended: 30),
            job("unknown", "first", nil, ended: 40),
            job("unfinished", "first", .build, ended: nil),
            job("unassigned", nil, .image, ended: 45),
            job("second", "second", .plan, ended: 25)
        ]
        let expected = ["first": "tie", "second": "second"]
        XCTAssertEqual(SoloActivity.lastFinishedPhases(in: jobs, now: 50).mapValues(\.id), expected)
        XCTAssertEqual(SoloActivity.lastFinishedPhases(in: jobs.reversed(), now: 50).mapValues(\.id), expected)
    }

    // MARK: Phase

    private func decode(_ extra: [String: Any] = [:]) throws -> SoloActivity.Job {
        var object: [String: Any] = [
            "id": "job", "project": "Headroom", "card": "plain", "role": "sol",
            "model": "gpt-6.2-sol", "effort": "low", "host": "mbp", "pid": getpid()
        ]
        for (key, value) in extra { object[key] = value }
        return try JSONDecoder().decode(SoloActivity.Job.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func makeJob(_ id: String = "job", card: String = "plain", role: String = "sol",
                         started: Double? = 10, ended: Double? = nil, phase: SoloTaskPhase? = nil,
                         host: String = "mbp", pid: Int32 = getpid(),
                         taskLabel: String? = nil, phaseInvalid: Bool = false) -> SoloActivity.Job {
        SoloActivity.Job(id: id, project: "Headroom", card: card, role: role, model: "gpt-6.2-sol",
                         effort: "low", host: host, pid: pid, parentThread: nil,
                         started: started, ended: ended, taskLabel: taskLabel, phase: phase,
                         phaseInvalid: phaseInvalid)
    }

    func testDecodesPhaseAndToleratesForeignValues() throws {
        XCTAssertNil(try decode().phase)
        XCTAssertFalse(try decode().phaseInvalid)
        XCTAssertEqual(try decode(["phase": "review"]).phase, .review)
        XCTAssertFalse(try decode(["phase": "review"]).phaseInvalid)
        XCTAssertEqual(try decode(["phase": " Image "]).phase, .image)
        for phase in SoloTaskPhase.allRawValues {
            XCTAssertEqual(try decode(["phase": phase]).phase?.rawValue, phase)
            XCTAssertFalse(try decode(["phase": phase]).phaseInvalid)
        }
        for foreign in ["unknown", "", "deploy"] as [Any] {
            let job = try decode(["phase": foreign])
            XCTAssertNil(job.phase)
            XCTAssertNil(job.taskPhase)
            XCTAssertTrue(job.phaseInvalid)
            XCTAssertEqual(job.id, "job")
        }
        for foreign in [5, NSNull(), ["x"]] as [Any] {
            let job = try decode(["phase": foreign])
            XCTAssertNil(job.phase)
            XCTAssertTrue(job.phaseInvalid)
            XCTAssertEqual(job.id, "job")
        }
        XCTAssertNil(try decode(["phase": 5]).phase)
        XCTAssertNil(try decode(["phase": NSNull()]).phase)
        XCTAssertNil(try decode(["phase": ["x"]]).phase)
        let old = try decode(["card": "@plan"])
        XCTAssertNil(old.phase)
        XCTAssertFalse(old.phaseInvalid)
        XCTAssertEqual(old.taskPhase, .plan)
    }

    func testInvalidPhaseKeepsJobReadableAndBadgeNeutral() throws {
        let foreignValues = ["unknown", "", "deploy", 5, NSNull(), ["x"]] as [Any]
        for foreign in foreignValues {
            for card in ["@arbeit", "@plan", "@design-review", "plan: layout"] {
                let job = try decode(["phase": foreign, "card": card])
                XCTAssertEqual(job.id, "job")
                XCTAssertEqual(job.card, card)
                XCTAssertTrue(job.phaseInvalid)
                XCTAssertNil(job.taskPhase, card)
                XCTAssertNil(SoloWorker(job: job, parentName: nil).taskBadge, card)
            }
            let labelled = try decode(["phase": foreign, "taskLabel": "review diff"])
            XCTAssertNil(labelled.taskPhase)
        }
        // Missing key: legacy derivation stays available.
        XCTAssertEqual(try decode(["card": "@arbeit"]).taskPhase, .build)
        XCTAssertEqual(try decode(["taskLabel": "review diff"]).taskPhase, .review)
        // Programmatic jobs follow the same rule.
        XCTAssertNil(makeJob(card: "@arbeit", phaseInvalid: true).taskPhase)
        XCTAssertEqual(makeJob(card: "@arbeit").taskPhase, .build)
        XCTAssertEqual(makeJob(card: "@arbeit", phase: .test, phaseInvalid: false).taskPhase, .test)
    }

    func testLegacyPhaseFromKnownSuffixesAndSafePrefixes() {
        let cases: [(String, SoloTaskPhase?)] = [
            ("@visual", .image), ("Headroom @visual-checkpoint", .image), ("x @design-review", .image),
            ("@plan", .plan), ("Feed @plan", .plan),
            ("@reviews", .review), ("@richtung", .review), ("@astra-high", .review), ("@neon", .review),
            ("@arbeit", .build), ("Phase badge @arbeit", .build),
            ("plan: layout", .plan), ("build: footer", .build), ("review: diff", .review),
            ("image: icon", .image), ("test: suite", .test),
            ("plain", nil), ("mail@arbeit", nil), ("@arbeitx", nil), ("planner: x", nil), ("", nil)
        ]
        for (card, expected) in cases {
            XCTAssertEqual(SoloTaskPhase.legacy(card: card), expected, card)
            XCTAssertEqual(makeJob(card: card).taskPhase, expected, card)
        }
        // Name oder Rolle allein ergeben nie eine Phase.
        for role in ["neon", "sonnet", "opus", "sol", "astra"] {
            XCTAssertNil(makeJob(card: "plain", role: role).taskPhase, role)
        }
    }

    func testLegacyPhaseFromSafeTaskLabelOnGenericCard() throws {
        let cases: [(String?, SoloTaskPhase?)] = [
            ("plan layout", .plan), ("implement footer", .build), ("review diff", .review),
            ("test suite", .test),
            ("fix bug", nil), ("review password", nil), ("nonsense words here", nil), ("", nil), (nil, nil)
        ]
        for (label, expected) in cases {
            XCTAssertEqual(SoloTaskPhase.legacy(taskLabel: label), expected, label ?? "nil")
            XCTAssertEqual(makeJob(card: "plain", taskLabel: label).taskPhase, expected, label ?? "nil")
        }
        // Never derived from the model or the role.
        XCTAssertNil(makeJob(card: "plain", role: "neon").taskPhase)
        // A known card marker keeps priority over the label.
        XCTAssertEqual(makeJob(card: "@arbeit", taskLabel: "review diff").taskPhase, .build)
        // The canonical feed phase keeps priority over the label.
        XCTAssertEqual(makeJob(card: "plain", phase: .image, taskLabel: "review diff").taskPhase, .image)

        let badge = try XCTUnwrap(SoloWorker(job: makeJob(card: "plain", taskLabel: "plan layout"), parentName: nil).taskBadge)
        XCTAssertEqual(badge.phase, .plan)
        XCTAssertEqual(badge.topic, "Planung layout")
    }

    func testExplicitFeedPhaseIsAuthoritativeOverCardMarkers() throws {
        // The producer sets image only after images were actually handed over.
        XCTAssertEqual(makeJob(card: "@design-review", phase: .review).taskPhase, .review)
        XCTAssertEqual(makeJob(card: "@visual-checkpoint", phase: .review).taskPhase, .review)
        XCTAssertEqual(makeJob(card: "@design-review", phase: .image).taskPhase, .image)
        XCTAssertEqual(makeJob(card: "@visual-checkpoint", phase: .image).taskPhase, .image)
        XCTAssertEqual(makeJob(card: "plain", phase: .image).taskPhase, .image)
        // Without the key the legacy marker still applies.
        XCTAssertEqual(makeJob(card: "@design-review").taskPhase, .image)
        XCTAssertEqual(makeJob(card: "@visual-checkpoint").taskPhase, .image)
        XCTAssertEqual(makeJob(card: "@neon", phase: .review).taskPhase, .review)
        XCTAssertEqual(makeJob(card: "@visual", phase: .build).taskPhase, .build)
        XCTAssertEqual(makeJob(card: "plain", phase: .test).taskPhase, .test)

        XCTAssertEqual(try decode(["card": "@design-review", "phase": "review"]).taskPhase, .review)
        XCTAssertEqual(try decode(["card": "@design-review", "phase": "image"]).taskPhase, .image)
        XCTAssertEqual(try decode(["card": "@design-review"]).taskPhase, .image)
        let review = try XCTUnwrap(SoloWorker(job: makeJob(card: "@design-review", phase: .review), parentName: nil).taskBadge)
        XCTAssertEqual(review.phase, .review)
        let image = try XCTUnwrap(SoloWorker(job: makeJob(card: "@design-review", phase: .image), parentName: nil).taskBadge)
        XCTAssertEqual(image.phase, .image)
    }

    // MARK: Badge

    func testTaskBadgeIsDeterministicAndOnlyForUnfinishedJobsWithPhase() throws {
        let worker = SoloWorker(job: makeJob(card: "@arbeit"), parentName: nil)
        let badge = try XCTUnwrap(worker.taskBadge)
        XCTAssertEqual(badge.id, "solo:job")
        XCTAssertEqual(badge.phase, .build)
        XCTAssertEqual(badge.modelInfo, worker.model)
        XCTAssertEqual(badge.topic, worker.taskLabel.flatMap { $0.isEmpty ? nil : $0 })
        XCTAssertEqual(badge.help == nil, badge.topic == nil)
        XCTAssertEqual(worker.taskBadge, badge)

        XCTAssertNil(SoloWorker(job: makeJob(card: "@arbeit", ended: 20), parentName: nil).taskBadge)
        XCTAssertNil(SoloWorker(job: makeJob(card: "plain"), parentName: nil).taskBadge)
        let explicit = try XCTUnwrap(SoloWorker(job: makeJob(card: "plain", phase: .test), parentName: nil).taskBadge)
        XCTAssertEqual(explicit.phase, .test)
    }

    func testRunningTaskBadgesFilterAndSortStably() {
        func worker(_ job: SoloActivity.Job) -> SoloWorker { SoloWorker(job: job, parentName: nil) }
        let workers = [
            worker(makeJob("b", started: 20, phase: .build)),
            worker(makeJob("a2", started: 10, phase: .plan)),
            worker(makeJob("a", started: 10, phase: .review)),
            worker(makeJob("c", started: nil, phase: .image)),
            worker(makeJob("done", started: 5, ended: 30, phase: .build)),
            worker(makeJob("nophase", started: 1)),
            worker(makeJob("dead", started: 2, phase: .build, host: "mac", pid: Int32.max))
        ]
        let expected = ["solo:a", "solo:a2", "solo:b", "solo:c"]
        XCTAssertEqual(SoloWorker.runningTaskBadges(workers, localDevice: "Air").map(\.id), expected)
        XCTAssertEqual(SoloWorker.runningTaskBadges(workers.reversed(), localDevice: "Air").map(\.id), expected)
        XCTAssertEqual(SoloWorker.runningTaskBadges(workers, localDevice: "Air").map(\.phase),
                       [.review, .plan, .build, .image])
        XCTAssertTrue(SoloWorker.runningTaskBadges([], localDevice: "Air").isEmpty)
    }

    func testChatDefaultsToNoSoloTaskBadges() {
        let chat = AgentChat(id: "x", kind: .chat(.codex), project: nil, title: "", status: nil,
                             rootPID: 0, rootStartMicroseconds: 0, memberPIDs: [], footprint: 0, cpuPercent: 0)
        XCTAssertTrue(chat.soloTaskBadges.isEmpty)
    }
}

private extension SoloTaskPhase {
    static let allRawValues = ["plan", "build", "review", "image", "test"]
}
