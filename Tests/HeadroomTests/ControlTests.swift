import Foundation
import Security
import XCTest
@testable import Headroom
@testable import HeadroomControlDaemon
import ControlShared

/// The real validation and state machine run against this in-memory SMC.
private final class Rig: SMCTransport, ThermalSensors, Journal {
    let client = UUID()
    var now = ContinuousClock.now
    var metadata = [String: SMCInfo]()
    var values = [String: UInt32]()
    var writes = [String]()
    var records = [Fan: FanRecord]()
    var thermalState = ProcessInfo.ThermalState.nominal
    var temperatures: (Float, Float)? = (50, 45)
    var age = Duration.zero
    var samples = 0
    var reads = 0
    var targetDelay = [Fan: Duration]()
    private var queued = [String: (visible: ContinuousClock.Instant, bits: UInt32)]()
    var afterRead: ((String) -> Void)?
    var rejectWrite: String?
    var ignoreWrite: String?
    var afterWrite: ((String) -> Void)?
    var rejectSave: ((Fan, FanRecord) -> Bool)?
    var afterSave: ((Fan, FanRecord) -> Void)?
    var failNextRead: String?

    init() {
        values["FNum"] = 2
        for fan in Fan.allCases {
            values[fan.key("md")] = 0
            put(fan.key("Mn"), 2317)
            put(fan.key("Mx"), 7826)
            put(fan.key("Ac"), 5000)
            put(fan.key("Tg"), 0)
        }
        put("TCMz", 43)
        put("Tg00", 44)
        put("Tg01", 46)
        for key in values.keys {
            let byte = key == "FNum" || key.hasSuffix("md")
            let writable = key.hasSuffix("md") || key.hasSuffix("Tg")
            metadata[key] = SMCInfo(type: byte ? "ui8 " : "flt ", size: byte ? 1 : 4,
                                    attributes: writable ? 0xc0 : 0x80)
        }
    }

    func session(journal: Journal? = nil, sensors: ThermalSensors? = nil) -> FanSession {
        FanSession(fans: FanSMC(self), sensors: sensors ?? self, journal: journal ?? self, now: { self.now })
    }

    func put(_ key: String, _ value: Float) { values[key] = value.bitPattern }
    func info(_ key: String) -> SMCInfo? { metadata[key] }
    func keyNames() -> [String]? { Array(metadata.keys) }
    func read(_ key: String, size: UInt32) -> UInt32? {
        reads += 1
        if key == failNextRead { failNextRead = nil; return nil }
        if let change = queued[key], now >= change.visible {
            values[key] = change.bits
            queued[key] = nil
        }
        defer { afterRead?(key) }
        return values[key]
    }

    func write(_ key: String, size: UInt32, bits: UInt32) -> Bool {
        let value = size == 1 ? Int(bits) : Int(Float(bitPattern: bits))
        let event = "\(key)=\(value)"
        writes.append(event)
        // Mac17,9 rejects target writes in Auto.
        if key.hasSuffix("Tg"), values[String(key.prefix(2)) + "md"] != 1 { return false }
        guard event != rejectWrite else { return false }
        if event != ignoreWrite {
            if let fan = Fan.allCases.first(where: { $0.key("Tg") == key }), let delay = targetDelay[fan] {
                queued[key] = (now + delay, bits)
            } else {
                if bits == 0 && key.hasSuffix("md") { queued[String(key.prefix(2)) + "Tg"] = nil }
                values[key] = bits
            }
        }
        afterWrite?(event)
        return true
    }

    func sample() -> ThermalSample? {
        samples += 1
        guard let temperatures else { return nil }
        return ThermalSample(cpu: temperatures.0, gpu: temperatures.1, captured: now - age)
    }

    func load(_ fan: Fan) -> FanRecord? { records[fan] }
    func pending(_ fan: Fan) -> Bool { records[fan] != nil }
    func clear(_ fan: Fan) { records[fan] = nil }
    func save(_ record: FanRecord, for fan: Fan) -> Bool {
        guard rejectSave?(fan, record) != true else { return false }
        records[fan] = record
        afterSave?(fan, record)
        return true
    }

    func assertAuto(_ session: FanSession, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(session.owner, file: file, line: line)
        XCTAssertFalse(session.needsMonitor, file: file, line: line)
        XCTAssertTrue(records.isEmpty, file: file, line: line)
        for fan in Fan.allCases {
            XCTAssertEqual(values[fan.key("md")], 0, file: file, line: line)
        }
    }
}

final class ControlTests: XCTestCase {
    func testEngagementHasNoInterveningSavesOrThermalScans() {
        let rig = Rig(), session = rig.session()
        rig.afterSave = { [weak rig] _, record in
            XCTAssertEqual(rig?.writes.count, record.phase == .switching ? 0 : 4)
        }
        rig.afterWrite = { [weak rig] _ in
            XCTAssertEqual(rig?.samples, 1)
            for fan in Fan.allCases {
                XCTAssertEqual(rig?.records[fan], FanRecord(.switching, pending: 4000, priorTarget: 0))
            }
        }
        XCTAssertTrue(session.begin(4000, for: rig.client))
    }

