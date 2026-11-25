import XCTest
import SQLite3
@testable import Headroom

final class ExecutionPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000)

    func testMigrationKeepsExplicitZerosAndUnknownPreferences() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("preferences.json")
        try Data("""
        {"buildRates":{"codex":50,"claude":0},"weights":{"gemini":0},"other":{"kept":true}}
        """.utf8).write(to: path)

        let store = UsageFiles(directory: directory)
        let migrated = try await store.readPolicy()
        XCTAssertEqual(migrated.object, ["version": 1, "routineLow": 100, "mediumOpus": 20, "neonReview": 0])
        XCTAssertEqual(migrated.buildDisabled, [.claude])
        XCTAssertTrue(migrated.reviewDisabled.isEmpty)

        async let routine: Void = store.savePolicyShare(43, for: .routineLow)
        async let medium: Void = store.savePolicyShare(32, for: .mediumOpus)
        async let neon: Void = store.savePolicyShare(5, for: .neonReview)
        _ = try await (routine, medium, neon)
        let saved = try await store.readPolicy()
        XCTAssertEqual(saved.object, ["version": 1, "routineLow": 100, "mediumOpus": 32, "neonReview": 5])
        XCTAssertEqual(saved.buildDisabled, [.claude])
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        XCTAssertEqual(raw["buildRates"] as? [String: Int], ["codex": 50, "claude": 0])
        XCTAssertEqual(raw["other"] as? [String: Bool], ["kept": true])
    }

    func testDefaultsAndUnknownVersions() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = UsageFiles(directory: directory)
        let defaults = try await store.readPolicy()
        XCTAssertEqual(defaults.object, ["version": 1, "routineLow": 100, "mediumOpus": 20, "neonReview": 5])
        let path = directory.appendingPathComponent("preferences.json")
        let future = Data(#"{"executionPolicy":{"version":2}}"#.utf8)
        try future.write(to: path)
        do {
            try await store.savePolicyShare(80, for: .mediumOpus)
            XCTFail("Unknown policy versions must be preserved")
        } catch {
            XCTAssertEqual(try Data(contentsOf: path), future)
        }
    }

    func testNormalizationOnReadAndAssignment() throws {
        for (stored, expected) in [(0, 0), (1, 5), (5, 5), (7, 5), (8, 10), (10, 10), (100, 10)] {
            let preferences: [String: Any] = [
                ExecutionPolicy.key: ["version": 1, "routineLow": 3, "mediumOpus": 37, "neonReview": stored]
            ]
            let policy = try ExecutionPolicy(preferences: preferences)
            XCTAssertEqual(policy[.neonReview], expected, "stored neon \(stored)")
            XCTAssertEqual(policy[.routineLow], 100)
            XCTAssertEqual(policy[.mediumOpus], 37)
        }

        var policy = ExecutionPolicy.defaults
        XCTAssertEqual(policy[.routineLow], 100)
        XCTAssertEqual(policy[.mediumOpus], 20)
        XCTAssertEqual(policy[.neonReview], 5)
        policy[.routineLow] = 0
        XCTAssertEqual(policy[.routineLow], 100)
        policy[.mediumOpus] = 150
        XCTAssertEqual(policy[.mediumOpus], 100)
        policy[.mediumOpus] = -5
        XCTAssertEqual(policy[.mediumOpus], 0)
        policy[.neonReview] = 3
        XCTAssertEqual(policy[.neonReview], 5)
        policy[.neonReview] = 9
        XCTAssertEqual(policy[.neonReview], 10)
        policy[.neonReview] = 0
        XCTAssertEqual(policy.neonMode, .off)
        policy.neonMode = .ten
        XCTAssertEqual(policy[.neonReview], 10)
        XCTAssertEqual(ExecutionPolicy.NeonReviewMode.allCases.map(\.title), ["Aus", "5%", "10%"])
    }

    func testStoredV1ValuesAreMigratedOnReadAndPersisted() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("preferences.json")
        try Data("""
        {"executionPolicy":{"version":1,"routineLow":30,"mediumOpus":0,"neonReview":7,"extra":"kept"},\
        "buildRates":{"codex":50,"claude":0},"other":{"kept":true}}
        """.utf8).write(to: path)

        let store = UsageFiles(directory: directory)
        let policy = try await store.readPolicy()
        XCTAssertEqual(policy.object, ["version": 1, "routineLow": 100, "mediumOpus": 0, "neonReview": 5])
        XCTAssertEqual(policy.buildDisabled, [.claude])

        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        let stored = try XCTUnwrap(raw[ExecutionPolicy.key] as? [String: Any])
        XCTAssertEqual(stored["routineLow"] as? Int, 100)
        XCTAssertEqual(stored["mediumOpus"] as? Int, 0)
        XCTAssertEqual(stored["neonReview"] as? Int, 5)
        XCTAssertEqual(stored["extra"] as? String, "kept")
        XCTAssertEqual(raw["buildRates"] as? [String: Int], ["codex": 50, "claude": 0])
        XCTAssertEqual(raw["other"] as? [String: Bool], ["kept": true])

        // An explicit stored Neon 0 stays 0.
        try Data(#"{"executionPolicy":{"version":1,"routineLow":70,"mediumOpus":20,"neonReview":0}}"#.utf8).write(to: path)
        let off = try await store.readPolicy()
        XCTAssertEqual(off.object, ["version": 1, "routineLow": 100, "mediumOpus": 20, "neonReview": 0])
    }

    func testSliderValueAndNeonModeDriveComplementaryPreview() {
        var policy = ExecutionPolicy.defaults
        policy[.mediumOpus] = 21
        let preview = ExecutionPreview(policy: policy, cache: UsageCache(), now: now)
        let medium = preview.builders(for: .medium)
        XCTAssertEqual(medium[.opusMedium] ?? 0, 0.21, accuracy: 1e-9)
        XCTAssertEqual(medium[.sol] ?? 0, 0.79, accuracy: 1e-9)
        XCTAssertEqual(SubscriptionRouting.percentages(medium), [.opusMedium: 21, .sol: 79])
        XCTAssertEqual(preview.builders(for: .routine), [.solLow: 1])

        policy[.mediumOpus] = 0
        XCTAssertEqual(ExecutionPreview(policy: policy, cache: UsageCache(), now: now).builders(for: .medium), [.sol: 1])
        policy[.mediumOpus] = 100
        XCTAssertEqual(ExecutionPreview(policy: policy, cache: UsageCache(), now: now).builders(for: .medium),
                       [.opusMedium: 1])

        policy.neonMode = .off
        var reviews = ExecutionPreview(policy: policy, cache: UsageCache(), now: now)
        XCTAssertEqual(reviews.reviewers(after: [.codex]), [.opus: 1])
        XCTAssertEqual(reviews.reviewers(after: [.codex, .claude]), [.noIndependentReview: 1])
        policy.neonMode = .five
        reviews = ExecutionPreview(policy: policy, cache: UsageCache(), now: now)
        XCTAssertEqual(reviews.reviewers(after: [.codex]), [.opus: 0.95, .neon: 0.05])
        policy.neonMode = .ten
        reviews = ExecutionPreview(policy: policy, cache: UsageCache(), now: now)
        XCTAssertEqual(reviews.reviewers(after: [.codex]), [.opus: 0.9, .neon: 0.1])
        XCTAssertEqual(reviews.reviewers(after: [.claude]), [.astraMedium: 0.9, .neon: 0.1])
        XCTAssertEqual(reviews.reviewers(after: [.codex, .claude]), [.neon: 1])
    }

    func testSetupBindingsUpdatePreviewAndSurviveReload() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = UsageFiles(directory: directory)
        try await store.savePolicyShare(21, for: .mediumOpus)
        try await store.savePolicyShare(9, for: .neonReview)
        try await store.savePolicyShare(40, for: .routineLow)

        let reloaded = try await UsageFiles(directory: directory).readPolicy()
        XCTAssertEqual(reloaded.object, ["version": 1, "routineLow": 100, "mediumOpus": 21, "neonReview": 10])
        XCTAssertEqual(reloaded.neonMode, .ten)
        let preview = ExecutionPreview(policy: reloaded, cache: UsageCache(), now: now)
        XCTAssertEqual(SubscriptionRouting.percentages(preview.builders(for: .medium)), [.opusMedium: 21, .sol: 79])
    }

    func testConditionalRoutesAndIndependentReviews() {
        let preview = ExecutionPreview(policy: .defaults, cache: UsageCache(), now: now)
        XCTAssertEqual(preview.builders(for: .routine), [.solLow: 1])
        XCTAssertEqual(preview.builders(for: .medium), [.opusMedium: 0.2, .sol: 0.8])
        XCTAssertEqual(preview.builders(for: .visual), [.sonnet: 1])
        XCTAssertEqual(preview.builders(for: .integration), [.sol: 1])
        XCTAssertEqual(preview.reviewers(after: []), [.noIndependentReview: 1])
        XCTAssertEqual(preview.reviewers(after: [.codex]), [.opus: 0.95, .neon: 0.05])
        XCTAssertEqual(preview.reviewers(after: [.claude]), [.astraMedium: 0.95, .neon: 0.05])
        XCTAssertEqual(preview.reviewers(after: [.codex, .claude]), [.neon: 1])
        XCTAssertEqual(preview.reviewers(after: [.codex, .claude, .gemini]), [.noIndependentReview: 1])
        XCTAssertEqual(preview.reviewers(after: [.codex], waitingFollowUp: true), [.opus: 1])
    }

    func testQuotaAndExplicitBlocksAffectOnlyEligibleRoutes() throws {
        let cache = UsageCache(providers: [
            "claude": ProviderUsage(sampledAt: 1_990, windows: [
                UsageWindow(name: "Weekly", remaining: 50, resetsAt: 2_100, history: [])
            ])
        ])
        let paced = ExecutionPreview(policy: .defaults, cache: cache, now: now)
        XCTAssertEqual(paced.builders(for: .medium)[.opusMedium] ?? 0, 1.0 / 9.0, accuracy: 1e-9)

        var policy = try ExecutionPolicy(preferences: ["reviewRates": ["codex": 0, "gemini": 0]])
        policy[.mediumOpus] = 100
        let blocks = [
            QuotaBlock(provider: .claude, since: 1_990, reset: 2_001),
            QuotaBlock(provider: .codex, since: 1_985, reset: 2_000)
        ]
        let preview = ExecutionPreview(policy: policy, cache: cache, blocks: blocks, now: now)
        XCTAssertEqual(preview.builders(for: .medium), [.sol: 1])
        XCTAssertEqual(preview.builders(for: .visual), [.unscheduled: 1])
        XCTAssertEqual(preview.reviewers(after: [.codex]), [.noIndependentReview: 1])
        XCTAssertEqual(preview.reviewers(after: [.claude]), [.noIndependentReview: 1])
        XCTAssertEqual(preview.reviewers(after: [.codex, .claude]), [.noIndependentReview: 1])
    }

    func testReadOnlyControllerBlocks() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNil(QuotaBlock.read(from: file))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        let sql = """
        CREATE TABLE blocks(provider, reason, since, resets);
        INSERT INTO blocks VALUES ('codex','rejection',1990,NULL),('claude','rejection',1995,2050);
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let blocks = try XCTUnwrap(QuotaBlock.read(from: file))
        XCTAssertEqual(blocks.count, 2)
        XCTAssertNil(blocks.first(where: { $0.provider == .codex })?.reset)
        XCTAssertEqual(blocks.first(where: { $0.provider == .claude })?.reset, 2050)
    }

    func testRuntimeRegistryGroupsByModelLevelAndRoleAndUsesObservedWindow() throws {
        func job(_ id: String, start: Double, end: Double?, effort: String = "medium",
                 phase: SoloTaskPhase = .build) -> SoloActivity.Job {
            SoloActivity.Job(id: id, project: "Test", card: "", role: "sol", model: "gpt-6.2-sol",
                             effort: effort, host: "local", pid: 1, started: start, ended: end, phase: phase)
        }
        let history = SoloRuntimeSummary(jobs: [
            job("one", start: 90, end: 100), job("two", start: 100, end: 130),
            job("two", start: 105, end: 129), job("three", start: 130, end: 200, effort: "low"),
            job("four", start: 200, end: 220, phase: .review),
            job("running", start: 300, end: nil), job("future", start: 1_000, end: 2_001),
            job("reversed", start: 500, end: 499)
        ], now: now)
        let builds = try XCTUnwrap(history.rows.first { $0.id.role == .build && $0.id.effort == "medium" })
        XCTAssertEqual(builds.median, 20)
        XCTAssertEqual(builds.count, 2)
        XCTAssertEqual(history.rows.count, 3)
        XCTAssertEqual(history.window, Date(timeIntervalSince1970: 100)...Date(timeIntervalSince1970: 220))
    }
}
