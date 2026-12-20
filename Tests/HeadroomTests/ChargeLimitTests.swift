import XCTest
import ChargeLimitCore

final class ChargeLimitTests: XCTestCase {
    func testEverySliderStepAndRejectedInputs() throws {
        XCTAssertEqual(ChargeLimitPolicy.minPercent, 50)
        XCTAssertEqual(ChargeLimitPolicy.maxPercent, 80)
        XCTAssertEqual(ChargeLimitPolicy.defaultPercent, 60)
        XCTAssertEqual(ChargeLimitPolicy.allowedRange, 50...80)
        let store = Fixture()
        for value in [Int.min, -1, 0, 49, 81, 100, Int.max] {
            XCTAssertThrowsError(try ChargeLimitPolicy.validatePercent(value)) {
                XCTAssertEqual($0 as? ChargeLimitValidationError, .outOfRange(value))
            }
            XCTAssertThrowsError(try store.coordinator.applyLimit(value))
        }
        XCTAssertTrue(store.events.isEmpty)
        for value in 50...80 {
            XCTAssertEqual(try ChargeLimitPolicy.validatePercent(value), value)
            try store.coordinator.applyLimit(value)
            XCTAssertEqual(store.live, limit(value))
        }
    }

    private func record(_ soc: Int, owner: Int = 0, terminated: Int = 0,
                        drain: Int = 1, reason: String = "manualChargeLimit") -> String {
        """
            {
            Terminated = \(terminated);
            chargeSocLimitDrain = \(drain);
            chargeSocLimitIsEOC = 1;
            chargeSocLimitNoChargeToFull = 0;
            chargeSocLimitOwner = \(owner);
            chargeSocLimitReason = \(reason);
            chargeSocLimitSoc = \(soc);
        }
        """
    }

    private func parse(_ records: String...) -> BattLimitSnapshot {
        BattLimitParser.parse("Battery level limits:\n(\n" + records.joined(separator: ",\n") + "\n)")
    }

    func testMatchingOwnersAndOwnerZeroAlone() throws {
        let snapshot = parse(record(80, owner: 49686), record(80))
        XCTAssertEqual(snapshot.records.map(\.owner), [49686, 0])
        XCTAssertEqual(snapshot.activeManualRecords, snapshot.records)
        XCTAssertFalse(snapshot.hasConflict)
        XCTAssertFalse(snapshot.isMalformed)
        XCTAssertNil(snapshot.parseError)
        XCTAssertTrue(snapshot.drainEnabled)
        XCTAssertEqual(snapshot.effectiveManualLimitSoc, 80)
        XCTAssertEqual(parse(record(60), record(60)).effectiveManualLimitSoc, 60)
        let zero = parse(record(75, drain: 0, reason: "\"manualChargeLimit\""))
        XCTAssertEqual(zero.effectiveManualLimitSoc, 75)
        XCTAssertFalse(zero.drainEnabled)
        XCTAssertEqual(zero.records, [BattLimitRecord(
            terminated: false, drain: false, isEOC: true, noChargeToFull: false,
            owner: 0, reason: "manualChargeLimit", soc: 75
        )])
        try roundTrip(snapshot)
    }

    func testInactiveUnrelatedAndConflictingRecords() {
        let old = record(80, owner: 25, terminated: 1)
        let unrelated = record(95, reason: "otherLimit")
        let inactive = parse(old, unrelated)
        XCTAssertEqual(inactive.records.count, 2)
        XCTAssertTrue(inactive.activeManualRecords.isEmpty)
        XCTAssertNil(inactive.effectiveManualLimitSoc)
        XCTAssertFalse(inactive.drainEnabled)
        let mixed = parse(old, unrelated, record(60, drain: 0))
        XCTAssertEqual(mixed.effectiveManualLimitSoc, 60)
        XCTAssertFalse(mixed.hasConflict)
        XCTAssertFalse(mixed.drainEnabled)
        for owner in [0, 49686] {
            let conflict = parse(record(60), record(80, owner: owner), old)
            XCTAssertTrue(conflict.hasConflict)
            XCTAssertFalse(conflict.isMalformed)
            XCTAssertNil(conflict.effectiveManualLimitSoc)
            XCTAssertEqual(conflict.activeManualRecords.count, 2)
        }
    }