    func testDelayedBeginAndUpdatesConfirmOnlyAfterBothReadbacks() throws {
        let rig = Rig(), session = rig.session()
        rig.put("F0Tg", 2317.25)
        rig.targetDelay = [.first: .seconds(1), .second: .seconds(1)]
        for rpm in [5000, 6212, 6213] {
            let beginning = rpm == 5000
            let previous = session.rpm
            XCTAssertTrue(beginning ? session.begin(rpm, for: rig.client) : session.update(rpm, for: rig.client))
            if beginning {
                XCTAssertEqual(rig.writes, ["F0md=1", "F1md=1", "F0Tg=5000", "F1Tg=5000"])
            }
            let writes = rig.writes
            let lease = session.remaining
            rig.now += .milliseconds(750)
            session.tick()
            for fan in Fan.allCases {
                let intent = beginning
                    ? FanRecord(.switching, pending: rpm, priorTarget: fan == .first ? 2317.25 : 0)
                    : FanRecord(.changing, confirmed: previous, pending: rpm)
                XCTAssertEqual(rig.records[fan], intent)
            }
            let data = try JSONEncoder().encode(session.status(for: rig.client))
            let status = try JSONDecoder().decode(FanStatusV2.self, from: data)
            XCTAssertTrue(status.accepted && status.ownsLease && !status.automatic && !status.recovering)
            XCTAssertNil(status.manualRPM)
            XCTAssertEqual(status.settlingRPM, rpm)
            XCTAssertFalse(session.status(for: UUID()).ownsLease)
            XCTAssertFalse(session.update(rpm + 1, for: rig.client))
            XCTAssertTrue(session.update(rpm, for: rig.client))
            XCTAssertEqual(rig.writes, writes)
            XCTAssertEqual(session.remaining, lease)
            rig.now += .milliseconds(250)
            session.tick()
            XCTAssertEqual(session.status(for: rig.client).manualRPM, rpm)
            XCTAssertNil(session.status(for: rig.client).settlingRPM)
            for fan in Fan.allCases {
                XCTAssertEqual(rig.records[fan], FanRecord(.manual, confirmed: rpm))
                XCTAssertEqual(rig.values[fan.key("Tg")], Float(rpm).bitPattern)
            }
            XCTAssertEqual(session.remaining, lease - 1)
        }
        XCTAssertTrue(session.auto(for: rig.client))
        rig.assertAuto(session)
    }

    func testMixedSettlementOnDiskAndRestart() throws {
        for update in [false, true] {
            for restart in [false, true] {
                let disk = try diskJournal(), rig = Rig(), session = rig.session(journal: disk)
                if update { XCTAssertTrue(session.begin(4000, for: rig.client)) }
                rig.targetDelay = [.first: .milliseconds(750), .second: .seconds(1)]
                XCTAssertTrue(update ? session.update(5000, for: rig.client) : session.begin(5000, for: rig.client))
                rig.now += .milliseconds(750)
                session.tick()
                XCTAssertEqual(disk.load(.first), FanRecord(.manual, confirmed: 5000))
                XCTAssertEqual(disk.load(.second), update
                    ? FanRecord(.changing, confirmed: 4000, pending: 5000)
                    : FanRecord(.switching, pending: 5000, priorTarget: 0))
                XCTAssertEqual(session.status(for: rig.client).settlingRPM, 5000)
                if restart {
                    rig.assertAuto(rig.session(journal: DiskJournal(directory: disk.directory)))
                } else {
                    rig.now += .milliseconds(250)
                    session.tick()
                    XCTAssertEqual(session.status(for: rig.client).manualRPM, 5000)
                    XCTAssertEqual(disk.load(.second), FanRecord(.manual, confirmed: 5000))
                    session.disconnect(rig.client)
                    rig.assertAuto(session)
                }
                XCTAssertFalse(Fan.allCases.contains(where: disk.pending))
            }
        }
    }

    func testHeartbeatAndRequestsCannotExtendSettleTimeout() {
        for update in [false, true] {
            let rig = Rig(), session = rig.session()
            rig.put("F1Tg", 2317.25)
            if update { XCTAssertTrue(session.begin(5000, for: rig.client)) }
            rig.ignoreWrite = "F1Tg=7826"
            XCTAssertTrue(update ? session.update(7826, for: rig.client) : session.begin(7826, for: rig.client))
            let writes = rig.writes
            rig.now += .milliseconds(3999)
            XCTAssertTrue(session.heartbeat(for: rig.client))
            XCTAssertTrue(session.update(Int.max, for: rig.client))
            XCTAssertFalse(session.update(5000, for: rig.client))
            XCTAssertEqual(rig.writes, writes)
            XCTAssertEqual(session.remaining, 15)
            rig.now += .milliseconds(1)
            session.tick()
            let prior = update ? "5000.0" : "2317.25"
            XCTAssertEqual(session.message, "Fan target readback timed out (F0Tg=7826.0, F1Tg=\(prior), expected 7826).")
            rig.assertAuto(session)
        }
    }

    func testFirstConfirmationAfterTheWindowCannotRescueLease() {
        let rig = Rig(), session = rig.session()
        rig.targetDelay[.second] = .milliseconds(4100)
        XCTAssertTrue(session.begin(5000, for: rig.client))
        rig.now += .milliseconds(3750)
        session.tick()
        XCTAssertEqual(session.status(for: rig.client).settlingRPM, 5000)
        rig.now += .milliseconds(750)
        session.tick()
        XCTAssertTrue(session.message.contains("timed out"))
        rig.assertAuto(session)
    }

