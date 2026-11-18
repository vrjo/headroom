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
///     … swift test --filter SnapshotTests/testRenderMenuBarDots   (nur die Menüleisten-Punkte)
///
/// Wer echte Kurven sehen will, kopiert vorher die Dateien aus
/// `~/Library/Application Support/Headroom/` in das neue Home.
final class SnapshotTests: XCTestCase {
    @MainActor
    func testRenderSurfaces() throws {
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
        model.popoverOpened()
        model.programsExpanded = true
        settle(4)

        for metric in Metric.allCases {
            model.metric = metric
            settle(metric == .thermal ? 6 : 2)
            try render(PopoverView(model: model), name: metric.rawValue, into: output)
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
    func testRenderLightweightSettings() throws {
        let output = try snapshotOutput()
        _ = NSApplication.shared
        let model = MonitorModel.shared
        let savedMode = model.lightweightMode
        let savedPage = model.page
        model.popoverOpened()
        defer {
            model.lightweightMode = savedMode
            model.page = savedPage
            model.popoverClosed()
        }

        model.page = .settings
        model.lightweightMode = false
        settle(1)
        try render(PopoverView(model: model), name: "settings-lightweight-off", into: output)
        model.lightweightMode = true
        settle(1)
        try render(PopoverView(model: model), name: "settings-lightweight-on", into: output)
    }

    @MainActor
    func testRenderLightweightCharts() throws {
        let output = try snapshotOutput()
        _ = NSApplication.shared
        let model = MonitorModel.shared
        let savedMode = model.lightweightMode
        let savedMetric = model.metric
        let savedExpanded = model.programsExpanded
        let savedPage = model.page
        let savedConfirming = model.confirmingQuitAll
        let savedListHeight = model.listHeight
        model.popoverOpened()
        defer {
            model.popoverClosed()
            model.lightweightMode = savedMode
            model.metric = savedMetric
            model.programsExpanded = savedExpanded
            model.page = savedPage
            model.confirmingQuitAll = savedConfirming
            model.listHeight = savedListHeight
        }

        model.page = .main
        model.confirmingQuitAll = false
        model.listHeight = MonitorModel.minimumListHeight
        model.programsExpanded = true
        settle(4)
        var heights: [String: CGFloat] = [:]
        for lightweight in [false, true] {
            for metric in [Metric.ram, .cpu, .gpu, .energy, .battery, .thermal] {
                model.lightweightMode = lightweight
                model.metric = metric
                settle(metric == .thermal ? 6 : 2)
                let size = try render(PopoverView(model: model),
                                      name: "lightweight-\(lightweight ? "on" : "off")-\(metric.rawValue)", into: output)
                heights["\(lightweight)-\(metric.rawValue)"] = size.height
            }
        }
        XCTAssertEqual(Set(heights.values).count, 1, "\(heights)")
    }

    private func snapshotOutput() throws -> String {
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
        return output
    }

    /// Die Punkte der Menüleiste in Verlaufsfarben, hell und dunkel – ohne Modell, ohne Home.
    @MainActor
    func testRenderMenuBarDots() throws {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let loads: [Double] = [0, 0.3, 0.6, 0.8, 1.0]
        for (name, dark) in [("dark", true), ("light", false)] {
            for load in loads {
                let step = LoadStep.step(for: load)
                try writeDots(StatusDot.image(for: [step, step]), dark: dark,
                              to: "\(output)/dots-\(name)-\(String(format: "%.1f", load)).png")
            }
            try writeDots(StatusDot.image(for: (0..<LoadStep.count).map { Optional($0) }), dark: dark,
                          to: "\(output)/dots-\(name)-ramp.png")
        }
    }

    /// Das Dashboard „This Mac“ in allen Zuständen – feste Chats, ohne Modell und ohne Home.
    @MainActor
    func testRenderAgentsDashboard() throws {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared

        let gib: UInt64 = 1_073_741_824
        let mib: UInt64 = 1_048_576
        func chat(_ id: String, _ kind: AgentChat.Kind, project: String?, title: String, status: AgentStatus?,
                  mib size: UInt64, cpu: Double, activity: AgentActivity? = nil, role: AgentRole? = nil) -> AgentChat {
            var chat = AgentChat(id: id, kind: kind,
                                 project: project.map { AgentProject(path: "/Users/test/\($0)", name: $0) },
                                 title: title, status: status, rootPID: 100, rootStartMicroseconds: 1,
                                 memberPIDs: [100], footprint: size * mib, cpuPercent: cpu)
            chat.activity = activity
            chat.role = role
            return chat
        }
        let three = [
            chat("a", .chat(.claude), project: "Shooter", title: "Fix the reload bug", status: .busy, mib: 1400, cpu: 310,
                 activity: .testing, role: .main),
            chat("b", .chat(.codex), project: "Sprachapp", title: "Add vocabulary list", status: .idle, mib: 820, cpu: 4,
                 activity: .building),
            chat("c", .chat(.agy), project: "Hermes", title: "Hermes", status: nil, mib: 530, cpu: 0)
        ]
        let leftRunning = chat("d", .leftRunning, project: "Shooter", title: "vite", status: nil, mib: 260, cpu: 12)
        let names = ["Shooter", "Sprachapp", "Hermes"]
        let tools: [AgentChat.Kind] = [.chat(.claude), .chat(.codex), .chat(.agy)]
        var twelve: [AgentChat] = []
        let claudeActivities: [AgentActivity] = [.editing, .waitingForUser, .reading, .git]
        for index in 0..<12 {
            let title = "Session \(index + 1) with a rather long title that gets cut"
            let status: AgentStatus = index % 2 == 0 ? .busy : .idle
            let isClaude = index % 3 == 0
            twelve.append(chat("m\(index)", tools[index % 3], project: names[index % 3], title: title,
                               status: status, mib: UInt64(1800 - index * 110), cpu: Double((index * 53) % 400),
                               activity: isClaude ? claudeActivities[(index / 3) % claudeActivities.count]
                                   : (index % 3 == 1 ? .testing : nil),
                               role: isClaude ? .main : nil))
        }
        let apps = [AgentApp(name: "Claude", memberPIDs: [9], footprint: 640 * mib, cpuPercent: 3),
                    AgentApp(name: "ChatGPT", memberPIDs: [10], footprint: 410 * mib, cpuPercent: 1)]

        func section(_ report: AgentReport?) -> AgentHostSection {
            AgentHostSection(id: "local", name: "This Mac", isLocal: true, ramStep: 14, computeStep: 22,
                             computePercent: 41, usedBytes: 11 * gib + gib / 5, totalBytes: 16 * gib,
                             watts: 33, cores: 10, report: report)
        }
        func dashboard(_ report: AgentReport?, rows: Int, groups: [String: AgentGroup] = [:],
                       expanded: Set<String> = [], armedID: String? = nil, listCeiling: Double = .greatestFiniteMagnitude,
                       onQuit: ((AgentChat) -> Void)? = nil) -> some View {
            AgentsDashboard(sections: [section(report)],
                            reserve: AgentsReserve(rows: rows, appsLine: true), groups: groups,
                            expanded: expanded, armedID: armedID, listCeiling: listCeiling, onQuit: onQuit)
                .background(Nebula.void)
                .environment(\.colorScheme, .dark)
        }

        try render(dashboard(AgentReport(chats: [], apps: []), rows: 4), name: "agents-empty", into: output)
        try render(dashboard(nil, rows: 4), name: "agents-pending", into: output)
        try render(dashboard(AgentReport(chats: three, apps: apps), rows: 4), name: "agents-3", into: output)
        let big = AgentReport(chats: twelve, apps: apps)
        try render(dashboard(big, rows: 12), name: "agents-12-memory", into: output)
        try render(dashboard(big, rows: 12, listCeiling: 280), name: "agents-12-ceiling", into: output)
        let left = AgentReport(chats: three + [leftRunning], apps: apps)
        try render(dashboard(left, rows: 5, onQuit: { _ in }), name: "agents-left-running", into: output)
        try render(dashboard(left, rows: 5, armedID: "d", onQuit: { _ in }),
                   name: "agents-left-running-armed", into: output)

        // Statuspunkte: arbeitet (Claude mit Modell), wartet, idle (Codex), left running – dazu die Menüleiste.
        var busy = chat("s1", .chat(.claude), project: "Shooter", title: "Fix the reload bug", status: .busy,
                        mib: 1400, cpu: 310, activity: .testing)
        busy.model = ModelInfo(model: "Opus 5.5", effort: "high")
        busy.runningAgents = 2
        let waiting = chat("s2", .chat(.claude), project: "Sprachapp", title: "Add vocabulary list", status: .idle,
                           mib: 820, cpu: 4, activity: .waitingForUser)
        let idleCodex = chat("s3", .chat(.codex), project: "Hermes", title: "Hermes", status: nil, mib: 530, cpu: 0)
        let stopped = chat("s4", .leftRunning, project: "Shooter", title: "left running: vite", status: nil,
                           mib: 260, cpu: 12)
        let statusReport = AgentReport(chats: [busy, waiting, idleCodex, stopped], apps: apps)
        let statusGroups: [String: AgentGroup] = ["s1": .working, "s2": .waiting, "s3": .idle]
        PulseLayerView.reduceMotionOverride = nil
        try render(dashboard(statusReport, rows: 5, groups: statusGroups, onQuit: { _ in }),
                   name: "agents-status", into: output)
        // Aufklappen (K4b): Hauptchat mit Agenten zu, mit 3 Agenten offen, mit 12 Agenten (8 + „+ 4 more“).
        func agentChat(count: Int) -> AgentChat {
            var main = chat("g1", .chat(.claude), project: "Shooter", title: "Fix the reload bug", status: .busy,
                            mib: 1400, cpu: 310, activity: .testing, role: .main)
            main.model = ModelInfo(model: "Opus 5.5", effort: "high")
            let types = ["umsetzer", "zweitblick", "recherche", "tester"]
            main.subagents = (0..<count).map { index in
                SubagentInfo(id: String(format: "a%02d", index), type: types[index % types.count],
                             description: index % 5 == 4 ? "Check the long running synthetic reload path in detail"
                                 : "Synthetic task \(index + 1)",
                             model: index % 3 == 2 ? nil : ModelInfo(model: index % 2 == 0 ? "Sonnet 5.5" : "Opus 5.5",
                                                                     effort: index % 2 == 0 ? "high" : "xhigh"))
            }
            main.runningAgents = count
            return main
        }
        let calm = chat("g2", .chat(.codex), project: "Hermes", title: "Hermes", status: nil, mib: 530, cpu: 0)
        for (name, count, open) in [("agents-collapsed", 3, false), ("agents-expanded-3", 3, true),
                                    ("agents-expanded-more", 12, true)] {
            let report = AgentReport(chats: [agentChat(count: count), calm], apps: apps)
            let opened: Set<String> = open ? ["g1"] : []
            let reserve = AgentsLayout.needed(for: report, expanded: opened)
            try render(AgentsDashboard(sections: [section(report)], reserve: reserve,
                                       groups: ["g1": .working, "g2": .idle], expanded: opened)
                .background(Nebula.void)
                .environment(\.colorScheme, .dark), name: name, into: output)
        }
        // Last-Block (K4c): alle drei Zeilen gefüllt, und vor der ersten Messung (load == nil).
        let load = AgentLoad(
            claudeCPU: 31, claudeGPU: 18,
            claudeParts: [LoadPart(label: "window", percent: 13), LoadPart(label: "Testing (Sprachapp)", percent: 4)],
            chatsCPU: 4,
            chatParts: [LoadPart(label: "vitest · Sprachapp", percent: 3),
                        LoadPart(label: "swift-build · Shooter", percent: 1)],
            other: [LoadPart(label: "WindowServer", percent: 7), LoadPart(label: "heat", percent: 8)],
            system: 14)
        try render(dashboard(AgentReport(chats: three, apps: apps, load: load), rows: 4), name: "agents-load", into: output)
        try render(dashboard(AgentReport(chats: three, apps: apps), rows: 4), name: "agents-load-pending", into: output)
        PulseLayerView.reduceMotionOverride = true
        defer { PulseLayerView.reduceMotionOverride = nil }
        try render(dashboard(statusReport, rows: 5, groups: statusGroups, onQuit: { _ in }),
                   name: "agents-status-reduce-motion", into: output)
        for (name, working) in [("ai-item-0", nil), ("ai-item-1", AIWorking(chats: 1, subagents: 0)),
                                ("ai-item-99", AIWorking(chats: 100, subagents: 20))] {
            // Die Menüleiste färbt Schablonenbilder selbst; hier weiß einfärben, sonst steht Schwarz auf Dunkel.
            let template = AIItemImage.image(working)
            let white = NSImage(size: template.size, flipped: false) { rect in
                template.draw(in: rect)
                NSColor.white.setFill()
                rect.fill(using: .sourceIn)
                return true
            }
            try writeDots(white, dark: true, to: "\(output)/\(name).png")
        }
    }

    /// Vierfach vergrößert auf Leistenhintergrund, damit man die Farbe beurteilen kann.
    @MainActor
    private func writeDots(_ image: NSImage, dark: Bool, to path: String) throws {
        let scale: CGFloat = 4
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        appearance.performAsCurrentDrawingAppearance {
            (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.95, alpha: 1)).setFill()
            NSRect(origin: .zero, size: size).fill()
            image.draw(in: NSRect(origin: .zero, size: size))
        }
        NSGraphicsContext.restoreGraphicsState()
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: path))
    }

    @MainActor
    private func settle(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    @MainActor
    @discardableResult
    private func render<V: View>(_ view: V, name: String, into directory: String,
                                 onePixelPerPoint: Bool = false) throws -> CGSize {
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

        let bitmap: NSBitmapImageRep?
        if onePixelPerPoint {
            // Die Bildbreite soll auch auf einem Retina-Bildschirm der Punktbreite entsprechen.
            bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                pixelsWide: Int(host.bounds.width.rounded(.up)), pixelsHigh: Int(host.bounds.height.rounded(.up)),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0)
            bitmap?.size = host.bounds.size
        } else {
            bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)
        }
        let rep = try XCTUnwrap(bitmap)
        host.cacheDisplay(in: host.bounds, to: rep)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        return host.bounds.size
    }

    /// Feste Fernwerte in allen Zuständen, ohne Modell und ohne Home.
    @MainActor
    func testRenderRemoteGroup() throws {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let cells = DotLayout.cells(style: .two, order: [.ram, .cpu, .gpu], visible: [.ram, .cpu, .gpu])
        for (name, status) in [("ok", RemoteStatus.ok), ("stale", .stale), ("offline", .offline), ("unknown", .unknown)] {
            for incoming in [true, false] {
                let state = RemoteHostState(alias: "mbp", status: status, snapshot: .init(
                    host: "synthetic", receivedAt: Date(timeIntervalSince1970: 0), clockDiffers: false,
                    system: .init(cpuPct: 240, gpuPct: 65, cores: 8,
                                  ramUsed: 8_589_934_592, ramTotal: 17_179_869_184,
                                  pressure: 1, swapUsed: 0, watts: 32.6, dcInWatts: incoming ? 123 : nil),
                    agents: nil, apps: nil
                ))
                for (appearance, dark) in [("dark", true), ("light", false)] {
                    try writeDots(RemoteMenuBar.image(cells: cells, state: state), dark: dark,
                                  to: "\(output)/remote-\(name)-\(incoming ? "dc-in" : "system")-\(appearance).png")
                }
            }
        }
    }

    /// All und der ausgefallene Fernrechner, mit derselben Reserve über alle Reiter.
    @MainActor
    func testRenderAgentsTabs() throws {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        PulseLayerView.reduceMotionOverride = true
        defer { PulseLayerView.reduceMotionOverride = nil }
        let local = [(AgentTool.claude, "Fix the reload bug"), (.codex, "Add vocabulary"), (.agy, "Review changes")].enumerated().map { index, item in
            AgentChat(id: "local:\(index)", kind: .chat(item.0), project: nil,
                      title: item.1,
                      status: index == 0 ? .busy : .idle, rootPID: 1, rootStartMicroseconds: 1,
                      memberPIDs: [1], footprint: UInt64(600 - index * 100) * 1_048_576, cpuPercent: 12)
        }
        var state = RemoteHostState(alias: "mbp", status: .ok)
        state.snapshot = .init(host: "synthetic", receivedAt: Date(timeIntervalSince1970: 0),
            clockDiffers: false, system: .init(cpuPct: 240, gpuPct: 65, cores: 8,
                ramUsed: 8_589_934_592, ramTotal: 17_179_869_184, pressure: 1, swapUsed: 0, watts: 33, dcInWatts: nil),
            agents: [], apps: nil)
        state.snapshot?.agents = [("claude", "busy"), ("codex", "waiting"), ("agy", "idle")].enumerated().map { index, item in
            .init(tool: item.0, project: "Website", chat: "Task \(index + 1)",
                status: item.1, ram: UInt64(500 - index * 100) * 1_048_576,
                cpuPct: index == 2 ? nil : 24, procs: 1, model: index == 0 ? "opus" : nil,
                effort: index == 0 ? "high" : nil, subagents: index == 0 ? 2 : 0)
        }
        let localSection = AgentHostSection(id: "local", name: "This Mac", isLocal: true,
            ramStep: 14, computeStep: 22, computePercent: 41, usedBytes: 8_589_934_592,
            totalBytes: 17_179_869_184, watts: 33, cores: 10, report: AgentReport(chats: local, apps: []))
        let reserve = AgentsReserve(rows: 6, appsLine: false)
        let offline = RemoteHostState(alias: "mbp", status: .offline, snapshot: state.snapshot,
                                      failure: .unreachable, everSucceeded: true)
        var expectedSize: NSSize?
        // Reiter `All`: zwei Überschriften (This Mac, mbp) à 40 pt mehr als die Einzelreiter bei Reserve 6 ([D10]).
        var allSize: NSSize?
        for (name, tab, remote) in [("agents-tabs-all", AgentsTab.all, state),
                                  ("agents-tabs-local", .local, state),
                                  ("agents-tabs-mbp", .host("mbp"), state),
                                  ("agents-tabs-offline", .host("mbp"), offline),
                                  ("agents-tabs-all-offline", .all, offline)] {
            let view = AgentsDashboard(sections: [localSection, AgentsView.remoteSection(remote)],
                reserve: reserve, groups: ["local:0": .working], selectedTab: tab)
                .background(Nebula.void).environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: view)
            host.layoutSubtreeIfNeeded()
            let size = host.intrinsicContentSize
            if tab == .all && name == "agents-tabs-all" { allSize = size }
            else if tab == .all { _ = size }   // `All` mit Offline-Rechner: Höhe hängt von den Zeilen ab, kein Vergleich
            else if let expectedSize { XCTAssertEqual(size, expectedSize) }
            else { expectedSize = size }
            try render(view, name: name, into: output)
        }
        if let allSize, let expectedSize {
            XCTAssertEqual(allSize.width, expectedSize.width)
            XCTAssertEqual(allSize.height, expectedSize.height + 2 * CGFloat(AgentsLayout.rowHeight))
        }
    }

    /// Codex-Projekt mit zwei aufgeklappten Läufen und Einzelgruppe mit Aufklapp-Pfeil.
    @MainActor
    func testRenderCodexRunGroups() throws {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        PulseLayerView.reduceMotionOverride = true
        defer { PulseLayerView.reduceMotionOverride = nil }
        func group(_ name: String, pids: [pid_t], footprint: UInt64) -> AgentChat {
            AgentChat(id: "codex-run:/Users/test/Projects/\(name)", kind: .chat(.codex),
                      project: AgentProject(path: "/Users/test/Projects/\(name)", name: name),
                      title: name, status: nil, rootPID: pids.min() ?? 0,
                      rootStartMicroseconds: 1_800_000_000_000_000,
                      memberPIDs: pids, footprint: footprint, cpuPercent: 24,
                      runningAgents: pids.count,
                      subagents: pids.enumerated().map { index, pid in
                          SubagentInfo(id: "\(pid):1800000000000000", type: "codex",
                                       description: "run", tool: .codex)
                      })
        }
        let expanded = group("Shooter", pids: [100, 200], footprint: 820 * 1_048_576)
        let single = group("Sprachapp", pids: [300], footprint: 410 * 1_048_576)
        let report = AgentReport(chats: [expanded, single], apps: [])
        let section = AgentHostSection(id: "local", name: "This Mac", isLocal: true,
                                      ramStep: 14, computeStep: 22, computePercent: 41,
                                      usedBytes: 8_589_934_592, totalBytes: 17_179_869_184,
                                      watts: 33, cores: 10, report: report)
        try render(AgentsDashboard(sections: [section],
                                   reserve: AgentsLayout.needed(for: report, expanded: [expanded.id]),
                                   groups: [expanded.id: .working, single.id: .working], expanded: [expanded.id])
            .background(Nebula.void).environment(\.colorScheme, .dark),
                   name: "agents-codex-run-groups", into: output)
    }

    /// Board mit drei lokalen Chats und dem All-Reiter samt Fernrechner.
    @MainActor
    func testRenderAgentsBoard() throws {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        PulseLayerView.reduceMotionOverride = true
        defer { PulseLayerView.reduceMotionOverride = nil }
        let local = [(AgentTool.claude, "Fix the reload bug"), (.codex, "Add vocabulary"), (.agy, "Review changes")]
            .enumerated().map { index, item in
                AgentChat(id: "local:\(index)", kind: .chat(item.0), project: nil, title: item.1,
                          status: index == 0 ? .busy : .idle, rootPID: 1, rootStartMicroseconds: 1,
                          memberPIDs: [1], footprint: UInt64(600 - index * 100) * 1_048_576, cpuPercent: 12)
            }
        let state = RemoteHostState(alias: "mbp", status: .ok, snapshot: .init(
            host: "synthetic", receivedAt: Date(timeIntervalSince1970: 0), clockDiffers: false,
            system: .init(cpuPct: 240, gpuPct: 65, cores: 8, ramUsed: 8_589_934_592,
                          ramTotal: 17_179_869_184, pressure: 1, swapUsed: 0, watts: 33, dcInWatts: nil),
            agents: [], apps: nil))
        let section = AgentHostSection(id: "local", name: "This Mac", isLocal: true,
            ramStep: 14, computeStep: 22, computePercent: 41, usedBytes: 8_589_934_592,
            totalBytes: 17_179_869_184, watts: 33, cores: 10, report: AgentReport(chats: local, apps: []))
        // Reiter `All` mit mbp: drei Chats + zwei Überschriften = 5 Zeilen, also 2 × 40 pt höher als die Basis (3 Zeilen, Reserve 3).
        let boardRows = AgentsLayout.allRows(local: local, groups: ["local:0": .working], remote: [], hosts: ["mbp"],
                                             frozen: nil, limit: AgentsLayout.maxAllRowsBoard).rows
        XCTAssertEqual(boardRows.count, 5)
        try render(AgentsDashboard(sections: [section, AgentsView.remoteSection(state)],
                                   reserve: AgentsReserve(rows: 3, appsLine: false),
                                   groups: ["local:0": .working], selectedTab: .all,
                                   surface: .board, allRowsLimit: AgentsLayout.maxAllRowsBoard)
            .background(Nebula.void).environment(\.colorScheme, .dark),
                   name: "agents-board", into: output)
    }

    /// Schalter an: lokale Agentenzeilen im All-Reiter direkt unter ihrem Hauptchat.
    @MainActor
    func testRenderKeepExpandedAll() throws {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        PulseLayerView.reduceMotionOverride = true
        defer { PulseLayerView.reduceMotionOverride = nil }
        var chat = AgentChat(id: "local:expanded", kind: .chat(.claude), project: nil,
            title: "Fix the reload bug", status: .busy, rootPID: 1, rootStartMicroseconds: 1,
            memberPIDs: [1], footprint: 600 * 1_048_576, cpuPercent: 12)
        chat.activity = .testing
        chat.runningAgents = 2
        chat.subagents = [
            SubagentInfo(id: "a", type: "umsetzer", description: "Fix reload handling",
                         model: ModelInfo(model: "Sonnet", effort: "high")),
            SubagentInfo(id: "b", type: "tester", description: "Verify reload tests",
                         model: ModelInfo(model: "Sonnet", effort: "high"))
        ]
        let report = AgentReport(chats: [chat], apps: [])
        let state = RemoteHostState(alias: "mbp", status: .ok, snapshot: .init(
            host: "synthetic", receivedAt: Date(timeIntervalSince1970: 0), clockDiffers: false,
            system: nil, agents: [], apps: nil))
        let section = AgentHostSection(id: "local", name: "This Mac", isLocal: true,
            ramStep: 14, computeStep: 22, computePercent: 41, usedBytes: 8_589_934_592,
            totalBytes: 17_179_869_184, watts: 33, cores: 10, report: report)
        let groups: [String: AgentGroup] = [chat.id: .working]
        let next = AgentsLayout.expansionState(current: [], chats: report.chats, groups: groups,
            collapsed: [:], keepExpanded: true, tab: .all, report: report, remoteStates: [state],
            reserve: AgentsReserve(), limit: AgentsLayout.maxAllRowsBoard)
        // Chat + zwei Agentenzeilen + eine Überschrift je Rechner (This Mac, mbp) laut `allRows` ([D10]).
        let headings = AgentsLayout.allRows(local: report.chats, groups: groups, remote: [], hosts: ["mbp"], frozen: nil,
            expanded: next.expanded, limit: AgentsLayout.maxAllRowsBoard).rows.filter { if case .host = $0 { return true }; return false }.count
        XCTAssertEqual(headings, 2)
        XCTAssertEqual(next.visibleRows, 3 + headings)
        XCTAssertEqual(next.reserve.rows, 3 + headings)
        let view = AgentsDashboard(sections: [section, AgentsView.remoteSection(state)],
            reserve: next.reserve, groups: groups, expanded: next.expanded, selectedTab: .all,
            surface: .board, keepExpanded: true, allRowsLimit: AgentsLayout.maxAllRowsBoard)
            .background(Nebula.void).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        let height = host.intrinsicContentSize.height
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.intrinsicContentSize.height, height)
        }
        try render(view, name: "agents-keep-expanded-all", into: output)
    }

    /// Feste Zeitangaben für arbeitende und wartende lokale Chats.
    @MainActor
    func testRenderAgentSince() throws {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        PulseLayerView.reduceMotionOverride = true
        defer { PulseLayerView.reduceMotionOverride = nil }
        var working = AgentChat(id: "working", kind: .chat(.claude), project: nil,
            title: "Fix reload", status: .busy, rootPID: 1, rootStartMicroseconds: 1,
            memberPIDs: [1], footprint: 600 * 1_048_576, cpuPercent: 12)
        working.activity = .testing
        var waiting = AgentChat(id: "waiting", kind: .chat(.claude), project: nil,
            title: "Review changes", status: .idle, rootPID: 2, rootStartMicroseconds: 1,
            memberPIDs: [2], footprint: 400 * 1_048_576, cpuPercent: 0)
        waiting.activity = .waitingForUser
        let report = AgentReport(chats: [working, waiting], apps: [])
        let section = AgentHostSection(id: "local", name: "This Mac", isLocal: true,
            ramStep: 14, computeStep: 22, computePercent: 41, usedBytes: 8_589_934_592,
            totalBytes: 17_179_869_184, watts: 33, cores: 10, report: report)
        try render(AgentsDashboard(sections: [section], reserve: AgentsReserve(rows: 3),
            groups: [working.id: .working, waiting.id: .waiting],
            sinceMinutes: [working.id: 6, waiting.id: 6])
            .background(Nebula.void).environment(\.colorScheme, .dark),
            name: "agents-since", into: output)
    }

    /// K7a-2: Punkt = Modell, Unterzeile ohne Abschneiden, „Waiting for you“ heller; Legende nur mit vorhandenen Tönen.
    @MainActor
    func testRenderWaiting() throws {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        PulseLayerView.reduceMotionOverride = true
        defer { PulseLayerView.reduceMotionOverride = nil }
        func chat(_ id: String, _ tool: AgentTool, title: String, status: AgentStatus?, activity: AgentActivity,
                  model: ModelInfo? = nil, mib size: UInt64) -> AgentChat {
            var chat = AgentChat(id: id, kind: .chat(tool), project: nil, title: title, status: status,
                                 rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1],
                                 footprint: size * 1_048_576, cpuPercent: 12)
            chat.activity = activity
            chat.model = model
            return chat
        }
        var planning = chat("plan", .claude, title: "Plan the cards for the polish milestone", status: .busy,
                            activity: .editing, model: ModelInfo(model: "Sonnet 5.5", effort: "medium"), mib: 900)
        planning.role = .main
        planning.runningAgents = 2
        let waiting = chat("wait", .claude, title: "Review the legend wording", status: .idle,
                           activity: .waitingForUser, model: ModelInfo(model: "Opus 5.5", effort: "xhigh"), mib: 640)
        let reading = chat("read", .claude, title: "Read the layout rules", status: .busy,
                           activity: .reading, model: ModelInfo(model: "Haiku 4.5", effort: "low"), mib: 380)
        let codex = chat("codex", .codex, title: "Run the snapshot tests", status: nil, activity: .testing, mib: 520)
        let chats = [planning, waiting, reading, codex]
        let report = AgentReport(chats: chats, apps: [])
        let section = AgentHostSection(id: "local", name: "This Mac", isLocal: true,
            ramStep: 14, computeStep: 22, computePercent: 41, usedBytes: 8_589_934_592,
            totalBytes: 17_179_869_184, watts: 33, cores: 10, report: report)
        try render(AgentsDashboard(sections: [section], reserve: AgentsReserve(rows: 4),
            groups: [planning.id: .working, reading.id: .working, codex.id: .working, waiting.id: .waiting],
            sinceMinutes: [planning.id: 12, waiting.id: 8])
            .background(Nebula.void).environment(\.colorScheme, .dark),
            name: "agents-waiting", into: output)
    }

}

