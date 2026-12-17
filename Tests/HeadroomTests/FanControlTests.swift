import XCTest
import ControlShared
@testable import Headroom

extension SimulatedFanService {
    static func settling(_ rpm: Int) -> FanStatusV2 {
        var result = snapshot(rpm)
        result.manualRPM = nil
        result.settlingRPM = rpm
        return result
    }
}

@MainActor
final class FanControlTests: XCTestCase {
    func testFanSpeedSliderPosition() {
        let bounds = 1234...7826
        for (x, expected) in [(-1, 1234), (0, 1234), (100, 4530), (200, 7826), (210, 7826)] {
            XCTAssertEqual(FanSpeedSlider.value(at: CGFloat(x), width: 200, in: bounds), expected)
        }
        XCTAssertEqual(FanSpeedSlider.value(at: 1, width: 0, in: bounds), 1234)
    }

    func testSliderPreviewAndSingleRelease() {
        let bounds = 1234...7826
        var slider = FanSlider()
        slider.drag(1234, in: bounds)
        XCTAssertEqual(slider.preview, 1234)
        slider.drag(4999.8, in: bounds)
        XCTAssertEqual(slider.preview, 5000)
        slider.drag(7826, in: bounds)
        XCTAssertEqual(slider.release(), 7826)
        XCTAssertNil(slider.release())
        slider.drag(1234, in: bounds)
        XCTAssertEqual(slider.release(), 1234)
        XCTAssertEqual(FanSlider.preset(in: bounds), 5000)
        XCTAssertEqual(FanSlider.preset(in: 2000...4201), 4201)
        XCTAssertEqual(FanSlider.preset(in: 5210...6000), 5210)
    }

    func testFailedStatusAllowsConfigurationUnlessPendingOrManual() async {
        let service = SimulatedFanService()
        let fans = FanController(service: service)
        service.timeout = true
        await fans.tick()?.value
        XCTAssertEqual(service.calls, [.status])
        XCTAssertFalse(service.pending)
        XCTAssertNil(fans.status)
        XCTAssertEqual(fans.indicator, "Recovery")
        XCTAssertTrue(fans.canConfigure)

        service.pending = true
        XCTAssertFalse(fans.canConfigure)

        service.pending = false
        service.timeout = false
        await fans.tick()?.value
        await fans.manual(5000)?.value
        XCTAssertEqual(fans.status?.confirmedManual, 5000)
        XCTAssertFalse(fans.canConfigure)
    }

    func testManualUpdateBoundsAndAuto() async {
        let service = SimulatedFanService()
        let fans = FanController(service: service)
        XCTAssertNil(fans.manual(5000))
        await fans.tick()?.value
        XCTAssertNil(fans.manual(1233))
        await fans.manual(1234)?.value
        XCTAssertEqual(fans.indicator, "Manual")
        XCTAssertNil(fans.manual(1234))
        XCTAssertNil(fans.manual(7827))
        await fans.manual(7826)?.value
        XCTAssertEqual(fans.status?.confirmedManual, 7826)
        await fans.releaseToAuto()?.value
        XCTAssertNil(fans.indicator)
        XCTAssertEqual(service.calls, [.status, .begin(1234), .update(7826), .releaseToAuto])
    }

    func testPendingRPMWhileAwaitingBeginAndRejectedUpdate() async throws {
        let service = SimulatedFanService()
        let fans = FanController(service: service)
        await fans.tick()?.value
        service.hold = .begin(4100)
        let begin = fans.manual(4100)
        for _ in 0..<100 where service.delayed == nil { await Task.yield() }
        XCTAssertEqual(fans.pendingRPM, 4100)
        XCTAssertNil(fans.status?.confirmedManual)
        try XCTUnwrap(service.delayed).resume(returning: SimulatedFanService.snapshot(4100))
        await begin?.value
        XCTAssertNil(fans.pendingRPM)
        service.delayed = nil
        service.hold = .update(6100)
        let update = fans.manual(6100)
        for _ in 0..<100 where service.delayed == nil { await Task.yield() }
        XCTAssertEqual(fans.pendingRPM, 6100)
        XCTAssertEqual(fans.status?.confirmedManual, 4100)
        var rejection = SimulatedFanService.snapshot()
        rejection.accepted = false
        try XCTUnwrap(service.delayed).resume(returning: rejection)
        await update?.value
        XCTAssertNil(fans.pendingRPM)
        XCTAssertNil(fans.status?.confirmedManual)
    }

    func testSettlingValidationAndOlderPayload() throws {
        let data = try JSONEncoder().encode(SimulatedFanService.snapshot(5000))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("settlingRPM"))
        let old = try JSONDecoder().decode(FanStatusV2.self, from: data)
        XCTAssertNil(old.settlingRPM)
        XCTAssertEqual(old.confirmedManual, 5000)