    func testMidSettleExitRestoresBothFansAndCancelsDeadline() {
        for update in [false, true] {
            let rig = Rig(), session = rig.session()
            let exits: [() -> Void] = [
                { XCTAssertTrue(session.auto(for: rig.client)) },
                { session.disconnect(rig.client) }, session.sleep, session.terminate
            ]
            for exit in exits {
                rig.targetDelay = [:]
                if update { XCTAssertTrue(session.begin(5000, for: rig.client)) }
                rig.targetDelay[.first] = .seconds(1)
                XCTAssertTrue(update ? session.update(6212, for: rig.client) : session.begin(6212, for: rig.client))
                XCTAssertEqual(session.status(for: rig.client).settlingRPM, 6212)
                exit()
                rig.assertAuto(session)
                session.wake()
                rig.now += .seconds(5)
                session.tick()
                XCTAssertNil(session.status(for: rig.client).settlingRPM)
                XCTAssertTrue(session.message.isEmpty)
                rig.assertAuto(session)
            }
        }
    }

    func testOneForeignSampleCannotBeMaskedByDelayedTarget() {
        for immediate in [false, true] {
            let rig = Rig(), session = rig.session()
            let takeOver = { [weak rig] in
                rig?.put("F0Tg", 4999.75)
                rig?.afterRead = { [weak rig] key in
                    if key == "F0Tg" {
                        rig?.afterRead = nil
                        rig?.put(key, 5000)
                    }
                }
            }
            if immediate {
                rig.afterWrite = { if $0 == "F0Tg=5000" { takeOver() } }
                XCTAssertFalse(session.begin(5000, for: rig.client))
            } else {
                rig.targetDelay[.first] = .seconds(1)
                XCTAssertTrue(session.begin(5000, for: rig.client))
                takeOver()
                session.tick()
            }
            XCTAssertEqual(rig.records[.first]?.phase, .foreign)
            XCTAssertTrue(rig.session().recovering)
            XCTAssertFalse(rig.writes.contains("F0md=0"))
            XCTAssertEqual(rig.values["F1md"], 0)
        }
    }

    func testLeaseAndSpeedDeadlinesStillExpireDuringUpdate() {
        for slow in [false, true] {
            let rig = Rig(), session = rig.session()
            if slow { rig.put("F0Ac", 0) }
            XCTAssertTrue(session.begin(4000, for: rig.client))
            rig.now += .seconds(14)
            rig.targetDelay[.second] = .seconds(3)
            XCTAssertTrue(session.update(5000, for: rig.client))
            XCTAssertEqual(session.remaining, 1)
            if slow { XCTAssertTrue(session.heartbeat(for: rig.client)) }
            rig.now += .seconds(1)
            session.tick()
            XCTAssertTrue(session.message.contains(slow ? "speeds" : "lease expired"))
            rig.assertAuto(session)
        }
    }

    func testPendingSafetyAndPromotionFailures() {
        let faults: [(Rig) -> Void] = [
            { $0.thermalState = .critical }, { $0.age = .seconds(2) },
            { $0.values["F1Ac"] = nil }, { $0.values["F0md"] = 0 },
            { $0.put("F1Mx", 3900) }, { $0.records[.second] = nil },
            { $0.records[.second] = FanRecord(.switching, pending: 4000, priorTarget: 1) },
            { $0.rejectSave = { $0 == .second && $1.phase == .manual }; $0.now += .seconds(1) }
        ]
        for update in [false, true] {
            for fault in faults {
                let rig = Rig(), session = rig.session()
                if update { XCTAssertTrue(session.begin(3000, for: rig.client)) }
                rig.targetDelay[.second] = .seconds(1)
                XCTAssertTrue(update ? session.update(4000, for: rig.client) : session.begin(4000, for: rig.client))
                fault(rig)
                XCTAssertFalse(session.heartbeat(for: rig.client))
                rig.assertAuto(session)
            }
        }
    }

    func testNoClaimBeforeTargetAttemptOrAfterForeignReadback() {
        for event in ["F1md=1", "F0Tg=4000", "F1Tg=4000"] {
            let rig = Rig(), session = rig.session()
            rig.afterWrite = { [weak rig] write in
                if write == event { rig?.put("F1Tg", event == "F1Tg=4000" ? 4000.25 : 4000) }
            }
            XCTAssertFalse(session.begin(4000, for: rig.client))
            XCTAssertEqual(rig.writes.contains("F1Tg=4000"), event == "F1Tg=4000")
            XCTAssertEqual(rig.records[.second]?.phase, .foreign)
            XCTAssertFalse(rig.writes.contains("F1md=0"))
            XCTAssertEqual(rig.values["F0md"], 0)
        }
    }

    func testForeignWhileSettlingAndBetweenRecoveryReadsIsLatched() {
        for betweenReads in [false, true] {
            for target: Float in [3999, 4000.25, 4000] {
                let rig = Rig(), session = rig.session()
                rig.targetDelay[.first] = .seconds(2)
                XCTAssertTrue(session.begin(4000, for: rig.client))
                if betweenReads {
                    rig.afterRead = { [weak rig] key in
                        guard key == "F0Tg" else { return }
                        rig?.afterRead = nil
                        rig?.put(key, target)
                    }
                    session.disconnect(rig.client)
                } else {
                    rig.put("F0Tg", target)
                    session.tick()
                    if target == 4000 { XCTAssertTrue(session.auto(for: rig.client)) }
                }
                if target == 4000 {
                    rig.assertAuto(session)
                } else {
                    XCTAssertTrue(session.recovering)
                    XCTAssertEqual(rig.records[.first]?.phase, .foreign)
                    rig.now += .seconds(2)
                    session.tick()
                    XCTAssertTrue(rig.session().recovering)
                    XCTAssertFalse(rig.writes.contains("F0md=0"))
                    XCTAssertEqual(rig.values["F1md"], 0)
                }
            }
        }
    }

