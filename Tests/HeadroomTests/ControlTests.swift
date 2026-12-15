import Foundation
import Security
import XCTest
@testable import Headroom
@testable import HeadroomControlDaemon
import ControlShared

private final class SimulatedFans: Fans, Journal {
    var now: Duration = .zero
    var compatible = true
    var modes: [Fan: UInt8] = [.first: 0, .second: 0]
    var targets: [Fan: Float] = [.first: 0, .second: 0]
    var speeds: [Fan: Float] = [.first: Boost.maximum, .second: Boost.maximum]
    var entries: [Fan: Bool] = [:]
    var writes: [String] = []
    var blocked: Fan?
    var refusedAuto: Fan?
    var brokenSwitch: Fan?
    var noJournal = false

    func controller() -> Boost { Boost(fans: self, journal: self, now: { self.now }) }
    func supported() -> Bool { compatible }
    func mode(_ fan: Fan) -> UInt8? { modes[fan] }
    func target(_ fan: Fan) -> Float? { targets[fan] }
    func speed(_ fan: Fan) -> Float? { speeds[fan] }

    func setMaximum(_ fan: Fan) -> Bool {
        XCTAssertTrue(pending(fan))
        writes.append("max\(fan.rawValue)")
        guard blocked != fan else { return false }
        targets[fan] = Boost.maximum
        return true
    }

    func setManual(_ manual: Bool, for fan: Fan) -> Bool {
        writes.append((manual ? "manual" : "auto") + String(fan.rawValue))
        if manual {
            XCTAssertTrue(switching(fan))
            XCTAssertEqual(targets[fan], Boost.maximum)
            modes[fan] = 1
            if brokenSwitch == fan { targets[fan] = nil; return false }
        } else if refusedAuto != fan {
            modes[fan] = 0
        }
        return true
    }

    func claim(_ fan: Fan) -> Bool {
        guard !noJournal else { return false }
        entries[fan] = false
        return true
    }

    func pending(_ fan: Fan) -> Bool { entries[fan] != nil }
    func switching(_ fan: Fan) -> Bool { entries[fan] == true }
    func setSwitching(_ switching: Bool, for fan: Fan) -> Bool {
        entries[fan] = switching
        return true
    }
    func clear(_ fan: Fan) { entries[fan] = nil }
}

final class ControlTests: XCTestCase {
    func testTimeoutIndependentOfClientAndCannotBeExtended() {
        let fans = SimulatedFans(), client = UUID()
        let controller = fans.controller()
        controller.start(for: client)
        XCTAssertEqual(controller.remaining, 60)
        XCTAssertEqual(fans.writes, ["max0", "manual0", "max1", "manual1"])
        fans.now = .milliseconds(59_999)
        controller.start(for: UUID())
        controller.tick()
        XCTAssertEqual(controller.remaining, 1)
        XCTAssertEqual(controller.owner, client)
        fans.now = .seconds(60)
        controller.tick()
        XCTAssertEqual(controller.remaining, 0)
        XCTAssertEqual(fans.modes, [.first: 0, .second: 0])
        XCTAssertTrue(fans.entries.isEmpty)
    }

    func testAlreadyManualUnsupportedOrUnknownFansAreUntouched() {
        let fans = SimulatedFans()
        let controller = fans.controller()
        fans.compatible = false
        controller.start(for: UUID())
        fans.compatible = true
        fans.modes[.second] = 1
        controller.start(for: UUID())
        controller.stop()
        controller.sleep()
        controller.wake()
        fans.modes[.second] = nil
        controller.start(for: UUID())
        XCTAssertTrue(fans.writes.isEmpty)
    }

