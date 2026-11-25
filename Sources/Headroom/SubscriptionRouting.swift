import Foundation

enum UsageProvider: String, CaseIterable {
    case codex, claude, gemini
    var title: String { rawValue.capitalized }
}

struct UsageCache: Decodable {
    var providers: [String: ProviderUsage] = [:]

    func week(for provider: UsageProvider, at date: Date) -> WeeklyUsage {
        WeeklyUsage(usage: providers[provider.rawValue], now: date)
    }
}

struct ProviderUsage: Decodable {
    let sampledAt: TimeInterval
    let windows: [UsageWindow]

    func isFresh(at date: Date) -> Bool {
        sampledAt >= 0 && (0...900).contains(date.timeIntervalSince1970 - sampledAt)
    }
}

struct UsageWindow: Decodable {
    struct Point: Decodable {
        let at: TimeInterval
        let remaining: Double
    }

    let name: String
    let remaining: Double?
    let resetsAt: TimeInterval?
    let history: [Point]

    var isWeekly: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .range(of: #"^(weekly|week|7\s*d|7\s*days?|woche|wöchentlich)$"#, options: .regularExpression) != nil
    }

    var resetTime: TimeInterval? {
        resetsAt.flatMap { (0...253_402_300_799).contains($0) ? $0 : nil }
    }

    var validRemaining: Double? {
        remaining.flatMap { (0...100).contains($0) ? $0 : nil }
    }

    func isCurrent(at date: Date) -> Bool {
        resetTime.map { $0 > date.timeIntervalSince1970 } ?? true
    }

    func points(sampledAt: TimeInterval) -> [Point] {
        var byTime: [TimeInterval: Point] = [:]
        for point in history where point.at >= 0 && point.at <= sampledAt && (0...100).contains(point.remaining) {
            byTime[point.at] = point
        }
        if let validRemaining {
            byTime[sampledAt] = Point(at: sampledAt, remaining: validRemaining)
        }
        return byTime.values.sorted { $0.at < $1.at }
    }

    func projectedRemaining(sampledAt: TimeInterval) -> Double? {
        guard let remaining = validRemaining, remaining > 0,
              let resetsAt = resetTime, resetsAt > sampledAt else { return nil }
        var samples: [Point] = []
        for point in points(sampledAt: sampledAt) where point.at >= sampledAt - 86_400 {
            if let previous = samples.last, point.remaining > previous.remaining {
                samples.removeAll(keepingCapacity: true)
            }
            samples.append(point)
        }
        guard samples.count >= 3, let first = samples.first, let last = samples.last,
              last.at - first.at >= 600 else { return nil }

        let consumed = first.remaining - last.remaining
        guard consumed > 0 else { return nil }
        let estimate = remaining - consumed / (last.at - first.at) * (resetsAt - sampledAt)
        return max(0, estimate)
    }
}

struct WeeklyUsage {
    static let duration: TimeInterval = 7 * 24 * 60 * 60
    static let minimumForecastAge: TimeInterval = 60 * 60

    enum Status: Equatable {
        case missing, resetUnknown, resetPassed, awaitingSample, stale, current
    }

    enum Forecast: Equatable {
        case tooEarly
        case remaining(Double)
        case depleted(Date)
        case alreadyEmpty(Date)
    }

    private(set) var status: Status = .missing
    private(set) var reset: Date?
    private(set) var used: Double?
    private(set) var targetNow: Double?
    private(set) var targetAtSample: Double?
    private(set) var forecast: Forecast?

    init(usage: ProviderUsage?, now: Date) {
        let at = now.timeIntervalSince1970
        guard let usage, usage.sampledAt >= 0, usage.sampledAt <= at,
              let window = usage.windows.first(where: \.isWeekly) else { return }
        guard let end = window.resetTime else {
            used = window.validRemaining.map { 100 - $0 }
            status = usage.isFresh(at: now) ? .resetUnknown : .stale
            return
        }
        reset = Date(timeIntervalSince1970: end)
        let start = end - Self.duration
        guard at < end else {
            status = .resetPassed
            return
        }
        guard usage.sampledAt >= start else {
            status = .awaitingSample
            return
        }
        targetNow = 100 * (at - start) / Self.duration
        guard let remaining = window.validRemaining else { return }
        let consumed = 100 - remaining
        used = consumed
        guard usage.isFresh(at: now) else {
            status = .stale
            return
        }
        status = .current
        let age = usage.sampledAt - start
        targetAtSample = 100 * age / Self.duration

        if remaining == 0 {
            forecast = .alreadyEmpty(Date(timeIntervalSince1970: usage.sampledAt))
        } else if age < Self.minimumForecastAge {
            forecast = .tooEarly
        } else {
            let projectedUse = consumed * Self.duration / age
            if projectedUse > 100 {
                forecast = .depleted(Date(timeIntervalSince1970: start + (100 * age / consumed)))
            } else {
                forecast = .remaining(100 - projectedUse)
            }
        }
    }

