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
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Headroom"
        let file = support.appendingPathComponent(name).appendingPathComponent("pressure.json")
        // A fresh isolated home gets ten minutes of simulated points. Preserve
        // any existing data supplied for a real-history snapshot.
        let seed = !FileManager.default.fileExists(atPath: file.path)
        if seed {
            let start = Date().addingTimeInterval(-604)
            let points = (0..<150).map { i -> MemorySample in
                var point = MemorySample(time: start.addingTimeInterval(Double(i * 4)), total: 1024,
                                         appMemory: 512, wired: 120, compressed: 20, cachedFiles: 50,
                                         free: 256, fileBacked: 100, swapTotal: 0, swapUsed: 0,
                                         swapRate: 0, level: .normal)
                if i == 60 {
                    let gib: UInt64 = 1 << 30
                    point.total = 16 * gib
                    point.free = gib
                    point.fileBacked = 2 * gib
                    point.wired = 4 * gib
                    point.compressed = 3 * gib
                    point.appMemory = 6 * gib
                    point.swapTotal = 2 * gib
                    point.swapUsed = gib
                    point.swapRate = 24 * 1_048_576
                    point.level = .critical
                }
                point.fan1RPM = (70..<82).contains(i) ? nil : max(0, 3200 - 100 * abs(50 - i))
                point.fan2RPM = max(0, 4100 - 100 * abs(60 - i))
                return point
            }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(points).write(to: file, options: .withoutOverwriting)
        }
        let model = MonitorModel.shared
        if seed {
            XCTAssertEqual(model.fanHistory.first?.first, 0)
            XCTAssertEqual(try XCTUnwrap(model.fanHistory.dropFirst(60).first).second, 4100)
            XCTAssertNotEqual(model.currentFanReading?.time, model.history.last?.time)
        }
        let scenarios: [(String, [(Int?, Int?)])] = [
            ("off", [(0, 0), (0, 0), (0, 0)]),
            ("single", [(0, nil), (1200, nil), (0, nil)]),
            ("mixed", [(0, 0), (1200, 3100), (nil, 2100), (2300, nil), (0, 0)]),
            ("missing-current", [(0, 0), (2100, 3300), (nil, nil)]),
            ("unavailable", [(nil, nil), (nil, nil)])
        ]
        for (name, speeds) in scenarios {
            let points = speeds.enumerated().map { index, pair in
                FanReading(time: Date(timeIntervalSince1970: 1600000000 + Double(index * 32)),
                           first: pair.0, second: pair.1)
            }
            let trace = FanTrace(points: points, historyPointInterval: 32, hoverIndex: .constant(nil),
                                 marker: name == "mixed" ? 1 : nil, pinned: name == "mixed", togglePin: { _ in })
                .frame(width: 348, height: 204).padding(18).background(Nebula.void)
            try render(trace, name: "fans-" + name, into: output)
        }

        model.popoverOpened()
        model.programsExpanded = true
        try await Task.sleep(for: .seconds(4))

        var baseline: NSSize?
        var baselineChromeHeight: CGFloat?
        for metric in Metric.allCases {
            model.metric = metric
            try await Task.sleep(for: .seconds(metric == .thermal ? 6 : 2))
            let size = try render(PopoverView(model: model), name: metric.rawValue, into: output)
            let chromeHeight = size.height - model.effectiveListHeight
            if baseline == nil {
                baseline = size
                baselineChromeHeight = chromeHeight
            }
            XCTAssertEqual(size.width, 384)
            XCTAssertEqual(chromeHeight, try XCTUnwrap(baselineChromeHeight), accuracy: 0.5, metric.rawValue)
            let pinned = try render(PopoverView(model: model, floating: true),
                                    name: "floating-" + metric.rawValue, into: output)
            XCTAssertEqual(pinned, size, "Floating " + metric.rawValue)
        }
        if seed {
            model.metric = .ram
            model.togglePin(at: 60)
            let selected = model.history[try XCTUnwrap(model.pinnedIndex)]
            XCTAssertEqual(selected.used, 13 << 30)
            XCTAssertNotEqual(selected.used, model.sample.used)
            XCTAssertEqual(selected.level, .critical)
            XCTAssertEqual(selected.swapRate, 24 * 1_048_576)
            // Check the three header lines and the held timestamp over the chart.
            let ramHeld = try render(PopoverView(model: model), name: "ram-held", into: output)
            XCTAssertEqual(ramHeld, baseline)
            model.togglePin(at: nil)

            model.metric = .fans
            let recorded = model.fanHistory
            model.togglePin(at: 0)
            let stopped = try render(PopoverView(model: model), name: "fans-held-off", into: output)
            XCTAssertEqual(stopped.width, 384)
            XCTAssertEqual(stopped.height - model.effectiveListHeight, try XCTUnwrap(baselineChromeHeight), accuracy: 0.5)
            model.togglePin(at: nil)
            model.togglePin(at: 60)
            XCTAssertEqual(model.pinnedIndex, 60)
            XCTAssertNil(model.timeline)
            let held = try render(PopoverView(model: model), name: "fans-held", into: output)
            XCTAssertEqual(held.width, 384)
            XCTAssertEqual(held.height - model.effectiveListHeight, try XCTUnwrap(baselineChromeHeight), accuracy: 0.5)
            model.togglePin(at: nil)
            XCTAssertFalse(model.pinned)
            model.page = .settings
            model.showFans = true
            model.showFans = false
            model.popoverClosed()
            XCTAssertNil(model.menuBar.fans)
            model.popoverOpened()
            model.metric = .ram
            model.metric = .fans
            XCTAssertEqual(model.fanHistory, recorded)
            let saved = try JSONDecoder().decode([MemorySample].self, from: Data(contentsOf: file))
            XCTAssertEqual(saved.map(\.fanReading), recorded)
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
            XCTAssertEqual(powerSize.height - model.effectiveListHeight,
                           try XCTUnwrap(baselineChromeHeight), accuracy: 0.5, shotName)
        }
        model.listHeight = previousListHeight
        let restoredSize = try render(PopoverView(model: model), name: "energy-populated-default", into: output)
        XCTAssertEqual(restoredSize.width, 384, "energy-populated-default")
        XCTAssertEqual(restoredSize.height - model.effectiveListHeight,
                       try XCTUnwrap(baselineChromeHeight), accuracy: 0.5, "energy-populated-default")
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
