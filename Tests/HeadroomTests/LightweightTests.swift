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

    func testDecodesSampleWithoutGPU() throws {
        var sample = memorySample()
        sample.gpuPercent = 42
        let encoded = try JSONEncoder().encode(sample)
        let decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(MemorySample.self, from: encoded).gpuPercent, 42)

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json.removeValue(forKey: "gpuPercent")
        let withoutGPU = try JSONSerialization.data(withJSONObject: json)
        XCTAssertNil(try decoder.decode(MemorySample.self, from: withoutGPU).gpuPercent)
    }

    func testEncodesMissingGPUWithoutKey() throws {
        var sample = memorySample()
        sample.gpuPercent = nil
        let encoded = try JSONEncoder().encode(sample)

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertFalse(json.keys.contains("gpuPercent"))
        XCTAssertNil(try JSONDecoder().decode(MemorySample.self, from: encoded).gpuPercent)
    }

    func testGPUUtilizationMissingKeyIsNil() {
        XCTAssertNil(GPUSampler.utilization(from: [:]))
        XCTAssertNil(GPUSampler.utilization(from: ["Renderer Utilization %": 5.0]))
    }

    func testGPUUtilizationInvalidIsNil() {
        XCTAssertNil(GPUSampler.utilization(from: ["Device Utilization %": Double.nan]))
        XCTAssertNil(GPUSampler.utilization(from: ["Device Utilization %": Double.infinity]))
        XCTAssertNil(GPUSampler.utilization(from: ["Device Utilization %": "12"]))
    }

    func testGPUUtilizationZeroIsMeasured() {
        XCTAssertEqual(GPUSampler.utilization(from: ["Device Utilization %": 0.0]), 0)
        XCTAssertEqual(GPUSampler.utilization(from: ["Device Utilization %": 0]), 0)
        XCTAssertEqual(GPUSampler.utilization(from: ["Device Utilization %": 37]), 37)
    }

    private func memorySample() -> MemorySample {
        MemorySample(time: Date(timeIntervalSince1970: 123), total: 1_024, appMemory: 256,
                     wired: 128, compressed: 64, cachedFiles: 256, free: 128,
                     fileBacked: 128, swapTotal: 512, swapUsed: 32, swapRate: 16, level: .normal)
    }
}
