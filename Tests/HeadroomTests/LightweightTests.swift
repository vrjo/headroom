import Combine
import CoreFoundation
import HeadroomQueryCore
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

    func testWattsDeadband() {
        XCTAssertEqual(Lightweight.wattsDeadband(lightweight: false), 0.75)
        XCTAssertEqual(Lightweight.wattsDeadband(lightweight: true), 2.0)
    }

    func testWattsDeadbandBoundary() {
        let deadband = Lightweight.wattsDeadband(lightweight: true)
        XCTAssertEqual(Watts.settle(12.0, shown: 10, deadband: deadband), 10)
        XCTAssertEqual(Watts.settle(12.01, shown: 10, deadband: deadband), 12)
        XCTAssertEqual(Watts.settle(8.0, shown: 10, deadband: deadband), 10)
        XCTAssertEqual(Watts.settle(7.99, shown: 10, deadband: deadband), 8)
    }

    func testHintMentionsDeadband() {
        XCTAssertTrue(Lightweight.hint.hasSuffix("The power readout changes only when the reading moves by more than 2 W."))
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
        XCTAssertNil(GPUSampler.utilization(from: ["Device Utilization %": kCFBooleanTrue!]))
    }

    @MainActor
    func testUnmeasuredGPUClearsSmoothing() throws {
        let model = MonitorModel.shared
        let savedMode = model.lightweightMode
        defer { model.lightweightMode = savedMode }
        model.lightweightMode = true

        let cpu = CPUSampler.Reading(usagePercent: 30, measured: true)
        let measured = GPUSampler.Reading(available: true, utilizationMeasured: true, utilization: 80)
        model.testTick(cpu: cpu, gpu: measured)
        model.testTick(cpu: cpu, gpu: measured)
        XCTAssertEqual(model.displayGPU, 80)
        model.testTick(cpu: cpu, gpu: GPUSampler.Reading(available: true))
        XCTAssertNil(model.menuBarComputeLoad.gpu)
        XCTAssertTrue(model.menuBar.dotsTooltip.contains("GPU —"))
        XCTAssertNil(model.displayGPUPercent)
        let response = model.queryState.response(for: QueryRequest(agents: false))
        let decoded = QueryDecode.outcome(exitCode: 0, timedOut: false, truncated: false, stdout: response,
                                          receivedAt: Date())
        XCTAssertNil(try XCTUnwrap(decoded.get().system).gpuPct)
        model.testTick(cpu: cpu, gpu: GPUSampler.Reading(available: true, utilizationMeasured: true, utilization: 20))
        XCTAssertEqual(model.displayGPU, 20)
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
        XCTAssertEqual(model.testPowerSampleCount(), before + 1)
        model.testTick()
        XCTAssertEqual(model.testPowerSampleCount(), before + 2)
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
        XCTAssertEqual(model.testPowerSampleCount(), before + 1)
        model.testTick()
        XCTAssertEqual(model.testPowerSampleCount(), before + 2)
    }

    @MainActor
    func testPowerResumesAsSoonAsAConsumerAppears() {
        let model = MonitorModel.shared
        let savedMode = model.lightweightMode
        let savedWatts = model.showWatts
        let savedBattery = model.showBattery
        let savedMetric = model.metric
        let savedPage = model.page
        let savedExpanded = model.programsExpanded
        let savedConfirming = model.confirmingQuitAll
        model.lightweightMode = true
        model.showWatts = false
        model.showBattery = false
        model.metric = .ram
        model.page = .main
        model.popoverOpened()
        defer {
            model.popoverClosed()
            model.lightweightMode = savedMode
            model.showWatts = savedWatts
            model.showBattery = savedBattery
            model.metric = savedMetric
            model.page = savedPage
            model.programsExpanded = savedExpanded
            model.confirmingQuitAll = savedConfirming
        }

        let before = model.testPowerSampleCount()
        model.showWatts = true
        XCTAssertEqual(model.testPowerSampleCount(), before + 1)
        model.showWatts = true
        XCTAssertEqual(model.testPowerSampleCount(), before + 1)
        model.showWatts = false

        model.showBattery = true
        let afterBattery = before + (model.battery.available ? 2 : 1)
        XCTAssertEqual(model.testPowerSampleCount(), afterBattery)
        model.showBattery = false

        model.metric = .energy
        XCTAssertEqual(model.testPowerSampleCount(), afterBattery + 1)
        model.metric = .battery
        XCTAssertEqual(model.testPowerSampleCount(), afterBattery + 1)
        model.page = .settings
        model.page = .main
        XCTAssertEqual(model.testPowerSampleCount(), afterBattery + 2)

        model.popoverClosed()
        model.popoverOpened()
        XCTAssertEqual(model.testPowerSampleCount(), afterBattery + 3)
    }

    func testPlaceholderIgnoresHistoryHover() {
        for metric in Metric.allCases {
            XCTAssertEqual(Lightweight.historyHoverIndex(7, metric: metric, lightweight: false), 7)
            let expected: Int? = metric == .gpu || metric == .energy ? nil : 7
            XCTAssertEqual(Lightweight.historyHoverIndex(7, metric: metric, lightweight: true), expected)
        }
        XCTAssertNil(Lightweight.historyHoverIndex(nil, metric: .ram, lightweight: true))
    }

    @MainActor
    func testProcessRefreshPassesModeAndPopoverSpecificMaxAge() {
        let model = MonitorModel.shared
        var opened = false
        let savedMode = model.lightweightMode
        let savedPage = model.page
        let savedExpanded = model.programsExpanded
        let savedConfirming = model.confirmingQuitAll
        defer {
            if opened { model.popoverClosed() }
            model.lightweightMode = savedMode
            model.page = savedPage
            model.programsExpanded = savedExpanded
            model.confirmingQuitAll = savedConfirming
        }

        for lightweight in [false, true] {
            model.lightweightMode = lightweight
            model.refreshProcesses()
            XCTAssertEqual(model.testSystemStatsMaxAge(), Lightweight.systemStatsMaxAge(popoverOpen: false,
                                                                                       lightweight: lightweight))
        }

        model.popoverOpened()
        opened = true
        for lightweight in [true, false] {
            model.lightweightMode = lightweight
            model.refreshProcesses()
            XCTAssertEqual(model.testSystemStatsMaxAge(), Lightweight.systemStatsMaxAge(popoverOpen: true,
                                                                                       lightweight: lightweight))
        }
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
        model.lightweightMode = false
        XCTAssertEqual(model.testAgentTimerInterval(), 15)
        model.showAIItem = false
        XCTAssertNil(model.testAgentTimerInterval())
        model.lightweightMode = true
        XCTAssertNil(model.testAgentTimerInterval())
        model.lightweightMode = false
        XCTAssertNil(model.testAgentTimerInterval())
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

    @MainActor
    func testDueTemperatureWaitsForNextPublishingTick() {
        let model = MonitorModel.shared
        let savedMode = model.lightweightMode
        let savedTemperature = model.showTemperature
        let savedMetric = model.metric
        let savedPage = model.page
        let savedExpanded = model.programsExpanded
        let savedConfirming = model.confirmingQuitAll
        model.lightweightMode = true
        model.metric = .ram
        model.page = .main
        model.showTemperature = true
        model.popoverOpened()
        defer {
            model.popoverClosed()
            model.lightweightMode = savedMode
            model.showTemperature = savedTemperature
            model.metric = savedMetric
            model.page = savedPage
            model.programsExpanded = savedExpanded
            model.confirmingQuitAll = savedConfirming
        }

        let reading = ThermalSampler.Reading(available: true, cpuMax: 64)
        let period = Lightweight.temperatureEveryNTicks(lightweight: true)
        for _ in 0..<(2 * period) {
            if model.testPressureTickCount() % (2 * period) == period - 1 { break }
            model.testTick(temperature: reading)
        }
        XCTAssertEqual(model.testPressureTickCount() % (2 * period), period - 1)

        var measurements = 0
        let observer = model.$thermalReading.dropFirst().sink { _ in measurements += 1 }
        defer { observer.cancel() }
        let previous = model.sample.time
        model.testTick(temperature: reading)
        XCTAssertEqual(model.sample.time, previous)
        XCTAssertEqual(measurements, 0)

        model.testTick(temperature: reading)
        XCTAssertEqual(model.sample.cpuTemperature, 64)
        XCTAssertEqual(measurements, 1)

        model.testTick(temperature: reading)
        model.testTick(temperature: reading)
        XCTAssertNil(model.sample.cpuTemperature)
        XCTAssertEqual(measurements, 1)
    }

    func testThermalTraceInterval() {
        XCTAssertEqual(Lightweight.thermalTraceInterval(lightweight: false), 0.5)
        XCTAssertEqual(Lightweight.thermalTraceInterval(lightweight: true), 1)
    }

    func testThermalCaption() {
        XCTAssertEqual(Lightweight.thermalCaption(lightweight: false),
                       "Recorded twice a second since you opened this view")
        XCTAssertEqual(Lightweight.thermalCaption(lightweight: true),
                       "Recorded once a second since you opened this view")
    }

    func testThermalTraceLayoutUniformSpacing() {
        let first = Date(timeIntervalSince1970: 123)
        let last = first.addingTimeInterval(1)
        let times = [first, first.addingTimeInterval(0.5), last]
        let positions = times.map {
            ThermalTraceLayout.x(time: $0, first: first, last: last, width: 100, window: 180)
        }
        XCTAssertEqual(positions, [0, 50, 100])
    }

    func testThermalTraceKeepsFullScaleWithinOneSampleInterval() {
        let start = Date(timeIntervalSince1970: 0)
        let times = (0...360).map { start.addingTimeInterval(Double($0) / 2) }
        for firstIndex in [0, 1] {
            let visible = Array(times[firstIndex...])
            XCTAssertEqual(ThermalTraceLayout.x(time: times[180], first: visible[0], last: times[360],
                                                width: 360, window: 180), 180, accuracy: 0.001)
            XCTAssertEqual(ThermalTraceLayout.nearestIndex(times: visible, locationX: 180,
                                                           width: 360, window: 180), 180 - firstIndex)
        }
    }

    func testThermalTraceLayoutMixedSpacing() {
        let first = Date(timeIntervalSince1970: 123)
        let last = first.addingTimeInterval(3)
        let times = [0, 0.5, 1, 2, 3].map { first.addingTimeInterval($0) }
        let positions = times.map {
            ThermalTraceLayout.x(time: $0, first: first, last: last, width: 300, window: 180)
        }
        XCTAssertEqual(positions, [0, 50, 100, 200, 300])
        XCTAssertEqual(ThermalTraceLayout.x(time: last.addingTimeInterval(-90),
                                           first: last.addingTimeInterval(-200), last: last,
                                           width: 300, window: 180), 150)
    }

    func testThermalTraceHoverNearestByTime() {
        let first = Date(timeIntervalSince1970: 123)
        let times = [0, 0.5, 1, 2, 3].map { first.addingTimeInterval($0) }
        XCTAssertEqual(ThermalTraceLayout.nearestIndex(times: times, locationX: 160, width: 300, window: 180), 3)
        XCTAssertEqual(ThermalTraceLayout.nearestIndex(times: times, locationX: 40, width: 300, window: 180), 1)
        XCTAssertEqual(ThermalTraceLayout.nearestIndex(times: times, locationX: 300, width: 300, window: 180), 4)
        XCTAssertEqual(ThermalTraceLayout.nearestIndex(times: times, locationX: 150, width: 300, window: 180), 3)
        XCTAssertNil(ThermalTraceLayout.nearestIndex(times: [], locationX: 160, width: 300, window: 180))
    }

    @MainActor
    func testThermalTraceKeepsPointsOnModeSwitch() throws {
        let model = MonitorModel.shared
        let savedMetric = model.metric
        let savedMode = model.lightweightMode
        model.lightweightMode = false
        model.metric = .thermal
        model.popoverOpened()
        defer {
            model.metric = savedMetric
            model.lightweightMode = savedMode
            model.popoverClosed()
        }

        RunLoop.main.run(until: Date().addingTimeInterval(1.3))
        let n = model.thermalTrace.count
        XCTAssertGreaterThan(n, 1)
        let firstTime = try XCTUnwrap(model.thermalTrace.first).time

        model.lightweightMode = true
        XCTAssertEqual(model.thermalTrace.count, n)
        XCTAssertEqual(model.thermalTrace.first?.time, firstTime)
        XCTAssertEqual(model.testThermalTimerInterval(), 1)

        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        XCTAssertGreaterThan(model.thermalTrace.count, n)
    }

    func testPublishesBubbleEverySecondTickInLightweight() {
        let publications = (1...6).map {
            Lightweight.publishesBubble(tick: $0, lightweight: true, popoverOpen: true)
        }
        XCTAssertEqual(publications, [false, true, false, true, false, true])
    }

    func testPublishesBubbleAlwaysOtherwise() {
        let cases = [(lightweight: false, popoverOpen: true),
                     (lightweight: true, popoverOpen: false),
                     (lightweight: false, popoverOpen: false)]
        for entry in cases {
            for tick in 1...6 {
                XCTAssertTrue(Lightweight.publishesBubble(tick: tick, lightweight: entry.lightweight,
                                                         popoverOpen: entry.popoverOpen), "\(entry), Tick \(tick)")
            }
        }
    }

    func testAppendsHistoryTable() {
        let standard: [(sinceLast: TimeInterval?, expected: Bool)] = [(nil, true), (1.9, false), (2, true)]
        for entry in standard {
            for publish in [false, true] {
                XCTAssertEqual(Lightweight.appendsHistory(sinceLast: entry.sinceLast, pointInterval: 2,
                                                          publish: publish, lightweightOpen: false),
                               entry.expected, "\(entry), publish: \(publish)")
            }
        }

        let lightweight: [(sinceLast: TimeInterval?, publish: Bool, expected: Bool)] = [
            (5, false, false), (nil, true, true), (1.6, true, true), (1.4, true, false),
        ]
        for entry in lightweight {
            XCTAssertEqual(Lightweight.appendsHistory(sinceLast: entry.sinceLast, pointInterval: 2,
                                                      publish: entry.publish, lightweightOpen: true),
                           entry.expected, "\(entry)")
        }
    }

    @MainActor
    func testOpenBubblePublishesEverySecondTick() {
        let model = MonitorModel.shared
        let savedMode = model.lightweightMode
        let savedMetric = model.metric
        let savedPage = model.page
        let savedTemperature = model.showTemperature
        let savedExpanded = model.programsExpanded
        let savedConfirmingQuitAll = model.confirmingQuitAll
        model.metric = .ram
        model.showTemperature = false
        model.lightweightMode = true
        model.popoverOpened()
        defer {
            model.popoverClosed()
            model.lightweightMode = savedMode
            model.metric = savedMetric
            model.page = savedPage
            model.showTemperature = savedTemperature
            model.programsExpanded = savedExpanded
            model.confirmingQuitAll = savedConfirmingQuitAll
        }

        var fired = 0
        let sub = model.objectWillChange.sink { _ in fired += 1 }
        let lightweight = (1...6).map { _ in
            fired = 0
            model.testTick()
            return fired > 0
        }
        XCTAssertEqual(lightweight.filter { $0 }.count, 3)
        XCTAssertTrue(zip(lightweight, lightweight.dropFirst()).allSatisfy { $0.0 != $0.1 })

        model.lightweightMode = false
        let standard = (1...6).map { _ in
            fired = 0
            model.testTick()
            return fired > 0
        }
        XCTAssertEqual(standard, Array(repeating: true, count: 6))
        sub.cancel()
    }

    @MainActor
    func testEnergyViewPublishesEverySecondTick() {
        let model = MonitorModel.shared
        let savedMode = model.lightweightMode
        let savedMetric = model.metric
        let savedPage = model.page
        let savedTemperature = model.showTemperature
        let savedExpanded = model.programsExpanded
        let savedConfirmingQuitAll = model.confirmingQuitAll
        model.page = .main
        model.metric = .energy
        model.showTemperature = false
        model.lightweightMode = true
        model.popoverOpened()
        defer {
            model.popoverClosed()
            model.lightweightMode = savedMode
            model.metric = savedMetric
            model.page = savedPage
            model.showTemperature = savedTemperature
            model.programsExpanded = savedExpanded
            model.confirmingQuitAll = savedConfirmingQuitAll
        }

        var fired = 0
        let sub = model.objectWillChange.sink { _ in fired += 1 }
        let lightweight = (1...6).map { _ in
            fired = 0
            model.testTick()
            return fired > 0
        }
        XCTAssertEqual(lightweight.filter { $0 }.count, 3)
        XCTAssertTrue(zip(lightweight, lightweight.dropFirst()).allSatisfy { $0.0 != $0.1 })
        sub.cancel()
    }

    @MainActor
    func testSkippedTickMenuBarFreshBubbleKept() {
        let model = MonitorModel.shared
        let savedMode = model.lightweightMode
        let savedMetric = model.metric
        let savedWatts = model.showWatts
        let savedPage = model.page
        let savedExpanded = model.programsExpanded
        let savedConfirmingQuitAll = model.confirmingQuitAll
        model.showWatts = true
        model.metric = .ram
        model.lightweightMode = true
        model.popoverOpened()
        defer {
            model.popoverClosed()
            model.lightweightMode = savedMode
            model.metric = savedMetric
            model.showWatts = savedWatts
            model.page = savedPage
            model.programsExpanded = savedExpanded
            model.confirmingQuitAll = savedConfirmingQuitAll
        }

        var fired = 0
        let sub = model.objectWillChange.sink { _ in fired += 1 }
        defer { sub.cancel() }

        let first = PowerSampler.Reading(available: true, systemTotal: 10, dcIn: 10)
        for _ in 0..<2 {
            model.testTick(power: first)
            if fired > 0 { break }
        }
        XCTAssertGreaterThan(fired, 0)

        fired = 0
        model.testTick(power: PowerSampler.Reading(available: true, systemTotal: 20, dcIn: 20))
        XCTAssertEqual(fired, 0)
        XCTAssertEqual(model.menuBar.watts?.systemTotal, 20)
        XCTAssertEqual(model.power.systemTotal, 10)
        XCTAssertEqual(model.sample.watts, 10)
    }

    @MainActor
    func testSkippedTickComputeClickUsesFreshLoad() {
        let model = MonitorModel.shared
        let savedMode = model.lightweightMode
        let savedMetric = model.metric
        let savedPage = model.page
        let savedExpanded = model.programsExpanded
        let savedConfirmingQuitAll = model.confirmingQuitAll
        model.metric = .ram
        model.lightweightMode = true
        model.popoverOpened()
        defer {
            model.popoverClosed()
            model.lightweightMode = savedMode
            model.metric = savedMetric
            model.page = savedPage
            model.programsExpanded = savedExpanded
            model.confirmingQuitAll = savedConfirmingQuitAll
        }

        var fired = 0
        let sub = model.objectWillChange.sink { _ in fired += 1 }
        defer { sub.cancel() }

        func clickedMetric() -> Metric {
            let load = model.menuBarComputeLoad
            return DotLayout.metric(forCell: [.cpu, .gpu], current: model.metric, panelOpen: true,
                                    cpu: load.cpu, gpu: load.gpu)
        }

        let cpu = CPUSampler.Reading(usagePercent: 60, measured: true)
        let gpu = GPUSampler.Reading(available: true, utilizationMeasured: true, utilization: 40)
        model.testTick(cpu: cpu, gpu: gpu)
        fired = 0
        model.testTick(cpu: cpu, gpu: gpu)
        if fired == 0 { model.testTick(cpu: cpu, gpu: gpu) }
        XCTAssertGreaterThan(fired, 0)
        XCTAssertEqual(clickedMetric(), .cpu)

        fired = 0
        model.testTick(cpu: CPUSampler.Reading(usagePercent: 0, measured: true),
                       gpu: GPUSampler.Reading(available: true, utilizationMeasured: true, utilization: 100))
        XCTAssertEqual(fired, 0)
        XCTAssertEqual(clickedMetric(), .gpu)
        XCTAssertEqual(model.displayCPU, 60)
        XCTAssertEqual(model.displayGPU, 40)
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
