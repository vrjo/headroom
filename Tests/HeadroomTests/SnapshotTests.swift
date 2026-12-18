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
        // Deterministische Power-Zustände für die Sichtprüfung und Höhenparität.
        model.metric = .energy
        let previousListHeight = model.listHeight
        model.listHeight = 280
        let populatedRows: [ProcessPowerRow] = [
            ProcessPowerRow(
                identity: ProcessIdentity(pid: 40919, startedAtMicroseconds: 1),
                name: "node", appName: nil, watts: 7.988, icon: nil
            ),
            ProcessPowerRow(
                identity: ProcessIdentity(pid: 16739, startedAtMicroseconds: 2),
                name: "node", appName: nil, watts: 0.534, icon: nil
            ),
            ProcessPowerRow(
                identity: ProcessIdentity(pid: 55102, startedAtMicroseconds: 3),
                name: "Extremely Long Renderer Helper Process Name For Layout Verification",
                appName: "Antigravity", watts: 0.148, icon: nil
            ),
            ProcessPowerRow(
                identity: ProcessIdentity(pid: 78094, startedAtMicroseconds: 4),
                name: "Citrix Viewer", appName: nil, watts: 0.099, icon: nil
            )
        ] + (5...12).map { index in
            ProcessPowerRow(
                identity: ProcessIdentity(pid: pid_t(18300 + index), startedAtMicroseconds: Int64(index)),
                name: "Worker \(index)", appName: nil, watts: 0.08 - Double(index) * 0.005, icon: nil
            )
        }
        let powerStates: [(String, ProcessPowerSnapshot)] = [
            ("energy-measuring", ProcessPowerSnapshot(status: .measuring)),
            ("energy-empty", ProcessPowerSnapshot(status: .ready)),
            ("energy-unavailable", ProcessPowerSnapshot(status: .unavailable)),
            ("energy-populated", ProcessPowerSnapshot(
                status: .ready, rows: populatedRows, measuredIntervalSeconds: 3.0
            ))
        ]
        // Bei 12 Prozessen deckelt die kompakte Liste auf 4 Zeilen, damit die
        // anschließenden SMC-Systemwerte auch bei Standard-Listenhöhe sichtbar bleiben.
        XCTAssertGreaterThan(populatedRows.count, EnergyPanel.compactProcessLimit)
        func innerPanelHeight(for snapshot: ProcessPowerSnapshot) -> CGFloat {
            model.overrideProcessPowerForSnapshots(snapshot)
            let panel = NSHostingView(
                rootView: EnergyPanel(model: model)
                    .frame(width: 348)
                    .environment(\.colorScheme, .dark)
            )
            panel.layoutSubtreeIfNeeded()
            return panel.fittingSize.height
        }
        let compactHeight4 = innerPanelHeight(for: ProcessPowerSnapshot(
            status: .ready, rows: Array(populatedRows.prefix(EnergyPanel.compactProcessLimit)),
            measuredIntervalSeconds: 3.0
        ))
        let compactHeight12 = innerPanelHeight(for: ProcessPowerSnapshot(
            status: .ready, rows: populatedRows, measuredIntervalSeconds: 3.0
        ))
        // Zwölf Prozesse wachsen im Standardzustand höchstens um den „Show all“-Knopf.
        XCTAssertLessThanOrEqual(compactHeight12 - compactHeight4, 30)
        // Die kompakte Prozessliste (4 Zeilen + Kopf + Knopf ≈ 160 pt) lässt bei 280 pt
        // Standard-Listenhöhe genug Raum für den anschließenden SMC-Abschnitt POWER.
        let emptyHeight = innerPanelHeight(for: ProcessPowerSnapshot(status: .ready))
        XCTAssertLessThanOrEqual(compactHeight12 - emptyHeight, 145)
        for (shotName, snapshot) in powerStates {
            model.overrideProcessPowerForSnapshots(snapshot)
            let powerSize = try render(PopoverView(model: model), name: shotName, into: output)
            XCTAssertEqual(powerSize.width, 384, shotName)
            if previousListHeight == 280 {
                XCTAssertEqual(powerSize, baseline, shotName)
            }
        }
        model.listHeight = previousListHeight
        let restoredSize = try render(PopoverView(model: model), name: "energy-populated-default", into: output)
        XCTAssertEqual(restoredSize, baseline, "energy-populated-default")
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