    func testEmptyOutputIsNotMalformed() {
        for text in ["", " \t\r\n", "No battery level limits\n", "Battery level limits:\n(\n)", " () "] {
            XCTAssertEqual(BattLimitParser.parse(text), BattLimitSnapshot())
        }
    }

    func testMalformedRecordsNeverVerifyEvenAfterAValidRecord() {
        let good = record(60)
        var invalid = ["Battery level limits:", "(", "{", "(})", "((()))", "() extra", "nonsense",
                       "(\(good)", "(\(good.dropLast()))", "(\(good) \(good))", "(\(good), {})",
                       "(\(good),", "(\(good), {", "(\(good), { \"bad = 1; })",
                       String(repeating: "(", count: 10000), "(\u{0})", "🔋"]
        for (original, bad) in [
            ("Terminated = 0;", ""), ("Terminated = 0", "Terminated = 2"),
            ("Drain = 1", "Drain = yes"), ("IsEOC = 1", "IsEOC = 1.5"),
            ("NoChargeToFull = 0", "NoChargeToFull = -1"), ("Owner = 0", "Owner = -5"),
            ("Owner = 0", "Owner = 99999999999999999999999"),
            ("manualChargeLimit", "\"\""), ("manualChargeLimit", "\"   \""),
            ("Soc = 60;", "Soc = 60; chargeSocLimitSoc = 80;"),
            ("Soc = 60", "Soc = 60x"), ("Soc = 60", "Soc = 101"), ("Soc = 60", "Soc = -1")
        ] {
            invalid.append("(\(good), \(good.replacingOccurrences(of: original, with: bad)))")
        }
        for text in invalid {
            let snapshot = BattLimitParser.parse(text)
            XCTAssertTrue(snapshot.isMalformed, text)
            XCTAssertNotNil(snapshot.parseError)
            XCTAssertNil(snapshot.effectiveManualLimitSoc)
        }
    }

    func testStatusPrecedence() throws {
        var input = ChargeLimitObservation(
            desiredEnabled: false, desiredTargetPercent: 49, parsedBattLimit: parse(record(80)),
            externalPowerConnected: false, pendingTransition: true, externalOverrideDetected: true,
            restoreFailed: true, restoreFailureReason: "Cannot restore"
        )
        func status() -> ChargeLimitStatus { ChargeLimitStateMachine.deriveStatus(input) }
        XCTAssertEqual(status(), .restoreFailed(reason: "Cannot restore"))
        input.restoreFailed = false
        XCTAssertEqual(status(), .off)
        input.desiredEnabled = true
        XCTAssertEqual(status(), .macOSOverride(targetPercent: 49, effectiveLimitPercent: 80))
        input.parsedBattLimit = parse("bad")
        XCTAssertEqual(status(), .macOSOverride(targetPercent: 49, effectiveLimitPercent: nil))
        input.externalOverrideDetected = false
        input.parsedBattLimit = parse(record(49))
        assertUnverified(status(), target: 49)
        input.desiredTargetPercent = 81
        assertUnverified(status(), target: 81)
        input.desiredTargetPercent = 60
        for snapshot in [parse("bad"), parse(record(60), record(80))] {
            input.parsedBattLimit = snapshot
            for pending in [true, false] {
                input.pendingTransition = pending
                assertUnverified(status())
            }
        }
        input.parsedBattLimit = .init()
        assertUnverified(status())
        input.pendingTransition = true
        XCTAssertEqual(status(), .applying(targetPercent: 60))
        input.parsedBattLimit = parse(record(80))
        XCTAssertEqual(status(), .applying(targetPercent: 60))
        input.pendingTransition = false
        XCTAssertEqual(status(), .macOSOverride(targetPercent: 60, effectiveLimitPercent: 80))
        try roundTrip(input)
        try roundTrip(status())
    }

