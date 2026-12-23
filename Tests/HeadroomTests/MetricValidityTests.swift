import Darwin
import XCTest
@testable import Headroom

final class MetricValidityTests: XCTestCase {
    func testGPUMemoryRequiresAValidPairIndependentOfDeviceLoad() {
        var gpu = GPUSampler.Reading()
        gpu.include(["Device Utilization %": 0, "Alloc system memory": 128])
        XCTAssertNil(gpu.memoryPercent)
        gpu.include(["In use system memory": 0, "Alloc system memory": 0])
        XCTAssertNil(gpu.memoryPercent)
        gpu.include(["In use system memory": 129, "Alloc system memory": 128])
        XCTAssertNil(gpu.memoryPercent)
        gpu.include(["In use system memory": 0, "Alloc system memory": 128])
        XCTAssertEqual(gpu.memoryPercent, 0)
        var memoryOnly = GPUSampler.Reading()
        memoryOnly.include(["In use system memory": 64, "Alloc system memory": 128])
        XCTAssertNil(memoryOnly.devicePercent)
        XCTAssertEqual(memoryOnly.memoryPercent, 50)
    }

    @MainActor
    func testSharedHistoryAndMenuValuesSurviveMissingCPU() throws {
        try withIsolatedMonitor { model, _ in
            var point = model.sample
            point.time = max(point.time, model.history.last?.time ?? .distantPast)
            point.total = 1024
            point.wired = 0
            point.compressed = 0
            point.level = .normal
            point.swapRate = 0
            @MainActor func tick(_ cpu: CPUSampler.Reading, _ gpu: GPUSampler.Reading) {
                point.time.addTimeInterval(model.historyPointInterval + 5)
                model.tickPressure(memory: point, cpu: cpu, gpu: gpu)
            }
            tick(.init(usagePercent: 80, measured: true), .init())
            tick(.init(), .init(available: true, utilization: 45, memoryUsed: 0, memoryAllocated: 128))
            let latest = try XCTUnwrap(model.history.last)
            XCTAssertEqual(latest.time, point.time)
            XCTAssertTrue(latest.vmAvailable)
            XCTAssertNil(latest.cpuPercent)
            XCTAssertEqual(latest.chartGPUPercent, 45)
            XCTAssertEqual(latest.gpuMemoryPercent, 0)
            let saved = try JSONEncoder().encode(latest)
            XCTAssertEqual(try JSONDecoder().decode(MemorySample.self, from: saved).gpuMemoryPercent, 0)
            XCTAssertNil(model.displayCPU)
            XCTAssertEqual(model.displayGPU, 45)
            XCTAssertEqual(model.sensorAvailability.missedIntervals(for: .cpu), 1)
            XCTAssertEqual(StatusDot.ram.level(in: model.menuBar.dots), 0)
            XCTAssertNil(StatusDot.cpu.level(in: model.menuBar.dots))
            point.total = 0
            tick(.init(usagePercent: 0, measured: true), .init())
            XCTAssertNil(StatusDot.ram.level(in: model.menuBar.dots))
            XCTAssertEqual(StatusDot.cpu.level(in: model.menuBar.dots), 0)
            XCTAssertNil(model.displayGPU)
            XCTAssertEqual(model.sensorAvailability.missedIntervals(for: .cpu), 0)
            for percent: Double? in [nil, 0, 37, 101] {
                point.cpuPercent = percent
                let data = try JSONEncoder().encode(point)
                let decoded = try JSONDecoder().decode(ChartHistoryPoint.self, from: data)
                XCTAssertEqual(decoded.sample.cpuPercent, Band.validPercent(percent))
            }
        }
    }

    func testHostSendRightsStayBalancedAcrossInitializationAndSampling() {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        func references() -> mach_port_urefs_t {
            var count: mach_port_urefs_t = 0
            let status = mach_port_get_refs(mach_task_self_, host, mach_port_right_t(MACH_PORT_RIGHT_SEND), &count)
            XCTAssertEqual(status, KERN_SUCCESS)
            return count
        }
        let cpu = CPUSampler()
        _ = cpu.sample()
        _ = MemorySampler().sample()
        let before = references()
        for _ in 0..<32 { _ = MemorySampler().sample() }
        XCTAssertEqual(references(), before)
        for _ in 0..<32 { _ = cpu.sample() }
        XCTAssertEqual(references(), before)
    }