extension SnapshotTests {
    /// Codex-Lauf als eingerückte Agentenzeile unter seinem Hauptchat.
    @MainActor
    func testRenderCodexUnderClaude() throws {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        PulseLayerView.reduceMotionOverride = true
        defer { PulseLayerView.reduceMotionOverride = nil }
        let parent = AgentChat(id: "parent", kind: .chat(.claude), project: nil,
            title: "Ram Monitor Mac", status: .busy, rootPID: 100, rootStartMicroseconds: 1,
            memberPIDs: [100], footprint: 600 * 1_048_576, cpuPercent: 12)
        let run = AgentChat(id: "codex-run:@parent", kind: .chat(.codex), project: nil,
            title: "Codex", status: nil, rootPID: 200, rootStartMicroseconds: 2,
            memberPIDs: [200], footprint: 200 * 1_048_576, cpuPercent: 8, runningAgents: 1,
            subagents: [SubagentInfo(id: "200:2", type: "codex", description: "run", tool: .codex)],
            parentID: parent.id)
        let report = RunNesting.nest(AgentReport(chats: [parent, run], apps: []))
        XCTAssertEqual(report.chats.count, 1)
        XCTAssertEqual(report.chats.first?.runCount, 1)
        let section = AgentHostSection(id: "local", name: "This Mac", isLocal: true,
            ramStep: 14, computeStep: 22, computePercent: 41, usedBytes: 8_589_934_592,
            totalBytes: 17_179_869_184, watts: 33, cores: 10, report: report)
        try render(AgentsDashboard(sections: [section],
            reserve: AgentsLayout.needed(for: report, expanded: [parent.id]),
            groups: [parent.id: .working], expanded: [parent.id])
            .background(Nebula.void).environment(\.colorScheme, .dark),
            name: "agents-codex-under-claude", into: output)
    }

