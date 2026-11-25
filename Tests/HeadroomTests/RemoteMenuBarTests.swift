import AppKit
import XCTest
import HeadroomQueryCore
@testable import Headroom

@MainActor final class RemoteMenuBarTests: XCTestCase {
    private let cells: [[Metric]] = [[.ram], [.cpu, .gpu]]

    private func system() -> RemoteSystem {
        RemoteSystem(cpuPct: 800, gpuPct: 50, cores: 8, ramUsed: 50, ramTotal: 100,
                     pressure: 4, swapUsed: 0, watts: 12.1, dcInWatts: 123)
    }

    private func state() -> RemoteHostState {
        RemoteHostState(alias: "mbp", status: .ok,
                        snapshot: RemoteSnapshot(host: "synthetic", receivedAt: Date(timeIntervalSince1970: 0),
                                                 clockDiffers: false, system: system(), agents: nil, apps: nil))
    }

    func testSlotPlan() {
        XCTAssertEqual(RemoteSlots.count, 3)
        XCTAssertEqual(RemoteSlots.creationOrder, [2, 1, 0])
        XCTAssertEqual(RemoteSlots.assignment(enabled: ["a", "b"]), ["a", "b", nil])
        XCTAssertEqual(RemoteSlots.assignment(enabled: ["a", "b", "c", "d"]), ["a", "b", "c"])
    }

    func testCellsLikeLocal() {
        let order: [Metric] = [.gpu, .ram, .cpu]
        let two = DotLayout.cells(style: .two, order: order, visible: [.ram, .cpu, .gpu])
        let three = DotLayout.cells(style: .three, order: order, visible: [.ram, .cpu, .gpu])
        XCTAssertEqual(two, [[.ram], [.cpu, .gpu]])
        XCTAssertEqual(three, [[.gpu], [.ram], [.cpu]])
        let ram = LoadStep.step(for: Load.ram(usedFraction: 0.5, pressure: .critical))
        let cpu = Load.cpu(percent: 100).map { LoadStep.step(for: $0) }
        let gpu = Load.gpu(percent: 50, available: true).map { LoadStep.step(for: $0) }
        let compute = LoadStep.step(for: 0.875)
        XCTAssertEqual(RemoteMenuBar.cellSteps(cells: two, system: system(), status: .ok), [ram, compute])
        XCTAssertEqual(RemoteMenuBar.cellSteps(cells: three, system: system(), status: .ok), [gpu, ram, cpu])
        let hidden = DotLayout.cells(style: .three, order: order, visible: [.ram, .gpu])
        XCTAssertEqual(hidden, [[.gpu], [.ram]])
        XCTAssertEqual(RemoteMenuBar.cellSteps(cells: hidden, system: system(), status: .ok), [gpu, ram])
    }

    func testStepsFromSystem() {
        var value = system()
        let full: [[Metric]] = [[.ram], [.cpu], [.gpu], [.cpu, .gpu]]
        let cpu = Load.cpu(percent: 800 / 8).map { LoadStep.step(for: $0) }
        let gpu = Load.gpu(percent: 50, available: true).map { LoadStep.step(for: $0) }
        let compute = LoadStep.step(for: 0.875)
        XCTAssertEqual(Load.cpu(percent: 800 / 8), 1)
        for (raw, pressure) in [(4, PressureLevel.critical), (1, .normal)] {
            value.pressure = raw
            let ram = LoadStep.step(for: Load.ram(usedFraction: 0.5, pressure: pressure))
            XCTAssertEqual(RemoteMenuBar.cellSteps(cells: full, system: value, status: .ok), [ram, cpu, gpu, compute])
            XCTAssertEqual(RemoteMenuBar.cellSteps(cells: full, system: value, status: .stale), [ram, cpu, gpu, compute])
        }
        value.pressure = nil
        XCTAssertEqual(RemoteMenuBar.cellSteps(cells: full, system: value, status: .ok), [nil, cpu, gpu, compute])
        for status in [RemoteStatus.offline, .unknown] {
            XCTAssertEqual(RemoteMenuBar.cellSteps(cells: full, system: value, status: status), Array(repeating: nil, count: 4))
        }
        XCTAssertEqual(RemoteMenuBar.cellSteps(cells: full, system: nil, status: .ok), Array(repeating: nil, count: 4))
    }

    func testCombinedStepWithGPUDominanceAndMissingValues() {
        var value = system()
        value.cpuPct = 400
        value.gpuPct = 100
        let computeCells: [[Metric]] = [[.cpu], [.gpu], [.cpu, .gpu]]
        let cpu = LoadStep.step(for: 0.5)
        let gpu = LoadStep.step(for: 1)
        XCTAssertEqual(RemoteMenuBar.cellSteps(cells: computeCells, system: value, status: .ok),
                       [cpu, gpu, LoadStep.step(for: 0.625)])
        value.gpuPct = nil
        XCTAssertEqual(RemoteMenuBar.cellSteps(cells: computeCells, system: value, status: .ok), [cpu, nil, cpu])
        value.cpuPct = nil
        XCTAssertEqual(RemoteMenuBar.cellSteps(cells: computeCells, system: value, status: .ok), [nil, nil, nil])
        value.gpuPct = 100
        XCTAssertEqual(RemoteMenuBar.cellSteps(cells: computeCells, system: value, status: .ok), [nil, gpu, gpu])
    }

