import AppKit
import XCTest
@testable import Headroom

final class NavigationTests: XCTestCase {
    func testDotTargetsWhenClosed() {
        for current in Metric.allCases {
            for (cpu, gpu, available, target) in [
                (80.0, 20.0, true, Metric.cpu), (20, 80, true, .gpu),
                (50, 50, true, .cpu), (20, 80, false, .cpu)
            ] {
                for dot in StatusDot.allCases {
                    XCTAssertEqual(DotClickRouter.action(
                        for: dot, isOpen: false, page: .main, current: current,
                        cpu: cpu, gpu: gpu, gpuAvailable: available
                    ), .showMain(dot == .ram ? .ram : target))
                }
            }
        }
    }

    func testToggleUsesCurrentTabGroupEvenAfterLoadChanges() {
        func click(_ dot: StatusDot, on current: Metric, page: Page = .main,
                   gpu: Double = 90) -> DotClickRouter.Action {
            DotClickRouter.action(for: dot, isOpen: true, page: page, current: current,
                                  cpu: 50, gpu: gpu, gpuAvailable: true)
        }
        XCTAssertEqual(click(.ram, on: .ram), .close)
        XCTAssertEqual(click(.cpu, on: .cpu), .close)
        XCTAssertEqual(click(.cpu, on: .gpu, gpu: 10), .close)
        XCTAssertEqual(click(.cpu, on: .ram), .showMain(.gpu))
        XCTAssertEqual(click(.cpu, on: .ram, gpu: 10), .showMain(.cpu))
        XCTAssertEqual(click(.ram, on: .cpu), .showMain(.ram))
        XCTAssertEqual(click(.ram, on: .gpu), .showMain(.ram))
        for page in [Page.settings, .explanation] {
            XCTAssertEqual(click(.ram, on: .ram, page: page), .showMain(.ram))
            XCTAssertEqual(click(.cpu, on: .cpu, page: page), .showMain(.gpu))
            XCTAssertEqual(click(.cpu, on: .gpu, page: page, gpu: 10), .showMain(.cpu))
        }
    }

    func testDotGeometryAcrossDisplays() throws {
        for origin: CGFloat in [4, -1260.5, 1920] {
            let rect = CGRect(x: origin, y: 0, width: 30, height: 22)
            let pair = DotGeometry(imageRect: rect, visible: [.ram, .cpu])
            let ram = try XCTUnwrap(pair.center(of: .ram))
            let cpu = try XCTUnwrap(pair.center(of: .cpu))
            XCTAssertEqual(ram, origin + 7.5)
            XCTAssertEqual(cpu - ram, 15)
            for x in [origin - 4, ram, rect.midX.nextDown] { XCTAssertEqual(pair.hit(at: x), .ram) }
            for x in [rect.midX, cpu, rect.maxX + 4] { XCTAssertEqual(pair.hit(at: x), .cpu) }
            for dot in StatusDot.allCases {
                let single = DotGeometry(imageRect: CGRect(x: origin, y: 0, width: 15, height: 22), visible: [dot])
                XCTAssertEqual(single.center(of: dot), origin + 7.5)
                XCTAssertEqual(single.hit(at: origin - 4), dot)
                XCTAssertEqual(single.hit(at: origin + 19), dot)
            }
            XCTAssertNil(DotGeometry(imageRect: rect, visible: []).hit(at: origin))
        }
    }