    private func assertUnverified(_ status: ChargeLimitStatus, target: Int = 60,
                                  file: StaticString = #filePath, line: UInt = #line) {
        guard case let .unverified(percent, reason) = status else {
            return XCTFail("Unexpected status \(status)", file: file, line: line)
        }
        XCTAssertEqual(percent, target, file: file, line: line)
        XCTAssertNotNil(reason, file: file, line: line)
    }

    func testVerifiedTargetPowerAndBatteryTransitions() {
        var input = ChargeLimitObservation(desiredEnabled: true, parsedBattLimit: parse(record(60)),
                                           externalPowerConnected: false, pendingTransition: true)
        func status() -> ChargeLimitStatus { ChargeLimitStateMachine.deriveStatus(input) }
        XCTAssertEqual(status(), .onBattery(targetPercent: 60))
        input.externalPowerConnected = true
        assertUnverified(status())
        input.currentBatteryPercent = 70
        XCTAssertEqual(status(), .draining(targetPercent: 60))
        input.currentBatteryPercent = 60
        XCTAssertEqual(status(), .holding(targetPercent: 60))
        input.desiredTargetPercent = 75
        XCTAssertEqual(status(), .applying(targetPercent: 75))
        input.parsedBattLimit = parse(record(75))
        XCTAssertEqual(status(), .charging(targetPercent: 75))
        input.externalPowerConnected = false
        XCTAssertEqual(status(), .onBattery(targetPercent: 75))
    }

    func testTypedBaselineSurvivesEditsAndRestarts() throws {
        XCTAssertEqual(ChargeLimitPreferences.domain, "com.apple.smartcharging.topoffprotection")
        let values: [PreferenceValue] = [.absent, .int(1), .bool(true), .double(1.25), .string("01"),
                                         .other(typeName: "Data", description: "AA==")]
        for feature in values {
            for value in values {
                let original = PreferenceSnapshot(featureState: feature, limitValue: value)
                let store = Fixture(original)
                try store.coordinator.applyLimit(60)
                let first = try XCTUnwrap(store.record)
                XCTAssertEqual(first.domain, ChargeLimitPreferences.domain)
                XCTAssertEqual(first.schemaVersion, 1)
                XCTAssertEqual(first.originalBaseline, original)
                XCTAssertEqual(first.lastAppliedByHeadroom, limit(60))
                XCTAssertEqual(first.state, .active)
                XCTAssertNil(first.lastError)
                try store.coordinator.applyLimit(75)
                XCTAssertEqual(store.record?.capturedAt, first.capturedAt)
                XCTAssertEqual(store.record?.originalBaseline, original)
                XCTAssertEqual(store.record?.lastAppliedByHeadroom, limit(75))
                XCTAssertEqual(store.record?.targetPercent, 75)
                XCTAssertFalse(try store.coordinator.detectExternalDivergence())
                XCTAssertEqual(try store.coordinator.restoreOriginal(), .restored)
                XCTAssertEqual(store.live, original)
                XCTAssertNil(store.record)
                XCTAssertEqual(try store.coordinator.restoreOriginal(), .noOwnership)
            }
        }
    }

    func testDurabilityAndVerificationOrder() throws {
        let store = Fixture()
        try store.coordinator.applyLimit(60)
        XCTAssertEqual(store.events, [.load, .read, .save(.applying), .feature, .limit,
                                      .notify, .verifyLimit, .save(.active)])
        store.events = []
        XCTAssertEqual(try store.coordinator.restoreOriginal(), .restored)
        XCTAssertEqual(store.events, [.load, .read, .save(.restoring), .feature, .limit,
                                      .notify, .verifyRestore, .clear])
    }

    func testAppleChangesAreNeverOverwritten() throws {
        for change in [limit(80), .init(featureState: .bool(true), limitValue: .int(60)),
                       .init(featureState: .int(1), limitValue: .absent)] {
            let store = Fixture()
            try store.coordinator.applyLimit(60)
            store.live = change
            XCTAssertTrue(try store.coordinator.detectExternalDivergence())
            XCTAssertThrowsError(try store.coordinator.applyLimit(70)) {
                XCTAssertEqual($0 as? OwnershipJournalError, .externalDivergence)
            }
            store.events = []
            XCTAssertEqual(try store.coordinator.restoreOriginal(), .skippedDueToExternalDivergence)
            XCTAssertEqual(store.events, [.load, .read, .clear])
            XCTAssertEqual(store.live, change)
            XCTAssertNil(store.record)
            XCTAssertFalse(try store.coordinator.detectExternalDivergence())
            try store.coordinator.applyLimit(65)
            XCTAssertEqual(store.record?.originalBaseline, change)
        }
    }