    /// M-Ü2 K8: Streifen, Achse + Summe und beendete Agentenzeilen (erfundene Daten, feste Uhr).
    @MainActor
    func testRenderHistory() throws {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        PulseLayerView.reduceMotionOverride = true
        defer { PulseLayerView.reduceMotionOverride = nil }
        // Wie `historyNow`: auf 15 s abgerundet. Nah an der echten Uhr, weil `agentDetail` für laufende Bahnen
        // die Dauer bis zur Systemzeit rechnet.
        let now = (Date().timeIntervalSince1970 / 15).rounded(.down) * 15
        func phase(_ from: Double, _ to: Double, _ state: PhaseState, _ model: ModelAlias?, _ effort: Effort?,
                   planning: Bool = false) -> Phase {
            Phase(start: now + from * 60, end: now + to * 60, state: state, model: model, effort: effort,
                  planning: planning, promptOffset: nil)
        }
        func lane(_ id: String, _ number: Int, _ from: Double, _ to: Double?, _ model: ModelAlias,
                  _ effort: Effort) -> AgentLane {
            AgentLane(agentID: id, lane: number, start: now + from * 60, end: to.map { now + $0 * 60 },
                      running: to == nil, model: model, effort: effort)
        }
        // Beispiel aus Konzept E13: Fable 9 · Opus 26 (Planning) · Sonnet 10 + 2 min Rest (stale) · wartet 8 · Pause 5.
        var example = ChatHistory()
        example.phases = [
            phase(-60, -51, .working, .fable, .high),
            phase(-51, -48, .waiting, .fable, .high),
            phase(-48, -22, .working, .opus, .xhigh, planning: true),
            phase(-22, -17, .waiting, .opus, .xhigh),
            phase(-17, -12, .paused, .opus, .xhigh),
        ]
        example.lastEvent = now - 12 * 60
        example.lastModel = .sonnet
        example.lastEffort = .medium
        example.lanes = [
            lane("leser", 1, -57, -47, .haiku, .high),
            lane("kartenplaner", 1, -42, -32, .opus, .high),
            lane("umsetzer", 1, -19, nil, .sonnet, .high),
            lane("zweitblick", 2, -14, nil, .opus, .medium),
            lane("x1", 2, -34, -26, .fable, .low),
            lane("x2", 3, -38, -24, .other, .max),
            lane("x3", 3, -22, -12, .sonnet, .xhigh),
        ]
        example.hiddenAgents = 1
        // Alle fünf Stufen und Töne hintereinander, links 8 min nicht gelesen (Schraffur).
        var ladder = ChatHistory()
        ladder.loadedFrom = now - 52 * 60
        ladder.phases = [
            phase(-52, -39, .working, .haiku, .low),
            phase(-39, -26, .working, .other, .medium),
            phase(-26, -13, .working, .sonnet, .high),
            phase(-13, -6, .working, .opus, .xhigh),
            phase(-6, -1, .working, .fable, .max),
        ]
        ladder.lastEvent = now - 60
        ladder.lastModel = .fable
        ladder.lastEffort = .max
        ladder.lanes = [lane("leser", 1, -50, -40, .haiku, .low), lane("umsetzer", 2, -30, nil, .opus, .high)]

        func makeChat(_ history: ChatHistory?) -> AgentChat {
            var chat = AgentChat(id: "main", kind: .chat(.claude), project: nil, title: "Konzept Übersicht",
                status: .busy, rootPID: 100, rootStartMicroseconds: 1, memberPIDs: [100],
                footprint: 1_100 * 1_048_576, cpuPercent: 12)
            chat.role = .main
            chat.model = ModelInfo(model: "Sonnet 5.5", effort: "medium")
            chat.runningAgents = 2
            chat.subagents = [
                SubagentInfo(id: "umsetzer", type: "umsetzer", description: "K3 SSHRunner bauen",
                             model: ModelInfo(model: "Sonnet 5.5", effort: "high")),
                SubagentInfo(id: "zweitblick", type: "zweitblick", description: "Review K3",
                             model: ModelInfo(model: "Opus 5.5", effort: "medium")),
            ]
            chat.pastAgents = [
                SubagentInfo(id: "kartenplaner", type: "kartenplaner", description: "Karten M-N1",
                             model: ModelInfo(model: "Opus 5.5", effort: "high")),
                SubagentInfo(id: "leser", type: "leser", description: "Fundstellen Query",
                             model: ModelInfo(model: "Haiku 4.5", effort: "high")),
            ]
            chat.history = history
            return chat
        }
        func dashboard(_ chat: AgentChat, surface: AgentsSurface) -> some View {
            let report = AgentReport(chats: [chat], apps: [])
            let section = AgentHostSection(id: "local", name: "This Mac", isLocal: true,
                ramStep: 14, computeStep: 22, computePercent: 41, usedBytes: 8_589_934_592,
                totalBytes: 17_179_869_184, watts: 33, cores: 10, report: report)
            return AgentsDashboard(sections: [section],
                reserve: AgentsLayout.needed(for: report, expanded: [chat.id]),
                groups: [chat.id: .working], historyNow: now, expanded: [chat.id],
                surface: surface, allRowsLimit: AgentsLayout.maxAllRowsBoard)
                .background(Nebula.void).environment(\.colorScheme, .dark)
        }
        func height<V: View>(_ view: V) -> CGFloat {
            let host = NSHostingView(rootView: view)
            host.layoutSubtreeIfNeeded()
            return host.intrinsicContentSize.height
        }

        let withHistory = makeChat(example)
        XCTAssertEqual(AgentsLayout.rows([withHistory], groups: [withHistory.id: .working],
                                         expanded: [withHistory.id], frozen: nil).count, 5)
        try render(dashboard(withHistory, surface: .bubble), name: "history-bubble", into: output)
        try render(dashboard(withHistory, surface: .board), name: "history-board", into: output)
        try render(dashboard(makeChat(ladder), surface: .board), name: "history-notloaded", into: output)
        try render(dashboard(makeChat(nil), surface: .board), name: "history-loading", into: output)
        // Zwei Ansichten mit rein lokal gesetztem Hover: Eingabe-Anfang und Agenten-Hervorhebung.
        func hoverSection(_ hover: HistoryHover?, prompt: String? = nil) -> some View {
            let report = AgentReport(chats: [withHistory], apps: [])
            let section = AgentHostSection(id: "local", name: "This Mac", isLocal: true,
                ramStep: 14, computeStep: 22, computePercent: 41, usedBytes: 8_589_934_592,
                totalBytes: 17_179_869_184, watts: 33, cores: 10, report: report)
            return AgentHostSectionView(section: section, groups: [withHistory.id: .working],
                historyNow: now, promptOnHover: true, expanded: [withHistory.id],
                reserve: AgentsLayout.needed(for: report, expanded: [withHistory.id]),
                historyHover: hover, hoverPrompt: prompt)
                .padding(18).frame(width: 384)
                .background(Nebula.void).environment(\.colorScheme, .dark)
        }
        let mainHover = HistoryHover(chatID: withHistory.id, phase: example.phases[2], agentID: nil)
        let agentHover = HistoryHover(chatID: withHistory.id,
            phase: Phase(start: now - 19 * 60, end: now, state: .working, model: .sonnet,
                         effort: .high, planning: false, promptOffset: nil), agentID: "umsetzer")
        let mainPreview = hoverSection(mainHover, prompt: "Plan the imaginary history cards and check the layout.")
        let agentPreview = hoverSection(agentHover)
        XCTAssertEqual(height(mainPreview), height(hoverSection(nil)))
        XCTAssertEqual(height(agentPreview), height(hoverSection(nil)))
        try render(HStack(spacing: 0) { mainPreview; agentPreview }, name: "history-hover", into: output)
        // Hilfeabschnitt zum Streifen: auf der scrollbaren Hilfeseite weit unten, daher einzeln gerendert.
        try render(StripTopic().padding(18).frame(width: 384).background(Nebula.void)
                    .environment(\.colorScheme, .dark), name: "explanation-strip", into: output)
        // Gleiche Zeilenzahl, gleiche Höhe: die Liste springt nicht, wenn der Verlauf nachkommt.
        XCTAssertEqual(height(dashboard(makeChat(nil), surface: .board)),
                       height(dashboard(withHistory, surface: .board)))
    }
}

