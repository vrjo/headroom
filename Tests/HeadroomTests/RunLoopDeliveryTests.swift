import AppKit
import XCTest
@testable import Headroom

final class RunLoopDeliveryTests: XCTestCase {
    // Advance the actual main loop with already-due timers and signalled
    // sources. No sleeps, hardware changes or full polling intervals needed.
    @MainActor
    private func drain(_ mode: RunLoop.Mode) {
        CFRunLoopRunInMode(CFRunLoopMode(mode.rawValue as CFString), 0.01, false)
    }

    @MainActor
    func testTrackingDeliversOneTickAndScanWithoutCatchUpOrHiddenBatteryPolling() throws {
        try withIsolatedMonitor { model, scanner in
            let pressure = try XCTUnwrap(model.pressureTimer)
            let background = try XCTUnwrap(model.processTimer)
            XCTAssertEqual(pressure.timeInterval, 1)
            XCTAssertEqual(pressure.tolerance, 0.2, accuracy: 0.001)
            XCTAssertEqual(background.timeInterval, 30)
            let saved = pressure.fireDate
            defer { pressure.fireDate = saved }
            var ticks: [RunLoop.Mode?] = []
            var scans: [RunLoop.Mode?] = []
            var batteryUpdates = 0
            let samples = model.$sample.dropFirst().sink { _ in ticks.append(RunLoop.main.currentMode) }
            let battery = model.$battery.dropFirst().sink { _ in batteryUpdates += 1 }
            defer {
                samples.cancel()
                battery.cancel()
            }
            scanner.readRecords = {
                scans.append(RunLoop.main.currentMode)
                return []
            }
            model.metric = .battery
            pressure.fireDate = Date(timeIntervalSinceNow: -0.5)
            background.fireDate = Date(timeIntervalSinceNow: -120)
            drain(.eventTracking)
            XCTAssertEqual(ticks, [.eventTracking])
            XCTAssertEqual(scans, [.eventTracking])
            XCTAssertEqual(batteryUpdates, 0)

            model.popoverOpened()
            XCTAssertFalse(background.isValid)
            let foreground = try XCTUnwrap(model.processTimer)
            XCTAssertEqual(foreground.timeInterval, 3)
            model.popoverOpened()
            model.popoverClosed()
            XCTAssertTrue(model.processTimer === foreground)
            XCTAssertTrue(pressure === model.pressureTimer)
            scans.removeAll()
            pressure.fireDate = Date(timeIntervalSinceNow: -0.5)
            foreground.fireDate = Date(timeIntervalSinceNow: -12)
            drain(.eventTracking)
            XCTAssertEqual(scans, [.eventTracking])
            XCTAssertEqual(ticks, [.eventTracking, .eventTracking])
            XCTAssertEqual(batteryUpdates, 1)
            drain(.default)
            XCTAssertEqual(scans.count, 1)
            XCTAssertEqual(ticks.count, 2)

            model.page = .settings
            XCTAssertFalse(foreground.isValid)
            let hidden = try XCTUnwrap(model.processTimer)
            XCTAssertEqual(hidden.timeInterval, 30)
            model.page = .explanation
            XCTAssertTrue(model.processTimer === hidden)
            model.page = .main
            let reopened = try XCTUnwrap(model.processTimer)
            XCTAssertFalse(hidden.isValid)
            XCTAssertEqual(reopened.timeInterval, 3)
            XCTAssertEqual(scans.count, 2)
            model.popoverClosed()
            XCTAssertFalse(reopened.isValid)
            XCTAssertEqual(model.processTimer?.timeInterval, 30)
            XCTAssertTrue(model.pressureTimer === pressure)
            foreground.fire()
            reopened.fire()
            pressure.fireDate = Date(timeIntervalSinceNow: -0.5)
            drain(.eventTracking)
            drain(.default)
            XCTAssertEqual(ticks.count, 3)
            XCTAssertEqual(batteryUpdates, 1)
            XCTAssertEqual(scans.count, 2)
        }
    }

    @MainActor
    func testThermalTickDuringTrackingWithoutCatchUp() throws {
        try withIsolatedMonitor { model, _ in
            model.metric = .thermal
            model.popoverOpened()
            defer { model.popoverClosed() }
            let timer = try XCTUnwrap(model.thermalTimer)
            XCTAssertEqual(timer.timeInterval, Tuning.thermalTraceInterval)

            // Subscribe after the immediate opening sample.
            var deliveries: [RunLoop.Mode?] = []
            let subscription = model.$thermalReading.dropFirst().sink { _ in
                deliveries.append(RunLoop.main.currentMode)
            }
            defer { subscription.cancel() }
            timer.fireDate = Date(timeIntervalSinceNow: -4 * timer.timeInterval)
            drain(.eventTracking)
            XCTAssertEqual(deliveries, [.eventTracking])
            drain(.default)
            XCTAssertEqual(deliveries.count, 1)
        }
    }

    @MainActor
    func testBatterySourceRestartStopAndTrackingDelivery() throws {
        _ = NSApplication.shared
        var sources: [CFRunLoopSource] = []
        var reading = BatterySampler.Reading(available: true)
        var reads = 0
        let sampler = BatterySampler(readBattery: {
            reads += 1
            return reading
        }) { callback, info in
            var context = CFRunLoopSourceContext()
            context.info = info
            context.perform = callback
            let source = CFRunLoopSourceCreate(nil, 0, &context)!
            sources.append(source)
            return source
        }
        var deliveries: [RunLoop.Mode?] = []
        sampler.start { XCTFail("Replaced callback fired") }
        let first = try XCTUnwrap(sources.last)
        let generation = try XCTUnwrap(BatterySampler.sourceClock.sample()?.generation)
        CFRunLoopSourceSignal(first)
        sampler.start { [weak sampler] in
            XCTAssertEqual(sampler?.reading.onAC, true)
            deliveries.append(RunLoop.main.currentMode)
        }
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(BatterySampler.sourceClock.sample()?.generation, generation)
        let second = try XCTUnwrap(sources.last)
        XCTAssertFalse(CFRunLoopSourceIsValid(first))
        XCTAssertFalse(CFRunLoopContainsSource(CFRunLoopGetMain(), first, .commonModes))
        XCTAssertTrue(CFRunLoopContainsSource(CFRunLoopGetMain(), second, .commonModes))
        reading.onAC = true
        CFRunLoopSourceSignal(second)
        drain(.eventTracking)
        XCTAssertEqual(deliveries, [.eventTracking])
        drain(.default)
        XCTAssertEqual(deliveries.count, 1)
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(BatterySampler.sourceClock.sample()?.generation, generation + 1)

        CFRunLoopSourceSignal(second)
        sampler.stop()
        sampler.stop()
        XCTAssertFalse(CFRunLoopSourceIsValid(second))
        drain(.eventTracking)
        XCTAssertEqual(deliveries.count, 1)
        XCTAssertEqual(reads, 2)
        sampler.start { deliveries.append(RunLoop.main.currentMode) }
        CFRunLoopSourceSignal(try XCTUnwrap(sources.last))
        drain(.default)
        XCTAssertEqual(deliveries, [.eventTracking, .default])
        sampler.stop()
    }
}
