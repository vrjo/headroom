import AppKit
import XCTest
@testable import Headroom

final class DotHoverPreviewTests: XCTestCase {
    private let button = CGRect(x: 100, y: 800, width: 200, height: 22)
    private let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)

    private func compact(_ metrics: [Metric]) -> DotHoverSnapshot {
        let layout = MenuBarGroupLayout(metrics: metrics, widths: .init(
            watts: 40, temperature: 30, battery: 30, fans: 30
        )).offsetBy(button.origin)
        return DotHoverSnapshot(centers: DotHoverSnapshot.centers(in: layout),
                                buttonScreenFrame: button, visibleFrame: screen)
    }

    private func checkAlignment(_ snapshot: DotHoverSnapshot, _ centers: [CGFloat]) {
        XCTAssertEqual(snapshot.gauges.map(\.screenX), centers)
        XCTAssertEqual(snapshot.gauges.map { snapshot.frame.minX + $0.localX }, centers)
        XCTAssertEqual(snapshot.frame.maxY, button.minY)
        XCTAssertEqual(snapshot.frame.height, 118)
    }

    func testAdjacentReorderedAndSeparate() {
        let adjacent = compact([.ram, .cpu, .gpu])
        checkAlignment(adjacent, [104.5, 117.5, 130.5])
        XCTAssertEqual(adjacent.frame, CGRect(x: 93, y: 682, width: 49, height: 118))
        let reordered = compact([.gpu, .ram, .cpu])
        checkAlignment(reordered, [104.5, 117.5, 130.5])
        XCTAssertEqual(reordered.gauges.map(\.dot), [.gpu, .ram, .cpu])
        let geometry = DotGeometry(imageRect: CGRect(x: 100, y: 800, width: 30, height: 22),
                                   visible: [.cpu, .ram])
        let separate = DotHoverSnapshot(centers: DotHoverSnapshot.centers(in: geometry),
                                        buttonScreenFrame: button, visibleFrame: screen)
        checkAlignment(separate, [107.5, 122.5])
        XCTAssertEqual(separate.gauges.map(\.dot), [.cpu, .ram])
    }

    func testInterleavedHitMap() {
        let snapshot = compact([.ram, .energy, .cpu])
        checkAlignment(snapshot, [104.5, 167.5])
        XCTAssertEqual(snapshot.frame.width, 86)
        XCTAssertEqual(snapshot.hit(atLocalX: -500), .ram)
        XCTAssertEqual(snapshot.hit(atLocalX: 42.999), .ram)
        XCTAssertEqual(snapshot.hit(atLocalX: 43), .cpu)
        XCTAssertEqual(snapshot.hit(atLocalX: 500), .cpu)
        for x in [CGFloat.nan, .infinity, -.infinity] {
            XCTAssertNil(snapshot.hit(atLocalX: x))
        }
    }

    func testSingleEmptyAndFallback() {
        let single = compact([.gpu])
        checkAlignment(single, [104.5])
        XCTAssertEqual(single.frame.width, 24)
        XCTAssertEqual(single.gauges.first?.localX, 12)
        let empty = compact([.energy])
        XCTAssertTrue(empty.gauges.isEmpty)
        XCTAssertNil(empty.hit(atLocalX: 0))
        let fallback = MetricPreferences.resolvedMenuBarMetrics(
            order: [.energy], enabled: [.energy],
            availability: .init(hasWatts: false, hasTemperature: false, hasBattery: false, hasFans: false))
        XCTAssertTrue(fallback.isFallback)
        let snapshot = compact(fallback.metrics)
        XCTAssertEqual(snapshot.gauges.first?.dot, .ram)
        checkAlignment(snapshot, [104.5])
    }

    func testClampOnExternalDisplayAndRightEdge() {
        let external = screen.offsetBy(dx: -1200, dy: 0)
        let left = DotHoverSnapshot(centers: [(.cpu, -1190), (.gpu, -1177)],
                                    buttonScreenFrame: button, visibleFrame: external)
        XCTAssertEqual(left.frame.minX, -1196)
        checkAlignment(left, [-1190, -1177])
        let right = DotHoverSnapshot(centers: [(.ram, 1190)], buttonScreenFrame: button, visibleFrame: screen)
        XCTAssertEqual(right.frame.maxX, 1196)
        checkAlignment(right, [1190])
    }

    func testGraceReentryAndStaleTimers() {
        var machine = DotHoverStateMachine()
        XCTAssertEqual(machine.pointerEnteredOrMoved(overEligibleDot: true, panelOpen: false), .show(1))
        XCTAssertEqual(machine.pointerExitedButton(insidePreview: false), .scheduleDismiss(2))
        XCTAssertEqual(machine.pointerEnteredPreview(), .keep)
        XCTAssertEqual(machine.dismissTimerFired(generation: 2), .none)
        XCTAssertEqual(machine.pointerExitedPreview(overEligibleDot: true), .keep)
        XCTAssertEqual(machine.pointerExitedButton(insidePreview: true), .keep)
        XCTAssertEqual(machine.pointerExitedPreview(overEligibleDot: false), .scheduleDismiss(3))
        XCTAssertEqual(machine.pointerEnteredOrMoved(overEligibleDot: true, panelOpen: false), .keep)
        XCTAssertEqual(machine.pointerExitedButton(insidePreview: false), .scheduleDismiss(4))
        XCTAssertEqual(machine.dismissTimerFired(generation: 3), .none)
        XCTAssertEqual(machine.phase, .pendingDismiss(generation: 4))
        XCTAssertEqual(machine.dismissTimerFired(generation: 4), .dismissNow)
        XCTAssertEqual(machine.phase, .idle)
    }

    func testReadoutDismissesImmediatelyAndClickRequiresExit() {
        var machine = DotHoverStateMachine()
        XCTAssertEqual(machine.pointerEnteredOrMoved(overEligibleDot: true, panelOpen: false), .show(1))
        XCTAssertEqual(machine.pointerEnteredOrMoved(overEligibleDot: false, panelOpen: false), .dismissNow)
        XCTAssertEqual(machine.pointerEnteredOrMoved(overEligibleDot: true, panelOpen: false), .show(2))
        XCTAssertEqual(machine.userClickedOrPanelOpened(), .dismissNow)
        XCTAssertTrue(machine.suppressedUntilFreshExit)
        XCTAssertEqual(machine.pointerEnteredOrMoved(overEligibleDot: true, panelOpen: false), .none)
        XCTAssertEqual(machine.pointerExitedButton(insidePreview: false), .none)
        XCTAssertEqual(machine.pointerEnteredOrMoved(overEligibleDot: true, panelOpen: false), .show(3))
    }

    func testEitherOpenPanelBlocksHover() {
        for (transient, floating) in [(true, false), (false, true)] {
            var machine = DotHoverStateMachine()
            XCTAssertEqual(machine.pointerEnteredOrMoved(overEligibleDot: true, panelOpen: transient || floating),
                           .dismissNow)
            XCTAssertEqual(machine.phase, .idle)
            XCTAssertEqual(machine.pointerEnteredOrMoved(overEligibleDot: true, panelOpen: false), .none)
        }
    }

    func testMappingUnavailableAndSwap() {
        for (level, y) in [(-1, 111), (0, 111), (50, 59), (100, 7), (101, 7)] {
            XCTAssertEqual(DotHoverSnapshot.dotY(for: level), CGFloat(y))
        }
        let dots = DotColors(memory: 70, cpu: 50, gpu: nil, swap: .active)
        XCTAssertNil(StatusDot.gpu.level(in: dots))
        let gpu = DotHoverGaugeItem(dot: .gpu, screenX: 100, localX: 12)
        XCTAssertNil(gpu.loadY(in: dots))
        XCTAssertEqual(gpu.loadY(in: DotColors(gpu: 0)), 111)
        XCTAssertTrue(StatusDot.ram.showsSwapRing(in: dots))
        XCTAssertFalse(StatusDot.cpu.showsSwapRing(in: dots))
        XCTAssertFalse(StatusDot.ram.showsSwapRing(in: DotColors()))
    }

    func testCalibratedColorParity() {
        for level in [-5, 0, 25, 50, 75, 100, 110] {
            let t = CGFloat(min(100, max(0, level))) / 100
            XCTAssertEqual(StatusDot.calibratedNSColor(for: level),
                           NSColor(calibratedHue: 0.53 * (1 - t), saturation: 0.72 + 0.17 * t,
                                   brightness: 1, alpha: 1))
        }
    }
}