    func testApplyFailuresBeforeAndAfterEveryStep() throws {
        for editing in [false, true] {
            for step in [Step.load, .read, .save(.applying), .feature, .limit, .notify,
                         .verifyLimit, .save(.active)] {
                for edge in Edge.allCases {
                    let store = Fixture()
                    let original = store.live
                    if editing { try store.coordinator.applyLimit(60) }
                    let previous = store.live
                    store.fault = Fault(step: step, edge: edge)
                    XCTAssertThrowsError(try store.coordinator.applyLimit(75))
                    XCTAssertNil(store.fault)
                    let started = step != .load && step != .read &&
                        !(step == .save(.applying) && edge == .before)
                    if !started || step == .save(.applying) {
                        XCTAssertEqual(store.live, previous)
                    }
                    if started {
                        let committed = step == .save(.active) && edge == .after
                        XCTAssertEqual(store.record?.state, committed ? .active : .applying)
                        XCTAssertEqual(store.record?.targetPercent, 75)
                    }
                    let hasOwnership = started || editing
                    XCTAssertEqual(store.record?.originalBaseline, hasOwnership ? original : nil)
                    XCTAssertFalse(try store.coordinator.detectExternalDivergence())
                    XCTAssertEqual(try store.coordinator.restoreOriginal(),
                                   hasOwnership ? .restored : .noOwnership)
                    XCTAssertEqual(store.live, original)
                    XCTAssertNil(store.record)
                }
            }
        }
    }

    func testRestoreFailuresRetainBaselineAndRetryAfterRestart() throws {
        for step in [Step.load, .read, .save(.restoring), .feature, .limit, .notify, .verifyRestore, .clear] {
            for edge in Edge.allCases {
                let store = Fixture()
                let original = store.live
                try store.coordinator.applyLimit(60)
                store.fault = Fault(step: step, edge: edge)
                XCTAssertThrowsError(try store.coordinator.restoreOriginal())
                XCTAssertNil(store.fault)
                let failed = try XCTUnwrap(store.record)
                XCTAssertEqual(failed.originalBaseline, original)
                XCTAssertEqual(failed.state, .restoreFailed)
                XCTAssertNotNil(failed.lastError)
                XCTAssertFalse(try store.coordinator.detectExternalDivergence())
                XCTAssertEqual(try store.coordinator.restoreOriginal(), .restored)
                XCTAssertEqual(store.live, original)
                XCTAssertNil(store.record)
            }
        }
    }

    func testRepeatedPartialWritesAndReenableAfterFailedRestore() throws {
        let store = Fixture()
        let original = store.live
        store.fault = Fault(step: .feature, edge: .after)
        XCTAssertThrowsError(try store.coordinator.applyLimit(60))
        XCTAssertEqual(store.live, .init(featureState: .int(1), limitValue: original.limitValue))
        try store.coordinator.applyLimit(75)
        store.fault = Fault(step: .limit, edge: .before)
        XCTAssertThrowsError(try store.coordinator.restoreOriginal())
        XCTAssertEqual(store.live, .init(featureState: original.featureState, limitValue: .int(75)))
        try store.coordinator.applyLimit(55)
        XCTAssertEqual(store.record?.originalBaseline, original)
        XCTAssertEqual(try store.coordinator.restoreOriginal(), .restored)
        XCTAssertEqual(store.live, original)
    }

    func testExternalChangesAfterInterruptedWritesArePreserved() throws {
        for restoring in [false, true] {
            let store = Fixture()
            try store.coordinator.applyLimit(60)
            store.fault = Fault(step: .feature, edge: .after)
            if restoring {
                XCTAssertThrowsError(try store.coordinator.restoreOriginal())
            } else {
                XCTAssertThrowsError(try store.coordinator.applyLimit(70))
            }
            store.live = limit(80)
            XCTAssertTrue(try store.coordinator.detectExternalDivergence())
            XCTAssertEqual(try store.coordinator.restoreOriginal(), .skippedDueToExternalDivergence)
            XCTAssertEqual(store.live, limit(80))
            XCTAssertNil(store.record)
        }
    }

