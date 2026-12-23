import XCTest
@testable import Headroom

final class LightweightTests: XCTestCase {
    func testBackgroundTemperatureHistory() {
        func check(due: Bool, shown: Bool, live: Bool, expectedReads: Int,
                   cpu: Double? = 65, gpu: Double? = 45, line: UInt = #line) {
            var fresh = MemorySample(time: .distantPast, total: 0, appMemory: 0, wired: 0, compressed: 0,
                                     cachedFiles: 0, free: 0, fileBacked: 0, swapTotal: 0, swapUsed: 0,
                                     swapRate: 0, level: .normal)
            fresh.cpuTemperature = 70
            fresh.gpuTemperature = 50
            var reads = 0
            TemperatureHistory.fillIfNeeded(&fresh, historyDue: due, showTemperature: shown,
                                            thermalTimerActive: live) {
                reads += 1
                return ThermalSampler.Reading(available: cpu != nil || gpu != nil, cpuMax: cpu, gpuMax: gpu)
            }
            XCTAssertEqual(reads, expectedReads, line: line)
            XCTAssertEqual(fresh.cpuTemperature, expectedReads == 0 ? 70 : cpu, line: line)
            XCTAssertEqual(fresh.gpuTemperature, expectedReads == 0 ? 50 : gpu, line: line)
        }

        check(due: false, shown: false, live: false, expectedReads: 0)
        check(due: true, shown: false, live: false, expectedReads: 1)
        check(due: true, shown: false, live: false, expectedReads: 1, cpu: nil)
        check(due: true, shown: false, live: false, expectedReads: 1, gpu: nil)
        check(due: true, shown: false, live: false, expectedReads: 1, cpu: nil, gpu: nil)
        for due in [false, true] {
            check(due: due, shown: true, live: false, expectedReads: 0)
            check(due: due, shown: false, live: true, expectedReads: 0)
            check(due: due, shown: true, live: true, expectedReads: 0)
        }
    }

