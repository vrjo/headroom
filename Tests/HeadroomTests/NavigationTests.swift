import AppKit
import XCTest
@testable import Headroom

final class NavigationTests: XCTestCase {
    @MainActor
    func testIndependentDotActionsIgnorePointerAndCurrentTab() {
        _ = NSApplication.shared
        var selected = Metric.gpu
        let actions = DotButtons { selected = $0.metric }
        let parent = NSStatusBarButton(frame: NSRect(x: 0, y: 0, width: 30, height: 22))
        actions.install(on: parent)
        actions.show([.ram, .cpu], in: parent)
        let ram = actions.button(for: .ram)
        let cpu = actions.button(for: .cpu)
        XCTAssertTrue(ram.superview === parent && cpu.superview === parent)
        XCTAssertNotEqual(ram.action, cpu.action)
        // Ein gemeinsames Item, kein Fenster und kein Mausereignis. Allein der
        // getroffene AppKit-Knopf bestimmt, welche Ansicht geöffnet wird.
        for start in Metric.allCases {
            selected = start
            ram.performClick(nil)
            XCTAssertEqual(selected, .ram)
            selected = start
            cpu.performClick(nil)
            XCTAssertEqual(selected, .cpu)
        }
    }

    @MainActor
    func testDotLayoutAndForwardedActions() {
        _ = NSApplication.shared
        var clicks: [Metric] = []
        let actions = DotButtons { clicks.append($0.metric) }
        let parent = NSStatusBarButton(frame: NSRect(x: 0, y: 0, width: 30, height: 22))
        actions.install(on: parent)
        let left = actions.button(for: .ram)
        let right = actions.button(for: .cpu)
        let first = NSPoint(x: 7, y: 11)
        let second = NSPoint(x: 22, y: 11)
        let outside = NSPoint(x: -50, y: 44)
        actions.show([.ram, .cpu], in: parent)
        XCTAssertEqual(left.identifier?.rawValue, "Headroom.ram")
        XCTAssertEqual(right.identifier?.rawValue, "Headroom.cpu")
        XCTAssertEqual(right.frame.midX - left.frame.midX, 15)
        XCTAssertTrue(parent.hitTest(first) === left)
        XCTAssertTrue(parent.hitTest(second) === right)
        actions.hit(in: parent, pointer: first, event: second)?.performClick(nil)
        actions.hit(in: parent, pointer: outside, event: second)?.performClick(nil)
        actions.hit(in: parent, pointer: outside, event: first)?.performClick(nil)
        XCTAssertNil(actions.hit(in: parent, pointer: outside, event: outside))
        XCTAssertEqual(clicks, [.ram, .cpu, .ram])
        for dot in StatusDot.allCases {
            parent.setFrameSize(NSSize(width: 15, height: 22))
            actions.show([dot], in: parent)
            XCTAssertTrue(parent.hitTest(first) === actions.button(for: dot))
            actions.hit(in: parent, pointer: outside, event: nil)?.performClick(nil)
            XCTAssertEqual(clicks.last, dot.metric)
            actions.show([.ram, .cpu], in: parent)
            parent.setFrameSize(NSSize(width: 30, height: 22))
            XCTAssertTrue(parent.hitTest(first) === left)
            XCTAssertTrue(parent.hitTest(second) === right)
        }
    }

    @MainActor
    func testGroupUsesOuterImageBoundsInAnyOrder() {
        let frames = [CGRect(x: -500, y: 700, width: 26, height: 22),
                      CGRect(x: -440, y: 700, width: 40, height: 22),
                      CGRect(x: -476, y: 700, width: 25, height: 22)]
        XCTAssertEqual(MenuBarController.groupCenter(frames), -450)
        XCTAssertEqual(MenuBarController.groupCenter(frames.reversed()), -450)
        XCTAssertNil(MenuBarController.groupCenter([]))
    }

    func testSwipeStepsOncePerGestureInCurrentOrder() {
        let order: [Metric] = [.energy, .fans, .battery, .thermal, .ram, .cpu, .gpu]
        var swipe = TabSwipe()
        XCTAssertEqual(swipe.step(dx: -20, dy: 2, time: 1, phase: .began, momentum: false), 0)
        XCTAssertEqual(swipe.step(dx: -22, dy: 2, time: 1.1, phase: .changed, momentum: false), 1)
        XCTAssertEqual(swipe.step(dx: -70, dy: 2, time: 1.2, phase: .changed, momentum: false), 0)
        XCTAssertEqual(swipe.step(dx: -60, dy: 2, time: 1.3, phase: [], momentum: true), 0)
        XCTAssertEqual(swipe.step(dx: 42, dy: 2, time: 2, phase: .began, momentum: false), -1)
        XCTAssertEqual(TabSwipe.target(from: .fans, order: order, step: 1), .battery)
        XCTAssertEqual(TabSwipe.target(from: .fans, order: order, step: -1), .energy)
        XCTAssertNil(TabSwipe.target(from: .gpu, order: order, step: 1))
        XCTAssertNil(TabSwipe.target(from: .energy, order: order, step: -1))
    }

    func testHorizontalWheelMovesOncePerBurstAndPreservesVerticalScroll() {
        var swipe = TabSwipe()
        func wheel(_ x: CGFloat, _ y: CGFloat, _ time: TimeInterval, momentum: Bool = false) -> Int? {
            swipe.step(dx: x, dy: y, time: time, phase: [], momentum: momentum, precise: false)
        }
        XCTAssertNil(wheel(0, 3, 0.9))
        XCTAssertNil(wheel(1, 1, 0.95))
        XCTAssertEqual(wheel(-1, 0, 1), 1)
        XCTAssertEqual(wheel(-4, 0, 1.1), 0)
        XCTAssertNil(wheel(0, 2, 1.2))
        XCTAssertEqual(wheel(-1, 0, 1.6, momentum: true), 0)
        XCTAssertEqual(wheel(1, 0, 2), -1)
    }

    func testVerticalGestureNeverChangesTabs() {
        var swipe = TabSwipe()
        XCTAssertNil(swipe.step(dx: 3, dy: 8, time: 1, phase: .began, momentum: false))
        XCTAssertNil(swipe.step(dx: 50, dy: 1, time: 1.1, phase: .changed, momentum: false))
        XCTAssertNil(swipe.step(dx: 40, dy: 2, time: 1.2, phase: [], momentum: true))
    }

    func testFanWarningUsesFastestAvailableReadingAndDistinguishesZero() {
        let sample = FanReading(time: Date(), first: 1220, second: 3000)
        XCTAssertEqual(sample.readout(threshold: 3000), FanReadout(rpm: 3000, warning: true))
        XCTAssertEqual(sample.readout(threshold: 3100), FanReadout(rpm: 3000, warning: false))
        let stopped = FanReading(time: Date(), first: nil, second: 0)
        XCTAssertEqual(stopped.readout(threshold: 1000), FanReadout(rpm: 0, warning: false))
        XCTAssertNil(FanReading(time: Date(), first: nil, second: nil).readout(threshold: 1000))
    }
}