    func testForeignAndUnsupportedJournalsAreLeftUntouched() throws {
        let store = Fixture()
        for record in [OwnershipJournalRecord(schemaVersion: 2, originalBaseline: store.live, state: .active),
                       OwnershipJournalRecord(domain: "different", originalBaseline: store.live, state: .active)] {
            store.record = record
            XCTAssertThrowsError(try store.coordinator.restoreOriginal())
            XCTAssertThrowsError(try store.coordinator.applyLimit(60))
            XCTAssertEqual(store.record, record)
        }
        XCTAssertEqual(store.events, [.load, .load, .load, .load])
    }
}

private func roundTrip<T: Codable & Equatable>(_ value: T) throws {
    let encoded = try JSONEncoder().encode(value)
    XCTAssertEqual(try JSONDecoder().decode(T.self, from: encoded), value)
}

private func limit(_ percent: Int) -> PreferenceSnapshot {
    PreferenceSnapshot(featureState: .int(1), limitValue: .int(percent))
}

private enum Step: Equatable, Sendable {
    case load, read, save(JournalLifecycleState), feature, limit, notify, verifyLimit, verifyRestore, clear
}

private enum Edge: CaseIterable, Sendable { case before, after }

private struct Fault: Error, Equatable {
    let step: Step
    let edge: Edge
}

// Each test uses a single synchronous fixture. Recreate the coordinator on every
// access and serialize on save so recovery relies only on persisted information.
private final class Fixture: ChargeLimitPreferenceStore, OwnershipJournalStore,
                             ChargeLimitNotificationPoster, ChargeLimitVerifier, @unchecked Sendable {
    var live: PreferenceSnapshot
    var record: OwnershipJournalRecord?
    var events: [Step] = []
    var fault: Fault?

    init(_ initial: PreferenceSnapshot = .init(featureState: .absent, limitValue: .double(80))) {
        live = initial
    }

    var coordinator: OwnershipJournalCoordinator {
        OwnershipJournalCoordinator(preferences: self, journal: self, notifier: self, verifier: self)
    }

    private func perform<T>(_ step: Step, _ action: () throws -> T) throws -> T {
        func check(_ edge: Edge) throws {
            if let fault, fault == Fault(step: step, edge: edge) {
                self.fault = nil
                throw fault
            }
        }
        try check(.before)
        events.append(step)
        let result = try action()
        try check(.after)
        return result
    }

    func readSnapshot() throws -> PreferenceSnapshot { try perform(.read) { live } }

    func write(_ value: PreferenceValue, forKey key: String) throws {
        switch key {
        case "MCLFeatureState":
            try perform(.feature) { live = .init(featureState: value, limitValue: live.limitValue) }
        case "mclLimitValue":
            try perform(.limit) { live = .init(featureState: live.featureState, limitValue: value) }
        default:
            XCTFail("Unexpected key \(key)")
        }
    }

    func load() throws -> OwnershipJournalRecord? { try perform(.load) { record } }

    func save(_ record: OwnershipJournalRecord) throws {
        try perform(.save(record.state)) {
            let data = try PropertyListEncoder().encode(record)
            self.record = try PropertyListDecoder().decode(OwnershipJournalRecord.self, from: data)
            XCTAssertEqual(self.record, record)
        }
    }

    func clear() throws { try perform(.clear) { record = nil } }

    func post(_ name: String) throws {
        try perform(.notify) { XCTAssertEqual(name, "com.apple.smartcharging.defaultschanged") }
    }

    func verifyLimit(_ percent: Int) throws {
        try perform(.verifyLimit) { XCTAssertEqual(live, limit(percent)) }
    }

    func verifyRestore(_ baseline: PreferenceSnapshot) throws {
        try perform(.verifyRestore) { XCTAssertEqual(live, baseline) }
    }
}
