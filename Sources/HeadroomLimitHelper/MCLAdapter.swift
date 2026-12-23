import ChargeLimitCore
import Foundation
import notify
import os

private typealias Keys = ChargeLimitPreferences

struct MCLPreferences: ChargeLimitPreferenceStore {
    private var domain: CFString { Keys.domain as CFString }
    private var user: CFString { kCFPreferencesCurrentUser } // The LaunchDaemon runs as root.
    private var host: CFString { kCFPreferencesAnyHost }

    private func synchronize() throws {
        guard CFPreferencesSynchronize(domain, user, host) else { throw HelperFailure.systemError }
    }

    func readSnapshot() throws -> PreferenceSnapshot {
        try synchronize()
        func value(_ key: String) throws -> PreferenceValue {
            guard let raw = CFPreferencesCopyValue(key as CFString, domain, user, host)
            else { return .absent }
            if CFGetTypeID(raw) == CFBooleanGetTypeID(), let flag = raw as? Bool { return .bool(flag) }
            guard let number = raw as? Int else { throw HelperFailure.unsupportedPreferences }
            return .int(number)
        }
        return try PreferenceSnapshot(featureState: value(Keys.featureStateKey), limitValue: value(Keys.limitValueKey))
    }

    func write(_ value: PreferenceValue, forKey key: String) throws {
        guard key == Keys.featureStateKey || key == Keys.limitValueKey else {
            throw HelperFailure.unsupportedPreferences
        }
        let raw: NSNumber?
        switch value {
        case .absent: raw = nil
        case .int(let n): raw = NSNumber(value: n)
        case .bool(let b): raw = NSNumber(value: b)
        default: throw HelperFailure.unsupportedPreferences
        }
        CFPreferencesSetValue(key as CFString, raw, domain, user, host)
        try synchronize()
    }
}

private extension PreferenceSnapshot {
    var unrestricted: Bool {
        featureState == .absent || featureState == .int(0) || featureState == .bool(false)
    }

    var restoreValues: Self {
        unrestricted ? Self(featureState: .int(0), limitValue: .int(100)) : self
    }
}

// Keep the exact original values in P1. Only during a restore, translate
// disabled/absent to the explicit release that PowerUIAgent understands.
// Project that pair (or the first write alone) back for P1 crash recovery.
private struct MCLAdapter: ChargeLimitPreferenceStore {
    let store: any ChargeLimitPreferenceStore
    let journal: any OwnershipJournalStore

    func readSnapshot() throws -> PreferenceSnapshot {
        let live = try store.readSnapshot()
        guard let record = try journal.load(), record.state != .idle else {
            if live.unrestricted { return live }
            guard live.featureState == .int(1) || live.featureState == .bool(true),
                  case .int(let limit) = live.limitValue, (1...100).contains(limit)
            else { throw HelperFailure.unsupportedPreferences }
            return live
        }
        let baseline = record.originalBaseline
        if (record.state == .restoring || record.state == .restoreFailed),
           baseline.unrestricted, live.featureState == .int(0) {
            if live == baseline.restoreValues { return baseline }
            return .init(featureState: baseline.featureState, limitValue: live.limitValue)
        }
        return live
    }

    func write(_ value: PreferenceValue, forKey key: String) throws {
        if let record = try journal.load(), record.state == .restoring {
            let pair = record.originalBaseline.restoreValues
            try store.write(key == Keys.featureStateKey ? pair.featureState : pair.limitValue, forKey: key)
        } else {
            try store.write(value, forKey: key)
        }
    }
}

struct MCLNotifier: ChargeLimitNotificationPoster {
    func post(_ name: String) throws {
        guard name == Keys.notification, notify_post(name) == NOTIFY_STATUS_OK
        else { throw HelperFailure.systemError }
    }
}

struct FileJournal: OwnershipJournalStore {
    var file = PrivateFile(path: ChargeLimitXPCConstants.journalPath)

    func load() throws -> OwnershipJournalRecord? {
        try JSONDecoder().decode(OwnershipJournalRecord?.self, from: file.read())
    }

    func clear() throws { try replace(with: Data("null".utf8)) }
    func save(_ record: OwnershipJournalRecord) throws {
        try replace(with: JSONEncoder().encode(record))
    }

    private func replace(with data: Data) throws {
        let dir = try file.directory()
        defer { close(dir) }
        let name = (file.path as NSString).lastPathComponent
        var info = stat()
        if fstatat(dir, name, &info, AT_SYMLINK_NOFOLLOW) == 0 {
            _ = try file.read()
        } else if errno != ENOENT { throw HelperFailure.unsafeFile }

        let temp = ".journal-" + UUID().uuidString
        let fd = openat(dir, temp, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw HelperFailure.unsafeFile }
        defer { close(fd); unlinkat(dir, temp, 0) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard fchmod(fd, 0o600) == 0 else { throw HelperFailure.unsafeFile }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        guard renameat(dir, temp, dir, name) == 0, fsync(dir) == 0 else { throw HelperFailure.systemError }
    }
}

enum PMSet {
    static func parse(_ output: String) -> BattLimitSnapshot {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .init(parseError: "Empty pmset output") }
        return BattLimitParser.parse(text == "No battery level limits set" ? "No battery level limits" : text)
    }

    static func snapshot() -> BattLimitSnapshot {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "battlimit"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do {
            try process.run()
            guard done.wait(timeout: .now() + 2) == .success else {
                if process.isRunning { process.terminate() }
                return .init(parseError: "pmset timed out")
            }
            guard process.terminationStatus == 0,
                  let data = try pipe.fileHandleForReading.readToEnd(),
                  let output = String(data: data, encoding: .utf8) else { throw HelperFailure.systemError }
            return parse(output)
        } catch { return .init(parseError: "pmset unavailable") }
    }
}

