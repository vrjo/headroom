import XCTest
import SwiftUI
import AppKit
import HeadroomQueryCore
@testable import Headroom

final class AgentsViewTests: XCTestCase {
    private func mib(_ value: UInt64) -> UInt64 { value * 1_048_576 }

    func testProcesslessAntigravityCardsOmitTheMemoryMetric() {
        var desktop = AgentChat(id: "agy-desktop:parent", kind: .chat(.agy), project: nil, title: "Parent",
                                status: .idle, rootPID: 0, rootStartMicroseconds: 0, memberPIDs: [],
                                footprint: 0, cpuPercent: 0, activity: .idle, role: .main)
        XCTAssertFalse(AgentsLayout.showsChatMemory(desktop, sinceMinutes: nil))
        desktop.activity = .waitingForUser
        desktop.waitingSince = Date().timeIntervalSince1970 - 120
        XCTAssertFalse(AgentsLayout.showsChatMemory(desktop, sinceMinutes: 2))
        desktop.footprint = mib(24)
        XCTAssertTrue(AgentsLayout.showsChatMemory(desktop, sinceMinutes: 2))

        var cli = chat(0)
        cli.footprint = 0
        cli.role = .main
        cli.activity = .waitingForUser
        XCTAssertTrue(AgentsLayout.showsChatMemory(cli, sinceMinutes: nil))
        XCTAssertTrue(AgentsLayout.showsChatMemory(cli, sinceMinutes: 2))
        cli.desktopURL = URL(string: "codex://thread/example")
        XCTAssertFalse(AgentsLayout.showsChatMemory(cli, sinceMinutes: nil))
    }

    private func chat(_ index: Int, title: String? = nil) -> AgentChat {
        AgentChat(id: "chat-\(index)", kind: .chat(.claude),
                  project: AgentProject(path: "/Users/test/project\(index)", name: "project\(index)"),
                  title: title ?? "Title \(index)", status: index % 2 == 0 ? .busy : .idle,
                  rootPID: pid_t(100 + index), rootStartMicroseconds: 1, memberPIDs: [pid_t(100 + index)],
                  footprint: mib(UInt64(100 + index * 10)), cpuPercent: Double(index))
    }

    private func section(chats: Int?, apps: [AgentApp] = [], isLocal: Bool = true,
                         load: AgentLoad? = nil) -> AgentHostSection {
        AgentHostSection(
            id: "local", name: "This Mac", isLocal: isLocal, ramStep: 10, cpuStep: 4,
            deviceLoad: AgentDeviceLoad(cpu: 12, gpu: nil), usedBytes: 11 * 1_073_741_824, totalBytes: 16 * 1_073_741_824,
            watts: 33, cores: 10,
            report: chats.map { count in AgentReport(chats: (0..<count).map { chat($0) }, apps: apps, load: load) })
    }