    private func thermalSampler(
        _ values: [String: Float],
        info: @escaping (String) -> (UInt8, String)? = { _ in (4, "flt ") },
        onRead: @escaping (String) -> Void = { _ in },
        now: @escaping () -> Double = { 0 }
    ) -> ThermalSampler {
        let keys = values.keys.sorted()
        let smc = SMCReader(transport: { input, output, _ in
            // SMC key enumeration uses a big-endian count and little-endian FourCCs.
            if input[42] == 8 {
                let index = input.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 44, as: UInt32.self) }
                output[0..<4] = ArraySlice(keys[Int(index)].utf8.reversed())
                return 0
            }
            let key = String(decoding: input[0..<4].reversed(), as: UTF8.self)
            if input[42] == 9 {
                guard let (size, type) = info(key) else { return 1 }
                output[28] = size
                output.replaceSubrange(32..<36, with: type.utf8.reversed())
                return 0
            }
            XCTAssertEqual(input[42], 5)
            if key == "#KEY" {
                withUnsafeBytes(of: UInt32(keys.count).bigEndian) { output.replaceSubrange(48..<52, with: $0) }
            } else if let value = values[key] {
                onRead(key)
                withUnsafeBytes(of: value) { output.replaceSubrange(48..<52, with: $0) }
            } else {
                XCTFail("Unexpected SMC read of \(key)")
                output[40] = 1
            }
            return 0
        })
        return ThermalSampler(smc: smc, now: now)
    }

    func testOnlyValidatedFloatTemperaturesReachReadKey() {
        var time = 0.0
        var queries: [String: Int] = [:]
        var reads: [String: Int] = [:]
        // Even the rejected keys would return plausible Float bytes.
        let sampler = thermalSampler(
            ["TCMz": 99, "Tg01": 55, "Tg02": 96, "Tp01": 66, "Tp02": 97,
             "Te01": 72, "Te02": 98, "Tg03": 95, "Te03": 94, "FNum": 45],
            info: { key in
                queries[key, default: 0] += 1
                switch key {
                case "TCMz", "Tg03": return (4, "ui32")
                case "Tg02": return (2, "flt ")
                case "Tp02": return (8, "flt ")
                case "Te02": return (4, "sp78")
                case "Te03": return nil
                default: return (4, "flt ")
                }
            },
            onRead: { reads[$0, default: 0] += 1 },
            now: { time }
        )
        for instant in [0.0, 0.5, 1.0, 3.0] {
            time = instant
            let sample = sampler.sample(detailed: true)
            XCTAssertEqual(sample.cpuMax, 72)
            XCTAssertEqual(sample.gpuMax, 55)
            XCTAssertEqual(sample.gpuMean, 55)
        }
        XCTAssertEqual(reads, ["Tg01": 4, "Tp01": 4, "Te01": 4])
        XCTAssertEqual(queries, ["TCMz": 1, "Tg01": 1, "Tg02": 1, "Tg03": 1,
                                 "Tp01": 1, "Tp02": 1, "Te01": 1, "Te02": 1, "Te03": 3])
    }

    func testTemperaturesWithoutTCMz() {
        let sampler = thermalSampler(["Tp01": 62, "Tp02": 79, "Tg01": 55, "Tg02": 49])
        for detailed in [false, true] {
            let reading = sampler.sample(detailed: detailed)
            XCTAssertTrue(reading.available)
            XCTAssertEqual(reading.cpuMax, 79)
            XCTAssertEqual(reading.gpuMax, 55)
        }
    }

    func testTemperatureAvailabilityDependsOnPlausibleReadings() {
        let cpu = thermalSampler(["TCMz": 200, "Tp01": 60, "Te01": 67]).sample()
        XCTAssertTrue(cpu.available)
        XCTAssertEqual(cpu.cpuMax, 67)
        XCTAssertNil(cpu.gpuMax)

        let gpu = thermalSampler(["Tg01": 58]).sample()
        XCTAssertTrue(gpu.available)
        XCTAssertNil(gpu.cpuMax)
        XCTAssertEqual(gpu.gpuMax, 58)

        let invalid = thermalSampler(["TCMz": .nan, "Tp01": 10, "Te01": 120, "Tg01": 0]).sample()
        XCTAssertFalse(invalid.available)
        XCTAssertNil(invalid.cpuMax)
        XCTAssertNil(invalid.gpuMax)
    }

    func testMemoryPressureAndSwap() {
        var hold = SwapHold()
        let mib: Double = 1024 * 1024
        func check(_ seconds: Double, rate: Double = 0,
                   level: PressureLevel = .normal, pressure: Double = 21,
                   expected: Int, state: SwapState, line: UInt = #line) {
            let floor = hold.floor(rate: rate, at: Date(timeIntervalSince1970: seconds))
            let result = DotColors.memoryAssessment(pressurePercent: pressure, level: level,
                                                     activeFloor: floor)
            XCTAssertEqual(result.memory, expected, line: line)
            XCTAssertEqual(result.swap, state, line: line)
        }

        check(0, expected: 21, state: .none)
        check(1, level: .warning, expected: 72, state: .none)
        check(2, level: .critical, expected: 95, state: .none)
        check(3, level: .warning, pressure: 89, expected: 89, state: .none)
        check(4, expected: 21, state: .none)
        check(5, rate: mib - 1, expected: 21, state: .none)
        check(6, rate: mib, expected: 72, state: .active)
        check(7, rate: 16 * mib - 1, expected: 72, state: .active)
        check(10.99, expected: 72, state: .active)
        check(11, expected: 21, state: .none)
        check(12, rate: 16 * mib, expected: 95, state: .active)
        check(15, expected: 95, state: .active)
        check(16, expected: 21, state: .none)
        check(20, rate: mib, level: .critical, expected: 95, state: .active)
        check(19, expected: 21, state: .none)
        check(21, expected: 21, state: .none)
    }

    func testCPUUsesWholeMachineCapacity() {
        XCTAssertEqual(LoadScale.machine(100, cores: 18), 5.55556, accuracy: 0.00001)
        XCTAssertEqual(LoadScale.machine(900, cores: 18), 50)
        XCTAssertEqual(LoadScale.machine(1810, cores: 18), 100)
        XCTAssertEqual(LoadScale.machine(-20, cores: 0), 0)
    }

    func testNewRowCannotInheritQuitEvenAfterWaiting() {
        var guardState = QuitGuard()
        let position = CGPoint(x: 12, y: 22)
        XCTAssertTrue(guardState.permits("A", at: position, time: 1))
        XCTAssertFalse(guardState.permits("A", at: position, time: 1.1))
        XCTAssertFalse(guardState.permits("B", at: CGPoint(x: 16, y: 23), time: 4))
        XCTAssertFalse(guardState.permits("B", at: position, time: 20))
        guardState.pointerMoved(to: .zero)
        XCTAssertTrue(guardState.permits("B", at: position, time: 21))
        XCTAssertFalse(guardState.permits("C", at: position, time: 23))
        XCTAssertTrue(guardState.permits("C", at: .zero, time: 24))
    }

    func testIndependentDotReadings() {
        XCTAssertEqual(StatusDot.allCases.map(\.metric), Metric.dotMetrics)
        XCTAssertEqual(StatusDot.ram.tabs, [.ram])
        XCTAssertEqual(StatusDot.cpu.tabs, [.cpu])
        let colors = DotColors(memory: 19, cpu: 91, gpu: 42)
        XCTAssertEqual(StatusDot.ram.level(in: colors), 19)
        XCTAssertEqual(StatusDot.cpu.level(in: colors), 91)
        XCTAssertEqual(StatusDot.gpu.level(in: colors), 42)
        XCTAssertNil(StatusDot.gpu.level(in: DotColors(gpu: nil)))
        XCTAssertEqual(StatusDot.gpu.level(in: DotColors(gpu: 0)), 0)
    }

    @MainActor
    func testDotMigration() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let all: Set<Metric> = [.ram, .cpu, .gpu]
        let cases: [([String]?, Set<Metric>)] = [
            (nil, all), ([], all), (["fans", "unknown"], all), (["ram", "cpu"], all),
            (["ram"], [.ram]), (["cpu"], [.cpu]), (["gpu"], [.gpu]),
            (["gpu", "ram", "thermal"], [.ram, .gpu]), (["cpu", "gpu"], [.cpu, .gpu])
        ]
        for (stored, expected) in cases {
            defaults.removeObject(forKey: "dotSchemaVersion")
            defaults.set(stored, forKey: "visibleDots")
            XCTAssertEqual(MonitorModel.loadVisibleDots(from: defaults), expected)
            XCTAssertEqual(defaults.integer(forKey: "dotSchemaVersion"), 2)
            XCTAssertEqual(Set(defaults.stringArray(forKey: "visibleDots") ?? []), Set(expected.map(\.rawValue)))
        }
        defaults.set(["ram", "cpu"], forKey: "visibleDots")
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(MonitorModel.loadVisibleDots(from: reopened), [.ram, .cpu])
    }

    @MainActor
    func testPublishedSpacingAndLastDotProtection() throws {
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else {
            throw XCTSkip("Use an isolated CFFIXED_USER_HOME for MonitorModel.")
        }
        let model = MonitorModel.shared
        let original = (model.menuBarItemSpacing, model.menuBarDotSpacing, model.visibleDots)
        defer {
            model.menuBarItemSpacing = original.0
            model.menuBarDotSpacing = original.1
            model.visibleDots = original.2
        }
        model.menuBarItemSpacing = .nan
        model.menuBarDotSpacing = .infinity
        XCTAssertEqual(model.menuBarItemSpacing, 10)
        XCTAssertEqual(model.menuBarDotSpacing, 2)
        model.menuBarItemSpacing = 25
        model.menuBarDotSpacing = -1
        XCTAssertEqual(model.menuBarItemSpacing, 20)
        XCTAssertEqual(model.menuBarDotSpacing, 2)
        XCTAssertEqual(UserDefaults.standard.double(forKey: "menuBarItemSpacing"), 20)
        XCTAssertEqual(UserDefaults.standard.double(forKey: "menuBarDotSpacing"), 2)
        model.visibleDots = Set(Metric.dotMetrics)
        model.setDot(.gpu, visible: false)
        XCTAssertEqual(MonitorModel.loadVisibleDots(from: .standard), [.ram, .cpu])
        for metric in Metric.dotMetrics {
            model.visibleDots = [metric]
            XCTAssertFalse(model.canHideDot(metric))
            model.setDot(metric, visible: false)
            XCTAssertEqual(model.visibleDots, [metric])
        }
    }

    func testSpacingPreferences() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for (setting, initial, upper) in [(MenuBarSpacing.dot, 2.0, 16.0), (.item, 10.0, 20.0)] {
            XCTAssertEqual(setting.load(from: defaults), initial)
            for (input, expected) in [(-1.0, 2.0), (100, upper), (5.6, 6), (.nan, initial), (.infinity, initial)] {
                defaults.set(input, forKey: setting.rawValue)
                XCTAssertEqual(setting.load(from: defaults), expected)
                XCTAssertEqual(setting.normalized(input), expected)
            }
        }
    }

    @MainActor
    func testFreshInstallDefaultsAndPreservationOfExistingPreferences() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let fresh = FreshInstallDefaults.load(from: defaults)
        XCTAssertEqual(fresh.historySpan, .min60)
        XCTAssertEqual(fresh.batteryHistorySpan, .days3)
        XCTAssertEqual(fresh.visibleDots, [.ram, .cpu, .gpu])
        XCTAssertTrue(fresh.showWatts)
        XCTAssertTrue(fresh.showBattery)
        XCTAssertFalse(fresh.showTemperature)
        XCTAssertFalse(fresh.showFans)
        XCTAssertEqual(fresh.dotGap, 2)
        XCTAssertEqual(fresh.itemGap, 10)
        XCTAssertTrue(fresh.dotHoverPreviewEnabled)
        XCTAssertEqual(fresh.dotHoverAnimationDuration, 0.10, accuracy: 0.001)
        XCTAssertEqual(DotHoverAnimation.normalized(0.0), 0.0, accuracy: 0.001)
        XCTAssertEqual(DotHoverAnimation.normalized(-0.5), 0.0, accuracy: 0.001)
        XCTAssertEqual(DotHoverAnimation.normalized(0.23), 0.25, accuracy: 0.001)
        XCTAssertEqual(DotHoverAnimation.normalized(1.0), 0.50, accuracy: 0.001)
        XCTAssertEqual(DotHoverAnimation.normalized(.nan), 0.10, accuracy: 0.001)
        XCTAssertTrue(fresh.mergeByTeamID)
        XCTAssertTrue(fresh.showDetails)
        XCTAssertTrue(fresh.programsExpanded)
        XCTAssertFalse(fresh.notifyOnPressure)
        XCTAssertEqual(fresh.metricOrder, MetricPreferences.defaultOrder)

        // Existing keys must never be overwritten by fresh-install defaults.
        defaults.set(HistorySpan.min15.rawValue, forKey: "historySpan")
        defaults.set(BatteryHistorySpan.days7.rawValue, forKey: "batteryHistorySpan")
        defaults.set(false, forKey: "showWatts")
        defaults.set(false, forKey: "showBattery")
        defaults.set(true, forKey: "showTemperature")
        defaults.set(true, forKey: "showFans")
        defaults.set(6.0, forKey: MenuBarSpacing.dot.rawValue)
        defaults.set(11.0, forKey: MenuBarSpacing.item.rawValue)
        defaults.set(false, forKey: "mergeByTeamID")
        defaults.set(false, forKey: "showDetails")
        defaults.set(false, forKey: "programsExpanded")
        defaults.set(true, forKey: "notifyOnPressure")
        defaults.set(["fans", "ram"], forKey: MetricPreferences.orderKey)

        let existing = FreshInstallDefaults.load(from: defaults)
        XCTAssertEqual(existing.historySpan, .min15)
        XCTAssertEqual(existing.batteryHistorySpan, .days7)
        XCTAssertFalse(existing.showWatts)
        XCTAssertFalse(existing.showBattery)
        XCTAssertTrue(existing.showTemperature)
        XCTAssertTrue(existing.showFans)
        XCTAssertEqual(existing.dotGap, 6)
        XCTAssertEqual(existing.itemGap, 11)
        XCTAssertFalse(existing.mergeByTeamID)
        XCTAssertFalse(existing.showDetails)
        XCTAssertFalse(existing.programsExpanded)
        XCTAssertTrue(existing.notifyOnPressure)
        XCTAssertEqual(existing.metricOrder.prefix(2), [.fans, .ram])
        XCTAssertEqual(existing.metricOrder.count, Metric.allCases.count)
    }

    @MainActor
    func testReadoutOnlyEmptyDotsPersistsAcrossRelaunch() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // Simulate post-migration state where user disabled all 3 dots while keeping Power enabled.
        defaults.set(2, forKey: "dotSchemaVersion")
        defaults.set([String](), forKey: "visibleDots")
        defaults.set(true, forKey: "showWatts")
        defaults.set(false, forKey: "showBattery")
        defaults.set(false, forKey: "showTemperature")
        defaults.set(false, forKey: "showFans")

        let reloaded = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(MonitorModel.loadVisibleDots(from: reloaded), [])

        // If ALL readouts are also disabled, fall back to the 3 dots so the app stays reachable.
        defaults.set(false, forKey: "showWatts")
        XCTAssertEqual(MonitorModel.loadVisibleDots(from: reloaded), [.ram, .cpu, .gpu])
    }

    func testRealTimesAndGapsHaveMatchingHitTargets() {
        let times = [0, 60, 120, 2220, 2280].map { Date(timeIntervalSince1970: Double($0)) }
        let axis = ChartAxis(first: times[0], last: times[4])
        XCTAssertEqual(axis.x(times[1], width: 380), 10, accuracy: 0.001)
        func index(_ x: CGFloat) -> Int? {
            axis.nearest(x, width: 380, range: times.indices, gap: ChargeHistory.gap, date: { times[$0] })
        }
        XCTAssertEqual(index(12), 1)
        XCTAssertNil(index(180))
        XCTAssertEqual(index(369), 3)
        XCTAssertEqual(index(380), 4)
    }

    func testChargeWindowKeepsThreePairsAndIgnoresSmallTopUps() {
        var history = ChargeHistory()
        for (i, p) in [10, 90, 20, 85, 30, 80, 78, 80, 35, 75, 40].enumerated() {
            history.record(Double(p), at: Date(timeIntervalSince1970: Double(i * 60)))
        }
        XCTAssertEqual(history.points[history.start].p, 20)
        XCTAssertEqual(history.points.last?.p, 40)
        XCTAssertEqual(history.floor, 10)
    }

    func testChargeHistoryPersistsWithoutNewTimerOrRepeatedWrites() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = dir.appendingPathComponent("battery.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        var history = ChargeHistory()
        let now = Date()
        history.record(nil, at: now)
        history.record(101, at: now)
        for second in 0...305 {
            history.record(72, at: now.addingTimeInterval(Double(second)))
        }
        history.record(73, at: now.addingTimeInterval(306))
        XCTAssertEqual(history.points.map(\.p), [72, 72, 73])
        history.save(to: file)
        var restored = ChargeHistory()
        restored.restore(file: file, history: [], now: now.addingTimeInterval(307))
        XCTAssertEqual(restored.points, history.points)
        restored.record(70, at: now.addingTimeInterval(20))
        XCTAssertEqual(restored.points.map(\.p), [72, 70])
        restored.record(54, at: now.addingTimeInterval(ChargeHistory.retention + 30))
        XCTAssertEqual(restored.points.map(\.p), [54])
    }

    func testChargeImportBoundsAndMergesOriginalMeasurements() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = dir.appendingPathComponent("battery.json")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let imported = (0...ChargeHistory.maxCount).map { ChargeHistory.Point(t: Double($0), p: Double($0 % 100)) }
        try JSONEncoder().encode(imported.reversed().map { $0 }).write(to: file)
        let now = Date(timeIntervalSince1970: Double(ChargeHistory.maxCount + 10))
        var sample = MemorySample(time: now, total: 0, appMemory: 0, wired: 0, compressed: 0,
                                  cachedFiles: 0, free: 0, fileBacked: 0, swapTotal: 0, swapUsed: 0,
                                  swapRate: 0, level: .normal)
        sample.batteryPercent = 75
        var restored = ChargeHistory()
        restored.restore(file: file, history: [sample], now: now)
        XCTAssertEqual(restored.points.count, ChargeHistory.maxCount)
        XCTAssertEqual(restored.points.first?.t, 2)
        XCTAssertEqual(restored.points.last?.p, 75)
    }
}