// M-Ü2b K6-2: Läufe (Codex, agy) im Streifen, als Zeilen und in der Legende. Alle Daten erfunden.
extension SnapshotTests {
    private static let runsNow = (Date().timeIntervalSince1970 / 15).rounded(.down) * 15

    private func runSegment(_ from: Double, _ to: Double?, _ state: LaneSegment.State = .working,
                            _ effort: Effort? = nil, model: String? = nil) -> LaneSegment {
        LaneSegment(start: Self.runsNow + from * 60, end: to.map { Self.runsNow + $0 * 60 },
                    state: state, effort: effort, model: model)
    }

    private func runLane(_ id: String, _ number: Int, _ from: Double, _ to: Double?, tool: AgentTool,
                         effort: Effort?, model: ModelAlias? = nil, _ segments: [LaneSegment]) -> AgentLane {
        AgentLane(agentID: id, lane: number, start: Self.runsNow + from * 60, end: to.map { Self.runsNow + $0 * 60 },
                  running: to == nil, model: model, effort: effort, tool: tool, segments: segments)
    }

    private func runPhase(_ from: Double, _ to: Double, _ state: PhaseState, _ model: ModelAlias?, _ effort: Effort?) -> Phase {
        Phase(start: Self.runsNow + from * 60, end: Self.runsNow + to * 60, state: state, model: model, effort: effort,
              planning: false, promptOffset: nil)
    }