    @MainActor
    private func height(_ section: AgentHostSection, remote: AgentHostSection? = nil,
                        tab: AgentsTab = .local, processes: Bool = true,
                        expanded: Set<String> = [], surface: AgentsSurface = .bubble,
                        ceiling: CGFloat = .greatestFiniteMagnitude) -> CGFloat {
        let view = AgentsDashboard(showProcesses: processes, sections: [section] + [remote].compactMap { $0 },
                                   reserve: AgentsReserve(rows: 12, appsLine: true), expanded: expanded,
                                   popoverHeightCeiling: ceiling, selectedTab: tab, surface: surface)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = [.intrinsicContentSize]
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 384, height: 800),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return host.intrinsicContentSize.height
    }

    @MainActor
    func testBubbleHeightUsesVisibleRowsAndApps() {
        let apps = [AgentApp(name: "Claude", memberPIDs: [9], footprint: mib(300), cpuPercent: 0)]
        let three = height(section(chats: 3, apps: apps))
        XCTAssertEqual(height(section(chats: 4, apps: apps)) - three, 40, accuracy: 0.5)
        XCTAssertEqual(three - height(section(chats: 3)), 22, accuracy: 0.5)
        XCTAssertEqual(height(section(chats: 0)) - height(section(chats: nil)), 40, accuracy: 0.5)
        XCTAssertEqual(height(section(chats: 3)) - height(section(chats: 0)), 80, accuracy: 0.5)
    }

    @MainActor
    func testBoardStillUsesReserve() {
        XCTAssertEqual(height(section(chats: 3), surface: .board),
                       height(section(chats: 12), surface: .board), accuracy: 0.5)
    }

    @MainActor
    func testRenderedBoardAppsStayAtFooterWhenResized() throws {
        _ = NSApplication.shared
        let app = AgentApp(name: "Firefox", memberPIDs: [9], footprint: mib(300), cpuPercent: 0)
        let remote = AgentsView.remoteSection(RemoteHostState(alias: "mbp", status: .ok))
        func dashboard(tab: AgentsTab, apps: [AgentApp]) -> some View {
            AgentsDashboard(sections: [section(chats: 8, apps: apps), remote],
                reserve: AgentsReserve(rows: 10, appsLine: true), selectedTab: tab, surface: .board,
                subscriptionUsage: SubscriptionUsageView(expanded: false, cache: UsageCache(),
                    weights: [:], now: Date(timeIntervalSince1970: 0)))
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Nebula.void)
                .environment(\.colorScheme, .dark)
        }

        let controller = NSHostingController(rootView: dashboard(tab: .all, apps: [app]))
        controller.sizingOptions = [.intrinsicContentSize]
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 384, height: 310),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.contentViewController = controller
        defer { window.contentViewController = nil }

        func render(at height: CGFloat) throws -> NSBitmapImageRep {
            window.setContentSize(CGSize(width: 384, height: height))
            controller.view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            let view = controller.view
            XCTAssertEqual(view.bounds.height, height, accuracy: 1)
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return bitmap
        }

        func leadingInk(in bitmap: NSBitmapImageRep, from bottom: Int, to top: Int) -> CGFloat? {
            let scale = bitmap.pixelsWide / 384
            let scanRows = (bitmap.pixelsHigh - top * scale)..<(bitmap.pixelsHigh - bottom * scale)
            for x in 0..<(65 * scale) {
                if scanRows.contains(where: { (bitmap.colorAt(x: x, y: $0)?.redComponent ?? 0) > 0.2 }) {
                    return CGFloat(x) / CGFloat(scale)
                }
            }
            return nil
        }

        func chatScroll(in view: NSView) -> NSScrollView? {
            (view as? NSScrollView) ?? view.subviews.lazy.compactMap { chatScroll(in: $0) }.first
        }

        let oldReduceMotion = PulseLayerView.reduceMotionOverride
        PulseLayerView.reduceMotionOverride = true
        defer { PulseLayerView.reduceMotionOverride = oldReduceMotion }
        for tab: AgentsTab in [.all, .local, .host("mbp")] {
            controller.rootView = dashboard(tab: tab, apps: [app])
            for height: CGFloat in [310, 620] {
                let bitmap = try render(at: height)
                // The divider is 50 pt from the bottom. Scan the text bands on either side.
                let processes = try XCTUnwrap(leadingInk(in: bitmap, from: 21, to: 38))
                if tab == .host("mbp") {
                    if height == 620 { XCTAssertNil(leadingInk(in: bitmap, from: 54, to: 68)) }
                } else {
                    let apps = try XCTUnwrap(leadingInk(in: bitmap, from: 54, to: 68))
                    XCTAssertEqual(apps, processes, accuracy: 2)
                }
                if height == 310 {
                    let scroll = try XCTUnwrap(chatScroll(in: controller.view))
                    let frame = scroll.convert(scroll.bounds, to: nil)
                    XCTAssertEqual(frame.minY, tab == .host("mbp") ? 50 : 72, accuracy: 1)
                    let documentHeight = try XCTUnwrap(scroll.documentView).bounds.height
                    if tab == .host("mbp") {
                        XCTAssertLessThanOrEqual(documentHeight, scroll.contentView.bounds.height)
                    } else {
                        XCTAssertGreaterThan(documentHeight, scroll.contentView.bounds.height)
                    }
                } else if tab != .host("mbp") {
                    controller.rootView = dashboard(tab: tab, apps: [])
                    let empty = try render(at: height)
                    XCTAssertNil(leadingInk(in: empty, from: 54, to: 68))
                    // Above the footer and Apps band, both renderings must agree.
                    let ratio = bitmap.pixelsHigh / Int(height)
                    let upperBytes = (bitmap.pixelsHigh - 72 * ratio) * bitmap.bytesPerRow
                    let withApps = try XCTUnwrap(bitmap.bitmapData)
                    let withoutApps = try XCTUnwrap(empty.bitmapData)
                    XCTAssertTrue(UnsafeBufferPointer(start: withApps, count: upperBytes)
                        .elementsEqual(UnsafeBufferPointer(start: withoutApps, count: upperBytes)))
                }
            }
        }
        controller.rootView = dashboard(tab: .local, apps: [])
        _ = try render(at: 310)
        let scroll = try XCTUnwrap(chatScroll(in: controller.view))
        XCTAssertEqual(scroll.convert(scroll.bounds, to: nil).minY, 50, accuracy: 1)
        XCTAssertEqual(height(section(chats: 8, apps: [app]), surface: .board)
                     - height(section(chats: 8), surface: .board), 22, accuracy: 0.5)
    }

    @MainActor
    func testBoardResizeKeepsFooterAtBottomAndScrollsTallContent() throws {
        _ = NSApplication.shared
        let footer = NSView()
        func board(rowsHeight: CGFloat) -> AnyView {
            AnyView(AgentsPanelLayout(ceiling: 500, fillsHeight: true) {
                Color.black.frame(height: 50)
                ScrollView { Color.black.frame(height: rowsHeight) }
                Color.white.frame(height: 40).background(FooterProbe(view: footer))
            }
            .frame(maxHeight: .infinity, alignment: .top))
        }

        let controller = NSHostingController(rootView: board(rowsHeight: 40))
        controller.sizingOptions = [.intrinsicContentSize]
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 384, height: 130),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.contentViewController = controller
        defer { window.contentViewController = nil }

        func scrollView(in view: NSView) -> NSScrollView? {
            (view as? NSScrollView) ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        func setHeight(_ height: CGFloat) {
            window.setContentSize(NSSize(width: 384, height: height))
            controller.view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.025))
            guard footer.window === window else { return XCTFail("Footer was not laid out in the board.") }
            XCTAssertEqual(footer.convert(footer.bounds, to: nil).minY, 0, accuracy: 1)
            XCTAssertEqual(controller.view.bounds.height, height, accuracy: 1)
        }
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.view.intrinsicContentSize.height, 130, accuracy: 1)
        for height: CGFloat in [130, 330, 130] { setHeight(height) }

        let initialScroll = try XCTUnwrap(scrollView(in: controller.view))
        controller.rootView = board(rowsHeight: 460)
        setHeight(220)
        let scroll = try XCTUnwrap(scrollView(in: controller.view))
        XCTAssertTrue(scroll === initialScroll)
        XCTAssertEqual(controller.view.intrinsicContentSize.height, 500, accuracy: 1)
        XCTAssertEqual(scroll.frame.height, 130, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(scroll.documentView).frame.height, 460, accuracy: 1)
    }

    @MainActor
    func testBoardScrollPreservesOffsetUntilContentFitsAndUsesRightGutter() throws {
        _ = NSApplication.shared
        func dashboard(chats: Int) -> some View {
            AgentsDashboard(showProcesses: true, sections: [section(chats: chats)],
                            reserve: AgentsReserve(rows: 22, appsLine: false), surface: .board)
        }

        let controller = NSHostingController(rootView: dashboard(chats: 22))
        controller.sizingOptions = [.intrinsicContentSize]
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 384, height: 350),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.contentViewController = controller
        defer { window.contentViewController = nil }

        func settle(chats: Int, height: CGFloat) {
            controller.rootView = dashboard(chats: chats)
            window.setContentSize(NSSize(width: 384, height: height))
            controller.view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
            controller.view.layoutSubtreeIfNeeded()
        }

        settle(chats: 22, height: 350)
        let scroll = try XCTUnwrap(firstScroll(in: controller.view))
        let clip = scroll.contentView
        let document = try XCTUnwrap(scroll.documentView)
        let scroller = try XCTUnwrap(scroll.verticalScroller)
        let cardRight = 384 - BoardWidth.inset
        let scrollerFrame = scroller.convert(scroller.bounds, to: nil)
        XCTAssertEqual(scroll.scrollerStyle, .legacy)
        XCTAssertFalse(scroller.isHidden)
        XCTAssertGreaterThanOrEqual(scrollerFrame.minX, cardRight - 0.5)
        XCTAssertLessThanOrEqual(scrollerFrame.maxX, 384.5)
        XCTAssertGreaterThan(scrollerFrame.width, 0)

        func top() -> CGFloat {
            clip.isFlipped ? document.frame.minY : document.frame.maxY - clip.bounds.height
        }
        func moveDown() -> CGFloat {
            let y = top() + (clip.isFlipped ? 100 : -100)
            clip.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
            XCTAssertEqual(clip.bounds.minY, y, accuracy: 0.5)
            return y
        }
        func assertFits() {
            XCTAssertTrue(scroll === firstScroll(in: controller.view))
            XCTAssertTrue(document === scroll.documentView)
            XCTAssertLessThanOrEqual(document.frame.height, clip.bounds.height + 0.5)
            XCTAssertEqual(clip.bounds.minY, top(), accuracy: 0.5)
            XCTAssertTrue(scroller.isHidden)
        }

        let offset = moveDown()
        settle(chats: 20, height: 350)
        XCTAssertGreaterThan(document.frame.height, clip.bounds.height)
        XCTAssertEqual(clip.bounds.minY, offset, accuracy: 0.5)
        settle(chats: 2, height: 350)
        assertFits()
        let deviceTop = clip.convert(NSPoint(x: 0, y: clip.isFlipped ? clip.bounds.minY : clip.bounds.maxY), to: nil).y
        let documentTop = clip.convert(NSPoint(x: 0, y: clip.isFlipped ? document.frame.minY : document.frame.maxY), to: nil).y
        XCTAssertEqual(deviceTop, documentTop, accuracy: 0.5)

        settle(chats: 10, height: 350)
        _ = moveDown()
        settle(chats: 10, height: 720)
        assertFits()
        XCTAssertEqual(scroll.convert(scroll.bounds, to: nil).minY, 50, accuracy: 1)
    }

    @MainActor
    func testBoardWidthTracksFilteredRowsAndKeepsManualAdjustmentAtTheRightEdge() throws {
        _ = NSApplication.shared
        let model = MonitorModel.shared
        let board = FloatingWindow.agentsBoard
        let defaults = UserDefaults.standard
        let keys = [BoardWidth.widthKey, BoardPlacement.frameKey, "agentsTab", "showAIItem"]
        let previous = keys.map { defaults.object(forKey: $0) }
        let previousTab = model.agentsTab
        let previousAIItem = model.showAIItem
        let previousReport = model.agentsFeed.state.report
        defer {
            board.close()
            model.agentsTab = previousTab
            model.showAIItem = previousAIItem
            model.testApplyAgents(summary: nil, report: previousReport)
            for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) }
        }
        defaults.removeObject(forKey: BoardWidth.widthKey)
        defaults.removeObject(forKey: BoardPlacement.frameKey)
        model.agentsTab = "local"
        model.showAIItem = false

        let short = chat(0)
        let longest = chat(2, title: String(repeating: "Wide visible chat ", count: 6))
        let idle = chat(3, title: String(repeating: "Hidden idle chat ", count: 12))

        func apply(_ chats: [AgentChat], to window: NSWindow) {
            model.testApplyAgents(summary: nil, report: AgentReport(chats: chats, apps: []))
            settle(window)
        }
        func settle(_ window: NSWindow) {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.12))
            window.contentView?.layoutSubtreeIfNeeded()
        }

        board.open(model: model)
        let window = try XCTUnwrap(board.window)
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame
        apply([short, idle], to: window)
        XCTAssertEqual(window.frame.width, 384, accuracy: 0.5)
        if let screen {
            window.setFrameTopLeftPoint(NSPoint(x: screen.maxX - window.frame.width, y: screen.maxY))
        }
        apply([short, idle, longest], to: window)
        let wide = window.frame.width
        let right = window.frame.maxX
        XCTAssertGreaterThan(wide, 500)
        XCTAssertLessThan(wide, BoardWidth.clamped(900, screenWidth: screen?.width ?? .infinity) - 40)
        if let screen { XCTAssertEqual(right, screen.maxX, accuracy: 0.5) }

        let notice = Notification(name: NSWindow.didResizeNotification, object: window)
        board.windowWillStartLiveResize(notice)
        window.setFrame(NSRect(x: window.frame.minX - 40, y: window.frame.minY,
                               width: wide + 40, height: window.frame.height), display: true)
        settle(window)
        XCTAssertEqual(window.frame.width, wide + 40, accuracy: 0.5)
        board.windowDidEndLiveResize(notice)
        apply([short, idle], to: window)
        XCTAssertEqual(window.frame.width, 424, accuracy: 0.5)
        if screen != nil { XCTAssertEqual(window.frame.maxX, right, accuracy: 0.5) }
        apply([short, idle, longest], to: window)
        XCTAssertEqual(window.frame.width, wide + 40, accuracy: 0.5)

        let frame = window.frame
        board.windowWillStartLiveResize(notice)
        window.setFrame(NSRect(x: frame.minX, y: frame.minY - 30,
                               width: frame.width, height: frame.height + 30), display: true)
        board.windowDidEndLiveResize(notice)
        apply([short, idle], to: window)
        XCTAssertEqual(window.frame.width, 424, accuracy: 0.5)
        XCTAssertEqual(window.frame.height, frame.height + 30, accuracy: 0.5)
    }

    @MainActor
    func testBoardMeasuresRemoteRowsAndWaitingTimeInTheSelectedTab() throws {
        _ = NSApplication.shared
        let now = Date().timeIntervalSince1970
        var waiting = chat(0, title: String(repeating: "Waiting for input ", count: 4))
        waiting.desktopURL = URL(string: "codex://thread/example")
        waiting.activity = .waitingForUser
        waiting.waitingSince = now - 60
        var local = section(chats: 0)
        local.report?.chats = [waiting]
        var remote = AgentsView.remoteSection(RemoteHostState(alias: "mbp", status: .ok))
        remote.remoteRows = [RemoteAgentRow(id: "remote:wide", host: "mbp",
            agent: RemoteAgent(tool: "codex", project: nil, chat: String(repeating: "Wide remote chat ", count: 9),
                               status: "waiting", ram: nil, cpuPct: nil, procs: nil,
                               model: "gpt-6.2-sol", effort: "high", subagents: 2))]

        var measuredWidth: CGFloat = 0
        func dashboard(tab: AgentsTab) -> AgentsDashboard {
            AgentsDashboard(sections: [local, remote], reserve: AgentsReserve(),
                            selectedTab: tab, surface: .board,
                            onBoardContentWidthChanged: { measuredWidth = $0 })
        }
        let controller = NSHostingController(rootView: dashboard(tab: .local))
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 384, height: 640),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentViewController = controller
        defer { window.contentViewController = nil }

        func measure(_ tab: AgentsTab) -> CGFloat {
            controller.rootView = dashboard(tab: tab)
            controller.view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
            return measuredWidth
        }
        let localWidth = measure(.local)
        waiting.waitingSince = now - 600_000
        local.report?.chats = [waiting]
        let longerWaitingWidth = measure(.local)
        XCTAssertGreaterThan(longerWaitingWidth, localWidth + 8)
        let remoteWidth = measure(.host("mbp"))
        XCTAssertGreaterThan(remoteWidth, longerWaitingWidth + 100)
        XCTAssertEqual(measure(.all), remoteWidth)
        XCTAssertEqual(measure(.local), longerWaitingWidth)
    }

    @MainActor
    private func firstScroll(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { self.firstScroll(in: $0) }.first
    }

    private struct FooterProbe: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ nsView: NSView, context: Context) {}
    }

    @MainActor
    func testDashboardHeightGrowsByTheRenderedTimelineRows() {
        var local = section(chats: 0)
        var main = chat(0)
        main.role = .main
        let workers = (1...3).map { number in
            AgentRun(agentID: "worker-\(number)", start: 800, end: 900, running: false,
                     model: .sonnet, effort: .high)
        }
        for surface in [AgentsSurface.bubble, .board] {
            main.history = HistoryBuilder().history(runs: Array(workers.prefix(1)), now: 1000)
            local.report?.chats = [main]
            let withOne = height(local, expanded: [main.id], surface: surface)
            main.history = HistoryBuilder().history(runs: workers, now: 1000)
            local.report?.chats = [main]
            let withThree = height(local, expanded: [main.id], surface: surface)
            XCTAssertEqual(withThree - withOne, 2 * (HistoryGeometry.laneHeight + HistoryGeometry.laneGap), accuracy: 0.5)
        }
    }

    @MainActor
    func testBubbleStopsAtScreenCeilingAndShrinksBelowIt() {
        let naturalHeight = height(section(chats: 1))
        let ceiling = naturalHeight + 70
        XCTAssertEqual(height(section(chats: 12), ceiling: ceiling), ceiling, accuracy: 0.5)
        XCTAssertEqual(height(section(chats: 1), ceiling: ceiling), naturalHeight, accuracy: 0.5)
        XCTAssertLessThan(height(section(chats: 1), ceiling: ceiling), ceiling)
    }

    @MainActor
    func testProcessFilterAndExpansionChangeHeight() {
        let local = section(chats: 6)
        XCTAssertEqual(height(local, processes: true) - height(local, processes: false), 120, accuracy: 0.5)

        var expandable = section(chats: 0)
        expandable.report?.chats = [AgentChat(id: "chat", kind: .chat(.claude), project: nil, title: "Chat",
            status: .busy, rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1], footprint: 100, cpuPercent: 0,
            runningAgents: 1, subagents: [SubagentInfo(id: "worker", type: "worker", description: "Test")])]
        XCTAssertEqual(height(expandable, expanded: ["chat"]) - height(expandable), 40, accuracy: 0.5)
    }

    @MainActor
    func testTabsUseTheirOwnChromeAndRows() {
        let local = section(chats: 2)
        let remote = AgentsView.remoteSection(RemoteHostState(alias: "mbp", status: .offline))
        let localHeight = height(local, remote: remote, tab: .local)
        let remoteHeight = height(local, remote: remote, tab: .host("mbp"))
        let allHeight = height(local, remote: remote, tab: .all)
        XCTAssertEqual(localHeight - remoteHeight, 60 + 40, accuracy: 0.5)
        // All zeigt zwei Rechnerköpfe à 40 pt und zwei lokale Chats.
        XCTAssertEqual(allHeight - remoteHeight, 86, accuracy: 0.5)
    }

    @MainActor
    func testRemoteWorkersAddRowsOnlyToTheirOwnDeviceWhileRunning() {
        let peer = LocalDeviceIdentity.label == "Pro" ? "mac" : "mbp"
        let base = section(chats: 1)
        var local = base
        local.report?.soloJobs = (0..<13).map { number in
            SoloActivity.Job(id: "\(number)", project: "Headroom", card: "Tests", role: "sol",
                model: "gpt-6.2-sol", effort: "high", host: peer, pid: 1, started: 830, ended: 950)
        }
        var running = local
        running.report?.soloJobs[0].ended = nil
        let remote = AgentsView.remoteSection(RemoteHostState(alias: peer, status: .ok))
        for surface in [AgentsSurface.bubble, .board] {
            XCTAssertEqual(height(local, remote: remote, surface: surface),
                           height(base, remote: remote, surface: surface), accuracy: 0.5)
            XCTAssertEqual(height(local, remote: remote, tab: .host(peer), surface: surface),
                           height(base, remote: remote, tab: .host(peer), surface: surface), accuracy: 0.5)
            if surface == .bubble {
                XCTAssertGreaterThan(height(running, remote: remote, tab: .host(peer), surface: surface),
                                     height(base, remote: remote, tab: .host(peer), surface: surface) - 1)
            }
        }
    }

    @MainActor
    func testFinishedProRunsRenderInTheProTabWhenLiveDataIsUnavailable() {
        let onPro = LocalDeviceIdentity.label == "Pro"
        let tab: AgentsTab = onPro ? .local : .host("mbp")
        let peer = onPro ? "mac" : "mbp"
        let now = Date().timeIntervalSince1970
        let base = section(chats: 0)
        var local = base
        local.report?.soloFinishedJobs = [SoloActivity.Job(id: "finished", project: "A project", card: "A card",
            role: "sol", model: "gpt-6.2-sol", effort: "high", host: "mbp", pid: 1, started: now - 60, ended: now - 30)]
        let remote = AgentsView.remoteSection(RemoteHostState(alias: peer, status: .offline))
        XCTAssertFalse(remote.notice?.isEmpty ?? true)
        XCTAssertEqual(remote.remoteRows?.count, 0)
        XCTAssertGreaterThan(height(local, remote: remote, tab: tab, processes: false),
                             height(base, remote: remote, tab: tab, processes: false))
        XCTAssertEqual(height(local, remote: remote, tab: .all, processes: false),
                       height(base, remote: remote, tab: .all, processes: false), accuracy: 0.5)
    }

    @MainActor
    func testRemoteDeviceLoadNormalizesCPUAndHandlesMissingMetrics() {
        func section(cpu: Double?, gpu: Double?, cores: Int?) -> AgentHostSection {
            let system = RemoteSystem(cpuPct: cpu, gpuPct: gpu, cores: cores, ramUsed: nil, ramTotal: nil,
                                      pressure: nil, swapUsed: nil, watts: nil, dcInWatts: nil)
            let snapshot = RemoteSnapshot(host: "synthetic", receivedAt: Date(), clockDiffers: false,
                                          system: system, agents: [], apps: nil)
            return AgentsView.remoteSection(RemoteHostState(alias: "mbp", status: .ok, snapshot: snapshot))
        }
        let gpuHigher = section(cpu: 240, gpu: 65, cores: 8)
        XCTAssertEqual(gpuHigher.deviceLoad?.cpuLabel, "CPU 30 %")
        XCTAssertEqual(gpuHigher.deviceLoad?.gpuLabel, "GPU 65 %")
        XCTAssertEqual(gpuHigher.cpuStep, Load.cpu(percent: 30).map { LoadStep.step(for: $0) })

        let gpuOnly = section(cpu: nil, gpu: 65, cores: nil)
        XCTAssertEqual(gpuOnly.deviceLoad?.cpuLabel, "CPU —")
        XCTAssertEqual(gpuOnly.deviceLoad?.gpuLabel, "GPU 65 %")
        XCTAssertNil(gpuOnly.cpuStep)

        let cpuOnly = section(cpu: 400, gpu: nil, cores: 8)
        XCTAssertEqual(cpuOnly.deviceLoad?.cpuLabel, "CPU 50 %")
        XCTAssertEqual(cpuOnly.deviceLoad?.gpuLabel, "GPU —")
        XCTAssertNil(section(cpu: 240, gpu: nil, cores: nil).deviceLoad)
    }

    // MARK: M-A1e K1c – Pulsieren und Last-Block

    @MainActor
    private func pulseView() -> PulseLayerView {
        PulseLayerView(frame: NSRect(x: 0, y: 0, width: 8, height: 8))
    }

    /// E26/R10: Die Animation wird einmal angelegt und bleibt (kein Neustart je Lauf).
    @MainActor
    func testPulseAddedOnce() {
        let view = pulseView()
        view.apply(pulsing: true, color: .systemGreen, reduceMotion: false)
        let first = view.dot.animation(forKey: PulseLayerView.animationKey)
        XCTAssertNotNil(first)
        view.apply(pulsing: true, color: .systemGreen, reduceMotion: false)
        XCTAssertEqual(PulseLayerView.animationKey, "pulse")
        XCTAssertEqual(view.dot.animationKeys(), ["pulse"])
        XCTAssertTrue(view.dot.animation(forKey: PulseLayerView.animationKey) === first)
        XCTAssertEqual(first?.isRemovedOnCompletion, false)
    }

    /// Bewegung reduzieren: statischer Punkt. Erst pulsieren lassen, damit „Animation entfernt“ geprüft wird.
    @MainActor
    func testReduceMotionStatic() {
        let view = pulseView()
        view.apply(pulsing: true, color: .systemGreen, reduceMotion: false)
        XCTAssertNotNil(view.dot.animation(forKey: PulseLayerView.animationKey))
        view.apply(pulsing: true, color: .systemGreen, reduceMotion: true)
        XCTAssertNil(view.dot.animationKeys())
        XCTAssertEqual(view.dot.opacity, 1)
    }

    @MainActor
    func testPulseStops() {
        let view = pulseView()
        view.apply(pulsing: true, color: .systemGreen, reduceMotion: false)
        XCTAssertNotNil(view.dot.animation(forKey: PulseLayerView.animationKey))
        view.apply(pulsing: false, color: .systemGreen, reduceMotion: false)
        XCTAssertNil(view.dot.animationKeys())
    }

    /// Review 5: Der Last-Block (nur lokal) kostet genau `loadBlockHeight`, ob `load` gefüllt ist oder nicht.
    /// Vor K4c rot, weil der Block fehlt.
    @MainActor
    func testLoadBlockKeepsHeight() {
        let load = AgentLoad(
            claudeCPU: 12, claudeGPU: 3, claudeParts: [LoadPart(label: "Claude Helper", percent: 4)],
            chatsCPU: 20, chatParts: [LoadPart(label: "node", percent: 6)],
            other: [LoadPart(label: "WindowServer", percent: 5)], system: 30)
        let local = height(section(chats: 3, isLocal: true, load: load))
        let remote = height(section(chats: 3, isLocal: false, load: load))
        XCTAssertEqual(local - remote, AgentsLayout.loadBlockHeight, accuracy: 0.5)
        XCTAssertEqual(AgentsLayout.loadBlockHeight, 60)
        XCTAssertEqual(height(section(chats: 3, isLocal: true, load: nil)), local, accuracy: 0.5)
    }
}
