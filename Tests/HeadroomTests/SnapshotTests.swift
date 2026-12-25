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
        var seededLastTime: Date?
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
            seededLastTime = points.last?.time
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(points).write(to: file, options: .withoutOverwriting)
            // Also seed a RAM timeline snapshot matching sample 60 so ram-held exercises
            // historical rows (not unobserved) and verifies overlapping ID + exited app rendering.
            let timelineURL = support.appendingPathComponent(name).appendingPathComponent("timeline.json")
            if !FileManager.default.fileExists(atPath: timelineURL.path) {
                let recorder = TimelineRecorder(fileURL: timelineURL)
                let scrubSnapshots: [(Int, [(String, String, UInt64, pid_t)])] = [
                    (20, [
                        ("com.apple.Safari", "Safari", 4_200_000_000, 9011),
                        ("com.microsoft.VSCode", "Code", 3_100_000_000, 9012),
                        ("com.apple.dt.Xcode", "Xcode", 2_400_000_000, 9013),
                        ("com.apple.Terminal", "Terminal", 900_000_000, 9014)
                    ]),
                    (40, [
                        ("com.apple.dt.Xcode", "Xcode", 6_800_000_000, 9021),
                        ("com.apple.Safari", "Safari", 4_900_000_000, 9022),
                        ("com.microsoft.VSCode", "Code", 3_400_000_000, 9023),
                        ("com.apple.Terminal", "Terminal", 1_100_000_000, 9024)
                    ]),
                    (60, [
                        ("com.apple.Safari", "Safari", 9_500_000_000, 9001),
                        ("com.example.exited", "Historical Only App", 1_200_000_000, 9002)
                    ]),
                    (85, [
                        ("com.microsoft.VSCode", "Code", 5_600_000_000, 9031),
                        ("com.apple.Safari", "Safari", 4_100_000_000, 9032),
                        ("com.apple.dt.Xcode", "Xcode", 3_300_000_000, 9033),
                        ("com.apple.Preview", "Preview", 1_400_000_000, 9034)
                    ]),
                    (110, [
                        ("com.apple.Safari", "Safari", 3_800_000_000, 9041),
                        ("com.apple.Preview", "Preview", 2_900_000_000, 9042),
                        ("com.microsoft.VSCode", "Code", 2_200_000_000, 9043),
                        ("com.apple.Terminal", "Terminal", 850_000_000, 9044)
                    ]),
                    (130, [
                        ("com.apple.dt.Xcode", "Xcode", 4_400_000_000, 9051),
                        ("com.microsoft.VSCode", "Code", 3_600_000_000, 9052),
                        ("com.apple.Safari", "Safari", 2_700_000_000, 9053),
                        ("com.apple.Terminal", "Terminal", 700_000_000, 9054)
                    ])
                ]
                for (idx, entries) in scrubSnapshots {
                    let groups = entries.map { id, appName, footprint, pid in
                        AppGroup(
                            id: id,
                            name: appName,
                            processes: [ProcessEntry(
                                identity: ProcessIdentity(pid: pid, startedAtMicroseconds: 1),
                                name: appName, path: "/Applications/\(appName).app/Contents/MacOS/\(appName)",
                                footprint: footprint, cpuPercent: 0, uid: getuid(), ppid: 1, killable: true
                            )]
                        )
                    }
                    recorder.record(groups, context: "ram-system:false-team:true", at: points[idx].time)
                }
                recorder.save(synchronously: true)
            }
        }
        let model = MonitorModel.shared
        if seed {
            XCTAssertEqual(model.fanHistory.first?.first, 0)
            XCTAssertEqual(try XCTUnwrap(model.fanHistory.dropFirst(60).first).second, 4100)
            XCTAssertNotEqual(model.currentFanReading?.time, seededLastTime)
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
            let trace = FanTrace(points: points, historyPointInterval: 32,
                                 marker: name == "mixed" ? 1 : nil,
                                 inspection: name == "mixed" ? .historical(points[1].time, points[1].time) : .live,
                                 pinned: name == "mixed",
                                 inspect: { _ in },
                                 togglePin: { _ in })
                .frame(width: 348, height: 204).padding(18).background(Nebula.void)
            try render(trace, name: "fans-" + name, into: output)
        }

        model.popoverOpened()
        model.programsExpanded = true
        try await Task.sleep(for: .seconds(4))

        // Uniform compact height matching Settings (600 pt -> 768×1200 px @ 2x) across all 8 views.
        let targetCompactHeight: CGFloat = FloatingWindow.clampedSecondaryHeight(preferred: 600)
        model.metric = .ram
        let probeHost = NSHostingView(rootView: PopoverView(model: model))
        probeHost.layoutSubtreeIfNeeded()
        let initialChrome = probeHost.fittingSize.height - model.effectiveListHeight
        let savedListHeight = model.listHeight
        model.listHeight = max(MonitorModel.minimumListHeight, targetCompactHeight - initialChrome)
        defer { model.listHeight = savedListHeight }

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
            XCTAssertEqual(size.height, targetCompactHeight, accuracy: 2.0, metric.rawValue)
            XCTAssertEqual(chromeHeight, try XCTUnwrap(baselineChromeHeight), accuracy: 0.5, metric.rawValue)
            let pinned = try render(PopoverView(model: model, floating: true),
                                    name: "floating-" + metric.rawValue, into: output)
            XCTAssertEqual(pinned, size, "Floating " + metric.rawValue)
        }
        if seed {
            model.metric = .ram
            // Scrub smoothly backwards in time from live toward earlier history
            let scrubIndices = [138, 132, 126, 120, 114, 108, 102, 96, 90, 84, 78, 72, 66, 60, 52, 44, 36, 28, 20]
            for (step, scrubIndex) in scrubIndices.enumerated() {
                model.togglePin(at: scrubIndex)
                let scrubSize = try render(PopoverView(model: model), name: String(format: "ram-scrub-%02d", step), into: output)
                XCTAssertEqual(scrubSize, baseline)
                model.togglePin(at: nil)
            }
            model.togglePin(at: 60)
            let selected = model.history[try XCTUnwrap(model.pinnedIndex)]
            XCTAssertEqual(selected.used, 13 << 30)
            XCTAssertNotEqual(selected.used, model.sample.used)
            XCTAssertEqual(selected.level, .critical)
            XCTAssertEqual(selected.swapRate, 24 * 1_048_576)
            // Check the held time in the header, the RAM totals over the chart, and that
            // switching a hosted PopoverView from live RAM to historical RAM renders historical
            // rows with zero Quit / Quit all accessibility controls.
            XCTAssertFalse(model.allowsProcessActions)
            if case .historical(_, let state) = model.ramTimelineInspection {
                XCTAssertTrue(state.rows.contains { $0.id == "com.example.exited" && $0.bytes == 1_200_000_000 })
            } else {
                XCTFail("Expected seeded historical RAM timeline at sample 60")
            }
            let ramHeld = try render(PopoverView(model: model), name: "ram-held", into: output)
            XCTAssertEqual(ramHeld, baseline)
            try verifyHostedReadOnlyTransition(model: model, historicalIndex: 60)
            for metric in [Metric.cpu, .gpu, .energy, .thermal, .fans, .ram] {
                model.metric = metric
                XCTAssertEqual(model.pinnedIndex, 60)
                XCTAssertFalse(model.allowsProcessActions)
                let size = try render(PopoverView(model: model, floating: true),
                                      name: metric.rawValue + "-held-floating", into: output)
                XCTAssertEqual(size, baseline, metric.rawValue)
            }
            model.programsExpanded = false
            let closed = try render(PopoverView(model: model), name: "ram-held-collapsed", into: output)
            model.stepInspection(by: -1)
            XCTAssertEqual(model.pinnedIndex, 59)
            XCTAssertFalse(model.programsExpanded)
            model.releaseTimeline()
            let live = try render(PopoverView(model: model), name: "ram-live-collapsed", into: output)
            XCTAssertEqual(closed, live)
            model.programsExpanded = true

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
        } else if environment["HEADROOM_REAL_SCRUB"] == "1", model.history.count >= 30 {
            model.metric = .ram
            let total = model.history.count
            let startIdx = max(0, total - 3)
            let endIdx = max(0, total / 8)
            let steps = 19
            for step in 0..<steps {
                let frac = Double(step) / Double(steps - 1)
                let idx = Int(round(Double(startIdx) - frac * Double(startIdx - endIdx)))
                model.togglePin(at: idx)
                _ = try render(PopoverView(model: model), name: String(format: "ram-real-scrub-%02d", step), into: output)
                model.togglePin(at: nil)
            }
            // Pick the highest-pressure moment in the middle of real history for ram-history.png
            let searchRange = (total / 6)..<(total - total / 6)
            let peakIdx = searchRange.max(by: { model.history[$0].used < model.history[$1].used }) ?? (total / 2)
            model.togglePin(at: peakIdx)
            _ = try render(PopoverView(model: model), name: "ram-real-held", into: output)
            model.togglePin(at: nil)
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
        model.menuBarItemSpacing = 10
        model.menuBarDotSpacing = 2
        model.dotHoverPreviewEnabled = true
        model.dotHoverAnimationDuration = 0.10
        model.settingsScrollTarget = "hoverPreview"
        model.page = .settings
        settle(1)
        let settingsSize = try render(PopoverView(model: model), name: "settings", into: output)
        XCTAssertEqual(settingsSize.width, 384, "settings")
        XCTAssertEqual(settingsSize.height, targetCompactHeight, accuracy: 2.0, "settings")
        model.settingsScrollTarget = nil
        model.page = .explanation
        settle(1)
        let explanationSize = try render(PopoverView(model: model), name: "explanation", into: output)
        XCTAssertEqual(explanationSize.width, 384, "explanation")
        XCTAssertEqual(explanationSize.height, targetCompactHeight, accuracy: 2.0, "explanation")
        model.page = .main
        model.popoverClosed()
    }

    @MainActor
    private func verifyHostedReadOnlyTransition(model: MonitorModel, historicalIndex: Int) throws {
        func snapshotBytes(_ host: NSHostingView<PopoverView>) throws -> Data {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        }

        let host = NSHostingView(rootView: PopoverView(model: model))
        host.sizingOptions = [.intrinsicContentSize]
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 384, height: 800),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.setContentSize(NSSize(width: 384, height: max(host.intrinsicContentSize.height, 400)))

        // Use the seeded overlapping group even if the host denies process enumeration.
        // Keep timer-driven scans successful during the off-screen run loop as well.
        let readRecords = model.scanner.readRecords
        model.scanner.readRecords = { [] }
        defer { model.scanner.readRecords = readRecords }
        let safari = AppGroup(id: "com.apple.Safari", name: "Safari", processes: [
            ProcessEntry(identity: .init(pid: 200_001, startedAtMicroseconds: 1), name: "Safari",
                         path: "", footprint: 600_000_000, cpuPercent: 0, uid: getuid(), ppid: 1, killable: true)
        ])
        // 1. Live mode allows actions and renders live rows.
        model.releaseTimeline()
        model.finishProcessScan([safari], at: Date())
        XCTAssertTrue(model.allowsProcessActions)
        XCTAssertTrue(model.canTerminate(safari))
        XCTAssertEqual(model.visibleGroups.first?.id, safari.id)
        let livePNG = try snapshotBytes(host)
        let liveSize = host.intrinsicContentSize

        // 2. Pin historical RAM snapshot on the SAME NSHostingView -> switches from ram-live
        // to ram-history with overlapping ID (com.apple.Safari) and exited app, no height jump.
        model.finishProcessScan([safari], at: Date())
        model.togglePin(at: historicalIndex)
        XCTAssertFalse(model.allowsProcessActions)
        XCTAssertFalse(model.canTerminate(safari))
        guard case .historical(_, let state) = model.ramTimelineInspection else {
            return XCTFail("Expected historical RAM inspection")
        }
        XCTAssertTrue(state.rows.contains { $0.id == "com.apple.Safari" && $0.bytes == 9_500_000_000 && !$0.isGone })
        XCTAssertTrue(state.rows.contains { $0.id == "com.example.exited" && $0.isGone })
        let historyPNG = try snapshotBytes(host)
        XCTAssertNotEqual(livePNG, historyPNG, "Hosted PopoverView must visually switch from live to historical RAM rows")
        XCTAssertEqual(host.intrinsicContentSize.height, liveSize.height, accuracy: 0.5,
                       "Entering historical RAM mode must not jump window height")

        // 3. Pin an unobserved gap -> read-only, zero height jump, distinct visual output.
        model.releaseTimeline()
        model.togglePin(.unobserved(Date().addingTimeInterval(-90)))
        XCTAssertFalse(model.allowsProcessActions)
        let gapPNG = try snapshotBytes(host)
        XCTAssertNotEqual(livePNG, gapPNG, "Hosted PopoverView must visually switch from live to unobserved RAM state")
        XCTAssertEqual(host.intrinsicContentSize.height, liveSize.height, accuracy: 0.5,
                       "Entering unobserved gap must not jump window height")

        // Restore pinned historical state for caller.
        model.releaseTimeline()
        model.togglePin(at: historicalIndex)
    }

    /// Standalone ActivityHistoryList layout & formatting verification (does not touch MonitorModel.shared).
    @MainActor
    func testActivityHistoryListRendering() throws {
        _ = NSApplication.shared
        let sampleTime = Date()
        for (metric, mode) in [(Metric.cpu, nil as ActivityHistory.Snapshot.PowerMode?),
                               (.gpu, nil),
                               (.energy, .estimatedSystemAllocation)] {
            let snap = ActivityHistory.Snapshot(
                requestedTime: sampleTime,
                observedTime: sampleTime.addingTimeInterval(-6),
                rows: [ActivityHistory.Row(id: "app.a", name: "Safari", value: 12.4)],
                intervalSeconds: 30,
                powerMode: mode
            )
            let view = ActivityHistoryList(metric: metric, inspection: .historical(sampleTime, snap))
                .frame(width: 348)
                .padding(12)
                .background(Nebula.void)
                .environment(\.colorScheme, .dark)
            let activityHost = NSHostingView(rootView: view)
            activityHost.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(activityHost.fittingSize.height, 40)
            if let dir = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] {
                try render(view, name: "activity-history-\(metric.rawValue)", into: dir)
            }
        }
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