    @MainActor
    private func runsSection(_ chat: AgentChat, boardWidth: CGFloat = 384) -> some View {
        let report = AgentReport(chats: [chat], apps: [])
        let section = AgentHostSection(id: "local", name: "This Mac", isLocal: true,
            ramStep: 14, computeStep: 22, computePercent: 41, usedBytes: 8_589_934_592,
            totalBytes: 17_179_869_184, watts: 33, cores: 10, report: report)
        return AgentsDashboard(sections: [section],
            reserve: AgentsLayout.needed(for: report, expanded: [chat.id]),
            groups: [chat.id: .working], historyNow: Self.runsNow, expanded: [chat.id],
            surface: .board, allRowsLimit: AgentsLayout.maxAllRowsBoard, boardWidth: boardWidth)
            .background(Nebula.void).environment(\.colorScheme, .dark)
    }

    /// Nur der lokale Abschnitt mit gesetztem Hover (wie `hoverSection` in `testRenderHistory`).
    @MainActor
    private func runsHoverSection(_ chat: AgentChat, hover: HistoryHover) -> some View {
        let report = AgentReport(chats: [chat], apps: [])
        let section = AgentHostSection(id: "local", name: "This Mac", isLocal: true,
            ramStep: 14, computeStep: 22, computePercent: 41, usedBytes: 8_589_934_592,
            totalBytes: 17_179_869_184, watts: 33, cores: 10, report: report)
        return AgentHostSectionView(section: section, groups: [chat.id: .working],
            historyNow: Self.runsNow, expanded: [chat.id],
            reserve: AgentsLayout.needed(for: report, expanded: [chat.id]), historyHover: hover)
            .padding(18).frame(width: 384)
            .background(Nebula.void).environment(\.colorScheme, .dark)
    }

