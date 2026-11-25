import CoreFoundation
import Foundation
import SQLite3

struct ExecutionPolicy: Equatable {
    enum Share: String, CaseIterable {
        case routineLow, mediumOpus, neonReview

        var defaultValue: Int {
            switch self {
            case .routineLow: 100
            case .mediumOpus: 20
            case .neonReview: 5
            }
        }
    }

    /// Compact Neon review choices; stored as 0, 5 or 10 percent.
    enum NeonReviewMode: Int, CaseIterable, Identifiable {
        case off = 0, five = 5, ten = 10

        var id: Self { self }
        var title: String { self == .off ? "Aus" : "\(rawValue)%" }
    }

    static let key = "executionPolicy"
    private(set) var percentages: [Share: Int] = [:]
    private(set) var buildDisabled: Set<UsageProvider> = []
    private(set) var reviewDisabled: Set<UsageProvider> = []

    init(preferences: [String: Any] = [:]) throws {
        let legacy = preferences["weights"] as? [String: Any] ?? [:]
        func disabled(in group: RoutingRateGroup) -> Set<UsageProvider> {
            let rates = preferences[group.rawValue] as? [String: Any]
            return Set(UsageProvider.allCases.filter { provider in
                let value = preferences[group.rawValue] == nil ? legacy[provider.rawValue] : rates?[provider.rawValue]
                return Self.integer(value) == 0
            })
        }
        buildDisabled = disabled(in: .build)
        reviewDisabled = disabled(in: .review)
        // Neon has its own opt-in under v1. Carry an explicit legacy zero into the initial value.
        let neonWasDisabled = reviewDisabled.remove(.gemini) != nil
        guard let value = preferences[Self.key] else {
            if neonWasDisabled { percentages[.neonReview] = 0 }
            return
        }
        guard let stored = value as? [String: Any], Self.integer(stored["version"]) == 1 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        for share in Share.allCases {
            guard let number = Self.integer(stored[share.rawValue]) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            percentages[share] = Self.normalize(number, for: share)
        }
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              (0...100).contains(number.doubleValue) else { return nil }
        return Int(exactly: number.doubleValue)
    }

    /// Routine Low is fixed at 100, Opus Medium keeps any whole percent,
    /// Neon reviews snap to Off (0), 5 (1...7) or 10 (8...100).
    static func normalize(_ value: Int, for share: Share) -> Int {
        let bounded = min(100, max(0, value))
        switch share {
        case .routineLow: return 100
        case .mediumOpus: return bounded
        case .neonReview: return bounded == 0 ? 0 : (bounded <= 7 ? 5 : 10)
        }
    }

    // Used before preferences arrive and in previews.
    static let defaults = ExecutionPolicy(percentages: [:])

    private init(percentages: [Share: Int]) {
        self.percentages = percentages
    }

    subscript(share: Share) -> Int {
        get { Self.normalize(percentages[share] ?? share.defaultValue, for: share) }
        set { percentages[share] = Self.normalize(newValue, for: share) }
    }

    var neonMode: NeonReviewMode {
        get { NeonReviewMode(rawValue: self[.neonReview]) ?? .five }
        set { self[.neonReview] = newValue.rawValue }
    }

    var object: [String: Int] {
        var stored = ["version": 1]
        for share in Share.allCases { stored[share.rawValue] = self[share] }
        return stored
    }

    /// True if a stored executionPolicy value already holds exactly the normalized numbers.
    func isPersisted(in value: Any?) -> Bool {
        guard let stored = value as? [String: Any], Self.integer(stored["version"]) == 1 else { return false }
        return Share.allCases.allSatisfy { Self.integer(stored[$0.rawValue]) == self[$0] }
    }
}

struct ExecutionPreview {
    enum Build: String, CaseIterable, Identifiable {
        case routine, medium, visual, integration
        var id: Self { self }
        var title: String {
            switch self {
            case .routine: "Routine-Aufgaben"
            case .medium: "Qualifiziert Mittel"
            case .visual: "Visuelle UI/UX"
            case .integration: "Geteilt / Integration"
            }
        }
    }