    func testSwitchingRestartRecognizesExactPriorOrPendingOnly() throws {
        for prior: Float in [0, 2317, 2317.25] {
            for target: Float in [prior, 4000, prior + 0.25] {
                let disk = try diskJournal(), rig = Rig()
                let record = FanRecord(.switching, pending: 4000, priorTarget: prior)
                XCTAssertTrue(disk.save(record, for: .first))
                XCTAssertEqual(disk.load(.first), record)
                rig.values["F0md"] = 1
                rig.put("F0Tg", target)
                let restarted = rig.session(journal: disk)
                let foreign = target != prior && target != 4000
                XCTAssertEqual(restarted.recovering, foreign)
                XCTAssertEqual(rig.writes, foreign ? [] : ["F0md=0"])
            }
        }
        for prior: Float in [-1, 20001] {
            let record = FanRecord(.switching, pending: 4000, priorTarget: prior)
            XCTAssertNil(FanRecord.decode(try JSONEncoder().encode(record)))
        }
    }

    func testRestartBetweenFanSwitches() throws {
        let disk = try diskJournal()
        let rig = Rig()
        for fan in Fan.allCases {
            XCTAssertTrue(disk.save(FanRecord(.switching, pending: 4000), for: fan))
        }
        rig.put("F0Tg", 4000)
        rig.values["F0md"] = 1
        let restarted = rig.session(journal: disk)
        rig.assertAuto(restarted)
        XCTAssertEqual(rig.writes, ["F0md=0"])
        XCTAssertFalse(Fan.allCases.contains(where: disk.pending))
    }

    func testUpdatesCannotExtendContinuousUnderSpeed() {
        let rig = Rig(), session = rig.session()
        rig.put("F1Ac", 0)
        XCTAssertTrue(session.begin(4000, for: rig.client))
        for second in 1...14 {
            rig.now += .seconds(1)
            XCTAssertTrue(session.heartbeat(for: rig.client))
            XCTAssertTrue(session.update(4000 + second * 50, for: rig.client))
        }
        rig.now += .seconds(1)
        session.tick()
        XCTAssertTrue(session.message.contains("speeds"))
        rig.assertAuto(session)
    }

    func testHealthySpeedRestoresRampWindow() {
        let rig = Rig(), session = rig.session()
        XCTAssertTrue(session.begin(7000, for: rig.client))
        rig.now += .seconds(10)
        XCTAssertTrue(session.heartbeat(for: rig.client))
        XCTAssertTrue(session.update(5000, for: rig.client))
        XCTAssertTrue(session.update(6500, for: rig.client))
        rig.now += .seconds(10)
        XCTAssertTrue(session.heartbeat(for: rig.client))
        rig.now += .seconds(5)
        session.tick()
        rig.assertAuto(session)
    }

    func testSharedBoundsClampingAndOrder() throws {
        let rig = Rig(), fans = FanSMC(rig)
        XCTAssertEqual(fans.snapshot()?.range, 2317...7826)
        rig.put("F0Mn", 2499.2)
        rig.put("F1Mx", 7300.9)
        XCTAssertEqual(fans.snapshot()?.range, 2500...7300)
        let session = rig.session()
        XCTAssertTrue(session.begin(Int.min, for: rig.client))
        XCTAssertEqual(rig.writes, ["F0md=1", "F1md=1", "F0Tg=2500", "F1Tg=2500"])
        XCTAssertTrue(session.update(Int.max, for: rig.client))
        XCTAssertEqual(rig.writes.suffix(2), ["F0Tg=7300", "F1Tg=7300"])
        let status = try JSONDecoder().decode(FanStatusV2.self, from: JSONEncoder().encode(session.status(for: rig.client)))
        XCTAssertEqual(status.minimumRPM, 2500)
        XCTAssertEqual(status.maximumRPM, 7300)
        XCTAssertEqual(status.manualRPM, 7300)
        XCTAssertNil(status.settlingRPM)
        XCTAssertEqual(status.actualRPM, [5000, 5000])
        XCTAssertTrue(status.ownsLease)
        XCTAssertTrue(session.auto(for: rig.client))
        rig.assertAuto(session)
    }

    func testEveryRequiredKeyValidatedBeforeFirstWrite() {
        for key in Rig().values.keys.filter({ $0.hasPrefix("F") }) {
            for fault in 0..<4 {
                let rig = Rig()
                switch fault {
                case 0: rig.values[key] = nil
                case 1: rig.metadata[key]?.size = 2
                case 2: rig.metadata[key]?.type = "sp78"
                default: rig.metadata[key]?.attributes = 0
                }
                XCTAssertFalse(rig.session().begin(4000, for: rig.client), key)
                XCTAssertTrue(rig.writes.isEmpty, key)
            }
            if key.hasSuffix("md") || key.hasSuffix("Tg") {
                let rig = Rig()
                rig.metadata[key]?.attributes = 0x80
                XCTAssertFalse(rig.session().begin(4000, for: rig.client))
                XCTAssertTrue(rig.writes.isEmpty)
            }
        }
    }

