import AppKit
import SwiftUI
import XCTest
@testable import Headroom

final class ToolWordmarkTests: XCTestCase {
    @MainActor
    func testWorkMarkerMovesAndHonorsReduceMotionWithoutChangingBounds() throws {
        _ = NSApplication.shared

        for scheme in [ColorScheme.dark, .light] {
            func wordmark(working: Bool, reduceMotion: Bool) -> some View {
                ToolWordmark(name: "Codex", color: Color(red: 0.06, green: 0.64, blue: 0.50),
                             working: working, reduceMotionOverride: reduceMotion)
                    .fixedSize()
                    .frame(width: AgentColumns.tool, alignment: .leading)
                    .environment(\.colorScheme, scheme)
            }

            let host = NSHostingView(rootView: wordmark(working: false, reduceMotion: false))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 32),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            window.orderFrontRegardless()
            defer { window.orderOut(nil) }

            func layout() {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                host.layoutSubtreeIfNeeded()
            }

            layout()
            let label = try XCTUnwrap(wordmarkLabel(in: host))
            let layer = try XCTUnwrap(label.layer)
            let bounds = label.bounds
            let layerBounds = layer.bounds
            let intrinsicSize = label.intrinsicContentSize
            let tint = label.textColor
            let plainLabel = NSTextField(labelWithString: label.stringValue)
            plainLabel.font = label.font
            XCTAssertEqual(intrinsicSize, plainLabel.intrinsicContentSize)
            XCTAssertGreaterThan(bounds.width, 0)
            XCTAssertLessThanOrEqual(bounds.width, AgentColumns.tool)
            XCTAssertTrue(label.track.isHidden)

            for (working, reduceMotion) in [(true, false), (true, true), (true, false), (false, false)] {
                host.rootView = wordmark(working: working, reduceMotion: reduceMotion)
                layout()
                XCTAssertTrue(wordmarkLabel(in: host) === label)
                XCTAssertEqual(label.bounds, bounds)
                XCTAssertEqual(layer.bounds, layerBounds)
                XCTAssertEqual(label.intrinsicContentSize, intrinsicSize)
                XCTAssertEqual(label.textColor, tint)
                XCTAssertEqual(layer.opacity, 1)
                XCTAssertNil(layer.animation(forKey: "work"))
                XCTAssertEqual(label.track.isHidden, !working)
                XCTAssertEqual(label.runner.isHidden, !working || reduceMotion)

                if working && !reduceMotion {
                    let sweep = try XCTUnwrap(label.runner.animation(forKey: "work") as? CABasicAnimation)
                    XCTAssertEqual(sweep.keyPath, "position.x")
                    let from = try XCTUnwrap(sweep.fromValue as? NSNumber).doubleValue
                    let to = try XCTUnwrap(sweep.toValue as? NSNumber).doubleValue
                    XCTAssertGreaterThanOrEqual(to - from, 12)
                    XCTAssertTrue(sweep.autoreverses)
                    XCTAssertTrue(sweep.repeatCount.isInfinite)
                } else {
                    XCTAssertNil(label.runner.animation(forKey: "work"))
                    if working {
                        XCTAssertEqual(label.track.backgroundColor?.alpha, 1)
                        XCTAssertEqual(label.track.bounds.height, 2)
                    }
                }
            }

            host.rootView = wordmark(working: true, reduceMotion: false)
            layout()
            let sweep = try XCTUnwrap(label.runner.animation(forKey: "work") as? CABasicAnimation)
            let from = try XCTUnwrap(sweep.fromValue as? NSNumber).doubleValue
            let to = try XCTUnwrap(sweep.toValue as? NSNumber).doubleValue
            XCTAssertEqual(sweep.timingFunction, CAMediaTimingFunction(name: .linear))
            let output = ProcessInfo.processInfo.environment["HEADROOM_WORDMARK_RASTERS"]
            var rasters: [NSBitmapImageRep] = []
            for phase in [0.2, 0.8] {
                // AppKit caches model-layer geometry. Sample the linear sweep at
                // explicit times so the raster also works without a screen.
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                label.runner.position.x = from + phase * (to - from)
                CATransaction.commit()
                let bitmap = try XCTUnwrap(label.bitmapImageRepForCachingDisplay(in: bounds))
                label.cacheDisplay(in: bounds, to: bitmap)
                rasters.append(bitmap)
                if let output {
                    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath: output)
                        .appendingPathComponent("\(scheme)-\(Int(phase * 100)).png"))
                }
            }
            let first = rasters[0]
            let last = rasters[1]
            let changedRows = (0..<first.pixelsHigh).filter { y in
                (0..<first.pixelsWide).contains { x in
                    first.colorAt(x: x, y: y) != last.colorAt(x: x, y: y)
                }
            }
            let markerPixels = Int(ceil(label.track.bounds.height * CGFloat(first.pixelsHigh) / bounds.height))
            XCTAssertFalse(changedRows.isEmpty)
            XCTAssertTrue(changedRows.allSatisfy { $0 >= first.pixelsHigh - markerPixels })
        }
    }

    @MainActor
    private func wordmarkLabel(in view: NSView) -> ToolWordmark.Label? {
        if let label = view as? ToolWordmark.Label { return label }
        return view.subviews.lazy.compactMap { self.wordmarkLabel(in: $0) }.first
    }
}