    func testVMFailurePreservesBothSwapBaselinesAndSurvivesPersistence() throws {
        let sampler = MemorySampler()
        let page = UInt64(vm_page_size)
        let start = Date(timeIntervalSince1970: 100)
        func sample(_ vm: vm_statistics64?, _ offset: Double) -> MemorySample {
            sampler.sample(vm: vm, total: page * 100, now: start.addingTimeInterval(offset))
        }
        XCTAssertFalse(sample(nil, 0).vmAvailable)
        var vm = vm_statistics64()
        vm.free_count = 15
        vm.external_page_count = 20
        vm.swapins = 400
        vm.swapouts = 200
        let first = sample(vm, 1)
        XCTAssertTrue(first.vmAvailable)
        XCTAssertEqual(first.usedPercent, 65)
        XCTAssertEqual(first.swapRate, 0)
        let missed = sample(nil, 2)
        XCTAssertFalse(missed.vmAvailable)
        XCTAssertEqual(missed.used, 0)
        XCTAssertLessThan(missed.usedPercent, 100)
        XCTAssertEqual(missed.swapRate, 0)
        let data = try JSONEncoder().encode(missed)
        XCTAssertFalse(try JSONDecoder().decode(MemorySample.self, from: data).vmAvailable)
        vm.swapouts += 2
        XCTAssertFalse(sampler.sample(vm: vm, total: 0, now: start.addingTimeInterval(3)).vmAvailable)
        vm.swapins += 6
        XCTAssertEqual(sample(vm, 5).swapRate, 2 * Double(page))
        vm.swapins = 0
        XCTAssertEqual(sample(vm, 6).swapRate, 0)
    }

    func testMissingAndInvalidGPUStatisticsAreDistinctFromIdle() {
        var gpu = GPUSampler.Reading()
        gpu.include([:])
        gpu.include(["Renderer Utilization %": 91])
        for bad: Any in [true, "34", -1, 100.01, Double.nan, Double.infinity, -Double.infinity] {
            gpu.include(["Device Utilization %": bad])
            XCTAssertFalse(gpu.available)
            XCTAssertNil(gpu.devicePercent)
        }
        gpu.include(["Device Utilization %": 0, "Renderer Utilization %": -2, "Tiler Utilization %": 110])
        XCTAssertTrue(gpu.available)
        XCTAssertEqual(gpu.devicePercent, 0)
        XCTAssertNil(gpu.rendererPercent)
        XCTAssertNil(gpu.tilerPercent)
        gpu.include(["Device Utilization %": 100, "Renderer Utilization %": 13.5, "Tiler Utilization %": 0])
        gpu.include(["Device Utilization %": 36, "Renderer Utilization %": 9, "Tiler Utilization %": 22])
        XCTAssertEqual(gpu.utilization, 100)
        XCTAssertEqual(gpu.rendererPercent, 13.5)
        XCTAssertEqual(gpu.tilerPercent, 22)
    }

    func testGPUBytesRejectLossyConversionAndSaturateAcrossDevices() {
        var gpu = GPUSampler.Reading()
        func include(_ used: Any, _ allocated: Any) {
            gpu.include(["Device Utilization %": 50, "In use system memory": used,
                         "Alloc system memory": allocated])
        }
        for bad: Any in [-1, 0.5, true, Double(UInt64.max), Double.nan, Double.infinity] {
            include(bad, UInt64.max)
            include(1, bad)
        }
        include(1024, 1)
        XCTAssertEqual(gpu.memoryUsed, 0)
        XCTAssertEqual(gpu.memoryAllocated, 0)
        include(1024.0, 2048)
        XCTAssertEqual(gpu.memoryUsed, 1024)
        XCTAssertEqual(gpu.memoryAllocated, 2048)
        include(UInt64.max - 1, UInt64.max)
        XCTAssertEqual(gpu.memoryUsed, .max)
        XCTAssertEqual(gpu.memoryAllocated, .max)
    }

