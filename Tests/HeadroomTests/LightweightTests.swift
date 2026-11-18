import XCTest
@testable import Headroom

final class LightweightTests: XCTestCase {
    func testSettingDefaultsToOff() throws {
        let suiteName = "LightweightTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertFalse(Lightweight.setting(defaults: defaults))
    }

    func testSettingSurvivesRestart() throws {
        let suiteName = "LightweightTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(Lightweight.defaultsKey, "lightweightMode")
        Lightweight.save(true, defaults: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        XCTAssertTrue(Lightweight.setting(defaults: reopened))

        Lightweight.save(false, defaults: reopened)
        XCTAssertFalse(Lightweight.setting(defaults: defaults))
    }

    func testTimeSpanNote() {
        let note = "Everything older is deleted, not just hidden. Four hours is a hard limit that no setting can exceed."
        XCTAssertEqual(Lightweight.timeSpanNote(lightweight: false), note)
        XCTAssertEqual(Lightweight.timeSpanNote(lightweight: true), note + " Applies to memory, processor and battery.")
    }

    @MainActor
    func testModelStoresSetting() {
        let model = MonitorModel.shared
        let savedMode = model.lightweightMode
        defer { model.lightweightMode = savedMode }

        model.lightweightMode = true
        XCTAssertTrue(Lightweight.setting(defaults: .standard))
        model.lightweightMode = false
        XCTAssertFalse(Lightweight.setting(defaults: .standard))
    }
}