    func testInvalidHardwareDoesNotWrite() {
        let faults: [(Rig) -> Void] = [
            { $0.values["FNum"] = 1 }, { $0.values["FNum"] = 3 }, { $0.values["F1md"] = 2 },
            { $0.put("F0Mn", 0) }, { $0.put("F1Mn", -1) }, { $0.put("F0Mx", 20001) },
            { $0.put("F1Mx", 2000) }, { $0.put("F1Mn", 6000); $0.put("F0Mx", 5500) },
            { $0.put("F1Mn", 6000.2); $0.put("F0Mx", 6000.8) },
            { $0.put("F1Mx", .nan) }, { $0.put("F0Mn", .infinity) },
            { $0.put("F0Ac", .nan) }, { $0.put("F1Tg", -.infinity) }
        ]
        for fault in faults {
            let rig = Rig()
            fault(rig)
            XCTAssertFalse(rig.session().begin(4000, for: rig.client))
            XCTAssertTrue(rig.writes.isEmpty)
        }
    }

    func testRejectsForeignManualEvenAtRequestedRPM() {
        for fan in Fan.allCases {
            let rig = Rig(), session = rig.session()
            rig.values[fan.key("md")] = 1
            rig.put(fan.key("Tg"), 4000)
            XCTAssertFalse(session.begin(4000, for: rig.client))
            XCTAssertFalse(session.status(for: rig.client).automatic)
            XCTAssertFalse(session.auto(for: rig.client))
            session.sleep()
            session.wake()
            XCTAssertTrue(rig.writes.isEmpty)
        }
    }

    func testWriteReadbackAndSwitchFailuresRollBackImmediately() {
        for event in ["F0Tg=4000", "F1Tg=4000", "F0md=1", "F1md=1"] {
            for fault in 0..<3 {
                let rig = Rig(), session = rig.session()
                switch fault {
                case 0: rig.rejectWrite = event
                case 1: rig.ignoreWrite = event
                default: rig.afterWrite = { [weak rig] in
                    if $0 == event { rig?.failNextRead = String(event.prefix(4)) }
                }
                }
                if event.contains("Tg") && fault == 1 {
                    XCTAssertTrue(session.begin(4000, for: rig.client))
                    XCTAssertEqual(session.status(for: rig.client).settlingRPM, 4000)
                    rig.now += .seconds(4)
                    session.tick()
                    XCTAssertTrue(session.message.contains("timed out"))
                    rig.assertAuto(session)
                    continue
                }
                XCTAssertFalse(session.begin(4000, for: rig.client))
                if event.contains("Tg") {
                    let expected = ["F0md=1", "F1md=1", "F0Tg=4000"] + (event.hasPrefix("F1") ? [event] : [])
                    XCTAssertEqual(rig.writes, expected + ["F0md=0", "F1md=0"])
                    XCTAssertTrue(session.message.contains(fault == 0 ? "write failed" : "readback unavailable"))
                }
                if event.hasPrefix("F1") {
                    XCTAssertTrue(rig.writes.contains("F0md=0"))
                    XCTAssertTrue(session.message.contains("Fan 1"))
                }
                rig.assertAuto(session)
            }
        }
    }

    func testJournalFailureAtEachPhaseAndUpdateRollback() {
        for fan in Fan.allCases {
            for phase in [FanRecord.Phase.switching, .manual, .changing] {
                let rig = Rig(), session = rig.session()
                rig.rejectSave = { $0 == fan && $1.phase == phase }
                if phase == .changing {
                    XCTAssertTrue(session.begin(4000, for: rig.client))
                    XCTAssertFalse(session.update(5000, for: rig.client))
                } else {
                    XCTAssertFalse(session.begin(4000, for: rig.client))
                }
                rig.assertAuto(session)
            }
            for fault in 0..<3 {
                let rig = Rig(), session = rig.session()
                XCTAssertTrue(session.begin(4000, for: rig.client))
                switch fault {
                case 0: rig.rejectWrite = fan.key("Tg") + "=5000"
                case 1: rig.ignoreWrite = fan.key("Tg") + "=5000"
                default: rig.rejectSave = { $0 == fan && $1.confirmed == 5000 }
                }
                if fault == 1 {
                    XCTAssertTrue(session.update(5000, for: rig.client))
                    XCTAssertEqual(session.status(for: rig.client).settlingRPM, 5000)
                    rig.now += .seconds(4)
                    session.tick()
                    XCTAssertTrue(session.message.contains("timed out"))
                } else {
                    XCTAssertFalse(session.update(5000, for: rig.client))
                }
                rig.assertAuto(session)
            }
        }
    }

    func testForeignChangeDuringOrAfterActivationIsNeverReset() {
        for duringStart in [true, false] {
            let rig = Rig(), session = rig.session()
            if duringStart {
                rig.afterWrite = { [weak rig] event in
                    if event == "F1md=1" { rig?.put("F0Tg", 3700) }
                }
                XCTAssertFalse(session.begin(4000, for: rig.client))
            } else {
                XCTAssertTrue(session.begin(4000, for: rig.client))
                rig.put("F0Tg", 3700)
                XCTAssertFalse(session.update(4500, for: rig.client))
            }
            XCTAssertEqual(rig.values["F1md"], 0)
            XCTAssertTrue(session.recovering)
            rig.put("F0Tg", 4000)
            rig.session().tick()
            XCTAssertFalse(rig.writes.contains("F0md=0"))
            XCTAssertFalse(rig.writes.contains("F0Tg=4500"))
            rig.values["F0md"] = 0
            session.tick()
            rig.assertAuto(session)
        }
    }