    let policy: ExecutionPolicy
    let capacities: [UsageProvider: SubscriptionRouting.Capacity]

    init(policy: ExecutionPolicy, cache: UsageCache, blocks: [QuotaBlock] = [], now: Date) {
        self.policy = policy
        capacities = Dictionary(uniqueKeysWithValues: UsageProvider.allCases.map { provider in
            let sample = cache.providers[provider.rawValue]
            let capacity = SubscriptionRouting.capacity(of: sample, now: now)
            let blocked = blocks.contains { block in
                guard block.provider == provider else { return false }
                if let reset = block.reset { return reset > now.timeIntervalSince1970 }
                if case .paced(let remaining) = capacity, remaining > 0,
                   let sample, sample.sampledAt > block.since { return false }
                return true
            }
            return (provider, blocked ? .blocked : capacity)
        })
    }

    func builders(for build: Build) -> [UsageModel: Double] {
        let candidates: [UsageModel: Int] = switch build {
        case .routine: [.solLow: policy[.routineLow], .sol: 100 - policy[.routineLow]]
        case .medium: [.opusMedium: policy[.mediumOpus], .sol: 100 - policy[.mediumOpus]]
        case .visual: [.sonnet: 100]
        case .integration: [.sol: 100]
        }
        var weights: [UsageModel: Double] = [:]
        for (model, target) in candidates {
            guard target > 0, let provider = model.provider,
                  !policy.buildDisabled.contains(provider) else { continue }
            weights[model] = Double(target) * capacityFactor(provider)
        }
        let total = weights.values.reduce(0, +)
        if total > 0 { return weights.filter { $0.value > 0 }.mapValues { $0 / total } }
        // The ordinary Medium contract can use Sol if a 100% Opus preference is blocked.
        if build == .medium, !policy.buildDisabled.contains(.codex), capacityFactor(.codex) > 0 {
            return [.sol: 1]
        }
        return [.unscheduled: 1]
    }

    func reviewers(after builders: Set<UsageProvider>, waitingFollowUp: Bool = false) -> [UsageModel: Double] {
        guard !builders.isEmpty else { return [.noIndependentReview: 1] }
        let neon = policy[.neonReview]
        let neonAvailable = neon > 0 && !builders.contains(.gemini) && capacityFactor(.gemini) > 0
        let primary: UsageModel? = switch builders {
        case [.codex]: .opus
        case [.claude]: .astraMedium
        default: nil
        }
        guard let primary, let provider = primary.provider,
              !policy.reviewDisabled.contains(provider), capacityFactor(provider) > 0 else {
            return neonAvailable ? [.neon: 1] : [.noIndependentReview: 1]
        }
        guard neonAvailable, !waitingFollowUp else { return [primary: 1] }
        return [primary: Double(100 - neon) / 100, .neon: Double(neon) / 100].filter { $0.value > 0 }
    }

    private func capacityFactor(_ provider: UsageProvider) -> Double {
        switch capacities[provider] ?? .unknown {
        case .blocked: 0
        case .unknown: 1
        case .paced(let value): value / 100
        }
    }
}

struct QuotaBlock {
    let provider: UsageProvider
    let since: TimeInterval
    let reset: TimeInterval?

    static func read(from url: URL) -> [QuotaBlock]? {
        var db: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close(db) }
        guard status == SQLITE_OK else { return nil }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT provider, since, resets FROM blocks", -1, &statement, nil) == SQLITE_OK
        else { return nil }
        defer { sqlite3_finalize(statement) }
        var blocks: [QuotaBlock] = []
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            if let raw = sqlite3_column_text(statement, 0), let provider = UsageProvider(rawValue: String(cString: raw)) {
                let reset = sqlite3_column_type(statement, 2) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 2)
                blocks.append(QuotaBlock(provider: provider, since: sqlite3_column_double(statement, 1), reset: reset))
            }
            step = sqlite3_step(statement)
        }
        return step == SQLITE_DONE ? blocks : nil
    }
}