    func testPowerChannelLimitsAndDetailedSampling() {
        for (key, limit) in ["PSTR": 2000.0, "PDTR": 300, "PPBR": 300, "VD0R": 60, "VP0R": 16, "ID0R": 15] {
            XCTAssertEqual(PowerSampler.validated(0, for: key), 0)
            XCTAssertEqual(PowerSampler.validated(limit, for: key), limit)
            for value in [-0.01, limit.nextUp, .nan, .infinity, -.infinity] {
                XCTAssertNil(PowerSampler.validated(value, for: key))
            }
        }
        var values: [String: Float] = ["PSTR": 34, "PDTR": 39, "PPBR": -1,
                                       "VD0R": 20, "VP0R": 121, "ID0R": .infinity]
        let smc = SMCReader { input, output, _ in
            let key = String(decoding: input.prefix(4).reversed(), as: UTF8.self)
            guard let value = values[key] else { return 1 }
            if input[42] == 9 {
                output[28] = 4
                output.replaceSubrange(32..<36, with: "flt ".utf8.reversed())
            } else {
                withUnsafeBytes(of: value) { output.replaceSubrange(48..<52, with: $0) }
            }
            return 0
        }
        let power = PowerSampler(smc: smc)
        XCTAssertNil(power.sample().dcInVolts)
        let reading = power.sample(detailed: true)
        XCTAssertTrue(reading.available)
        XCTAssertEqual(reading.systemTotal, 34)
        XCTAssertEqual(reading.dcIn, 39)
        XCTAssertEqual(reading.dcInVolts, 20)
        XCTAssertNil(reading.railVolts)
        XCTAssertNil(reading.dcInAmps)
        XCTAssertNil(reading.battery)
        for spike: Float in [.nan, -.infinity, -1, 1e10] {
            values["PSTR"] = spike
            XCTAssertFalse(power.sample().available)
            XCTAssertNil(power.sample().systemTotal)
        }
    }