    func testOtherFanTakenOverAfterPreflightStopsBeforeAnyWrite() {
        let rig = Rig(), session = rig.session()
        rig.afterSave = { [weak rig] fan, record in
            if fan == .first && record.phase == .switching {
                rig?.values["F1md"] = 1
                rig?.put("F1Tg", 3100)
            }
        }
        XCTAssertFalse(session.begin(5000, for: rig.client))
        XCTAssertTrue(rig.writes.isEmpty)
        XCTAssertFalse(session.status(for: rig.client).automatic)
    }

    func testIntentAloneCannotClaimAnotherControllersWrite() {
        for phase in [FanRecord.Phase.switching, .changing] {
            let rig = Rig(), session = rig.session()
            rig.afterSave = { [weak rig] fan, record in
                guard fan == .second, record.phase == phase else { return }
                rig?.values["F1md"] = 1
                rig?.put("F1Tg", 4500)
            }
            if phase == .changing {
                XCTAssertTrue(session.begin(4000, for: rig.client))
                XCTAssertFalse(session.update(4500, for: rig.client))
            } else {
                XCTAssertFalse(session.begin(4500, for: rig.client))
            }
            XCTAssertTrue(session.recovering)
            XCTAssertEqual(rig.values["F0md"], 0)
            XCTAssertEqual(rig.values["F1md"], 1)
            XCTAssertEqual(rig.records[.second]?.phase, .foreign)
            XCTAssertFalse(rig.writes.contains("F1md=0"))
            XCTAssertFalse(rig.writes.contains("F1Tg=4500"))
            XCTAssertTrue(rig.session().recovering)
            rig.values["F1md"] = 0
            session.tick()
            rig.assertAuto(session)
        }
    }

    private func diskJournal() throws -> DiskJournal {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return DiskJournal(directory: directory.path)
    }

    func testDiskPersistenceRestartAndUninstallInterlock() throws {
        let disk = try diskJournal()
        let rig = Rig(), session = rig.session(journal: disk)
        func blocked() -> Bool { ControlInstallation.pending { disk.path(Fan(rawValue: $0)!) } }
        XCTAssertFalse(blocked())
        XCTAssertTrue(session.begin(4000, for: rig.client))
        XCTAssertTrue(blocked())
        let reopened = DiskJournal(directory: disk.directory)
        for fan in Fan.allCases {
            XCTAssertEqual(reopened.load(fan), FanRecord(.manual, confirmed: 4000))
            XCTAssertEqual(reopened.load(fan)?.version, 1)
            XCTAssertFalse(reopened.save(FanRecord(.prepared, pending: 3000), for: fan))
        }
        rig.ignoreWrite = "F1md=0"
        let restarted = rig.session(journal: reopened)
        XCTAssertEqual(rig.values["F0md"], 0)
        XCTAssertTrue(restarted.recovering)
        XCTAssertTrue(restarted.needsMonitor)
        XCTAssertFalse(restarted.begin(5000, for: UUID()))
        XCTAssertTrue(blocked())
        rig.ignoreWrite = nil
        rig.afterWrite = { [weak rig] event in
            if event == "F1md=0" { rig?.failNextRead = "F1md" }
        }
        restarted.tick()
        XCTAssertTrue(blocked(), "Even a successful write needs an Auto readback")
        restarted.tick()
        XCTAssertFalse(blocked())
        rig.assertAuto(restarted)
        try FileManager.default.createDirectory(atPath: disk.directory + "/installing", withIntermediateDirectories: false)
        let count = rig.writes.count
        XCTAssertFalse(restarted.begin(4000, for: rig.client))
        XCTAssertEqual(rig.writes.count, count)
        XCTAssertFalse(blocked())
    }

    func testDiskCrashDuringChangeRecognizesOnlyOldAndPendingTargets() throws {
        for target in [4000, 5000, 6000] {
            let disk = try diskJournal(), rig = Rig()
            XCTAssertTrue(disk.save(FanRecord(.prepared, pending: 4000), for: .first))
            let change = FanRecord(.changing, confirmed: 4000, pending: 5000)
            XCTAssertTrue(disk.save(change, for: .first))
            XCTAssertEqual(disk.load(.first), change)
            rig.values["F0md"] = 1
            rig.put("F0Tg", Float(target))
            let session = rig.session(journal: disk)
            if target == 6000 {
                XCTAssertTrue(rig.writes.isEmpty)
                XCTAssertTrue(session.recovering)
                rig.values["F0md"] = 0
                session.tick()
            }
            rig.assertAuto(session)
        }
    }

