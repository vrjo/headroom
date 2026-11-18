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

    func testRecordedDropsGPUAndPowerInLightweight() {
        let recorded = Lightweight.recorded(sampleWithReadings(), lightweight: true)

        XCTAssertNil(recorded.gpuPercent)
        XCTAssertNil(recorded.watts)
        XCTAssertNil(recorded.dcInWatts)
        XCTAssertEqual(recorded.cpuPercent, 30)
        XCTAssertEqual(recorded.batteryPercent, 80)
        XCTAssertEqual(recorded.cpuTemperature, 50)
    }

    func testRecordedKeepsAllWithoutLightweight() {
        let recorded = Lightweight.recorded(sampleWithReadings(), lightweight: false)

        XCTAssertEqual(recorded.cpuPercent, 30)
        XCTAssertEqual(recorded.gpuPercent, 40)
        XCTAssertEqual(recorded.watts, 12)
        XCTAssertEqual(recorded.dcInWatts, 20)
        XCTAssertEqual(recorded.batteryPercent, 80)
        XCTAssertEqual(recorded.cpuTemperature, 50)
    }

    func testShowsHistoryChartTable() {
        for metric in Metric.allCases {
            XCTAssertTrue(Lightweight.showsHistoryChart(metric: metric, lightweight: false), "\(metric)")
            XCTAssertEqual(Lightweight.showsHistoryChart(metric: metric, lightweight: true),
                           metric != .gpu && metric != .energy, "\(metric)")
        }
    }

    func testPlaceholderTexts() {
        XCTAssertEqual(Lightweight.gpuHistoryOff, "Graphics history is off in Lightweight mode.")
        XCTAssertEqual(Lightweight.powerHistoryOff, "Power history is off in Lightweight mode.")
    }

    func testMeasuresPowerTable() {
        let cases: [(showWatts: Bool, showBattery: Bool, batteryPresent: Bool,
                     showingEnergy: Bool, expected: Bool)] = [
            (false, false, false, false, false),
            (true, false, false, false, true),
            (false, true, true, false, true),
            (false, false, false, true, true),
            (false, true, false, false, false),
            (false, false, true, false, false),
        ]

        for entry in cases {
            XCTAssertTrue(Lightweight.measuresPower(lightweight: false, showWatts: entry.showWatts,
                showBattery: entry.showBattery, batteryPresent: entry.batteryPresent,
                showingEnergy: entry.showingEnergy), "\(entry)")
            XCTAssertEqual(Lightweight.measuresPower(lightweight: true, showWatts: entry.showWatts,
                showBattery: entry.showBattery, batteryPresent: entry.batteryPresent,
                showingEnergy: entry.showingEnergy), entry.expected, "\(entry)")
        }
    }

    @MainActor
    func testPowerSamplerCallsUnderRest() {
        let model = MonitorModel.shared
        var opened = false
        let savedWatts = model.showWatts
        let savedBattery = model.showBattery
        let savedMode = model.lightweightMode
        let savedMetric = model.metric
        let savedPage = model.page
        let savedExpanded = model.programsExpanded
        let savedConfirmingQuitAll = model.confirmingQuitAll
        defer {
            if opened { model.popoverClosed() }
            model.showWatts = savedWatts
            model.showBattery = savedBattery
            model.lightweightMode = savedMode
            model.metric = savedMetric
            model.page = savedPage
            model.programsExpanded = savedExpanded
            model.confirmingQuitAll = savedConfirmingQuitAll
        }

        model.popoverClosed()
        model.showWatts = false
        model.showBattery = false
        model.metric = .ram
        model.lightweightMode = true
        let before = model.testPowerSampleCount()
        for _ in 0..<3 { model.testTick() }
        XCTAssertEqual(model.testPowerSampleCount(), before)
        XCTAssertNil(model.power.systemTotal)

        model.popoverOpened()
        opened = true
        model.page = .main
        model.metric = .energy
        model.testTick()
        XCTAssertEqual(model.testPowerSampleCount(), before + 1)
    }

    @MainActor
    func testPowerRestsOnSettingsPage() {
        let model = MonitorModel.shared
        var opened = false
        let savedWatts = model.showWatts
        let savedBattery = model.showBattery
        let savedMode = model.lightweightMode
        let savedMetric = model.metric
        let savedPage = model.page
        let savedExpanded = model.programsExpanded
        let savedConfirmingQuitAll = model.confirmingQuitAll
        defer {
            if opened { model.popoverClosed() }
            model.showWatts = savedWatts
            model.showBattery = savedBattery
            model.lightweightMode = savedMode
            model.metric = savedMetric
            model.page = savedPage
            model.programsExpanded = savedExpanded
            model.confirmingQuitAll = savedConfirmingQuitAll
        }

        model.lightweightMode = true
        model.showWatts = false
        model.showBattery = false
        model.popoverOpened()
        opened = true
        model.metric = .energy
        model.page = .settings
        let before = model.testPowerSampleCount()
        model.testTick()
        XCTAssertEqual(model.testPowerSampleCount(), before)

        model.page = .main
        model.testTick()
        XCTAssertEqual(model.testPowerSampleCount(), before + 1)
    }

    func testSystemStatsMaxAgeTable() {
        let cases: [(popoverOpen: Bool, lightweight: Bool, expected: TimeInterval)] = [
            (true, false, 10),
            (false, false, 300),
            (true, true, 60),
            (false, true, 900),
        ]

        for entry in cases {
            XCTAssertEqual(Lightweight.systemStatsMaxAge(popoverOpen: entry.popoverOpen,
                                                        lightweight: entry.lightweight),
                           entry.expected, "\(entry)")
        }
    }

    func testTemperatureTicks() {
        XCTAssertEqual(Lightweight.temperatureEveryNTicks(lightweight: false), 1)
        XCTAssertEqual(Lightweight.temperatureEveryNTicks(lightweight: true), 5)
    }

    func testAgentCadenceLightweight() {
        let cases: [(cadence: AgentCadence, standard: TimeInterval?, lightweight: TimeInterval?)] = [
            (.background, 15, 30),
            (.pinned, 10, 15),
            (.foreground, 3, 5),
            (.off, nil, nil),
        ]

        for entry in cases {
            XCTAssertEqual(entry.cadence.interval(lightweight: false), entry.standard, "\(entry.cadence)")
            XCTAssertEqual(entry.cadence.interval(lightweight: true), entry.lightweight, "\(entry.cadence)")
        }
        XCTAssertEqual(AgentCadence.background.interval, 15)
    }

    @MainActor
    func testAgentTimerFollowsLightweight() {
        let model = MonitorModel.shared
        let savedShowAIItem = model.showAIItem
        let savedMode = model.lightweightMode
        defer {
            model.popoverClosed()
            model.showAIItem = savedShowAIItem
            model.lightweightMode = savedMode
        }

        model.popoverClosed()
        model.showAIItem = true
        model.lightweightMode = false
        XCTAssertEqual(model.testAgentTimerInterval(), 15)
        model.lightweightMode = true
        XCTAssertEqual(model.testAgentTimerInterval(), 30)
    }

    func testRecordsTemperatureTable() {
        let cases: [(measuredNow: Bool, traceRunning: Bool, expected: Bool)] = [
            (false, false, false),
            (true, false, true),
            (false, true, true),
            (true, true, true),
        ]

        for entry in cases {
            XCTAssertEqual(Lightweight.recordsTemperature(measuredNow: entry.measuredNow,
                                                          traceRunning: entry.traceRunning),
                           entry.expected, "\(entry)")
        }
    }

    @MainActor
    func testHistoryTemperatureOnlyOnMeasuringTick() {
        let model = MonitorModel.shared
        let savedShowTemperature = model.showTemperature
        let savedMode = model.lightweightMode
        let savedMetric = model.metric
        defer {
            model.popoverClosed()
            model.showTemperature = savedShowTemperature
            model.lightweightMode = savedMode
            model.metric = savedMetric
        }

        model.popoverClosed()
        model.metric = .ram
        model.showTemperature = true
        model.lightweightMode = true
        model.testTick()

        var recordedTemperatures = 0
        for _ in 0..<5 {
            model.testTick()
            if model.sample.cpuTemperature != nil { recordedTemperatures += 1 }
        }

        XCTAssertLessThanOrEqual(recordedTemperatures, 1)
        if model.thermalReading.available {
            XCTAssertEqual(recordedTemperatures, 1)
        }
    }

    private func sampleWithReadings() -> MemorySample {
        var sample = memorySample()
        sample.cpuPercent = 30
        sample.gpuPercent = 40
        sample.watts = 12
        sample.dcInWatts = 20
        sample.batteryPercent = 80
        sample.cpuTemperature = 50
        return sample
    }

    private func memorySample() -> MemorySample {
        MemorySample(time: Date(timeIntervalSince1970: 123), total: 1_024, appMemory: 256,
                     wired: 128, compressed: 64, cachedFiles: 256, free: 128,
                     fileBacked: 128, swapTotal: 512, swapUsed: 32, swapRate: 16, level: .normal)
    }
}