    func testImageSizes() throws {
        var value = state()
        let image = RemoteMenuBar.image(cells: cells, state: value)
        _ = try XCTUnwrap(image.size.width > 0 ? image : nil)
        let dots = CGFloat(cells.count) * 13
        let watts = TwoLineImage.make(top: "123W", bottom: "12W")
        XCTAssertEqual(image.size.width, dots + 6 + watts.size.width)
        XCTAssertFalse(image.isTemplate)
        value.snapshot?.system?.dcInWatts = nil
        let single = RemoteMenuBar.image(cells: cells, state: value)
        XCTAssertLessThan(single.size.width, image.size.width)
        XCTAssertGreaterThan(single.size.width, dots + 6)
        XCTAssertFalse(single.isTemplate)
        value.snapshot?.system?.watts = nil
        XCTAssertEqual(RemoteMenuBar.image(cells: cells, state: value).size.width, dots)
        for status in [RemoteStatus.offline, .unknown] {
            value.status = status
            let missing = RemoteMenuBar.image(cells: cells, state: value)
            let attributes: [NSAttributedString.Key: Any] = [.font: MenuBarImages.font(ofSize: MenuBarImages.singleLineSize)]
            XCTAssertEqual(missing.size.width, dots + 6 + ceil(MenuBarImages.width(of: "—", attributes: attributes)))
            XCTAssertFalse(missing.isTemplate)
        }
    }

    func testNoCacheGrowth() throws {
        var value = state()
        let first = RemoteMenuBar.image(cells: cells, state: value)
        let second = RemoteMenuBar.image(cells: cells, state: value)
        XCTAssertFalse(first === second)
        _ = try XCTUnwrap(first.size.width > 0 ? first : nil)
        let before = StatusDot.cachedCount
        for watts in 0..<100 {
            value.snapshot?.system?.watts = Double(watts)
            let image = RemoteMenuBar.image(cells: cells, state: value)
            XCTAssertGreaterThan(image.size.width, 0)
        }
        XCTAssertLessThanOrEqual(StatusDot.cachedCount - before, 1)
        XCTAssertLessThanOrEqual(StatusDot.cachedCount, StatusDot.cacheLimit)
    }

    func testTooltip() throws {
        var value = state()
        let text = RemoteMenuBar.tooltip(value)
        let first = try XCTUnwrap(text.split(separator: "\n").first)
        XCTAssertEqual(String(first), "Pro")
        XCTAssertFalse(text.contains("synthetic"))
        value.status = .offline
        value.failure = .timeout
        XCTAssertTrue(RemoteMenuBar.tooltip(value).contains("Pro hat nicht rechtzeitig geantwortet"))
        value.status = .ok
        value.snapshot?.clockDiffers = true
        XCTAssertTrue(RemoteMenuBar.tooltip(value).contains("clock differs"))
    }

    func testNoHostsNoSlotVisible() {
        XCTAssertEqual(RemoteSlots.assignment(enabled: []), [nil, nil, nil])
    }

    func testDrawKeyIgnoresReceivedAt() throws {
        var value = state()
        let original = RemoteMenuBar.drawKey(cells: cells, state: value)
        // Positivkontrolle: ein echter Wattwechsel muss den Zeichenschlüssel ändern.
        value.snapshot?.system?.watts = 12.6
        let changed = RemoteMenuBar.drawKey(cells: cells, state: value)
        _ = try XCTUnwrap(changed != original ? changed : nil)
        XCTAssertEqual(original.steps, RemoteMenuBar.cellSteps(cells: cells, system: system(), status: .ok))
        XCTAssertEqual(original.watts, 12)
        XCTAssertEqual(original.dcInWatts, 123)
        XCTAssertEqual(original.status, .ok)
        value = state()
        value.snapshot?.receivedAt.addTimeInterval(15)
        XCTAssertEqual(RemoteMenuBar.drawKey(cells: cells, state: value), original)
        value.snapshot?.system?.watts = 12.4
        XCTAssertEqual(RemoteMenuBar.drawKey(cells: cells, state: value), original)
        XCTAssertNotEqual(changed, RemoteMenuBar.drawKey(cells: cells, state: value))
        value.status = .stale
        XCTAssertNotEqual(RemoteMenuBar.drawKey(cells: cells, state: value), original)
        value = state()
        value.snapshot?.system?.pressure = 1
        XCTAssertNotEqual(RemoteMenuBar.drawKey(cells: cells, state: value), original)
    }
}