    func testLegacyAndUnknownMarkersFailClosed() throws {
        for bytes in [Data(), Data([0]), Data("broken".utf8),
                      Data(#"{"version":2,"phase":"manual","confirmed":7826}"#.utf8)] {
            for target: Float in [7826, 4300] {
                let disk = try diskJournal(), rig = Rig()
                try bytes.write(to: URL(fileURLWithPath: disk.path(.second)))
                rig.values["F1md"] = 1
                rig.put("F1Tg", target)
                let session = rig.session(journal: disk)
                if bytes.count <= 1 && target == 7826 {
                    XCTAssertEqual(rig.writes, ["F1md=0"])
                } else {
                    XCTAssertTrue(session.recovering)
                    XCTAssertFalse(session.begin(5000, for: rig.client))
                    XCTAssertTrue(rig.writes.isEmpty)
                    rig.values["F1md"] = 0
                    session.tick()
                }
                rig.assertAuto(session)
            }
        }
    }

    func testLostReadbackAndFailedRollbackSurviveRestart() {
        let rig = Rig(), session = rig.session()
        rig.afterWrite = { [weak rig] event in
            if event == "F1Tg=4000" {
                rig?.values["F1Tg"] = nil
                rig?.rejectWrite = "F1md=0"
            }
        }
        XCTAssertFalse(session.begin(4000, for: rig.client))
        XCTAssertTrue(session.recovering)
        XCTAssertEqual(rig.records[.second], FanRecord(.switching, pending: 4000, priorTarget: 0))
        XCTAssertEqual(rig.values["F0md"], 0)
        rig.put("F1Tg", 4000)
        rig.rejectWrite = "F1md=0"
        let restarted = rig.session()
        XCTAssertTrue(restarted.needsMonitor)
        rig.rejectWrite = nil
        restarted.tick()
        rig.assertAuto(restarted)
    }

    func testThermalCutoffsAtStartAndWhileRunningNeverResume() {
        let faults: [(Rig) -> Void] = [
            { $0.thermalState = .critical }, { $0.thermalState = .serious },
            { $0.temperatures = nil }, { $0.temperatures = (.nan, 50) },
            { $0.temperatures = (45, .infinity) }, { $0.temperatures = (0, 40) },
            { $0.temperatures = (45, -1) }, { $0.temperatures = (85, 44) },
            { $0.temperatures = (43, 85) }, { $0.temperatures = (94, 40) },
            { $0.temperatures = (45, 99) }, { $0.age = .milliseconds(1001) },
            { $0.age = .milliseconds(-1) }
        ]
        for fault in faults {
            let rig = Rig(), session = rig.session()
            rig.thermalState = .fair
            rig.temperatures = (84.99, 84.99)
            XCTAssertTrue(session.begin(4000, for: rig.client))
            fault(rig)
            session.tick()
            rig.assertAuto(session)
            let count = rig.writes.count
            XCTAssertFalse(session.begin(4000, for: rig.client))
            rig.temperatures = (40, 40)
            rig.thermalState = .nominal
            rig.age = .zero
            session.tick()
            XCTAssertFalse(session.heartbeat(for: rig.client))
            XCTAssertFalse(session.update(5000, for: rig.client))
            XCTAssertEqual(rig.writes.count, count)
            rig.assertAuto(session)
        }
    }

    func testChipSensorDiscoveryRequiresCompleteFreshReadings() {
        let rig = Rig(), sensors = ChipSensors(rig)
        XCTAssertEqual(sensors.sample()?.cpu, 43)
        XCTAssertEqual(sensors.sample()?.gpu, 46)
        rig.put("Tg00", 95)
        XCTAssertEqual(sensors.sample()?.gpu, 95)
        rig.values["Tg01"] = nil
        XCTAssertNil(sensors.sample())
        rig.put("Tg01", .nan)
        XCTAssertNil(sensors.sample())
        rig.put("Tg01", 50)
        rig.metadata["Tg01"]?.type = "ui32"
        XCTAssertNil(sensors.sample())
        rig.metadata["Tg01"]?.type = "flt "
        rig.values["TCMz"] = nil
        XCTAssertNil(sensors.sample())
        rig.metadata["TCMz"] = nil
        XCTAssertNil(ChipSensors(rig).sample())
        for key in ["Tp01", "Te00"] {
            rig.metadata[key] = rig.metadata["Tg00"]
            rig.put(key, key == "Tp01" ? 62 : 54)
        }
        XCTAssertEqual(ChipSensors(rig).sample()?.cpu, 62)
        rig.metadata["Tg01"] = nil
        rig.metadata["Tg00"] = nil
        XCTAssertNil(ChipSensors(rig).sample())
    }

    func testContinuousLeaseOnlyOwnerHeartbeatRenews() {
        let rig = Rig(), session = rig.session(), other = UUID()
        XCTAssertTrue(session.begin(4000, for: rig.client))
        XCTAssertEqual(session.remaining, 15)
        rig.now += .seconds(FanStatusV2.heartbeatSeconds)
        XCTAssertEqual(session.status(for: rig.client).remainingSeconds, 10)
        XCTAssertFalse(session.begin(6000, for: other))
        XCTAssertFalse(session.update(6000, for: other))
        XCTAssertFalse(session.auto(for: other))
        XCTAssertFalse(session.heartbeat(for: other))
        session.disconnect(other)
        XCTAssertFalse(session.status(for: other).ownsLease)
        XCTAssertEqual(session.remaining, 10)
        XCTAssertEqual(session.rpm, 4000)
        XCTAssertTrue(session.heartbeat(for: rig.client))
        XCTAssertEqual(session.remaining, 15)
        rig.now += .seconds(10)
        XCTAssertTrue(session.update(4500, for: rig.client))
        XCTAssertEqual(session.remaining, 5)
        for seconds in (1...5).reversed() {
            XCTAssertEqual(session.status(for: rig.client).remainingSeconds, seconds)
            rig.now += .seconds(1)
        }
        session.tick()
        rig.assertAuto(session)
        XCTAssertTrue(session.begin(4000, for: rig.client))
        rig.now += .seconds(15)
        XCTAssertFalse(session.heartbeat(for: rig.client))
        rig.assertAuto(session)
    }

    func testTachometerLossSpeedAndBoundsDrift() {
        for key in ["F0Ac", "F1Ac", "F0Mn", "F1Mx"] {
            let rig = Rig(), session = rig.session()
            XCTAssertTrue(session.begin(4000, for: rig.client))
            rig.values[key] = nil
            session.tick()
            rig.assertAuto(session)
        }
        let rig = Rig(), session = rig.session()
        XCTAssertTrue(session.begin(4500, for: rig.client))
        rig.put("F0Mn", 4600)
        session.tick()
        rig.assertAuto(session)
        rig.put("F1Ac", 0)
        XCTAssertTrue(session.begin(5000, for: rig.client))
        for _ in 0..<2 {
            rig.now += .seconds(5)
            XCTAssertTrue(session.heartbeat(for: rig.client))
        }
        rig.now += .seconds(5)
        session.tick()
        rig.assertAuto(session)
    }

    func testDisconnectSleepWakeTerminationAndNoIdlePolling() {
        let rig = Rig(), session = rig.session()
        XCTAssertFalse(session.begin(4000, for: rig.client, observingSleep: false))
        XCTAssertTrue(rig.writes.isEmpty)
        for event in [session.sleep, session.wake, session.terminate, { session.disconnect(rig.client) }] {
            XCTAssertTrue(session.begin(4000, for: rig.client))
            XCTAssertTrue(session.needsMonitor)
            event()
            rig.assertAuto(session)
            session.wake()
            rig.assertAuto(session)
        }
        XCTAssertTrue(session.begin(4000, for: rig.client))
        rig.ignoreWrite = "F0md=0"
        session.sleep()
        XCTAssertTrue(session.recovering)
        rig.ignoreWrite = nil
        session.tick()
        XCTAssertFalse(session.begin(4000, for: rig.client))
        session.wake()
        rig.assertAuto(session)
        let before = (rig.reads, rig.samples)
        session.tick()
        XCTAssertEqual(rig.reads, before.0)
        XCTAssertEqual(rig.samples, before.1)
    }

    func testIndependentTimerRestoresWithoutRequestsThenDisarms() {
        let rig = Rig(), session = rig.session()
        let service = Service(requirement: "", uid: 501, session: session)
        let restored = expectation(description: "Thermal monitor ran")
        service.queue.sync {
            service.scheduleMonitor()
            XCTAssertFalse(service.monitoring)
            XCTAssertTrue(session.begin(4000, for: rig.client))
            service.scheduleMonitor()
            XCTAssertTrue(service.monitoring)
            rig.afterWrite = { if $0 == "F1md=0" { restored.fulfill() } }
            rig.thermalState = .serious
        }
        wait(for: [restored], timeout: 2)
        service.queue.sync {
            rig.assertAuto(session)
            XCTAssertFalse(service.monitoring)
        }
    }

    func testNoShellOrPowerCommandInDaemon() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let directory = root.appendingPathComponent("Sources/HeadroomControlDaemon")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertFalse(files.isEmpty)
        for file in files where file.pathExtension == "swift" {
            let code = try String(contentsOf: file, encoding: .utf8)
            for forbidden in ["pmset", "Process()", "NSTask", "popen(", "system(", "posix_spawn"] {
                XCTAssertFalse(code.contains(forbidden), file.lastPathComponent)
            }
        }
        _ = NSXPCInterface(with: HeadroomFanProtocolV2.self)
    }