    @MainActor
    private func runsOutput() throws -> String {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        PulseLayerView.reduceMotionOverride = true
        return output
    }

    /// Hauptchat mit Codex-Lauf aus drei Stücken (mit Lücke), beendetem Codex-Lauf und Claude-Subagent.
    private func historyRunsChat() -> AgentChat {
        var history = ChatHistory()
        history.phases = [
            runPhase(-60, -44, .working, .opus, .high),
            runPhase(-44, -40, .waiting, .opus, .high),
            runPhase(-40, -4, .working, .opus, .high),
        ]
        history.lastEvent = Self.runsNow - 60
        history.lastModel = .opus
        history.lastEffort = .high
        history.lanes = [
            runLane("codex-1", 1, -42, nil, tool: .codex, effort: .high, [
                runSegment(-42, -31, .working, .medium, model: "Sol"),
                runSegment(-27, -14, .working, .high, model: "Sol"),
                runSegment(-10, nil, .working, .medium, model: "Sol"),
            ]),
            runLane("codex-0", 2, -49, -41, tool: .codex, effort: .low, [runSegment(-49, -41, .working, .low, model: "Astra")]),
            runLane("sonnet-1", 3, -25, nil, tool: .claude, effort: .high, model: .sonnet, []),
        ]
        var chat = AgentChat(id: "main", kind: .chat(.claude), project: nil, title: "Plan the cards",
            status: .busy, rootPID: 100, rootStartMicroseconds: 1, memberPIDs: [100],
            footprint: 900 * 1_048_576, cpuPercent: 12)
        chat.role = .main
        chat.model = ModelInfo(model: "Opus 5.5", effort: "high")
        chat.runningAgents = 2
        chat.subagents = [
            SubagentInfo(id: "codex-1", type: "codex", description: "run",
                         model: ModelInfo(model: "Sol", effort: "medium"), tool: .codex),
            SubagentInfo(id: "sonnet-1", type: "umsetzer", description: "Write the first card",
                         model: ModelInfo(model: "Sonnet 5.5", effort: "high")),
        ]
        chat.pastAgents = [
            SubagentInfo(id: "codex-0", type: "codex", description: "run",
                         model: ModelInfo(model: "Astra", effort: "low"), tool: .codex),
        ]
        chat.history = history
        return chat
    }