    func testRejectsLockedTargetAndMissingJournal() {
        let fans = SimulatedFans()
        let controller = fans.controller()
        fans.noJournal = true
        controller.start(for: UUID())
        XCTAssertTrue(fans.writes.isEmpty)
        fans.noJournal = false
        fans.blocked = .second
        controller.start(for: UUID())
        XCTAssertFalse(fans.writes.contains("manual1"))
        XCTAssertEqual(fans.modes, [.first: 0, .second: 0])
        XCTAssertFalse(controller.message.isEmpty)
        XCTAssertTrue(fans.entries.isEmpty)
    }

    func testPartialSwitchWithLostReadbackAndRetryEvenAcrossRestart() {
        let fans = SimulatedFans()
        let controller = fans.controller()
        fans.brokenSwitch = .second
        fans.refusedAuto = .second
        controller.start(for: UUID())
        XCTAssertTrue(controller.recovering)
        XCTAssertEqual(fans.modes, [.first: 0, .second: 1])
        XCTAssertTrue(fans.writes.contains("auto1"))
        XCTAssertFalse(fans.pending(.first))
        let restarted = fans.controller()
        XCTAssertTrue(restarted.recovering)
        fans.refusedAuto = nil
        restarted.tick()
        XCTAssertFalse(restarted.recovering)
        XCTAssertEqual(fans.modes[.second], 0)
        XCTAssertTrue(fans.entries.isEmpty)
    }

    func testNewHelperRestoresConfirmedFansAndVerifiesAuto() {
        let fans = SimulatedFans()
        fans.controller().start(for: UUID())
        fans.refusedAuto = .first
        let restarted = fans.controller()
        XCTAssertTrue(restarted.recovering)
        XCTAssertEqual(fans.modes, [.first: 1, .second: 0])
        fans.refusedAuto = nil
        restarted.stop()
        XCTAssertFalse(restarted.recovering)
        XCTAssertEqual(fans.modes[.first], 0)
    }

    func testUnexpectedTargetIsNotOverwritten() {
        let fans = SimulatedFans()
        let controller = fans.controller()
        controller.start(for: UUID())
        fans.targets[.second] = 3700
        controller.tick()
        controller.stop()
        XCTAssertFalse(fans.writes.contains("auto1"))
        XCTAssertEqual(fans.modes, [.first: 0, .second: 1])
        XCTAssertTrue(controller.recovering)
        fans.modes[.second] = 0
        controller.tick()
        XCTAssertFalse(controller.recovering)
    }

    func testSleepDisconnectStopAndTachometerFailure() {
        let fans = SimulatedFans(), client = UUID()
        let controller = fans.controller()
        controller.start(for: client)
        controller.disconnect(UUID())
        XCTAssertEqual(controller.remaining, 60)
        controller.disconnect(client)
        XCTAssertTrue(fans.entries.isEmpty)
        controller.start(for: client)
        controller.sleep()
        controller.start(for: client)
        XCTAssertEqual(controller.remaining, 0)
        XCTAssertTrue(fans.entries.isEmpty)
        controller.wake()
        controller.start(for: client)
        controller.stop()
        XCTAssertTrue(fans.entries.isEmpty)
        fans.speeds[.first] = 0
        controller.start(for: client)
        XCTAssertEqual(controller.remaining, 60)
        fans.now = .seconds(15)
        controller.tick()
        XCTAssertEqual(controller.remaining, 0)
        XCTAssertTrue(fans.entries.isEmpty)
        fans.speeds[.second] = nil
        controller.start(for: client)
        XCTAssertEqual(controller.remaining, 0)
        XCTAssertTrue(fans.entries.isEmpty)
    }

    func testOnlySixPowerCommands() {
        for source in [Int.min, -1, 0, 1, 2, Int.max] {
            for mode in [Int.min, -1, 0, 1, 2, 3, Int.max] {
                let args = ControlPaths.arguments(source: source, mode: mode)
                if (0...1).contains(source), (0...2).contains(mode) {
                    XCTAssertEqual(args, [source == 0 ? "-c" : "-b", "powermode", String(mode)])
                } else { XCTAssertNil(args) }
            }
        }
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