    func testInstallationPayloadWithoutLaunchingIt() throws {
        let hash = String(repeating: "a0", count: 20)
        let rule = try XCTUnwrap(ControlPaths.requirement(hash))
        var parsed: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(rule as CFString, [], &parsed), errSecSuccess)
        XCTAssertNil(ControlPaths.requirement(hash + "\" or true"))
        let data = Data("fixture".utf8)
        XCTAssertNil(ControlInstallation.installScript(data, hash: hash, uid: 0))
        XCTAssertNil(ControlInstallation.installScript(data, hash: "bad", uid: 501))
        let install = try XCTUnwrap(ControlInstallation.installScript(data, hash: hash, uid: 501))
        let encoded = try XCTUnwrap(install.split(separator: "\n").first { $0.contains("> \"$lock/job\"") })
        let xml = try XCTUnwrap(Data(base64Encoded: String(encoded.split(separator: "'")[3])))
        let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any])
        XCTAssertEqual(plist["ProgramArguments"] as? [String], [ControlPaths.binary, hash, "501"])
        XCTAssertEqual(plist["MachServices"] as? [String: Bool], [ControlPaths.label: true])
        XCTAssertEqual(plist["KeepAlive"] as? Bool, true)
        for script in [install, ControlInstallation.removeScript] {
            XCTAssertTrue(script.contains("test ! -e '\(ControlPaths.marker(0))'"))
            XCTAssertTrue(script.contains("test ! -e '\(ControlPaths.marker(1))'"))
            XCTAssertFalse(script.contains("ChargeDaemon"))
            XCTAssertFalse(script.contains("sudoers"))
            // Nur Syntax prüfen, keinerlei Ausführung.
            let check = Process()
            check.executableURL = URL(fileURLWithPath: "/bin/sh")
            check.arguments = ["-n", "-c", script]
            try check.run()
            check.waitUntilExit()
            XCTAssertEqual(check.terminationStatus, 0)
        }
    }
}
