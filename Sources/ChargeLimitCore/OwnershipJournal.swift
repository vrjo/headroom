import Foundation

public enum ChargeLimitPreferences {
    public static let domain = "com.apple.smartcharging.topoffprotection"
    public static let featureStateKey = "MCLFeatureState"
    public static let limitValueKey = "mclLimitValue"
    public static let notification = "com.apple.smartcharging.defaultschanged"
}

public enum PreferenceValue: Sendable, Equatable, Codable {
    case absent
    case int(Int)
    case bool(Bool)
    case double(Double)
    case string(String)
    case other(typeName: String, description: String)
}

public struct PreferenceSnapshot: Sendable, Equatable, Codable {
    public let featureState: PreferenceValue
    public let limitValue: PreferenceValue

    public init(featureState: PreferenceValue, limitValue: PreferenceValue) {
        self.featureState = featureState
        self.limitValue = limitValue
    }

    fileprivate static func limit(_ percent: Int) -> Self {
        Self(featureState: .int(1), limitValue: .int(percent))
    }
}

public enum JournalLifecycleState: String, Sendable, Equatable, Codable {
    case idle, applying, active, restoring, restoreFailed
}

public struct OwnershipJournalRecord: Sendable, Equatable, Codable {
    public let schemaVersion: Int
    public let capturedAt: Date
    public let domain: String
    public let originalBaseline: PreferenceSnapshot
    public var lastAppliedByHeadroom: PreferenceSnapshot?
    public var targetPercent: Int?
    public var state: JournalLifecycleState
    public var lastError: String?

    public init(
        schemaVersion: Int = 1, capturedAt: Date = Date(),
        domain: String = ChargeLimitPreferences.domain,
        originalBaseline: PreferenceSnapshot,
        lastAppliedByHeadroom: PreferenceSnapshot? = nil,
        targetPercent: Int? = nil, state: JournalLifecycleState = .idle,
        lastError: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.capturedAt = capturedAt
        self.domain = domain
        self.originalBaseline = originalBaseline
        self.lastAppliedByHeadroom = lastAppliedByHeadroom
        self.targetPercent = targetPercent
        self.state = state
        self.lastError = lastError
    }

    // Before overwriting either key, persist the exact source and destination.
    // A restart may observe either endpoint or just the feature-state write.
    fileprivate var pendingWrite: PendingWrite?

    fileprivate struct PendingWrite: Sendable, Equatable, Codable {
        let from: PreferenceSnapshot
        let to: PreferenceSnapshot

        func matches(_ live: PreferenceSnapshot) -> Bool {
            live == from || live == to ||
                (live.featureState == to.featureState && live.limitValue == from.limitValue)
        }
    }

    fileprivate func owns(_ live: PreferenceSnapshot) -> Bool {
        if let pendingWrite { return pendingWrite.matches(live) }
        return lastAppliedByHeadroom == live
    }
}

/// Implementations operate on ChargeLimitPreferences.domain. Writing .absent
/// removes the key. An unsupported value must cause an error before data loss.
public protocol ChargeLimitPreferenceStore: Sendable {
    func readSnapshot() throws -> PreferenceSnapshot
    func write(_ value: PreferenceValue, forKey key: String) throws
}

/// Each save must atomically replace the durable record before returning.
public protocol OwnershipJournalStore: Sendable {
    func load() throws -> OwnershipJournalRecord?
    func save(_ record: OwnershipJournalRecord) throws
    func clear() throws
}

public protocol ChargeLimitNotificationPoster: Sendable {
    func post(_ name: String) throws
}

/// Throw if the requested state cannot be confirmed.
public protocol ChargeLimitVerifier: Sendable {
    func verifyLimit(_ percent: Int) throws
    func verifyRestore(_ baseline: PreferenceSnapshot) throws
}

public enum OwnershipJournalError: Error, Equatable, Sendable {
    case incompatibleJournal
    case externalDivergence
}

public enum RestoreResult: Sendable, Equatable, Codable {
    case noOwnership
    case restored
    case skippedDueToExternalDivergence
}

/// Use one coordinator per store. Transactions are serialized, including
/// verification. Store and verifier callbacks must not reenter the coordinator.
public final class OwnershipJournalCoordinator: Sendable {
    private let lock = NSLock()
    private let preferences: any ChargeLimitPreferenceStore
    private let journal: any OwnershipJournalStore
    private let notifier: any ChargeLimitNotificationPoster
    private let verifier: any ChargeLimitVerifier

    public init(preferences: any ChargeLimitPreferenceStore, journal: any OwnershipJournalStore,
                notifier: any ChargeLimitNotificationPoster, verifier: any ChargeLimitVerifier) {
        self.preferences = preferences
        self.journal = journal
        self.notifier = notifier
        self.verifier = verifier
    }

    public func applyLimit(_ percent: Int) throws {
        try ChargeLimitPolicy.validatePercent(percent)
        try lock.withLock {
            let existing = try loadOwnership()
            let live = try preferences.readSnapshot()
            if let existing, !existing.owns(live) { throw OwnershipJournalError.externalDivergence }

            var record = existing ?? OwnershipJournalRecord(originalBaseline: live)
            let desired = PreferenceSnapshot.limit(percent)
            record.targetPercent = percent
            record.state = .applying
            record.pendingWrite = .init(from: live, to: desired)
            record.lastError = nil
            try journal.save(record)

            try writeAndNotify(desired)
            try verifier.verifyLimit(percent)
            record.lastAppliedByHeadroom = desired
            record.state = .active
            record.pendingWrite = nil
            try journal.save(record)
        }
    }

    public func detectExternalDivergence() throws -> Bool {
        try lock.withLock {
            guard let record = try loadOwnership() else { return false }
            return try !record.owns(preferences.readSnapshot())
        }
    }

    @discardableResult
    public func restoreOriginal() throws -> RestoreResult {
        try lock.withLock {
            var recovery: OwnershipJournalRecord?
            do {
                guard var record = try loadOwnership() else { return .noOwnership }
                recovery = record
                let live = try preferences.readSnapshot()
                guard record.owns(live) else {
                    try journal.clear()
                    return .skippedDueToExternalDivergence
                }
                record.state = .restoring
                record.pendingWrite = .init(from: live, to: record.originalBaseline)
                record.lastError = nil
                try journal.save(record)
                recovery = record

                try writeAndNotify(record.originalBaseline)
                try verifier.verifyRestore(record.originalBaseline)
                try journal.clear()
                return .restored
            } catch OwnershipJournalError.incompatibleJournal where recovery == nil {
                throw OwnershipJournalError.incompatibleJournal
            } catch {
                // Retry a transient load failure only to record the error. Never
                // synthesize a replacement baseline if storage remains unreadable.
                guard var record = recovery ?? (try? loadOwnership()) else { throw error }
                record.state = .restoreFailed
                record.lastError = String(describing: error)
                try journal.save(record)
                throw error
            }
        }
    }

    private func loadOwnership() throws -> OwnershipJournalRecord? {
        guard let record = try journal.load(), record.state != .idle else { return nil }
        guard record.domain == ChargeLimitPreferences.domain, record.schemaVersion == 1 else {
            throw OwnershipJournalError.incompatibleJournal
        }
        return record
    }

    private func writeAndNotify(_ snapshot: PreferenceSnapshot) throws {
        try preferences.write(snapshot.featureState, forKey: ChargeLimitPreferences.featureStateKey)
        try preferences.write(snapshot.limitValue, forKey: ChargeLimitPreferences.limitValueKey)
        try notifier.post(ChargeLimitPreferences.notification)
    }
}