    @MainActor
    func testCompositeDotPixels() throws {
        _ = NSApplication.shared
        let colors = DotColors(memory: 0, compute: 100)
        let image = StatusDot.image(for: [.ram, .cpu], colors: colors)
        XCTAssertEqual(image.size.width, 30)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        func pixel(_ x: CGFloat) -> NSColor? {
            bitmap.colorAt(x: Int(x * CGFloat(bitmap.pixelsWide) / 30), y: bitmap.pixelsHigh / 2)
        }
        for (x, dot) in [(7.5, StatusDot.ram), (22.5, StatusDot.cpu)] {
            let single = StatusDot.image(for: [dot], colors: colors)
            let reference = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(single.tiffRepresentation)))
            let expected = try XCTUnwrap(reference.colorAt(x: reference.pixelsWide / 2, y: reference.pixelsHigh / 2))
            XCTAssertEqual(pixel(x), expected)
        }
        for x in 12...17 { XCTAssertEqual(pixel(CGFloat(x))?.alphaComponent, 0) }
    }

    func testDotTabsAndVisibilityKeys() {
        XCTAssertEqual(StatusDot.ram.tabs, [.ram])
        XCTAssertEqual(StatusDot.cpu.tabs, [.cpu, .gpu])
        XCTAssertEqual(StatusDot.allCases.map(\.metric), Metric.dotMetrics)
        for visible: Set<Metric> in [[.ram], [.cpu], [.ram, .cpu]] {
            let dots = StatusDot.allCases.filter { visible.contains($0.metric) }
            XCTAssertEqual(dots.contains(.ram), visible.contains(.ram))
            XCTAssertEqual(dots.contains(.cpu), visible.contains(.cpu))
        }
    }

    @MainActor
    func testSingleDotRendering() throws {
        _ = NSApplication.shared
        let colors = DotColors(memory: 0, compute: 100)
        for dot in StatusDot.allCases {
            let image = StatusDot.image(for: [dot], colors: colors)
            XCTAssertEqual(image.size, NSSize(width: 15, height: MenuBarImages.height))
            XCTAssertFalse(image.isTemplate)
            let data = try XCTUnwrap(image.tiffRepresentation)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
            let center = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2,
                                                     y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
            XCTAssertEqual(center.alphaComponent, 1)
            XCTAssertEqual(center.redComponent > center.blueComponent, dot == .cpu)
            XCTAssertEqual(bitmap.colorAt(x: 0, y: 0)?.alphaComponent, 0)
        }
    }

    @MainActor
    func testDotWatchdogChecksWholeWindowOnEachDisplay() {
        let screens = [NSRect(x: 0, y: 0, width: 1440, height: 900),
                       NSRect(x: -1280, y: -100, width: 1280, height: 800)]
        let dot = NSRect(x: -1280, y: 678, width: 15, height: 22)
        XCTAssertFalse(MenuBarController.dotIsOnScreen(dot, screens: screens, count: 2))
        XCTAssertTrue(MenuBarController.dotIsOnScreen(dot, screens: screens))
        XCTAssertTrue(MenuBarController.dotIsOnScreen(dot.offsetBy(dx: 1500, dy: 200), screens: screens))
        XCTAssertFalse(MenuBarController.dotIsOnScreen(dot.offsetBy(dx: -1, dy: 0), screens: screens))
        XCTAssertFalse(MenuBarController.dotIsOnScreen(dot.offsetBy(dx: 0, dy: 22), screens: screens))
        XCTAssertFalse(MenuBarController.dotIsOnScreen(dot.insetBy(dx: 1, dy: 0), screens: screens))
        XCTAssertFalse(MenuBarController.dotIsOnScreen(nil, screens: screens))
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

    func testPreferredPointOverridesSyntheticMidpoint() {
        let bounds = CGRect(x: 0, y: 0, width: 30, height: 22)
        let geometry = DotGeometry(imageRect: bounds, visible: [.ram, .cpu])
        let syntheticMid = CGPoint(x: 15, y: 11)
        // Pointer over left RAM dot must win over synthetic center event.
        let left = DotGeometry.preferredPoint(pointer: CGPoint(x: 7.5, y: 11), event: syntheticMid, in: bounds)
        XCTAssertEqual(left.flatMap { geometry.hit(at: $0.x) }, .ram)
        // Pointer over right CPU/GPU dot selects compute dot.
        let right = DotGeometry.preferredPoint(pointer: CGPoint(x: 22.5, y: 11), event: syntheticMid, in: bounds)
        XCTAssertEqual(right.flatMap { geometry.hit(at: $0.x) }, .cpu)
        // Pointer far away falls back to event point inside bounds.
        let fallback = DotGeometry.preferredPoint(pointer: CGPoint(x: 500, y: 500), event: CGPoint(x: 5, y: 11), in: bounds)
        XCTAssertEqual(fallback.flatMap { geometry.hit(at: $0.x) }, .ram)
    }
}
