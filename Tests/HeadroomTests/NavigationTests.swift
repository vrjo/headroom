import AppKit
import XCTest
@testable import Headroom

final class NavigationTests: XCTestCase {
    private let fixtureWidths = MenuBarGroupLayout.Widths(watts: 38, temperature: 34, battery: 38, fans: 52)
    private let cell = StatusDot.cellWidth

    @MainActor
    func testSwapDotPixels() throws {
        _ = NSApplication.shared
        let layout = MenuBarGroupLayout(visibleDots: StatusDot.allCases, showWatts: false,
                                        showTemperature: false, showBattery: false, showFans: false,
                                        widths: fixtureWidths, dotGap: 2, height: MenuBarImages.height)
        for grouped in [false, true] {
            func bitmap(_ state: SwapState) throws -> NSBitmapImageRep {
                let colors = DotColors(memory: 95, cpu: 20, gpu: 40, swap: state)
                let image = grouped
                    ? MenuBarGroupImage.make(layout: layout, dots: colors, watts: nil,
                                             temperature: nil, battery: nil, fans: nil)
                    : StatusDot.image(for: StatusDot.allCases, colors: colors, dotGap: 2)
                XCTAssertFalse(image.isTemplate)
                XCTAssertEqual(image.size.width, grouped ? 31 : 33)
                return try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
            }
            let solid = try bitmap(.none)
            let active = try bitmap(.active)
            let scale = CGFloat(solid.pixelsWide) / (grouped ? 31 : 33)
            func pixel(_ bitmap: NSBitmapImageRep, _ offset: CGFloat) throws -> NSColor {
                try XCTUnwrap(bitmap.colorAt(x: Int(((grouped ? 4.5 : 5.5) + offset) * scale),
                                             y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
            }
            XCTAssertEqual(try pixel(solid, 0).alphaComponent, 1)
            XCTAssertEqual(try pixel(active, 0).alphaComponent, 0)
            let rim = try pixel(active, 3.4)
            XCTAssertEqual(rim.alphaComponent, 1)
            XCTAssertGreaterThan(rim.redComponent, rim.blueComponent)
            for x in Int(11 * scale)..<solid.pixelsWide {
                for y in 0..<solid.pixelsHigh {
                    XCTAssertEqual(active.colorAt(x: x, y: y), solid.colorAt(x: x, y: y))
                }
            }
        }
    }

    func testDirectDotRouting() {
        for dot in StatusDot.allCases {
            for current in Metric.allCases {
                for page in [Page.main, .settings, .explanation] {
                    for open in [true, false] {
                        let action = DotClickRouter.action(for: dot, isOpen: open, page: page, current: current)
                        XCTAssertEqual(action, open && page == .main && current == dot.metric
                                       ? .close : .showMain(dot.metric))
                    }
                }
            }
        }
    }

    func testSpacingAndDotSubsets() throws {
        for mask in 1..<8 {
            let dots = StatusDot.allCases.enumerated().compactMap { mask & (1 << $0.offset) != 0 ? $0.element : nil }
            for gap in 2...16 {
                let pitch = CGFloat(9 + gap)
                let width = pitch * CGFloat(dots.count)
                let rect = CGRect(x: -1250.5, y: 0, width: width, height: 22)
                let geometry = DotGeometry(imageRect: rect, visible: dots)
                for (i, dot) in dots.enumerated() {
                    let start = rect.minX + CGFloat(i) * pitch
                    XCTAssertEqual(geometry.center(of: dot), start + pitch / 2)
                    XCTAssertEqual(geometry.hit(at: start), dot)
                    XCTAssertEqual(geometry.hit(at: (start + pitch).nextDown), dot)
                }
                XCTAssertNil(geometry.hit(at: .nan))
                for spacing in 2...20 {
                    let layout = MenuBarGroupLayout(visibleDots: dots, showWatts: true, showTemperature: true,
                                                    showBattery: true, showFans: true,
                                                    widths: .init(watts: 29, temperature: 24, battery: 38, fans: 42),
                                                    dotGap: CGFloat(gap), segmentGap: CGFloat(spacing))
                    let cluster = CGFloat(9 * dots.count + gap * (dots.count - 1))
                    let boundary = CGFloat(max(spacing, gap))
                    XCTAssertEqual(layout.dotFrame.width, cluster)
                    XCTAssertEqual(layout.totalWidth, cluster + 133 + 4 * boundary)
                    XCTAssertEqual(layout.frame(for: .watts)?.minX, cluster + boundary)
                    for dot in dots {
                        let x = try XCTUnwrap(geometry.center(of: dot)) - rect.minX - CGFloat(gap) / 2
                        XCTAssertEqual(layout.center(for: dot.metric), x)
                        XCTAssertEqual(layout.hit(at: x)?.dot, dot)
                    }
                }
            }
        }
    }

    func testDotGeometryAcrossDisplays() throws {
        for origin: CGFloat in [4, -1260.5, 1920] {
            let rect = CGRect(x: origin, y: 0, width: 2 * cell, height: 22)
            let pair = DotGeometry(imageRect: rect, visible: [.ram, .cpu])
            let ram = try XCTUnwrap(pair.center(of: .ram))
            let cpu = try XCTUnwrap(pair.center(of: .cpu))
            XCTAssertEqual(ram, origin + cell / 2)
            XCTAssertEqual(cpu - ram, cell)
            for x in [origin - 4, ram, rect.midX.nextDown] { XCTAssertEqual(pair.hit(at: x), .ram) }
            for x in [rect.midX, cpu, rect.maxX + 4] { XCTAssertEqual(pair.hit(at: x), .cpu) }
            for dot in StatusDot.allCases {
                let single = DotGeometry(imageRect: CGRect(x: origin, y: 0, width: cell, height: 22), visible: [dot])
                XCTAssertEqual(single.center(of: dot), origin + cell / 2)
                XCTAssertEqual(single.hit(at: origin - 4), dot)
                XCTAssertEqual(single.hit(at: origin + cell + 4), dot)
            }
            XCTAssertNil(DotGeometry(imageRect: rect, visible: []).hit(at: origin))
        }
    }

    @MainActor
    func testCompositeDotPixels() throws {
        _ = NSApplication.shared
        let colors = DotColors(memory: 0, cpu: 100, gpu: 20)
        let image = StatusDot.image(for: [.ram, .cpu], colors: colors)
        XCTAssertEqual(image.size.width, 2 * cell)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        func pixel(_ x: CGFloat) -> NSColor? {
            bitmap.colorAt(x: Int(x * CGFloat(bitmap.pixelsWide) / image.size.width), y: bitmap.pixelsHigh / 2)
        }
        for (x, dot) in [(cell / 2, StatusDot.ram), (1.5 * cell, StatusDot.cpu)] {
            let single = StatusDot.image(for: [dot], colors: colors)
            let reference = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(single.tiffRepresentation)))
            let expected = try XCTUnwrap(reference.colorAt(x: reference.pixelsWide / 2, y: reference.pixelsHigh / 2))
            XCTAssertEqual(pixel(x), expected)
        }
        for x in Int(cell / 2 + 4.5)..<Int(1.5 * cell - 4.5) { XCTAssertEqual(pixel(CGFloat(x))?.alphaComponent, 0) }
    }

