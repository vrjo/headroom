import XCTest
@testable import Headroom

/// Fake the driver, so fixtures exercise the production selectors, offsets,
/// response checks, type discovery and decoders together.
final class FanDriver {
    var values: [String: (String, [UInt8])] = [:]
    var attributes: [String: UInt8] = [:]
    var failedReads: Set<String> = []
    var requests: [String] = []
    var length = 80
    var status: Int32 = 0
    var result: UInt8 = 0
    var opens = 0

    init(count: UInt8? = 2) {
        if let count { values["FNum"] = ("ui8 ", [count]) }
        float("F0Ac", 0)
        float("F1Ac", 0)
    }

    func float(_ key: String, _ rpm: Float) {
        values[key] = ("flt ", withUnsafeBytes(of: rpm) { Array($0) })
    }

    func open() -> SMCReader {
        opens += 1
        return SMCReader { [self] input, output, size in
            let key = String(decoding: input.prefix(4).reversed(), as: UTF8.self)
            XCTAssertTrue(["FNum", "F0Ac", "F1Ac", "F0Mn", "F1Mn", "F0Mx", "F1Mx", "F0md", "F1md"].contains(key))
            let selector = input[42]
            XCTAssertTrue([5, 9].contains(selector))
            requests.append("\(selector) \(key)")
            guard let (type, bytes) = values[key] else { return 1 }
            if selector == 9 {
                output[28] = UInt8(bytes.count)
                output.replaceSubrange(32..<36, with: type.utf8.reversed())
                output[36] = attributes[key] ?? 0
                return 0
            }
            if failedReads.contains(key) { return 1 }
            XCTAssertEqual(Int(input[28]), bytes.count)
            output.replaceSubrange(48..<(48 + bytes.count), with: bytes)
            output[40] = result
            size = length
            return status
        }
    }

    func sampler() -> FanTachometers { FanTachometers(makeReader: open) }
}

