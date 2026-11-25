import Foundation
import XCTest
@testable import Headroom

final class SubscriptionUsageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86_400

    func testWeeklyForecastUsesActualResetAndAverageSincePeriodStart() throws {
        let reset = now + 3 * day
        let week = WeeklyUsage(usage: usage(weekly: 70, reset: reset, sampledAt: now - 600), now: now)
        XCTAssertEqual(week.status, .current)
        XCTAssertEqual(week.reset, reset)
        XCTAssertEqual(week.used, 30)
        XCTAssertEqual(try XCTUnwrap(week.targetNow), 400.0 / 7, accuracy: 0.00001)
        XCTAssertLessThan(try XCTUnwrap(week.targetAtSample), try XCTUnwrap(week.targetNow))
        guard case .remaining(let remaining) = week.forecast else { return XCTFail("Expected quota at reset") }
        XCTAssertEqual(remaining, 100 - 30 * 7 * day / (4 * day - 600), accuracy: 0.00001)

        let fast = WeeklyUsage(usage: usage(weekly: 25, reset: reset), now: now)
        XCTAssertEqual(fast.forecast, .depleted(reset - 7 * day + 4 * day / 0.75))
        let exact = WeeklyUsage(usage: usage(weekly: 50, reset: now + 3.5 * day), now: now)
        XCTAssertEqual(exact.forecast, .remaining(0))
    }

    func testWeeklyMissingExpiredChangingAndStaleWindows() throws {
        XCTAssertEqual(WeeklyUsage(usage: nil, now: now).status, .missing)
        XCTAssertEqual(WeeklyUsage(usage: usage(weekly: 45, reset: nil), now: now).status, .resetUnknown)
        XCTAssertEqual(WeeklyUsage(usage: usage(weekly: 45, reset: now + day, sampledAt: now + 1),
                                  now: now).status, .missing)

        let stale = WeeklyUsage(usage: usage(weekly: 45, reset: now + day, sampledAt: now - 901), now: now)
        XCTAssertEqual(stale.status, .stale)
        XCTAssertEqual(stale.used, 55)
        XCTAssertNil(stale.forecast)
        XCTAssertFalse(stale.overWeeklyPace)

        let expired = WeeklyUsage(usage: usage(weekly: 0, reset: now, sampledAt: now - 1), now: now)
        XCTAssertEqual(expired.status, .resetPassed)
        XCTAssertNil(expired.used)
        let movedReset = now + 7 * day - 60
        let old = WeeklyUsage(usage: usage(weekly: 0, reset: movedReset, sampledAt: now - 120), now: now)
        XCTAssertEqual(old.status, .awaitingSample)
        XCTAssertNil(old.targetNow)
        let new = WeeklyUsage(usage: usage(weekly: 99, reset: movedReset), now: now)
        XCTAssertEqual(new.used, 1)
        XCTAssertEqual(new.forecast, .tooEarly)
    }

    func testWeeklyZeroAndFullUseAndResetAcrossDaylightSaving() throws {
        let formatter = ISO8601DateFormatter()
        let reset = try XCTUnwrap(formatter.date(from: "2026-03-30T12:00:00+02:00"))
        let date = try XCTUnwrap(formatter.date(from: "2026-03-29T11:00:00+01:00"))
        let noUse = WeeklyUsage(usage: usage(weekly: 100, reset: reset, sampledAt: date), now: date)
        XCTAssertEqual(try XCTUnwrap(noUse.targetNow), 600.0 / 7, accuracy: 0.00001)
        XCTAssertEqual(noUse.forecast, .remaining(100))
        let full = WeeklyUsage(usage: usage(weekly: 0, reset: now + 7 * day - 60), now: now)
        XCTAssertEqual(full.forecast, .alreadyEmpty(now))
    }

    func testRoutingFixtureMatchesProfilesAndPhases() throws {
        struct Fixture: Decodable {
            let now: TimeInterval
            let buildRates: [String: Int]
            let reviewRates: [String: Int]
            let cache: UsageCache
            let cards: [RoutingCard]
            let expectedBuilders: [String: [String: Double]]
            let expectedShares: [String: [String: Double]]
        }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/subscriptions/routing.json")
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let routing = SubscriptionRouting(cache: fixture.cache,
                                          rates: rates(build: fixture.buildRates, review: fixture.reviewRates),
                                          now: Date(timeIntervalSince1970: fixture.now))
        XCTAssertEqual(fixture.cards, RoutingCard.preview)
        for card in fixture.cards {
            let expected = try XCTUnwrap(fixture.expectedBuilders[card.profile.rawValue])
            assertShares(routing.builders(for: card.profile), expected)
        }
        for phase in RoutingPhase.allCases {
            let shares = routing.shares(for: phase, cards: fixture.cards)
            let expected = try XCTUnwrap(fixture.expectedShares[phase.rawValue])
            assertShares(shares, expected)
            XCTAssertEqual(SubscriptionRouting.percentages(shares).values.reduce(0, +), 100)
        }
    }

    func testReviewRatesUseQuotasAndExcludeTheBuilderProvider() {
        let ready = usage(weekly: 80, reset: now + day)
        let blocked = usage(weekly: 80, reset: now + day, shortRemaining: 0)
        let mix = rates(build: ["codex": 100, "claude": 100, "gemini": 0],
                        review: ["codex": 30, "claude": 60, "gemini": 90])
        func routing(codex: ProviderUsage, claude: ProviderUsage, gemini: ProviderUsage) -> SubscriptionRouting {
            SubscriptionRouting(cache: UsageCache(providers: ["codex": codex, "claude": claude, "gemini": gemini]),
                                rates: mix, now: now)
        }

        let normal = routing(codex: ready, claude: ready, gemini: ready)
        assertShares(normal.reviewers(for: .sonnet), ["astraMedium": 0.25, "neon": 0.75])
        assertShares(normal.reviewers(for: .opus), ["astraMedium": 0.25, "neon": 0.75])
        assertShares(normal.reviewers(for: .sol), ["opus": 0.4, "neon": 0.6])
        assertShares(normal.reviewers(for: .neon), ["astraMedium": 1.0 / 3, "opus": 2.0 / 3])
        let visualCards = [RoutingCard(profile: .visual, needsPlan: false)]
        assertShares(normal.shares(for: .review, cards: visualCards), ["astraMedium": 0.125, "opus": 0.2, "neon": 0.675])
        let noCodex = routing(codex: blocked, claude: ready, gemini: ready)
        XCTAssertEqual(noCodex.builders(for: .normal), [.unscheduled: 1])
        XCTAssertEqual(noCodex.builders(for: .difficult), [.unscheduled: 1])
        XCTAssertEqual(noCodex.builders(for: .visual), [.sonnet: 1])
        XCTAssertEqual(noCodex.reviewers(for: .sonnet), [.neon: 1])
        XCTAssertEqual(noCodex.reviewers(for: .neon), [.opus: 1])
        XCTAssertEqual(noCodex.shares(for: .plan), [.unscheduled: 1])
        let noGemini = routing(codex: ready, claude: ready, gemini: blocked)
        XCTAssertEqual(noGemini.reviewers(for: .sol), [.opus: 1])
        let claudeOnly = routing(codex: blocked, claude: ready, gemini: blocked)
        XCTAssertEqual(claudeOnly.shares(for: .review, cards: visualCards), [.noIndependentReview: 1])
        let noBuilders = routing(codex: blocked, claude: blocked, gemini: ready)
        XCTAssertEqual(noBuilders.shares(for: .review), [.unscheduled: 1])
        XCTAssertEqual(normal.shares(for: .plan, cards: [.init(profile: .normal, needsPlan: false)]), [:])
    }

    func testSoleEligibleReviewerGetsFullShareWithLowWeight() {
        let ready = usage(weekly: 80, reset: now + day)
        let blocked = usage(weekly: 80, reset: now + day, shortRemaining: 0)
        let cache = UsageCache(providers: ["codex": ready, "claude": blocked, "gemini": ready])
        let mix = rates(build: ["codex": 100, "claude": 100, "gemini": 0],
                        review: ["codex": 90, "claude": 100, "gemini": 10])
        let routing = SubscriptionRouting(cache: cache, rates: mix, now: now)
        XCTAssertEqual(mix.rate(for: .gemini, in: .review), 10)
        XCTAssertEqual(mix.shares(in: .review)[.gemini], 0.05)
        XCTAssertEqual(routing.capacities[.claude], .blocked)
        XCTAssertEqual(routing.shares(for: .build), [.sol: 1])
        XCTAssertEqual(routing.shares(for: .review), [.neon: 1])
    }

    func testZeroRatesDisableOnlyTheirOwnPhaseAndNormalizeToZero() {
        let ready = usage(weekly: 80, reset: now + day)
        let cache = UsageCache(providers: ["codex": ready, "claude": ready, "gemini": ready])
        let mix = rates(build: ["codex": 0, "claude": 0, "gemini": 100],
                        review: ["codex": 100, "claude": 0, "gemini": 100])
        let geminiBuildRateOnly = SubscriptionRouting(cache: cache, rates: mix, now: now)
        XCTAssertTrue(mix.shares(in: .build).isEmpty)
        XCTAssertEqual(geminiBuildRateOnly.shares(for: .plan), [.astraMedium: 1])
        XCTAssertEqual(geminiBuildRateOnly.shares(for: .build), [.unscheduled: 1])
        XCTAssertEqual(geminiBuildRateOnly.shares(for: .review), [.unscheduled: 1])

        let zero = ["codex": 0, "claude": 0, "gemini": 0]
        let noReview = rates(build: ["codex": 100], review: zero)
        XCTAssertEqual(SubscriptionRouting.percentages(noReview.shares(in: .review)), [:])
        XCTAssertEqual(SubscriptionRouting(cache: cache, rates: noReview, now: now).shares(for: .review),
                       [.noIndependentReview: 1])
        let noBuild = rates(build: zero, review: ["claude": 100])
        XCTAssertEqual(SubscriptionRouting.percentages(noBuild.shares(in: .build)), [:])
        XCTAssertEqual(SubscriptionRouting(cache: cache, rates: noBuild, now: now).shares(for: .build),
                       [.unscheduled: 1])
    }

    func testPhaseNamesAndProviderPercentagesMatchDispatch() {
        XCTAssertEqual(RoutingPhase.review.title, "Review")
        XCTAssertEqual(UsageModel.neon.title, "Neon Medium")
        XCTAssertEqual(UsageModel.opus.title, "Opus High")
        XCTAssertEqual(UsageModel.sonnet.title, "Sonnet High")
        XCTAssertEqual(RoutingRateGroup.build.providers, [.codex, .claude])
        XCTAssertEqual(RoutingRateGroup.review.providers, [.codex, .claude, .gemini])
        let mix = rates(build: ["codex": 20, "claude": 30, "gemini": 20],
                        review: ["codex": 25, "claude": 0, "gemini": 75])
        let build = SubscriptionRouting.percentages(mix.shares(in: .build))
        XCTAssertEqual(build, [.codex: 40, .claude: 60])
        XCTAssertEqual(SubscriptionRouting.percentages(mix.shares(in: .review)), [.codex: 25, .gemini: 75])
    }

    func testUnknownCapacityUsesFullRateForEligibleProviders() throws {
        var cache = try sample("""
            {"name":"5h","remaining":80,"resetsAt":3200,"history":[
              {"at":800,"remaining":100},{"at":1400,"remaining":90},{"at":2000,"remaining":83}]}
            """)
        cache.providers["gemini"] = nil
        let mix = rates(build: ["codex": 50, "claude": 100, "gemini": 100],
                        review: ["codex": 0, "claude": 100, "gemini": 50])
        let sampleDate = Date(timeIntervalSince1970: 2_000)
        let routing = SubscriptionRouting(cache: cache, rates: mix, now: sampleDate)
        assertShares(routing.builders(for: .visual), ["sol": 5.0 / 12, "sonnet": 7.0 / 12])
        assertShares(routing.reviewers(for: .sol), ["neon": 5.0 / 12, "opus": 7.0 / 12])

        let unknown = SubscriptionRouting(cache: UsageCache(), rates: mix, now: sampleDate)
        XCTAssertEqual(unknown.builders(for: .difficult), [.sol: 1])
        assertShares(unknown.builders(for: .visual), ["sol": 1.0 / 3, "sonnet": 2.0 / 3])
        assertShares(unknown.reviewers(for: .sol), ["neon": 1.0 / 3, "opus": 2.0 / 3])
    }

    func testRoutingPreservesPacingAndBothGeminiWindows() throws {
        let cache = try sample("""
            {"name":"5h","remaining":80,"resetsAt":3200,"history":[
              {"at":800,"remaining":100},{"at":1400,"remaining":90},{"at":2000,"remaining":83}]},
            {"name":"Weekly","remaining":97.95,"resetsAt":5000,"history":[]}
            """)
        let sampleDate = Date(timeIntervalSince1970: 2_000)
        let mix = rates(build: ["codex": 50, "claude": 50, "gemini": 100],
                        review: ["codex": 0, "claude": 100, "gemini": 100])
        let routing = SubscriptionRouting(cache: cache, rates: mix, now: sampleDate)
        XCTAssertEqual(routing.capacities[.gemini], .paced(70))
        XCTAssertEqual(routing.capacities[.claude], .paced(70))
        assertShares(routing.builders(for: .visual), ["sol": 10.0 / 17, "sonnet": 7.0 / 17])
        let visualCards = [RoutingCard(profile: .visual, needsPlan: false)]
        assertShares(routing.shares(for: .review, cards: visualCards), ["opus": 5.0 / 17, "neon": 12.0 / 17])
    }

    func testExpiredOrIncompleteSamplesAndZeroQuota() throws {
        let now = Date(timeIntervalSince1970: 2_000)
        let cache = try sample("""
            {"name":"5h","remaining":0,"resetsAt":3000,"history":[]},
            {"name":"Weekly","remaining":99,"resetsAt":5000,"history":[]}
            """)
        func capacity(in cache: UsageCache, at date: Date) -> SubscriptionRouting.Capacity? {
            SubscriptionRouting(cache: cache, rates: RoutingRates(), now: date).capacities[.gemini]
        }
        XCTAssertEqual(capacity(in: cache, at: now), .blocked)
        XCTAssertEqual(capacity(in: cache, at: now + 901), .blocked)
        XCTAssertEqual(capacity(in: cache, at: now + 1000), .unknown)
        XCTAssertEqual(capacity(in: cache, at: now - 1), .unknown)

        let incomplete = try sample("""
            {"name":"5h","remaining":null,"resetsAt":3000,"history":[]},
            {"name":"Weekly","remaining":99,"resetsAt":5000,"history":[]}
            """)
        XCTAssertEqual(capacity(in: incomplete, at: now), .unknown)
    }

    func testProjectionIgnoresHistoryBeforeResetAndUsesLatestValue() throws {
        let cache = try sample("""
            {"name":"Weekly","remaining":95,"resetsAt":5000,"history":[
              {"at":700,"remaining":60},{"at":1300,"remaining":50},{"at":1800,"remaining":98},
              {"at":2000,"remaining":96},{"at":2100,"remaining":94}]}
            """)
        let window = try XCTUnwrap(cache.providers["gemini"]?.windows.first)
        XCTAssertEqual(window.points(sampledAt: 2000).map(\.remaining), [60, 50, 98, 95])
        XCTAssertNil(window.projectedRemaining(sampledAt: 2000))
    }

    func testPreferencesPersistTogetherAndKeepOtherFields() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("preferences.json")
        try Data(#"{"buildRates":{"gemini":4,"note":"kept"},"reviewRates":{"gemini":35},"anotherField":"kept"}"#.utf8).write(to: file)
        let store = UsageFiles(directory: directory)

        try await store.saveRate(90, for: .codex, in: .build)
        let afterBuild = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(afterBuild["reviewRates"] as? [String: Int], ["gemini": 35])

        async let build: Void = store.saveRate(70, for: .claude, in: .build)
        async let review: Void = store.saveRate(78, for: .gemini, in: .review)
        async let reviewClaude: Void = store.saveRate(13, for: .claude, in: .review)
        _ = try await (build, review, reviewClaude)
        let reloaded = try await UsageFiles(directory: directory).readRates()
        XCTAssertEqual(reloaded.values[.build], [.codex: 90, .claude: 70, .gemini: 4])
        XCTAssertEqual(reloaded.values[.review], [.codex: 100, .claude: 13, .gemini: 78])
        let preferences = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(preferences["anotherField"] as? String, "kept")
        XCTAssertEqual((preferences["buildRates"] as? [String: Any])?["note"] as? String, "kept")
    }

    func testPreferencesDefaultAndMigrateOnlyMissingGroups() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = UsageFiles(directory: directory)
        let defaults = try await store.readRates()
        XCTAssertEqual(defaults.values[.build], [.codex: 100, .claude: 100, .gemini: 0])
        XCTAssertEqual(defaults.values[.review], [.codex: 100, .claude: 0, .gemini: 0])

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("preferences.json")
        try Data(#"{"weights":{"codex":0.29,"claude":true}}"#.utf8).write(to: file)
        let legacy = try await store.readRates()
        let migrated: [UsageProvider: Int] = [.codex: 15, .claude: 50, .gemini: 50]
        XCTAssertEqual(legacy.values[.build], migrated)
        XCTAssertEqual(legacy.values[.review], migrated)

        try Data(#"{"weights":{"codex":0.29,"claude":3},"buildRates":{"codex":101,"claude":3.5,"gemini":0}}"#.utf8)
            .write(to: file)
        let partial = try await store.readRates()
        XCTAssertEqual(partial.values[.build], [.codex: 100, .claude: 100, .gemini: 0])
        XCTAssertEqual(partial.values[.review], migrated)
        try await store.saveRate(0, for: .claude, in: .review)
        let afterSave = try await store.readRates()
        XCTAssertEqual(afterSave.values[.build], partial.values[.build])
        XCTAssertEqual(afterSave.values[.review], [.codex: 15, .claude: 0, .gemini: 50])

        try Data(#"{"weights":{"codex":1,"claude":1,"gemini":1},"reviewRates":{"codex":false,"claude":null,"gemini":"75"}}"#.utf8)
            .write(to: file)
        let invalid = try await store.readRates()
        XCTAssertEqual(invalid.values[.review], defaults.values[.review])
    }

    private func rates(build: [String: Int], review: [String: Int]) -> RoutingRates {
        var rates = RoutingRates()
        for provider in UsageProvider.allCases {
            rates.values[.build, default: [:]][provider] = build[provider.rawValue]
            rates.values[.review, default: [:]][provider] = review[provider.rawValue]
        }
        return rates
    }

    private func usage(weekly remaining: Double?, reset: Date?, sampledAt: Date? = nil,
                       shortRemaining: Double? = nil) -> ProviderUsage {
        let sample = sampledAt ?? now
        var windows = [UsageWindow(name: "Weekly", remaining: remaining,
                                   resetsAt: reset?.timeIntervalSince1970, history: [])]
        if let shortRemaining {
            windows.append(UsageWindow(name: "5h", remaining: shortRemaining,
                                       resetsAt: (sample + 3600).timeIntervalSince1970, history: []))
        }
        return ProviderUsage(sampledAt: sample.timeIntervalSince1970, windows: windows)
    }

    private func assertShares(_ actual: [UsageModel: Double], _ expected: [String: Double],
                              file: StaticString = #filePath, line: UInt = #line) {
        let actual = Dictionary(uniqueKeysWithValues: actual.filter { $0.value > 0 }.map { ($0.key.rawValue, $0.value) })
        XCTAssertEqual(Set(actual.keys), Set(expected.keys), file: file, line: line)
        for (model, share) in expected {
            XCTAssertEqual(actual[model, default: 0], share, accuracy: 0.000001, model, file: file, line: line)
        }
    }

    private func sample(_ windows: String) throws -> UsageCache {
        let provider = #"{"sampledAt":2000,"windows":[\#(windows)]}"#
        let cache = #"{"providers":{"gemini":\#(provider),"claude":\#(provider)}}"#
        return try JSONDecoder().decode(UsageCache.self, from: Data(cache.utf8))
    }
}