    @MainActor
    func testRenderHistoryRuns() throws {
        let output = try runsOutput()
        defer { PulseLayerView.reduceMotionOverride = nil }
        let chat = historyRunsChat()
        let history = try XCTUnwrap(chat.history)
        let rows = AgentsLayout.rows([chat], groups: [chat.id: .working], expanded: [chat.id], frozen: nil)
        XCTAssertEqual(rows.count, 5)
        let tones = AgentsLayout.legendEntries(rows: rows, chats: [chat], now: Self.runsNow)
        XCTAssertTrue(tones.contains(.tool(.codex)))
        XCTAssertFalse(tones.contains(.tool(.agy)))
        try render(runsSection(chat), name: "history-runs", into: output)
        // Maus auf einem Stück des Codex-Laufs: Zeile 1 aus `runHover`.
        let hit = AgentsLayout.historyHit(x: 120, y: 24, width: 342 - 24, phases: [], lanes: history.lanes,
                                          now: Self.runsNow)
        let hover = HistoryHover(chatID: chat.id, phase: hit?.phase, agentID: hit?.agentID)
        XCTAssertEqual(hit?.agentID, "codex-1")
        try render(runsHoverSection(chat, hover: hover), name: "history-runs-hover", into: output)
    }

    @MainActor
    func testRenderHistoryWideBoard() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Das feste Beispiel kommt ohne Modell aus und läuft auch im normalen Testlauf.
        let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] ?? temp.path
        defer {
            try? FileManager.default.removeItem(at: temp)
            PulseLayerView.reduceMotionOverride = nil
        }
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        PulseLayerView.reduceMotionOverride = true
        let name = "history-runs-wide"
        try render(runsSection(historyRunsChat(), boardWidth: 640), name: name, into: output,
                   onePixelPerPoint: true)
        let file = URL(fileURLWithPath: output).appendingPathComponent("\(name).png")
        let image = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: file)))
        XCTAssertEqual(image.pixelsWide, 640)
    }

    /// Eigenständige Codex-Gruppe mit Band in Grün, zwei Bahnen und der Summe je Name.
    @MainActor
    func testRenderHistoryStandaloneCodex() throws {
        let output = try runsOutput()
        defer { PulseLayerView.reduceMotionOverride = nil }
        var history = ChatHistory()
        history.loadedFrom = Self.runsNow - 60 * 60
        history.phases = [
            runPhase(-46, -38, .working, nil, .medium),
            runPhase(-38, -30, .working, nil, .high),
            runPhase(-30, -22, .stale, nil, nil),
            runPhase(-22, -9, .working, nil, .medium),
            runPhase(-7, -4, .working, nil, nil),
        ]
        history.lanes = [
            runLane("run-a", 1, -46, nil, tool: .codex, effort: .high, [
                runSegment(-46, -30, .working, .medium, model: "Sol"),
                runSegment(-30, -22, .stale),
                runSegment(-22, -9, .working, .high, model: "Sol"),
            ]),
            runLane("run-b", 2, -7, -4, tool: .codex, effort: nil, [runSegment(-7, -4, .working)]),
        ]
        history.runTotals = [RunTotal(name: "Sol", seconds: 14 * 60), RunTotal(name: "Codex", seconds: 3 * 60)]
        var chat = AgentChat(id: "codex-run:/Users/test/Projects/Headroom", kind: .chat(.codex),
            project: AgentProject(path: "/Users/test/Projects/Headroom", name: "Headroom"),
            title: "Headroom", status: nil, rootPID: 300, rootStartMicroseconds: 1_800_000_000_000_000,
            memberPIDs: [300, 400], footprint: 640 * 1_048_576, cpuPercent: 18, runningAgents: 1)
        chat.subagents = [
            SubagentInfo(id: "run-a", type: "codex", description: "run",
                         model: ModelInfo(model: "Sol", effort: "high"), tool: .codex),
        ]
        chat.pastAgents = [SubagentInfo(id: "run-b", type: "codex", description: "run", tool: .codex)]
        chat.history = history
        XCTAssertTrue(AgentsLayout.isStandaloneRun(chat))
        let rows = AgentsLayout.rows([chat], groups: [chat.id: .working], expanded: [chat.id], frozen: nil)
        XCTAssertEqual(rows.count, 4)
        try render(runsSection(chat), name: "history-standalone-codex", into: output)
    }

    /// Claude-Chat mit einem laufenden agy-Lauf: blauer Block ohne Stufe.
    @MainActor
    func testRenderHistoryAgyB() throws {
        let output = try runsOutput()
        defer { PulseLayerView.reduceMotionOverride = nil }
        var history = ChatHistory()
        history.phases = [runPhase(-30, -2, .working, .sonnet, .medium)]
        history.lastEvent = Self.runsNow - 60
        history.lastModel = .sonnet
        history.lastEffort = .medium
        history.lanes = [runLane("agy-1", 1, -9, nil, tool: .agy, effort: nil, [runSegment(-9, nil)])]
        var chat = AgentChat(id: "main", kind: .chat(.claude), project: nil, title: "Review the layout",
            status: .busy, rootPID: 100, rootStartMicroseconds: 1, memberPIDs: [100],
            footprint: 700 * 1_048_576, cpuPercent: 10)
        chat.role = .main
        chat.model = ModelInfo(model: "Sonnet 5.5", effort: "medium")
        chat.runningAgents = 1
        chat.subagents = [SubagentInfo(id: "agy-1", type: "agy", description: "run", tool: .agy)]
        chat.history = history
        let tones = AgentsLayout.legendEntries(
            rows: AgentsLayout.rows([chat], groups: [chat.id: .working], expanded: [chat.id], frozen: nil),
            chats: [chat], now: Self.runsNow)
        XCTAssertTrue(tones.contains(.tool(.agy)))
        try render(runsSection(chat), name: "history-agy-b", into: output)
    }
}