    var overWeeklyPace: Bool {
        (paceGap ?? 0) > 5
    }

    var paceGap: Double? {
        guard let used, let targetAtSample else { return nil }
        return used - targetAtSample
    }
}

enum UsageModel: String, CaseIterable, Identifiable {
    case astraHigh, sol, solLow, sonnet, neon, opus, opusMedium, astraMedium, unscheduled, noIndependentReview

    var id: Self { self }

    var title: String {
        switch self {
        case .astraHigh: "Astra High"
        case .astraMedium: "Astra Medium"
        case .sol: "Sol Medium"
        case .solLow: "Sol Low"
        case .sonnet: "Sonnet High"
        case .neon: "Neon Medium"
        case .opus: "Opus High"
        case .opusMedium: "Opus Medium"
        case .unscheduled: "Nicht geplant"
        case .noIndependentReview: "Kein unabhängiger Reviewer"
        }
    }

    var provider: UsageProvider? {
        switch self {
        case .astraHigh, .astraMedium, .sol, .solLow: .codex
        case .sonnet, .opus, .opusMedium: .claude
        case .neon: .gemini
        case .unscheduled, .noIndependentReview: nil
        }
    }
}

enum RoutingProfile: String, Decodable {
    case normal, visual, difficult
}

enum RoutingPhase: String, CaseIterable, Identifiable, Decodable {
    case plan, build, review

    var id: Self { self }
    var title: String {
        switch self {
        case .plan: "Plan"
        case .build: "Build"
        case .review: "Review"
        }
    }
}

struct RoutingCard: Decodable, Equatable {
    let profile: RoutingProfile
    let needsPlan: Bool

    static let preview = [
        Self(profile: .normal, needsPlan: false), Self(profile: .normal, needsPlan: false),
        Self(profile: .visual, needsPlan: false), Self(profile: .difficult, needsPlan: true)
    ]
}

enum RoutingRateGroup: String, CaseIterable {
    case build = "buildRates"
    case review = "reviewRates"

    var title: String { self == .build ? "Build Rates" : "Review Rates" }

    var providers: [UsageProvider] {
        self == .build ? [.codex, .claude] : UsageProvider.allCases
    }

    func defaultRate(for provider: UsageProvider) -> Int {
        provider == .codex || (self == .build && provider == .claude) ? 100 : 0
    }
}

struct RoutingRates {
    var values: [RoutingRateGroup: [UsageProvider: Int]] = [:]

    init() {}

    init(legacyWeights: [String: Double]) {
        let converted = Dictionary(uniqueKeysWithValues: UsageProvider.allCases.map {
            ($0, Self.legacyRate(legacyWeights[$0.rawValue]))
        })
        values = [.build: converted, .review: converted]
    }

    static func legacyRate(_ weight: Double?) -> Int {
        guard let weight, (0...2).contains(weight),
              let decimal = Decimal(string: String(weight), locale: Locale(identifier: "en_US_POSIX")) else { return 50 }
        var scaled = decimal * 50
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }

    func rate(for provider: UsageProvider, in group: RoutingRateGroup) -> Int {
        values[group]?[provider] ?? group.defaultRate(for: provider)
    }

    func shares(in group: RoutingRateGroup) -> [UsageProvider: Double] {
        let total = group.providers.reduce(0) { $0 + rate(for: $1, in: group) }
        guard total > 0 else { return [:] }
        return Dictionary(uniqueKeysWithValues: group.providers.map {
            ($0, Double(rate(for: $0, in: group)) / Double(total))
        })
    }
}

struct SubscriptionRouting {
    enum Capacity: Equatable {
        case unknown, blocked, paced(Double)
    }

    let capacities: [UsageProvider: Capacity]
    private let buildScores: [UsageProvider: Double]
    private let reviewScores: [UsageProvider: Double]