    func testDotTabsAndVisibilityKeys() {
        XCTAssertEqual(StatusDot.ram.tabs, [.ram])
        XCTAssertEqual(StatusDot.cpu.tabs, [.cpu])
        XCTAssertEqual(StatusDot.gpu.tabs, [.gpu])
        XCTAssertEqual(Metric.dotMetrics, [.ram, .cpu, .gpu])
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
        let colors = DotColors(memory: 0, cpu: 100, gpu: 20)
        for dot in StatusDot.allCases {
            let image = StatusDot.image(for: [dot], colors: colors)
            XCTAssertEqual(image.size, NSSize(width: cell, height: MenuBarImages.height))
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
    func testUnavailableGPUIsNeutralAtCustomSpacing() throws {
        _ = NSApplication.shared
        let image = StatusDot.image(for: StatusDot.allCases, colors: DotColors(gpu: nil), dotGap: 16)
        XCTAssertEqual(image.size.width, 75)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        let color = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide * 5 / 6,
                                                y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(color.alphaComponent, 0)
        XCTAssertLessThan(color.alphaComponent, 1)
        XCTAssertEqual(color.redComponent, color.greenComponent, accuracy: 0.03)
        XCTAssertEqual(color.greenComponent, color.blueComponent, accuracy: 0.03)
    }

    @MainActor
    func testDotWatchdogChecksWholeWindowOnEachDisplay() {
        let screens = [NSRect(x: 0, y: 0, width: 1440, height: 900),
                       NSRect(x: -1280, y: -100, width: 1280, height: 800)]
        let dot = NSRect(x: -1280, y: 678, width: cell, height: 22)
        XCTAssertFalse(MenuBarController.dotIsOnScreen(dot, screens: screens, count: 2))
        XCTAssertTrue(MenuBarController.dotIsOnScreen(dot, screens: screens))
        XCTAssertTrue(MenuBarController.dotIsOnScreen(dot.offsetBy(dx: 1500, dy: 200), screens: screens))
        XCTAssertFalse(MenuBarController.dotIsOnScreen(dot.offsetBy(dx: -1, dy: 0), screens: screens))
        XCTAssertFalse(MenuBarController.dotIsOnScreen(dot.offsetBy(dx: 0, dy: 22), screens: screens))
        XCTAssertFalse(MenuBarController.dotIsOnScreen(dot.insetBy(dx: 1, dy: 0), screens: screens))
        XCTAssertFalse(MenuBarController.dotIsOnScreen(nil, screens: screens))
        for dots in [[StatusDot.ram], [.cpu], [.gpu], StatusDot.allCases] {
            for pitch: CGFloat in [11, 13, 25] {
                let layout = MenuBarGroupLayout(visibleDots: dots, showWatts: true, showTemperature: false,
                                                showBattery: false, showFans: false, widths: fixtureWidths,
                                                dotGap: pitch - 9)
                XCTAssertEqual(layout.dotFrame.width, 9 + pitch * CGFloat(dots.count - 1))
                // The separate, non-grouped status item still uses full cells.
                let frame = CGRect(x: 0, y: 0, width: pitch * CGFloat(dots.count), height: 22)
                XCTAssertTrue(MenuBarController.dotIsOnScreen(frame, screens: screens, count: dots.count, dotCellWidth: pitch))
                XCTAssertFalse(MenuBarController.dotIsOnScreen(frame.insetBy(dx: 1, dy: 0), screens: screens,
                                                               count: dots.count, dotCellWidth: pitch))
            }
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

    @MainActor
    func testFanMenuImagesAreAlwaysTemplates() {
        _ = NSApplication.shared
        for reading: FanReadout in [.off, .running(rpm: 7826, partial: false),
                                    .running(rpm: 20000, partial: true), .unavailable] {
            let image = FanImage.image(for: reading)
            XCTAssertTrue(image.isTemplate)
            XCTAssertEqual(image.size.width, FanImage.width(for: reading))
            XCTAssertNotNil(image.tiffRepresentation)
        }
    }

    func testFanReadoutUsesFastestAvailableReadingAndDistinguishesZero() {
        let sample = FanReading(time: Date(), first: 1220, second: 3000, expectedFanCount: 2)
        XCTAssertEqual(sample.readout, .running(rpm: 3000, partial: false))
        let stopped = FanReading(time: Date(), first: 0, second: nil, expectedFanCount: 1)
        XCTAssertEqual(stopped.readout, .off)
        XCTAssertEqual(FanReading(time: Date(), first: nil, second: 0).readout, .unavailable)
        XCTAssertEqual(FanReading(time: Date(), first: nil, second: nil).readout, .unavailable)
    }

    func testPreferredPointOverridesSyntheticMidpoint() {
        let bounds = CGRect(x: 0, y: 0, width: 2 * cell, height: 22)
        let geometry = DotGeometry(imageRect: bounds, visible: [.ram, .cpu])
        let syntheticMid = CGPoint(x: cell, y: 11)
        // Pointer over left RAM dot must win over synthetic center event.
        let left = DotGeometry.preferredPoint(pointer: CGPoint(x: cell / 2, y: 11), event: syntheticMid, in: bounds)
        XCTAssertEqual(left.flatMap { geometry.hit(at: $0.x) }, .ram)
        // Pointer over right CPU dot selects CPU.
        let right = DotGeometry.preferredPoint(pointer: CGPoint(x: 1.5 * cell, y: 11), event: syntheticMid, in: bounds)
        XCTAssertEqual(right.flatMap { geometry.hit(at: $0.x) }, .cpu)
        // Pointer far away falls back to event point inside bounds.
        let fallback = DotGeometry.preferredPoint(pointer: CGPoint(x: 500, y: 500), event: CGPoint(x: 5, y: 11), in: bounds)
        XCTAssertEqual(fallback.flatMap { geometry.hit(at: $0.x) }, .ram)
    }

    @MainActor
    func testDigitClassWidths() throws {
        _ = NSApplication.shared
        func reference(_ text: String, size: CGFloat) -> CGFloat {
            MenuBarImages.width(of: text, attributes: [.font: MenuBarImages.font(ofSize: size)])
        }
        func line(_ value: Int?, _ unit: String) -> CGFloat {
            guard let value else { return reference("—", size: 11) }
            let digits = value < 10 ? "8" : value < 100 ? "88" : value < 1000 ? "888" : "8888"
            return reference(digits + unit, size: 11)
        }
        for (input, total): (Int?, Int) in [(nil, 5), (9, 5), (105, 5), (10, 45), (99, 99), (100, 120), (1000, 1234)] {
            let image = WattsImage.image(for: .init(dcIn: input, systemTotal: total))
            XCTAssertEqual(image.size.width, max(line(input, "W"), line(total, "W")))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
            XCTAssertGreaterThan(bitmap.pixelsWide, 0)
        }
        for (cpu, gpu): (Int?, Int?) in [(nil, nil), (9, 9), (nil, 99), (105, 9), (65, 82), (100, 105), (1000, 1000)] {
            let image = TemperatureImage.image(for: .init(cpu: cpu, gpu: gpu))
            XCTAssertEqual(image.size.width, max(line(cpu, "°"), line(gpu, "°")))
            XCTAssertNotNil(image.tiffRepresentation)
        }
        for charge in [5, 50, 100] {
            let image = BatteryImage.image(for: charge, level: .normal)
            XCTAssertEqual(image.size.width, reference(charge < 10 ? "8%" : charge < 100 ? "88%" : "100%", size: 14))
            XCTAssertNotNil(image.tiffRepresentation)
        }
        for (reading, text): (FanReadout, String) in [
            (.off, "Off"), (.unavailable, "—"), (.running(rpm: 750, partial: false), "000"),
            (.running(rpm: 1234, partial: false), "0000"), (.running(rpm: 20000, partial: true), "00000")
        ] {
            XCTAssertEqual(FanImage.width(for: reading), FanImage.symbolSize + FanImage.symbolGap + reference(text, size: 11))
        }
        XCTAssertEqual(MenuBarImages.ceilToPixel(33.1, scale: 2), 33.5)
        XCTAssertEqual(MenuBarImages.ceilToPixel(33.5, scale: 2), 33.5)
        XCTAssertEqual(MenuBarImages.ceilToPixel(33.1, scale: 0), 34)
    }

    func testWidthHoldAndIndependentDeadlines() {
        var widths = MenuBarWidthStabilizer()
        let now = Date(timeIntervalSince1970: 100)
        for segment: MenuBarSegment in [.watts, .temperature, .battery, .fans] {
            XCTAssertEqual(widths.update(segment, required: 30, at: now), 30)
            XCTAssertEqual(widths.update(segment, required: 10, at: now), 30)
        }
        let later = now.addingTimeInterval(4)
        XCTAssertEqual(widths.update(.watts, required: 20, at: later), 30)
        XCTAssertEqual(widths.update(.fans, required: 40, at: later), 40)
        XCTAssertEqual(widths.update(.temperature, required: nil, at: later), 0)
        XCTAssertEqual(widths.update(.temperature, required: 10, at: later), 10)
        XCTAssertEqual(widths.nextShrinkDelay(at: later), 1)
        XCTAssertEqual(widths.update(.battery, required: 10, at: now.addingTimeInterval(4.99)), 30)
        XCTAssertEqual(widths.update(.battery, required: 10, at: now.addingTimeInterval(5)), 10)
        XCTAssertEqual(widths.nextShrinkDelay(at: now.addingTimeInterval(5)), 4)
        XCTAssertEqual(widths.update(.watts, required: 20, at: now.addingTimeInterval(9)), 20)
        XCTAssertNil(widths.nextShrinkDelay(at: now))
    }

    func testSymmetricClusterBoundaries() throws {
        for gap: CGFloat in [2, 7, 16] {
            let layout = MenuBarGroupLayout(segments: [.watts, .ramDot, .cpuDot, .gpuDot, .battery],
                                            widths: fixtureWidths, dotGap: gap)
            let watts = try XCTUnwrap(layout.frame(for: .watts))
            let battery = try XCTUnwrap(layout.frame(for: .battery))
            XCTAssertEqual(watts.minX, 0)
            XCTAssertEqual(layout.totalWidth, battery.maxX)
            XCTAssertEqual(layout.dotFrame.minX - watts.maxX, battery.minX - layout.dotFrame.maxX)
            XCTAssertEqual(layout.dotFrame.minX - watts.maxX, max(7, gap))
            XCTAssertEqual(layout.dotFrame.width, 27 + 2 * gap)
        }
    }

    func testGroupVisibilityCentersAndBoundaries() throws {
        let segments: [MenuBarSegment] = [.ramDot, .cpuDot, .gpuDot, .watts, .temperature, .battery, .fans]
        let metrics: [Metric] = [.ram, .cpu, .gpu, .energy, .thermal, .battery, .fans]
        let widths: [CGFloat] = [9, 9, 9, 29, 24, 38, 42]
        for mask in 0..<128 {
            func shown(_ i: Int) -> Bool { mask & (1 << i) != 0 }
            let dots = StatusDot.allCases.indices.reversed().filter(shown).map { StatusDot.allCases[$0] }
            let base = MenuBarGroupLayout(visibleDots: dots, showWatts: shown(3), showTemperature: shown(4),
                                          showBattery: shown(5), showFans: shown(6),
                                          widths: .init(watts: 29, temperature: 24, battery: 38, fans: 42))
            let expected = segments.indices.filter(shown).map { segments[$0] }
            XCTAssertEqual(base.items.map(\.segment), expected)
            for origin: CGFloat in [-1260.5, 0, 1920] {
                let layout = base.offsetBy(CGPoint(x: origin, y: 700))
                var x = origin
                for i in segments.indices {
                    guard shown(i) else {
                        XCTAssertNil(layout.center(for: metrics[i]))
                        continue
                    }
                    if x > origin { x += i >= 3 ? 7 : 4 }
                    let center = x + widths[i] / 2
                    XCTAssertEqual(layout.center(for: metrics[i]), center)
                    XCTAssertEqual(layout.hit(at: center), segments[i])
                    x += widths[i]
                }
                XCTAssertEqual(layout.totalWidth, x - origin)
                XCTAssertEqual(layout.hit(at: origin - 100), expected.first)
                XCTAssertEqual(layout.hit(at: x + 100), expected.last)
                XCTAssertNil(layout.hit(at: .nan))
                XCTAssertNil(layout.hit(at: .infinity))
                for (left, right) in zip(layout.items, layout.items.dropFirst()) {
                    let split = (left.frame.maxX + right.frame.minX) / 2
                    XCTAssertEqual(layout.hit(at: split.nextDown), left.segment)
                    XCTAssertEqual(layout.hit(at: split), right.segment)
                    XCTAssertEqual(layout.hit(at: right.frame.minX), right.segment)
                }
            }
        }
    }

    @MainActor
    func testGroupBitmapAndSyntheticClicks() throws {
        _ = NSApplication.shared
        let widths = fixtureWidths
        let layout = MenuBarGroupLayout(visibleDots: StatusDot.allCases, showWatts: true, showTemperature: true,
                                        showBattery: true, showFans: true, widths: widths, height: MenuBarImages.height)
        let image = MenuBarGroupImage.make(layout: layout, dots: .init(memory: 0, cpu: 100, gpu: 20),
                                           watts: .init(dcIn: 1000, systemTotal: 1234),
                                           temperature: .init(cpu: 1000, gpu: 1000),
                                           battery: .init(charge: 50, flow: .gaining),
                                           fans: .running(rpm: 20000, partial: true))
        XCTAssertFalse(image.isTemplate)
        XCTAssertEqual(image.size.width, layout.totalWidth)
        let content = 3 * cell - 4 + widths.watts + widths.temperature + widths.battery + widths.fans
        XCTAssertEqual(layout.totalWidth, content + 4 * 7)
        XCTAssertLessThan(layout.totalWidth, content + 4 * 16)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        let scale = CGFloat(bitmap.pixelsWide) / image.size.width
        func alpha(_ x: Int, _ y: Int) -> CGFloat {
            bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
        }
        let bounds = CGRect(origin: .zero, size: image.size)
        let synthetic = CGPoint(x: bounds.midX, y: bounds.midY)
        for (segment, frame) in layout.items {
            let pointer = CGPoint(x: frame.midX, y: frame.midY)
            let local = try XCTUnwrap(DotGeometry.preferredPoint(pointer: pointer, event: synthetic, in: bounds))
            XCTAssertEqual(layout.hit(at: local.x), segment)
            let columns = Int(frame.minX * scale)..<Int(frame.maxX * scale)
            XCTAssertTrue(columns.contains { x in (0..<bitmap.pixelsHigh).contains { alpha(x, $0) > 0 } })
        }
        for x in [cell / 2 - 2, 1.5 * cell - 2, 2.5 * cell - 2] {
            XCTAssertEqual(alpha(Int(x * scale), bitmap.pixelsHigh / 2), 1)
        }
        XCTAssertEqual(alpha(Int((cell - 2) * scale), bitmap.pixelsHigh / 2), 0)
    }

    @MainActor
    func testInterleavedDotAndReadoutLayoutAndRendering() throws {
        _ = NSApplication.shared
        let widths = MenuBarGroupLayout.Widths(watts: 29, temperature: 24, battery: 38, fans: 42)
        // Interleave dots and readouts: RAM, Power, CPU, GPU (adjacent dots!), Fans, Battery, Temp.
        let order: [Metric] = [.ram, .energy, .cpu, .gpu, .fans, .battery, .thermal]
        let gap: CGFloat = 8
        let dotGap: CGFloat = 4
        let dotWidth = StatusDot.diameter
        let layout = MenuBarGroupLayout(
            metrics: order,
            widths: widths,
            dotGap: dotGap,
            segmentGap: gap,
            height: MenuBarImages.height
        )

        XCTAssertEqual(layout.items.map(\.segment.metric), order)
        // Expected gaps:
        // RAM->Power (8), Power->CPU (8), CPU->GPU (4), GPU->Fans (8), Fans->Battery (8), Battery->Temp (8)
        let expectedTotal = 3 * dotWidth + dotGap + widths.watts + widths.fans + widths.battery + widths.temperature + 5 * gap
        XCTAssertEqual(layout.totalWidth, expectedTotal)
        XCTAssertEqual(layout.fullFrame, CGRect(x: 0, y: 0, width: expectedTotal, height: MenuBarImages.height))

        let cpuFrame = try XCTUnwrap(layout.frame(for: .cpuDot))
        let gpuFrame = try XCTUnwrap(layout.frame(for: .gpuDot))
        let wattsFrame = try XCTUnwrap(layout.frame(for: .watts))
        let ramFrame = try XCTUnwrap(layout.frame(for: .ramDot))
        XCTAssertEqual(wattsFrame.minX - ramFrame.maxX, gap)
        XCTAssertEqual(cpuFrame.minX - wattsFrame.maxX, gap)
        XCTAssertEqual(gpuFrame.minX - cpuFrame.maxX, dotGap)

        for (segment, frame) in layout.items {
            XCTAssertEqual(layout.center(for: segment.metric), frame.midX)
            XCTAssertEqual(layout.hit(at: frame.midX), segment)
        }

        // Verify bitmap renders pixels inside every interleaved segment frame.
        let image = MenuBarGroupImage.make(
            layout: layout,
            dots: .init(memory: 25, cpu: 60, gpu: 80),
            watts: .init(dcIn: 60, systemTotal: 25),
            temperature: .init(cpu: 55, gpu: 48),
            battery: .init(charge: 88, flow: .gaining),
            fans: .off
        )
        XCTAssertEqual(image.size.width, layout.totalWidth)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        let scale = CGFloat(bitmap.pixelsWide) / image.size.width
        for (_, frame) in layout.items {
            let columns = Int(frame.minX * scale)..<Int(frame.maxX * scale)
            XCTAssertTrue(columns.contains { x in
                (0..<bitmap.pixelsHigh).contains { (bitmap.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0 }
            })
        }
    }

    @MainActor
    func testUnifiedOrderDrivesGroupLayoutSwipeAndAccessibility() throws {
        let customOrder: [Metric] = [.fans, .ram, .energy, .battery, .cpu, .thermal, .gpu]
        let layout = MenuBarGroupLayout(metrics: customOrder, widths: fixtureWidths)

        // Menu bar segment order matches canonical metricOrder.
        XCTAssertEqual(layout.items.map(\.segment.metric), customOrder)

        // TabSwipe steps through the exact same order.
        for index in customOrder.indices.dropLast() {
            XCTAssertEqual(TabSwipe.target(from: customOrder[index], order: customOrder, step: 1), customOrder[index + 1])
            XCTAssertEqual(TabSwipe.target(from: customOrder[index + 1], order: customOrder, step: -1), customOrder[index])
        }

        // VoiceOver accessibility label enumerates segments in the exact same order.
        let label = MenuBarController.groupAccessibilityLabel(
            layout: layout,
            dots: .init(memory: 40, cpu: 20, gpu: 10),
            watts: .init(dcIn: 45, systemTotal: 15),
            temperature: .init(cpu: 61, gpu: 52),
            battery: .init(charge: 90, flow: .gaining),
            fans: .off
        )
        let tokens = [
            "Fans off",
            "RAM pressure indicator 40%",
            "45 watt in, 15 watt system",
            "battery 90 %",
            "CPU 20%",
            "processor 61 degrees, graphics 52 degrees",
            "GPU 10%"
        ]
        var cursor = label.startIndex
        for token in tokens {
            let range = try XCTUnwrap(label.range(of: token, range: cursor..<label.endIndex),
                                      "Expected '\(token)' after previous segment in '\(label)'")
            cursor = range.upperBound
        }
    }

    @MainActor
    func testCompactFanImageFitsOffTightly() throws {
        _ = NSApplication.shared
        let rect = CGRect(x: 0, y: 0, width: FanImage.width(for: .off), height: MenuBarImages.height)

        let readings: [FanReadout] = [.off, .running(rpm: 1200, partial: false),
                                      .running(rpm: 7826, partial: false),
                                      .running(rpm: 20000, partial: true), .unavailable]
        for reading in readings {
            XCTAssertEqual(FanImage.image(for: reading).size.width, FanImage.width(for: reading))
        }

        // For `.off`, symbol and `"Off"` sit tightly together with `symbolGap` and are centered in `rect`.
        let (symbolFrame, textFrame) = FanImage.layout(for: .off, in: rect)
        XCTAssertEqual(textFrame.minX - symbolFrame.maxX, FanImage.symbolGap, accuracy: 0.01)
        let leftMargin = symbolFrame.minX - rect.minX
        let rightMargin = rect.maxX - textFrame.maxX
        XCTAssertEqual(leftMargin, rightMargin, accuracy: 0.5)
        XCTAssertEqual(leftMargin, 0, accuracy: 0.01)
        XCTAssertLessThanOrEqual(textFrame.maxX, rect.maxX + 0.01)

        // Verify rendered `.off` bitmap has pixels in both symbolFrame and textFrame,
        // and does not leave an excessive blank gap between them.
        let image = FanImage.image(for: .off)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        let scale = CGFloat(bitmap.pixelsWide) / image.size.width
        func hasInk(in xRange: Range<Int>) -> Bool {
            xRange.contains { x in
                (0..<bitmap.pixelsHigh).contains { (bitmap.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0 }
            }
        }
        let symbolColumns = Int(symbolFrame.minX * scale)..<Int(symbolFrame.maxX * scale)
        let textColumns = Int(textFrame.minX * scale)..<Int(textFrame.maxX * scale)
        XCTAssertTrue(hasInk(in: symbolColumns))
        XCTAssertTrue(hasInk(in: textColumns))

        // Measure actual inked gap between rightmost symbol pixel and leftmost text pixel.
        let lastSymbolInk = symbolColumns.last { x in
            (0..<bitmap.pixelsHigh).contains { (bitmap.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0 }
        }
        let firstTextInk = textColumns.first { x in
            (0..<bitmap.pixelsHigh).contains { (bitmap.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0 }
        }
        let unwrappedFirstText = try XCTUnwrap(firstTextInk)
        let unwrappedLastSymbol = try XCTUnwrap(lastSymbolInk)
        let gapPt = CGFloat(unwrappedFirstText - unwrappedLastSymbol) / scale
        XCTAssertLessThan(gapPt, 6, "Fan glyph and 'Off' should sit tightly together without a wide empty gap")
    }

    @MainActor
    func testCompactItemOnScreenCheckAcrossDisplayChanges() {
        let primary = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let external = NSRect(x: -1920, y: 0, width: 1920, height: 1080)
        let dualScreens = [primary, external]

        // Full compact item (even with readouts-only, no dots) fits on primary and external displays.
        let readoutOnlyLayout = MenuBarGroupLayout(
            metrics: [.energy, .battery, .fans],
            widths: fixtureWidths
        )
        let expectedWidth = readoutOnlyLayout.totalWidth
        let onPrimary = NSRect(x: 1100, y: 878, width: expectedWidth, height: 22)
        let onExternal = NSRect(x: -400, y: 1058, width: expectedWidth, height: 22)

        XCTAssertTrue(MenuBarController.compactItemIsOnScreen(onPrimary, expectedWidth: expectedWidth, screens: dualScreens))
        XCTAssertTrue(MenuBarController.compactItemIsOnScreen(onExternal, expectedWidth: expectedWidth, screens: dualScreens))

        // After disconnecting the external display, the item positioned there is no longer on-screen.
        XCTAssertFalse(MenuBarController.compactItemIsOnScreen(onExternal, expectedWidth: expectedWidth, screens: [primary]))

        // Partially clipped right edge (e.g. behind notch or off-screen) fails the full-item check.
        let clippedRight = NSRect(x: primary.maxX - expectedWidth + 4, y: 878, width: expectedWidth, height: 22)
        XCTAssertFalse(MenuBarController.compactItemIsOnScreen(clippedRight, expectedWidth: expectedWidth, screens: dualScreens))

        // Clipped width (macOS shrunk status item) fails.
        let shrunk = NSRect(x: 1100, y: 878, width: expectedWidth - 2, height: 22)
        XCTAssertFalse(MenuBarController.compactItemIsOnScreen(shrunk, expectedWidth: expectedWidth, screens: dualScreens))

        // Nil frame or zero expected width fails.
        XCTAssertFalse(MenuBarController.compactItemIsOnScreen(nil, expectedWidth: expectedWidth, screens: dualScreens))
        XCTAssertFalse(MenuBarController.compactItemIsOnScreen(onPrimary, expectedWidth: 0, screens: dualScreens))
    }
}
