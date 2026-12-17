import XCTest
import SwiftUI
import AppKit
@testable import Headroom

/// Zeichnet die Oberfläche als Bilder — für die Sichtprüfung und für die Bilder im README.
///
/// **Läuft nur auf Wunsch** und nur mit einem eigenen Home-Verzeichnis, damit das Modell
/// weder die echten Verlaufsdateien noch die Einstellungen des laufenden Programms
/// berührt:
///
///     HOME=/tmp/headroom-home CFFIXED_USER_HOME=/tmp/headroom-home \
///         HEADROOM_SNAPSHOTS=/tmp/shots swift test --filter SnapshotTests
///
/// Wer echte Kurven sehen will, kopiert vorher die Dateien aus
/// `~/Library/Application Support/Headroom/` in das neue Home.
final class SnapshotTests: XCTestCase {
    @MainActor
    func testRenderSurfaces() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["HEADROOM_SNAPSHOTS"],
              let home = environment["CFFIXED_USER_HOME"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS and CFFIXED_USER_HOME to render snapshots.")
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Schutz der echten Daten: ohne umgelenktes Home wird nichts angefasst.
        let resolvedHome = URL(fileURLWithPath: home).resolvingSymlinksInPath().path
        guard support.resolvingSymlinksInPath().path.hasPrefix(resolvedHome) else {
            throw XCTSkip("Application Support (\(support.path)) is not under CFFIXED_USER_HOME — refusing to run.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)

        _ = NSApplication.shared
        let model = MonitorModel.shared
        let service = SimulatedFanService()
        let fans = FanController(service: service)
        await fans.tick()?.value
        XCTAssertEqual(fans.status?.confirmedAuto, true)
        var controls: some View {
            FanControlView(model: model, settings: false, fans: fans)
                .padding().frame(width: 384).background(Color.black)
                .environment(\.colorScheme, .dark)
        }
        try render(controls, name: "fans-connected-auto", into: output)
        service.state = SimulatedFanService.settling(6212)
        await fans.tick()?.value
        XCTAssertEqual(fans.status?.confirmedSettling, 6212)
        XCTAssertTrue(fans.busy)
        try render(controls, name: "fans-connected-settling", into: output)
        service.state = SimulatedFanService.snapshot(6212)
        await fans.tick()?.value
        XCTAssertEqual(fans.status?.confirmedManual, 6212)
        try render(controls, name: "fans-connected-manual", into: output)

        model.popoverOpened()
        model.programsExpanded = true
        settle(4)

        var baseline: NSSize?
        for metric in Metric.allCases {
            model.metric = metric
            settle(metric == .thermal ? 6 : 2)
            let size = try render(PopoverView(model: model), name: metric.rawValue, into: output)
            if baseline == nil { baseline = size }
            XCTAssertEqual(size.width, 384)
            XCTAssertEqual(size, baseline, metric.rawValue)
            let pinned = try render(PopoverView(model: model, floating: true),
                                    name: "floating-" + metric.rawValue, into: output)
            XCTAssertEqual(pinned, size, "Floating " + metric.rawValue)
        }
        model.metric = .ram
        model.page = .settings
        settle(1)
        try render(PopoverView(model: model), name: "settings", into: output)
        model.page = .explanation
        settle(1)
        try render(PopoverView(model: model), name: "explanation", into: output)
        model.page = .main
        model.popoverClosed()
    }

    @MainActor
    private func settle(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    @MainActor
    @discardableResult
    private func render<V: View>(_ view: V, name: String, into directory: String) throws -> NSSize {
        let host = NSHostingView(rootView: view)
        host.sizingOptions = [.intrinsicContentSize]
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 384, height: 800),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.intrinsicContentSize
        window.setContentSize(NSSize(width: max(size.width, 384), height: max(size.height, 100)))
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        return host.bounds.size
    }
}