final class FanMonitorTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1700000000)

    func testOneFailedChannelNeverHidesItsSiblingOrImpliesOff() {
        for failed in ["F0Ac", "F1Ac"] {
            let driver = FanDriver()
            let good = failed == "F0Ac" ? "F1Ac" : "F0Ac"
            let sampler = driver.sampler()
            driver.failedReads = [failed]
            let stopped = sampler.sample()
            XCTAssertTrue(stopped.isPartial)
            XCTAssertEqual(stopped.readout, .unavailable)
            driver.float(good, 3120)
            for _ in 0..<4 {
                let reading = sampler.sample()
                XCTAssertEqual(reading.first, failed == "F0Ac" ? nil : 3120)
                XCTAssertEqual(reading.second, failed == "F1Ac" ? nil : 3120)
                XCTAssertEqual(reading.readout, .running(rpm: 3120, partial: true))
                XCTAssertTrue(reading.isPartial)
            }
            XCTAssertEqual(driver.opens, 1)
            XCTAssertEqual(driver.requests.filter { $0 == "9 " + good }.count, 1)
            XCTAssertEqual(driver.requests.filter { $0 == "9 " + failed }.count, 2)
            driver.failedReads.removeAll()
            driver.float(failed, 4200)
            let recovered = sampler.sample()
            XCTAssertFalse(recovered.isPartial)
            XCTAssertEqual(recovered.readout, .running(rpm: 4200, partial: false))
        }
    }

    func testInvalidTachometerDoesNotCorruptFixedPointSibling() {
        let driver = FanDriver()
        driver.values["F0Ac"] = ("fpe2", [0x30, 0x3e])
        let sampler = driver.sampler()
        for invalid: Float in [.nan, -.infinity, .infinity, -1, 20001] {
            driver.float("F1Ac", invalid)
            let reading = sampler.sample()
            XCTAssertEqual(reading.first, 3088)
            XCTAssertNil(reading.second)
            XCTAssertEqual(reading.readout, .running(rpm: 3088, partial: true))
        }
        XCTAssertEqual(driver.opens, 1)
    }

    func testPhysicalCountsAndUnknownCount() {
        let none = FanDriver(count: 0)
        XCTAssertNil(none.sampler().sample().readout)
        XCTAssertEqual(none.requests, ["9 FNum", "5 FNum"])
        let one = FanDriver(count: 1)
        let single = one.sampler().sample()
        XCTAssertEqual(single.expectedFanCount, 1)
        XCTAssertNil(single.second)
        XCTAssertEqual(single.readout, .off)
        XCTAssertFalse(one.requests.contains { $0.contains("F1Ac") })

        for count: UInt8? in [2, 3, nil] {
            let driver = FanDriver(count: count)
            let sampler = driver.sampler()
            let stopped = sampler.sample(at: start)
            XCTAssertEqual(stopped.expectedFanCount, count.map(Int.init))
            XCTAssertEqual(stopped.readout, count == 2 ? .off : .unavailable)
            driver.float("F1Ac", 4100)
            XCTAssertEqual(sampler.sample(at: start).readout, .running(rpm: 4100, partial: count != 2))
        }
    }

    func testMissingMetadataReconnectsOnlyWhenDiscoveryIsDue() {
        let driver = FanDriver()
        driver.values.removeAll()
        let sampler = driver.sampler()
        XCTAssertEqual(sampler.sample(at: start).readout, .unavailable)
        driver.requests.removeAll()
        driver.values["FNum"] = ("ui8 ", [1])
        driver.float("F0Ac", 2500)
        XCTAssertEqual(sampler.sample(at: start.addingTimeInterval(1)).readout, .unavailable)
        XCTAssertTrue(driver.requests.isEmpty)
        XCTAssertEqual(driver.opens, 1)
        XCTAssertEqual(sampler.sample(at: start.addingTimeInterval(2)).readout, .running(rpm: 2500, partial: false))
        XCTAssertEqual(driver.opens, 2)
    }

    func testMissingFirstStaysMissingAndDiscoveryRetriesWithBackoff() {
        let driver = FanDriver()
        driver.values["F0Ac"] = nil
        driver.values["F1Ac"] = ("fpe2", [0x30, 0x3e]) // 3087.5 rpm
        let sampler = driver.sampler()
        let first = sampler.sample(at: start)
        XCTAssertNil(first.first)
        XCTAssertEqual(first.second, 3088)
        XCTAssertEqual(first.readout, .running(rpm: 3088, partial: true))
        driver.requests.removeAll()
        _ = sampler.sample(at: start.addingTimeInterval(1))
        XCTAssertEqual(driver.requests, ["5 F1Ac"])
        for t in [2, 6, 14, 30, 62, 122] {
            driver.requests.removeAll()
            _ = sampler.sample(at: start.addingTimeInterval(Double(t)))
            XCTAssertEqual(driver.requests, ["9 F0Ac", "5 F1Ac"])
        }
        driver.float("F0Ac", 1220)
        XCTAssertEqual(sampler.sample(at: start.addingTimeInterval(182)).first, 1220)
        driver.requests.removeAll()
        _ = sampler.sample(at: start.addingTimeInterval(184))
        XCTAssertEqual(driver.requests, ["5 F0Ac", "5 F1Ac"])
    }

    func testInvalidMetadataAndDriverFailuresNeverProduceZero() {
        for (type, size) in [("ui8 ", 2), ("ui16", 1)] {
            let driver = FanDriver()
            driver.values["FNum"] = (type, Array(repeating: 0, count: size))
            XCTAssertNil(driver.sampler().sample().expectedFanCount)
        }
        for (type, size) in [("flt ", 2), ("fpe2", 4), ("ui16", 2), ("sp78", 2)] {
            let driver = FanDriver()
            driver.values["F0Ac"] = (type, Array(repeating: 0, count: size))
            XCTAssertNil(driver.sampler().sample().first)
            XCTAssertNil(driver.open().fpe2("F0Ac"))
            XCTAssertFalse(driver.requests.contains("5 F0Ac"))
        }
        let driver = FanDriver()
        let sampler = driver.sampler()
        XCTAssertEqual(sampler.sample().readout, .off)
        driver.length = 79
        XCTAssertNil(sampler.sample().peak)
        driver.length = 80
        driver.result = 1
        XCTAssertNil(sampler.sample().peak)
        driver.result = 0
        driver.status = 1
        XCTAssertNil(sampler.sample().peak)
        driver.status = 0
        XCTAssertEqual(sampler.sample().readout, .off)
        XCTAssertEqual(driver.opens, 2)
    }

    func testRawZeroAndSubMinimumSpeeds() {
        let driver = FanDriver(count: 1)
        let sampler = driver.sampler()
        for (raw, rpm): (Float, Int) in [(0, 0), (0.4, 1), (1220, 1220), (2317, 2317),
                                         (3000, 3000), (7826, 7826), (20000, 20000)] {
            driver.float("F0Ac", raw)
            let reading = sampler.sample()
            XCTAssertEqual(reading.first, rpm)
            XCTAssertEqual(reading.readout, rpm == 0 ? .off : .running(rpm: rpm, partial: false))
        }
        for raw: Float in [.nan, .infinity, -.infinity, -0.1, 20000.5] {
            driver.float("F0Ac", raw)
            XCTAssertNil(sampler.sample().first)
        }
        driver.values["F0Ac"] = ("fpe2", [0, 1])
        XCTAssertEqual(driver.sampler().sample().first, 1)
    }

    func testReadoutMatrix() {
        let matrix: [(Int?, Int?, FanReadout, String, String)] = [
            (0, 0, .off, "Off", "Fans off"),
            (0, 3200, .running(rpm: 3200, partial: false), "3200", "Fastest fan · 3200 rpm"),
            (3200, 0, .running(rpm: 3200, partial: false), "3200", "Fastest fan · 3200 rpm"),
            (2200, 4100, .running(rpm: 4100, partial: false), "4100", "Fastest fan · 4100 rpm"),
            (nil, 0, .unavailable, "—", "Fan speed unavailable"),
            (nil, 4100, .running(rpm: 4100, partial: true), "4100", "Highest available fan speed · 4100 rpm · Partial readings"),
            (0, nil, .unavailable, "—", "Fan speed unavailable"),
            (nil, nil, .unavailable, "—", "Fan speed unavailable")
        ]
        for (a, b, expected, text, label) in matrix {
            let reading = FanReading(time: start, first: a, second: b, expectedFanCount: 2)
            XCTAssertEqual(reading.readout, expected)
            XCTAssertEqual(reading.readout?.text, text)
            XCTAssertEqual(reading.readout?.accessibilityLabel, label)
            for rpm in [a, b] {
                XCTAssertEqual(FanReading.label(rpm), rpm == 0 ? "Off" : rpm.map(String.init) ?? "—")
            }
        }
    }

    private func sample(_ time: Date) -> MemorySample {
        var point = MemorySample(time: time, total: 1024, appMemory: 17, wired: 10, compressed: 3,
                                 cachedFiles: 1, free: 500, fileBacked: 200, swapTotal: 0, swapUsed: 0,
                                 swapRate: 0, level: .normal)
        point.cpuPercent = 72
        point.gpuPercent = 38
        point.watts = 24
        return point
    }

    func testLegacyAndDamagedHistoryRetainIndependentChannels() throws {
        let pairs: [(Int?, Int?)] = [(nil, nil), (0, 0), (nil, 3000), (1220, nil), (2317, 7826)]
        let history = pairs.enumerated().map { index, pair in
            var point = sample(start.addingTimeInterval(Double(index * 4)))
            point.fan1RPM = pair.0
            point.fan2RPM = pair.1
            if index == 1 { point.fanBreakBefore = true }
            return point
        }
        let data = try JSONEncoder().encode(history)
        let restored = try JSONDecoder().decode([MemorySample].self, from: data)
        XCTAssertEqual(restored.map(\.fanReading), history.map(\.fanReading))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertNil(json[0]["fan1RPM"])
        XCTAssertNil(json[0]["fan2RPM"])
        json[1]["fan2RPM"] = -1
        json[2]["fan1RPM"] = 20001
        json[3]["fan2RPM"] = 0.4
        json[4]["fan1RPM"] = "broken"
        let damaged = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode([MemorySample].self, from: damaged)
        XCTAssertEqual(decoded.map(\.fan1RPM), [nil, 0, nil, 1220, nil])
        XCTAssertEqual(decoded.map(\.fan2RPM), [nil, nil, 3000, nil, 7826])
        for point in decoded {
            XCTAssertEqual(point.appMemory, 17)
            XCTAssertEqual(point.cpuPercent, 72)
            XCTAssertEqual(point.gpuPercent, 38)
            XCTAssertEqual(point.watts, 24)
        }
    }

    @MainActor
    func testHiddenMenuAndClosedPopoverAcrossEveryHistorySpan() {
        XCTAssertEqual(HistorySpan.allCases.map(\.pointInterval), [2, 4, 8, 16, 32])
        for span in HistorySpan.allCases {
            let driver = FanDriver()
            let sampler = driver.sampler()
            var history: [MemorySample] = []
            var live: FanReading?
            let interval = span.pointInterval
            XCTAssertGreaterThan(FanTrace.gap(for: interval), interval)
            for second in 0...Int(span.seconds + 2 * interval) {
                let time = start.addingTimeInterval(Double(second))
                let due = span.due(at: time, after: history.last?.time)
                guard let reading = sampler.refresh(at: time, current: live, historyDue: due, live: false) else {
                    XCTAssertFalse(due)
                    continue
                }
                XCTAssertTrue(due)
                live = reading
                var point = sample(time)
                point.fan1RPM = reading.first
                point.fan2RPM = reading.second
                history.append(point)
                span.trim(&history, at: time)
            }
            XCTAssertEqual(driver.requests.filter { $0 == "5 F0Ac" }.count, 453)
            XCTAssertEqual(driver.requests.filter { $0 == "5 F1Ac" }.count, 453)
            XCTAssertEqual(history.count, 450)
            XCTAssertEqual(history.first?.time, start.addingTimeInterval(3 * interval))
            let now = history.last!.time
            let retained = history.map(\.fanReading)
            for visible in [true, false, true, false] {
                XCTAssertNil(sampler.refresh(at: now, current: live, historyDue: false, live: visible))
            }
            XCTAssertEqual(retained, history.map(\.fanReading))
            HistorySpan.min15.trim(&history, at: now)
            XCTAssertTrue(history.allSatisfy { now.timeIntervalSince($0.time) <= 900 })
            let count = history.count
            HistorySpan.min240.trim(&history, at: now)
            XCTAssertEqual(history.count, count)
            span.trim(&history, at: now.addingTimeInterval(-interval))
            XCTAssertLessThan(history.last!.time, now)
            span.trim(&history, at: now.addingTimeInterval(span.seconds + 1))
            XCTAssertTrue(history.isEmpty)
        }
    }

    func testCoalescedLiveAndHistoryReadsAfterWakeAndClockChanges() throws {
        let driver = FanDriver()
        let sampler = driver.sampler()
        var live = try XCTUnwrap(sampler.refresh(at: start, current: nil, historyDue: false, live: false))
        driver.requests.removeAll()
        let later = start.addingTimeInterval(4)
        XCTAssertNil(sampler.refresh(at: later, current: live, historyDue: false, live: false))
        live = try XCTUnwrap(sampler.refresh(at: later, current: live, historyDue: false, live: true))
        XCTAssertNil(sampler.refresh(at: later, current: live, historyDue: false, live: true))
        XCTAssertEqual(driver.requests, ["5 F0Ac", "5 F1Ac"])
        driver.requests.removeAll()
        driver.float("F0Ac", 1800)
        live = try XCTUnwrap(sampler.refresh(at: later.addingTimeInterval(2), current: live, historyDue: true, live: true))
        XCTAssertEqual(live.first, 1800)
        XCTAssertEqual(driver.requests, ["5 F0Ac", "5 F1Ac"])
        driver.float("F0Ac", 0)
        XCTAssertEqual(sampler.refresh(at: start, current: live, historyDue: false, live: false)?.first, 0)
        sampler.reset()
        driver.values["FNum"] = ("ui8 ", [1])
        XCTAssertEqual(sampler.refresh(at: later, current: nil, historyDue: false, live: false)?.expectedFanCount, 1)
    }
}