    init(cache: UsageCache, rates: RoutingRates, now: Date) {
        var buildScores: [UsageProvider: Double] = [:]
        var reviewScores: [UsageProvider: Double] = [:]
        var capacities: [UsageProvider: Capacity] = [:]
        let buildRates = rates.shares(in: .build)
        let reviewRates = rates.shares(in: .review)
        for provider in UsageProvider.allCases {
            let capacity = Self.capacity(of: cache.providers[provider.rawValue], now: now)
            capacities[provider] = capacity
            switch capacity {
            case .paced(let value):
                buildScores[provider] = buildRates[provider].map { $0 * (value / 100) }
                reviewScores[provider] = reviewRates[provider, default: 0] * (value / 100)
            case .unknown:
                buildScores[provider] = buildRates[provider]
                reviewScores[provider] = reviewRates[provider]
            case .blocked:
                break
            }
        }
        self.capacities = capacities
        self.buildScores = buildScores
        self.reviewScores = reviewScores
    }

    static func capacity(of usage: ProviderUsage?, now: Date) -> Capacity {
        guard let usage, usage.sampledAt >= 0, usage.sampledAt <= now.timeIntervalSince1970 else { return .unknown }
        let validWindows = usage.windows.filter { window in
            !window.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && window.isCurrent(at: now)
        }
        if validWindows.contains(where: { $0.validRemaining == 0 }) { return .blocked }
        guard usage.isFresh(at: now), validWindows.count == usage.windows.count else { return .unknown }
        let values = validWindows.compactMap { window -> Double? in
            guard let remaining = window.validRemaining else { return nil }
            let projected = window.projectedRemaining(sampledAt: usage.sampledAt) ?? remaining
            return (remaining + projected) / 2
        }
        guard values.count == validWindows.count, let minimum = values.min() else { return .unknown }
        return .paced(minimum)
    }

    func builders(for profile: RoutingProfile) -> [UsageModel: Double] {
        let codex = buildScores[.codex, default: 0]
        let claude = profile == .visual ? buildScores[.claude, default: 0] : 0
        let total = codex + claude
        guard total > 0 else { return [.unscheduled: 1] }
        return [.sol: codex / total, .sonnet: claude / total].filter { $0.value > 0 }
    }

    func reviewers(for builder: UsageModel) -> [UsageModel: Double] {
        guard let builderProvider = builder.provider else { return [.unscheduled: 1] }
        let candidates: [UsageModel] = [.astraMedium, .opus, .neon]
        var scores: [UsageModel: Double] = [:]
        var total = 0.0
        for candidate in candidates {
            guard let provider = candidate.provider, provider != builderProvider,
                  let score = reviewScores[provider], score > 0 else { continue }
            scores[candidate] = score
            total += score
        }
        guard total > 0 else { return [.noIndependentReview: 1] }
        return scores.mapValues { $0 / total }
    }

    func shares(for phase: RoutingPhase, cards: [RoutingCard] = RoutingCard.preview) -> [UsageModel: Double] {
        switch phase {
        case .plan:
            guard cards.contains(where: \.needsPlan) else { return [:] }
            return [capacities[.codex] == .blocked ? .unscheduled : .astraMedium: 1]
        case .build, .review:
            var shares: [UsageModel: Double] = [:]
            for card in cards {
                let builds = builders(for: card.profile)
                for builder in UsageModel.allCases {
                    guard let buildShare = builds[builder], buildShare > 0 else { continue }
                    let assignments = phase == .build ? [builder: 1] : reviewers(for: builder)
                    for (model, share) in assignments {
                        shares[model, default: 0] += buildShare * share / Double(cards.count)
                    }
                }
            }
            return shares
        }
    }

    // Largest remainders keep each displayed mix at exactly 100%.
    static func percentages<Key: Hashable & CaseIterable>(_ shares: [Key: Double]) -> [Key: Int] {
        let models = Key.allCases.filter { shares[$0, default: 0] > 0 }
        var values = Dictionary(uniqueKeysWithValues: models.map { ($0, Int(100 * shares[$0, default: 0])) })
        let ordered = models.sorted {
            100 * shares[$0, default: 0] - Double(values[$0, default: 0])
                > 100 * shares[$1, default: 0] - Double(values[$1, default: 0])
        }
        let remainder = max(0, 100 - values.values.reduce(0, +))
        for model in ordered.prefix(remainder) { values[model, default: 0] += 1 }
        return values
    }
}