private struct MCLVerifier: ChargeLimitVerifier {
    let read: @Sendable () -> BattLimitSnapshot
    let preferences: any ChargeLimitPreferenceStore
    private let cached = OSAllocatedUnfairLock<BattLimitSnapshot?>(initialState: nil)

    // One bounded pmset observation per transaction, shared with the reply.
    func snapshot() -> BattLimitSnapshot {
        cached.withLock { value in
            if let value { return value }
            let result = read()
            value = result
            return result
        }
    }

    func verifyLimit(_ percent: Int) throws {
        guard snapshot().effectiveManualLimitSoc == percent else { throw HelperFailure.pending }
    }

    func verifyRestore(_ baseline: PreferenceSnapshot) throws {
        guard try preferences.readSnapshot() == baseline.restoreValues else { throw HelperFailure.systemError }
        let observed = snapshot()
        guard !observed.isMalformed, !observed.hasConflict else { throw HelperFailure.pending }
        if baseline.unrestricted {
            guard observed.activeManualRecords.isEmpty || observed.effectiveManualLimitSoc == 100
            else { throw HelperFailure.pending }
        } else if baseline.limitValue != observed.effectiveManualLimitSoc.map(PreferenceValue.int) {
            throw HelperFailure.pending
        }
    }
}

/// One instance shared by all clients. Serialize the generation check, P1
/// transaction and reconciliation so an older request cannot overtake a newer one.
final class HelperService {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private let preferences: MCLAdapter
    private let journal: any OwnershipJournalStore
    private let notifier: any ChargeLimitNotificationPoster
    private let supportsActivation: Bool
    private let snapshot: @Sendable () -> BattLimitSnapshot

    init(preferences: any ChargeLimitPreferenceStore = MCLPreferences(),
         journal: any OwnershipJournalStore = FileJournal(),
         notifier: any ChargeLimitNotificationPoster = MCLNotifier(),
         supportsActivation: Bool = ChargeLimitPolicy.supportsActivation,
         snapshot: @escaping @Sendable () -> BattLimitSnapshot = { PMSet.snapshot() }) {
        self.preferences = MCLAdapter(store: preferences, journal: journal)
        self.journal = journal
        self.notifier = notifier
        self.supportsActivation = supportsActivation
        self.snapshot = snapshot
    }

    func readState() -> ChargeLimitHelperReply { perform() }

    func applyLimit(percent: Int, generation: UInt64) -> ChargeLimitHelperReply {
        guard supportsActivation else { return .init(error: .unsupportedOS) }
        guard ChargeLimitPolicy.allowedRange.contains(percent) else { return .init(error: .invalidPercent) }
        return perform(generation) { try $0.applyLimit(percent) }
    }

    func disable(generation: UInt64) -> ChargeLimitHelperReply {
        perform(generation) { _ = try $0.restoreOriginal() }
    }

    private func perform(_ next: UInt64? = nil,
                         change: ((OwnershipJournalCoordinator) throws -> Void)? = nil) -> ChargeLimitHelperReply {
        lock.withLock {
            if let next {
                guard next > generation else { return .init(error: .staleGeneration) }
                generation = next
            }
            do {
                let verifier = MCLVerifier(read: snapshot, preferences: preferences.store)
                let coordinator = OwnershipJournalCoordinator(preferences: preferences, journal: journal,
                                                              notifier: notifier, verifier: verifier)
                if let change {
                    do {
                        try change(coordinator)
                    } catch HelperFailure.pending {
                        // P1 preserves the in-flight write. Its restore catch labels
                        // any verifier throw as failed, including normal agent lag.
                        if var record = try journal.load(), record.state == .restoreFailed {
                            record.state = .restoring
                            record.lastError = nil
                            try journal.save(record)
                        }
                    }
                }
                return try reconcile(verifier, diverged: coordinator.detectExternalDivergence())
            } catch OwnershipJournalError.externalDivergence { return .init(error: .externalDivergence) }
            catch OwnershipJournalError.incompatibleJournal { return .init(error: .incompatibleJournal) }
            catch HelperFailure.unsupportedPreferences { return .init(error: .unsupportedPreferences) }
            catch { return .init(error: .operationFailed) }
        }
    }

    private func reconcile(_ verifier: MCLVerifier, diverged: Bool) throws -> ChargeLimitHelperReply {
        let observed = verifier.snapshot()
        var record = try journal.load()
        if let current = record, !diverged {
            switch current.state {
            case .applying:
                if let target = current.targetPercent, observed.effectiveManualLimitSoc == target,
                   try preferences.readSnapshot() == PreferenceSnapshot(featureState: .int(1), limitValue: .int(target)) {
                    // Rebuild via the public initializer to retire P1's pending
                    // write without replaying it or retaining its source as owned.
                    let active = OwnershipJournalRecord(capturedAt: current.capturedAt,
                        originalBaseline: current.originalBaseline,
                        lastAppliedByHeadroom: .init(featureState: .int(1), limitValue: .int(target)),
                        targetPercent: target, state: .active)
                    try journal.save(active)
                    record = active
                }
            case .restoring:
                // A restart between the two preference writes leaves disable pending.
                guard try preferences.store.readSnapshot() == current.originalBaseline.restoreValues else { break }
                do {
                    try verifier.verifyRestore(current.originalBaseline)
                    try journal.clear()
                    record = nil
                } catch HelperFailure.pending { break }
            default: break
            }
        }
        let state = ChargeLimitHelperState(generation: generation, lifecycle: record?.state ?? .idle,
            targetPercent: record?.targetPercent, battLimit: observed, externalOverrideDetected: diverged)
        return .init(state: state, error: state.lifecycle == .restoreFailed ? .restoreFailed : nil)
    }
}