    func testMalformedHistoryCannotOverflowChartScaleOrDiscardOtherFields() throws {
        var point = MemorySampler().sample(vm: nil, total: 0, now: Date())
        point.cpuPercent = 45
        point.watts = 27.5
        point.dcInWatts = 30
        let data = try JSONEncoder().encode(point)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "Inf", negativeInfinity: "-Inf", nan: "NaN")
        for bad: Any in ["NaN", "Inf", "-Inf", "oops", [1], -10, 9999, Double(Int.max), Double.greatestFiniteMagnitude] {
            for key in ["watts", "dcInWatts", "cpuTemperature", "gpuTemperature", "batteryPercent"] {
                json[key] = bad
            }
            let restored = try decoder.decode(MemorySample.self, from: JSONSerialization.data(withJSONObject: json))
            XCTAssertNil(restored.watts)
            XCTAssertNil(restored.dcInWatts)
            XCTAssertNil(restored.cpuTemperature)
            XCTAssertNil(restored.gpuTemperature)
            XCTAssertNil(restored.batteryPercent)
            XCTAssertEqual(restored.cpuPercent, 45)
        }
        XCTAssertEqual(try decoder.decode(MemorySample.self, from: data).watts, 27.5)
        for bad: Double in [.infinity, .nan, Double(Int.max), -1] {
            point.watts = bad
            XCTAssertNil(point.watts)
        }
    }

    func testDwellMeasuresElapsedTimeAndResetsOnACChangeOrGap() {
        var tracker = PowerDirection.Tracker()
        func flow(_ time: Double, ac: Bool = true, dc: Double? = 10) -> PowerFlow {
            tracker.flow(charging: true, onAC: ac, dcIn: dc, systemTotal: 15, now: time)
        }
        for _ in 0..<100 { XCTAssertEqual(flow(50), .gaining) }
        XCTAssertEqual(flow(55), .gaining)
        XCTAssertEqual(flow(59.99), .gaining)
        XCTAssertEqual(flow(60), .losing)
        XCTAssertEqual(flow(61, ac: false), .losing)
        XCTAssertEqual(flow(62), .gaining)
        XCTAssertEqual(flow(67), .gaining)
        XCTAssertEqual(flow(71), .gaining)
        XCTAssertEqual(flow(72), .losing)
        XCTAssertEqual(flow(73, dc: nil), .gaining)
        XCTAssertEqual(flow(80), .gaining)
        XCTAssertEqual(flow(90, dc: 14), .gaining)
        XCTAssertEqual(flow(100), .gaining)
        XCTAssertEqual(flow(110, dc: .nan), .gaining)
        XCTAssertEqual(flow(120), .gaining)
        XCTAssertEqual(flow(119), .gaining)
        XCTAssertEqual(flow(124), .gaining)
        XCTAssertEqual(flow(129), .losing)
    }

    func testLiveNotificationsDoNotAdvanceTimeOrCarryDwellAcrossUnobservedACChanges() {
        let clock = BatterySampler.SourceClock()
        clock.reset()
        var tracker = PowerDirection.Tracker(clock: clock)
        func live() -> PowerFlow {
            tracker.flow(charging: true, onAC: true, dcIn: 10, systemTotal: 20)
        }
        for _ in 0..<100 { XCTAssertEqual(live(), .gaining) }
        let now = ProcessInfo.processInfo.systemUptime
        _ = tracker.flow(charging: true, onAC: true, dcIn: 10, systemTotal: 20, now: now - 11)
        _ = tracker.flow(charging: true, onAC: true, dcIn: 10, systemTotal: 20, now: now - 7)
        _ = tracker.flow(charging: true, onAC: true, dcIn: 10, systemTotal: 20, now: now - 3)
        XCTAssertEqual(live(), .losing)
        clock.reset()
        clock.reset()
        XCTAssertEqual(live(), .gaining)
    }

    func testOnlyVerifiedPerformanceEfficiencyTopologyIsAccepted() {
        func topology(_ first: String? = "Performance", _ second: String? = "Efficiency",
                      levels: Int = 2, p: Int = 4, e: Int = 6, total: Int = 10) -> ClusterTopology? {
            ClusterTopology(levels: levels, first: first, second: second, performance: p, efficiency: e, total: total)
        }
        XCTAssertEqual(topology()?.performance, 4)
        XCTAssertEqual(topology()?.efficiency, 6)
        XCTAssertNil(topology("Super", "Performance", p: 6, e: 12, total: 18))
        XCTAssertNil(topology("Efficiency", "Performance"))
        XCTAssertNil(topology(nil, nil))
        XCTAssertNil(topology(levels: 3))
        XCTAssertNil(topology(total: 9))
        XCTAssertNil(topology(total: 11))
        XCTAssertNil(topology(p: 0, e: 10))
        XCTAssertNil(topology(p: 10, e: 0))
        XCTAssertNil(topology(p: .max, e: .max))
        if ClusterTopology.current == nil {
            XCTAssertFalse(FrequencySampler().available)
        }
    }

    func testFrequencyRequiresExactAlignmentAndValidResidencies() {
        func unexpected(_ index: Int) -> Int64 {
            XCTFail("Unaligned channel must not be read")
            return 1
        }
        for (e, p) in [(-1, 2), (0, 2), (1, 2), (3, 2), (2, 1), (2, 3)] {
            let result = FrequencySampler.reading(e: [1, 2], p: [3, 4], eCount: e, pCount: p,
                                                  eResidency: unexpected, pResidency: unexpected)
            XCTAssertFalse(result.available)
            XCTAssertNil(result.eCluster)
            XCTAssertNil(result.pCluster)
        }
        let valid = FrequencySampler.reading(e: [1, 2], p: [3, 4], eCount: 2, pCount: 2,
                                             eResidency: { [1, 3][$0] }, pResidency: { [2, 0][$0] })
        XCTAssertTrue(valid.available)
        XCTAssertEqual(valid.eCluster, 1.75)
        XCTAssertEqual(valid.pCluster, 3)
        let invalid = FrequencySampler.reading(e: [1, 2], p: [3, 4], eCount: 2, pCount: 2,
                                               eResidency: { _ in 0 }, pResidency: { [-1, 3][$0] })
        XCTAssertFalse(invalid.available)
        for value: Double in [.nan, .infinity, -1, 0, 11] {
            let result = FrequencySampler.reading(e: [value], p: [3], eCount: 1, pCount: 1,
                                                  eResidency: { _ in 1 }, pResidency: { _ in 0 })
            XCTAssertFalse(result.available)
        }
        for raw: [UInt32] in [[], [0, 800_000], [600_000, 600_000], [900_000, 800_000],
                              [600_000, 2_000_000_000], [600_000, 11_000_000]] {
            XCTAssertTrue(FrequencySampler.gigahertz(raw).isEmpty)
        }
    }

    func testTemperatureAndUtilizationBounds() {
        XCTAssertNil(ThermalSampler.plausible(nil))
        for value: Double in [.nan, .infinity, -.infinity, 10, 120, 500] {
            XCTAssertNil(ThermalSampler.plausible(value))
        }
        XCTAssertEqual(ThermalSampler.plausible(93.75), 93.75)
        for value: Double in [.nan, .infinity, -.infinity, -1, 101] {
            XCTAssertEqual(Band.level(for: value, current: .warning), .warning)
        }
    }

    func testPowerDirectionRestartsDwellAfterSamplingGap() {
        var tracker = PowerDirection.Tracker()
        // Short deficit at t=100..102
        XCTAssertEqual(tracker.flow(charging: true, onAC: true, dcIn: 30, systemTotal: 40, now: 100), .gaining)
        XCTAssertEqual(tracker.flow(charging: true, onAC: true, dcIn: 30, systemTotal: 40, now: 102), .gaining)
        // Unobserved 60-second gap (e.g., battery item hidden), then another brief deficit
        XCTAssertEqual(tracker.flow(charging: true, onAC: true, dcIn: 30, systemTotal: 40, now: 162), .gaining)
        XCTAssertEqual(tracker.flow(charging: true, onAC: true, dcIn: 30, systemTotal: 40, now: 165), .gaining)
        // Only a continuous uninterrupted 10s deficit turns .losing
        for t in stride(from: 166.0, through: 171.0, by: 1.0) {
            XCTAssertEqual(tracker.flow(charging: true, onAC: true, dcIn: 30, systemTotal: 40, now: t), .gaining)
        }
        XCTAssertEqual(tracker.flow(charging: true, onAC: true, dcIn: 30, systemTotal: 40, now: 172), .losing)
    }

    func testThermalRetriesOnlyMissingInfoThroughBackoffCap() {
        var now = 0.0
        var enumerations = 0
        var indices = 0
        var queries: [String: Int] = [:]
        var ready = false
        let keys = ["Tg01", "Tp01", "Te01"]
        let smc = SMCReader { input, output, _ in
            let key = String(decoding: input.prefix(4).reversed(), as: UTF8.self)
            switch input[42] {
            case 5 where key == "#KEY":
                enumerations += 1
                output[51] = UInt8(keys.count)
            case 8:
                indices += 1
                output.replaceSubrange(0..<4, with: keys[Int(input[44])].utf8.reversed())
            case 9:
                queries[key, default: 0] += 1
                if key == "Tp01" && !ready {
                    output[40] = 1
                    return 0
                }
                output[28] = 4
                let type = key == "Te01" ? "sp78" : "flt "
                output.replaceSubrange(32..<36, with: type.utf8.reversed())
            case 5:
                XCTAssertTrue(key == "Tg01" || (key == "Tp01" && ready))
                let value: Float = key == "Tg01" ? 51 : 73
                withUnsafeBytes(of: value) { output.replaceSubrange(48..<52, with: $0) }
            default: XCTFail("Unexpected selector")
            }
            return 0
        }
        let sampler = ThermalSampler(smc: smc, now: { now })
        var attempts = 1
        for deadline in [1.0, 3, 7, 15, 31, 63, 123, 183] {
            now = deadline - 0.01
            let before = sampler.sample()
            XCTAssertEqual(before.gpuMax, 51)
            XCTAssertNil(before.cpuMax)
            XCTAssertEqual(queries["Tp01"], attempts)
            now = deadline
            ready = deadline == 183
            let after = sampler.sample()
            attempts += 1
            XCTAssertEqual(queries["Tp01"], attempts)
            XCTAssertEqual(after.gpuMax, 51)
            XCTAssertEqual(after.cpuMax, ready ? 73 : nil)
        }
        now = 500
        XCTAssertEqual(sampler.sample().cpuMax, 73)
        XCTAssertEqual(sampler.sample().gpuMax, 51)
        XCTAssertEqual(queries, ["Tp01": attempts, "Tg01": 1, "Te01": 1])
        XCTAssertEqual(enumerations, 1)
        XCTAssertEqual(indices, keys.count)
    }

    func testWrongDirectTCMzTypeStaysRejectedWhenEnumerationRecovers() {
        var now = 0.0
        var queries = 0
        let smc = SMCReader { input, output, _ in
            let key = String(decoding: input.prefix(4).reversed(), as: UTF8.self)
            switch input[42] {
            case 5 where key == "#KEY":
                output[51] = now >= 3 ? 1 : 0
            case 8:
                output.replaceSubrange(0..<4, with: "TCMz".utf8.reversed())
            case 9:
                XCTAssertEqual(key, "TCMz")
                queries += 1
                output[28] = 4
                output.replaceSubrange(32..<36, with: "ui32".utf8.reversed())
            default: XCTFail("Unexpected read of \(key)")
            }
            return 0
        }
        let sampler = ThermalSampler(smc: smc, now: { now })
        for instant in [0.0, 1, 3, 100] {
            now = instant
            XCTAssertFalse(sampler.sample().available)
            XCTAssertFalse(sampler.available)
        }
        XCTAssertEqual(queries, 1)
    }

    func testThermalDiscoversTCMzWhenKeyEnumerationFailsAndRetriesWithBackoff() {
        var now: Double = 100
        var allowKeyEnum = false
        var keyEnumCalls = 0
        var infoCalls: [String: Int] = [:]
        var tcmzValue: Float? = 62.5
        let indexedKeys = ["Tg0a", "Tp01"]
        let smc = SMCReader { input, output, _ in
            let selector = input[42]
            if selector == 8 { // keyFromIndex
                let idx = Int(input[44])
                guard idx < indexedKeys.count else { return 1 }
                output.replaceSubrange(0..<4, with: indexedKeys[idx].utf8.reversed())
                return 0
            }
            let key = String(decoding: input.prefix(4).reversed(), as: UTF8.self)
            if key == "#KEY" {
                keyEnumCalls += 1
                guard allowKeyEnum else { return 1 }
                var count = UInt32(indexedKeys.count).bigEndian
                withUnsafeBytes(of: &count) { output.replaceSubrange(48..<52, with: $0) }
                return 0
            }
            if selector == 9 {
                infoCalls[key, default: 0] += 1
                if key == "TCMz" && tcmzValue == nil { return 1 }
                output[28] = 4
                output.replaceSubrange(32..<36, with: "flt ".utf8.reversed())
                return 0
            }
            XCTAssertEqual(selector, 5)
            if key == "TCMz", let value = tcmzValue {
                withUnsafeBytes(of: value) { output.replaceSubrange(48..<52, with: $0) }
                return 0
            }
            if key == "Tg0a" {
                var value: Float = 54.0
                withUnsafeBytes(of: &value) { output.replaceSubrange(48..<52, with: $0) }
                return 0
            }
            return 1
        }

        // #KEY fails initially, but TCMz is still discovered independently.
        let thermal = ThermalSampler(smc: smc, now: { now })
        XCTAssertTrue(thermal.available)
        XCTAssertEqual(keyEnumCalls, 1)
        let first = thermal.sample()
        XCTAssertTrue(first.available)
        XCTAssertEqual(first.cpuMax, 62.5)
        XCTAssertNil(first.gpuMax)
        XCTAssertEqual(keyEnumCalls, 1) // still inside 1s backoff

        // Before backoff elapses, no extra enumeration attempt occurs.
        now = 100.5
        _ = thermal.sample()
        XCTAssertEqual(keyEnumCalls, 1)

        // After 1s backoff elapses and #KEY still fails, backoff doubles to 2s.
        now = 101.0
        _ = thermal.sample()
        XCTAssertEqual(keyEnumCalls, 2)
        now = 102.5
        _ = thermal.sample()
        XCTAssertEqual(keyEnumCalls, 2)

        // Once #KEY recovers after backoff, GPU sensors are discovered and enumeration stops.
        allowKeyEnum = true
        now = 103.0
        let recovered = thermal.sample()
        XCTAssertEqual(keyEnumCalls, 3)
        XCTAssertEqual(recovered.cpuMax, 62.5)
        XCTAssertEqual(recovered.gpuMax, 54.0)

        now = 200.0
        _ = thermal.sample()
        XCTAssertEqual(keyEnumCalls, 3)

        XCTAssertEqual(infoCalls, ["TCMz": 1, "Tg0a": 1, "Tp01": 1])

        // Also verify recovery when both #KEY and TCMz fail initially.
        allowKeyEnum = false
        tcmzValue = nil
        now = 300
        let initiallyUnavailable = ThermalSampler(smc: smc, now: { now })
        XCTAssertFalse(initiallyUnavailable.available)
        XCTAssertFalse(initiallyUnavailable.sample().available)
        tcmzValue = 58.0
        now = 301.0
        let later = initiallyUnavailable.sample()
        XCTAssertTrue(later.available)
        XCTAssertEqual(later.cpuMax, 58.0)
        XCTAssertEqual(infoCalls["TCMz"], 3)
    }
}