        let invalid: [(inout FanStatusV2) -> Void] = [
            { $0.accepted = false }, { $0.ownsLease = false }, { $0.automatic = true },
            { $0.recovering = true }, { $0.remainingSeconds = 0 }, { $0.manualRPM = 5000 },
            { $0.minimumRPM = nil }, { $0.settlingRPM = 7827 }, { $0.settlingRPM = 1233 }
        ]
        for change in invalid {
            var state = SimulatedFanService.settling(5000)
            change(&state)
            XCTAssertNil(state.confirmedSettling)
            XCTAssertNil(state.confirmedManual)
            XCTAssertFalse(state.confirmedAuto)
        }
    }

    private func waitForRequest(_ service: SimulatedFanService) async throws
        -> CheckedContinuation<FanStatusV2?, Never> {
        for _ in 0..<150 where service.delayed == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let reply = try XCTUnwrap(service.delayed)
        service.delayed = nil
        service.hold = nil
        return reply
    }

    func testSettlingRepliesBlockChangesAndRefreshWithoutLosingHeartbeat() async throws {
        let service = SimulatedFanService()
        let fans = FanController(service: service)
        await fans.tick()?.value
        for rpm in [5000, 6212] {
            service.hold = rpm == 5000 ? .begin(rpm) : .update(rpm)
            let write = fans.manual(rpm)
            let reply = try await waitForRequest(service)
            service.state = SimulatedFanService.settling(rpm)
            reply.resume(returning: service.state)
            await write?.value
            XCTAssertEqual(fans.indicator, "Manual…")
            XCTAssertEqual(fans.status?.confirmedSettling, rpm)
            XCTAssertNil(fans.status?.confirmedManual)
            XCTAssertNil(fans.pendingRPM)
            XCTAssertTrue(fans.busy)
            XCTAssertFalse(fans.canConfigure)
            XCTAssertNil(fans.manual(5200))
            await fans.tick()?.value
            XCTAssertEqual(service.calls.last, .heartbeat)
            XCTAssertEqual(fans.indicator, "Manual…")

            service.hold = .status
            let refresh = try await waitForRequest(service)
            XCTAssertEqual(fans.pending, .status)
            XCTAssertTrue(fans.busy)
            XCTAssertNil(fans.tick())
            service.state = SimulatedFanService.snapshot(rpm)
            refresh.resume(returning: service.state)
            for _ in 0..<100 where fans.pending != nil { await Task.yield() }
            XCTAssertEqual(service.calls.suffix(2), [.status, .heartbeat])
            XCTAssertEqual(fans.status?.confirmedManual, rpm)
            XCTAssertEqual(fans.indicator, "Manual")
            XCTAssertFalse(fans.busy)
        }
        await fans.shutdown()
    }

    func testSettlingRefreshCannotOverwriteAutoOrShutdown() async throws {
        for shutdown in [false, true] {
            let service = SimulatedFanService()
            let fans = FanController(service: service)
            service.state = SimulatedFanService.settling(5000)
            await fans.tick()?.value
            XCTAssertTrue(fans.busy)
            service.hold = .status
            let refresh = try await waitForRequest(service)
            if shutdown { await fans.shutdown() }
            else { await fans.releaseToAuto()?.value }
            refresh.resume(returning: SimulatedFanService.settling(5000))
            try await Task.sleep(for: .milliseconds(550))
            XCTAssertEqual(service.calls, [.status, .status, .releaseToAuto])
            XCTAssertNil(fans.indicator)
            XCTAssertFalse(fans.busy)
            if shutdown { XCTAssertNil(fans.status) }
            else { XCTAssertEqual(fans.status?.confirmedAuto, true) }
        }
    }

    func testSettlingRefreshReportsAutoOrRecovery() async throws {
        for recovery in [false, true] {
            let service = SimulatedFanService()
            let fans = FanController(service: service)
            service.state = SimulatedFanService.settling(5000)
            await fans.tick()?.value
            service.state = SimulatedFanService.snapshot()
            service.state.automatic = !recovery
            service.state.recovering = recovery
            service.state.message = "Fan target readback timed out"
            for _ in 0..<150 where fans.busy { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(service.calls, [.status, .status])
            XCTAssertEqual(fans.indicator, recovery ? "Recovery" : nil)
            XCTAssertEqual(fans.notice, service.state.message)
            XCTAssertEqual(fans.status?.confirmedAuto, !recovery)
            XCTAssertFalse(fans.busy)
        }
    }

    func testAutoCancelsQueuedManual() async {
        let service = SimulatedFanService()
        let fans = FanController(service: service)
        await fans.tick()?.value
        let queued = fans.manual(5000)
        await fans.releaseToAuto()?.value
        await queued?.value
        XCTAssertEqual(service.calls, [.status, .releaseToAuto])
    }

    func testLateManualReplyCannotOverwriteAuto() async {
        let service = SimulatedFanService()
        let fans = FanController(service: service)
        await fans.tick()?.value
        service.hold = .begin(5000)
        let write = fans.manual(5000)
        for _ in 0..<100 where service.delayed == nil { await Task.yield() }
        guard let delayed = service.delayed else { return XCTFail("No pending write") }
        XCTAssertEqual(fans.pendingRPM, 5000)
        let auto = fans.releaseToAuto()
        XCTAssertNil(fans.pendingRPM)
        await auto?.value
        delayed.resume(returning: SimulatedFanService.snapshot(5000))
        await write?.value
        XCTAssertEqual(fans.status?.confirmedAuto, true)
        XCTAssertNil(fans.indicator)
    }

    func testHeartbeatAndAutoTimeoutClearConfirmation() async {
        let service = SimulatedFanService()
        let fans = FanController(service: service)
        await fans.tick()?.value
        await fans.manual(5000)?.value
        service.timeout = true
        await fans.tick()?.value
        XCTAssertNil(fans.status)
        XCTAssertEqual(fans.indicator, "Recovery")
        XCTAssertNil(fans.manual(5000))
        await fans.releaseToAuto()?.value
        XCTAssertNil(fans.status)
        XCTAssertEqual(fans.indicator, "Recovery")
        service.timeout = false
        await fans.releaseToAuto()?.value
        XCTAssertNil(fans.indicator)
    }

    func testAppHeartbeatAndShutdownWithoutView() async throws {
        let service = SimulatedFanService()
        let fans = FanController(service: service)
        await fans.tick()?.value
        await fans.manual(5000)?.value
        fans.start(interval: .milliseconds(5))
        for _ in 0..<100 where !service.calls.contains(.heartbeat) {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(service.calls.contains(.heartbeat))
        await fans.shutdown()
        XCTAssertTrue(service.disconnected)
        XCTAssertEqual(service.calls.last, .releaseToAuto)
        let count = service.calls.count
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(service.calls.count, count)
        XCTAssertNil(fans.manual(5000))
    }

    func testMissingHelperRemainsReadOnly() async {
        let service = SimulatedFanService()
        service.installed = false
        let fans = FanController(service: service)
        XCTAssertNil(fans.tick())
        XCTAssertNil(fans.manual(5000))
        XCTAssertNil(fans.releaseToAuto())
        await fans.shutdown()
        XCTAssertTrue(service.calls.isEmpty)
    }

    func testForeignExpiredOrRecoveringLeaseIsNotConfirmed() async {
        let service = SimulatedFanService()
        let fans = FanController(service: service)
        service.state = SimulatedFanService.snapshot(5000)
        service.state.ownsLease = false
        await fans.tick()?.value
        XCTAssertEqual(fans.indicator, "Recovery")
        XCTAssertNil(fans.manual(6000))
        service.state.ownsLease = true
        service.state.remainingSeconds = 0
        await fans.tick()?.value
        XCTAssertNil(fans.status?.confirmedManual)
        service.state = SimulatedFanService.snapshot()
        service.state.recovering = true
        await fans.tick()?.value
        XCTAssertEqual(fans.indicator, "Recovery")
        XCTAssertEqual(service.calls, [.status, .status, .status])
    }

    func testHeartbeatDuringUpdateIsSentAfterReadback() async {
        let service = SimulatedFanService()
        let fans = FanController(service: service)
        await fans.tick()?.value
        await fans.manual(5000)?.value
        service.hold = .update(5100)
        let write = fans.manual(5100)
        for _ in 0..<100 where service.delayed == nil { await Task.yield() }
        guard let delayed = service.delayed else { return XCTFail("No pending update") }
        XCTAssertNil(fans.tick())
        service.state = SimulatedFanService.snapshot(5100)
        delayed.resume(returning: service.state)
        await write?.value
        for _ in 0..<100 where fans.pending != nil { await Task.yield() }
        XCTAssertEqual(service.calls.last, .heartbeat)
        XCTAssertEqual(fans.status?.confirmedManual, 5100)
    }

    func testBeginTimeoutDoesNotKeepPreviousAutoConfirmation() async {
        let service = SimulatedFanService()
        let fans = FanController(service: service)
        await fans.tick()?.value
        service.timeout = true
        await fans.manual(5000)?.value
        XCTAssertNil(fans.status)
        XCTAssertEqual(fans.indicator, "Recovery")
        service.timeout = false
        await fans.shutdown()
        XCTAssertEqual(service.calls.last, .releaseToAuto)
    }
}
