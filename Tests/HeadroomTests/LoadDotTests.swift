import XCTest
@testable import Headroom

final class LoadDotTests: XCTestCase {
    // Die Anker stehen hier bewusst noch einmal hart: ändert jemand die Farben in
    // `PressureLevel.nsColor` (HeadroomApp.swift), muss dieser Test es bemerken.
    private let darkAnchors: [(Double, LoadColor.RGB)] = [
        (0, .init(r: 0.36, g: 0.94, b: 0.74)),
        (0.6, .init(r: 0.99, g: 0.80, b: 0.36)),
        (1, .init(r: 1.00, g: 0.45, b: 0.48))
    ]
    private let lightAnchors: [(Double, LoadColor.RGB)] = [
        (0, .init(r: 0.05, g: 0.58, b: 0.40)),
        (0.6, .init(r: 0.80, g: 0.50, b: 0.00)),
        (1, .init(r: 0.84, g: 0.16, b: 0.20))
    ]

    private func assertEqual(_ a: LoadColor.RGB, _ b: LoadColor.RGB, accuracy: Double = 1e-6,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.r, b.r, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.g, b.g, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.b, b.b, accuracy: accuracy, file: file, line: line)
    }

    func testAnchorsAreExact() {
        for (load, rgb) in darkAnchors {
            assertEqual(LoadColor.rgb(for: load, dark: true), rgb)
        }
        for (load, rgb) in lightAnchors {
            assertEqual(LoadColor.rgb(for: load, dark: false), rgb)
        }
    }

    func testHueFallsMonotonically() {
        for dark in [true, false] {
            var previous = Double.infinity
            for s in 0..<LoadStep.count {
                let lab = LoadColor.oklab(LoadColor.rgb(for: LoadStep.load(of: s), dark: dark))
                let hue = atan2(lab.b, lab.a) * 180 / .pi
                XCTAssertLessThanOrEqual(hue, previous + 1e-9, "Stufe \(s), dark: \(dark)")
                previous = hue
            }
        }
    }

    func testThirtyTwoDistinctSteps() {
        XCTAssertEqual(LoadStep.step(for: 0), 0)
        XCTAssertEqual(LoadStep.step(for: 1), 31)
        XCTAssertEqual(LoadStep.step(for: 0.5), 16)
        XCTAssertEqual(LoadStep.step(for: -1), 0)
        XCTAssertEqual(LoadStep.step(for: 2), 31)
        XCTAssertEqual(LoadStep.step(for: .nan), 0)
        for dark in [true, false] {
            let colors = (0..<LoadStep.count).map { LoadColor.rgb(for: LoadStep.load(of: $0), dark: dark) }
            for i in 0..<colors.count {
                for j in (i + 1)..<colors.count {
                    XCTAssertNotEqual(colors[i], colors[j], "Stufen \(i) und \(j), dark: \(dark)")
                }
            }
        }
    }

    func testOutOfRangeLoadIsClamped() {
        for dark in [true, false] {
            let anchors = dark ? darkAnchors : lightAnchors
            assertEqual(LoadColor.rgb(for: -0.5, dark: dark), anchors[0].1)
            assertEqual(LoadColor.rgb(for: 7, dark: dark), anchors[2].1)
            assertEqual(LoadColor.rgb(for: .infinity, dark: dark), anchors[0].1)
        }
    }

    func testComputeWeightsCPUAndGPU() {
        XCTAssertEqual(Load.compute(cpu: 1.0, gpu: 0.5), 0.875)
        XCTAssertEqual(Load.compute(cpu: 0.5, gpu: 1.0), 0.625)
    }

    func testComputeUsesTheOnlyAvailableValue() {
        XCTAssertEqual(Load.compute(cpu: 0.4, gpu: nil), 0.4)
        XCTAssertEqual(Load.compute(cpu: nil, gpu: 0.7), 0.7)
        XCTAssertNil(Load.compute(cpu: nil, gpu: nil))
    }

    func testLoadInputsAreValidated() {
        XCTAssertNil(Load.gpu(percent: 80, available: false))
        XCTAssertNil(Load.cpu(percent: .nan))
        XCTAssertEqual(Load.cpu(percent: 150), 1)
    }

    func testMemoryTurnsRedOnlyUnderPressure() {
        XCTAssertEqual(Load.ram(usedFraction: 1, pressure: .normal), 0.8, accuracy: 1e-12)
        XCTAssertEqual(Load.ram(usedFraction: 0.5, pressure: .warning), 0.85, accuracy: 1e-12)
        XCTAssertEqual(Load.ram(usedFraction: 0.9, pressure: .warning), 0.85, accuracy: 1e-12)
        XCTAssertEqual(Load.ram(usedFraction: 0.2, pressure: .critical), 1.0, accuracy: 1e-12)
        XCTAssertEqual(Load.ram(usedFraction: nil, pressure: .normal), 0, accuracy: 1e-12)
    }

    func testConstantLoadDoesNotFlicker() {
        var tracker = LoadStepTracker()
        XCTAssertEqual(tracker.update(10.0 / 31), 10)
        for tick in 0..<60 {
            let load = (tick % 2 == 0 ? 10.4 : 10.6) / 31
            XCTAssertEqual(tracker.update(load), 10, "Tick \(tick)")
            XCTAssertEqual(tracker.shown, 10, "Tick \(tick)")
        }
    }

    func testSteadyNewStepWinsAfterThreeTicks() {
        var tracker = LoadStepTracker()
        XCTAssertEqual(tracker.update(10.0 / 31), 10)
        XCTAssertEqual(tracker.update(11.0 / 31), 10)
        XCTAssertEqual(tracker.update(11.0 / 31), 10)
        XCTAssertEqual(tracker.update(11.0 / 31), 11)
    }

    func testBigJumpSwitchesInSecondTick() {
        var tracker = LoadStepTracker()
        XCTAssertEqual(tracker.update(0), 0)
        XCTAssertEqual(tracker.update(0.5), 0)
        XCTAssertEqual(tracker.update(0.5), 16)
    }

    func testIdleNoiseAboveOneAndAHalfStepsDoesNotFlicker() {
        var tracker = LoadStepTracker()
        let first = tracker.update(0.06)
        for tick in 0..<60 {
            XCTAssertEqual(tracker.update(tick % 2 == 0 ? 0.12 : 0.06), first, "Tick \(tick)")
        }
    }

    func testRisingRampFollowsWithAtMostOneTickLag() {
        var tracker = LoadStepTracker()
        _ = tracker.update(0.1)
        var load = 0.1
        for tick in 0..<10 {
            load += 0.05
            let shown = tracker.update(load)!
            let ideal = LoadStep.step(for: load)
            let previous = LoadStep.step(for: load - 0.05)
            XCTAssertTrue(shown == ideal || shown == previous, "Tick \(tick): \(shown) vs \(previous)/\(ideal)")
        }
    }

    func testMissingLoadIsGrey() {
        var tracker = LoadStepTracker()
        XCTAssertEqual(tracker.update(0.8), LoadStep.step(for: 0.8))
        XCTAssertNil(tracker.update(nil))
        XCTAssertNil(tracker.shown)
        XCTAssertEqual(tracker.update(0.3), LoadStep.step(for: 0.3))
    }

    func testTwoDotCells() {
        let twoCells = DotLayout.cells(style: .two, order: [.gpu, .ram], visible: [.ram])
        XCTAssertEqual(twoCells, [[.ram], [.cpu, .gpu]])
        XCTAssertEqual(DotLayout.cells(style: .two, order: [], visible: []), [[.ram], [.cpu, .gpu]])
        XCTAssertEqual(
            DotLayout.cells(style: .three, order: [.gpu, .ram, .cpu, .energy], visible: [.ram, .gpu]),
            [[.gpu], [.ram]]
        )
        XCTAssertEqual(DotLayout.cellIndex(of: .gpu, in: twoCells), 1)
    }

    func testComputeCellOpensTheBusierView() {
        let cell: [Metric] = [.cpu, .gpu]
        XCTAssertEqual(DotLayout.metric(forCell: cell, current: .ram, panelOpen: true, cpu: 0.3, gpu: 0.9), .gpu)
        XCTAssertEqual(DotLayout.metric(forCell: cell, current: .ram, panelOpen: true, cpu: 0.9, gpu: 0.3), .cpu)
        XCTAssertEqual(DotLayout.metric(forCell: cell, current: .ram, panelOpen: true, cpu: 0.3, gpu: nil), .cpu)
        XCTAssertEqual(DotLayout.metric(forCell: cell, current: .cpu, panelOpen: true, cpu: 0.1, gpu: 0.9), .cpu)
        XCTAssertEqual(DotLayout.metric(forCell: cell, current: .cpu, panelOpen: false, cpu: 0.1, gpu: 0.9), .gpu)
    }

    func testTooltip() {
        XCTAssertEqual(
            DotTooltip.text(cpuPercent: 50, gpuPercent: 100, memoryPercent: 62.4, pressure: .normal),
            "Air\nCPU 50 % · GPU 100 % · Memory 62 % (normal)"
        )
        XCTAssertTrue(
            DotTooltip.text(cpuPercent: 50, gpuPercent: nil, memoryPercent: 62.4, pressure: .warning)
                .contains("GPU —")
        )
    }

    func testTemperatureMigrationRunsOnce() {
        let suite = "headroom.tests.\(UUID().uuidString)"
        let isolated = UserDefaults(suiteName: suite)!
        defer { isolated.removePersistentDomain(forName: suite) }

        isolated.set(true, forKey: "showTemperature")
        MenuBarDefaults.migrate(isolated)
        XCTAssertFalse(isolated.bool(forKey: "showTemperature"))

        isolated.set(true, forKey: "showTemperature")
        MenuBarDefaults.migrate(isolated)
        XCTAssertTrue(isolated.bool(forKey: "showTemperature"))
    }
}
