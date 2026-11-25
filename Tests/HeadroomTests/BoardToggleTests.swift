import AppKit
import Combine
import XCTest
@testable import Headroom

final class BoardToggleTests: XCTestCase {
    @MainActor
    func testAIMenuActionPreservesWindowHostingTabPinAndScroll() throws {
        let app = NSApplication.shared
        let model = MonitorModel.shared
        let controller = MenuBarController(model: model, isBoardWindowOnActiveSpace: { _ in true })
        let board = FloatingWindow.agentsBoard
        let bubble = TransientPanel.shared
        let defaults = UserDefaults.standard
        let keys = [BoardPlacement.pinnedKey, BoardPlacement.frameKey, BoardWidth.widthKey, "showAIItem", "agentsTab"]
        let previous = keys.map { defaults.object(forKey: $0) }
        let (metric, page, tab, showAIItem) = (model.metric, model.page, model.agentsTab, model.showAIItem)
        model.showAIItem = false
        model.agentsTab = "local"
        defer {
            bubble.close()
            board.close()
            model.metric = metric
            model.page = page
            model.agentsTab = tab
            model.showAIItem = showAIItem
            for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) }
        }

        func clickAI() {
            XCTAssertTrue(app.sendAction(NSSelectorFromString("aiClicked"), to: controller, from: nil))
        }

        FloatingWindow.pinAgentsBoard(model: model)
        let window = try XCTUnwrap(board.window)
        let host = try XCTUnwrap(window.contentView)
        let top = window.screen?.visibleFrame.maxY ?? 800
        let left = window.screen.map { $0.visibleFrame.minX + 60 } ?? 60
        let maxWidth = min(BoardWidth.maximum, (window.screen?.visibleFrame.width ?? 1100) - 68)
        let maxHeight = window.screen?.visibleFrame.height ?? 740
        window.setFrameTopLeftPoint(NSPoint(x: left, y: top))
        model.testApplyAgents(summary: nil, report: makeReport(count: 1))
        settle(window)
        let small = window.frame
        model.testApplyAgents(summary: nil, report: makeReport(count: 9))
        settle(window)
        XCTAssertGreaterThan(window.frame.height, small.height)
        XCTAssertEqual(window.frame.maxY, small.maxY)

        let now = Date().timeIntervalSince1970
        var report = makeReport(count: 36)
        report.chats[0].role = .main
        report.chats[0].history = HistoryBuilder().history(runs: (0..<30).map { index in
            AgentRun(agentID: "worker-\(index)", start: now - 100, end: now - 20,
                     running: false, model: .sonnet, effort: .high)
        }, now: now)
        report.chats[0].history?.modelSwitches = (0..<20).map { index in
            ModelSwitch(time: now - 60 + Double(index), from: "Sonnet", to: "Opus")
        }
        for (size, floats) in [(NSSize(width: 520, height: 380), false),
                               (NSSize(width: maxWidth, height: maxHeight), true)] {
            let notice = Notification(name: NSWindow.didResizeNotification, object: window)
            board.windowWillStartLiveResize(notice)
            window.setFrame(NSRect(x: left, y: top - size.height, width: size.width, height: size.height), display: true)
            board.windowDidEndLiveResize(notice)
            board.setAlwaysOnTop(floats)
            model.testApplyAgents(summary: nil, report: report)
            model.testSetExpanded([report.chats[0].id])
            settle(window)
            XCTAssertEqual(window.frame.size, size)

            let scroll = try XCTUnwrap(firstScroll(in: host))
            let document = try XCTUnwrap(scroll.documentView)
            let timelineHeight = HistoryGeometry.height(laneCount: 30, modelSwitchCount: 20)
            XCTAssertGreaterThanOrEqual(document.bounds.height, CGFloat(report.chats.count) * AgentsLayout.rowHeight + timelineHeight)
            let clip = scroll.contentView
            let topOffset = clip.isFlipped ? document.bounds.minY : document.bounds.maxY - clip.bounds.height
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: topOffset + (clip.isFlipped ? 180 : -180)))
            scroll.reflectScrolledClipView(clip)
            let offset = clip.bounds.origin
            XCTAssertNotEqual(offset.y, topOffset)
            let frame = window.frame
            let visible = window.screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1100, height: 800)
            let detail = AgentHistoryDetailWindow.Coordinator(visibleFrame: { _ in visible })
            defer { detail.close() }
            detail.update(AgentHistoryDetail(chat: report.chats[0], now: now, minutes: .constant(60),
                promptOnHover: false, promptPreview: { _, _ in nil }, dismiss: {}),
                baseWidth: frame.width, parent: window)
            let zoom = try XCTUnwrap(window.childWindows?.first)

            clickAI()
            settle(window)
            XCTAssertFalse(window.isVisible)
            XCTAssertFalse(zoom.isVisible)
            XCTAssertFalse(board.isOpen)
            XCTAssertFalse(bubble.isOpen)
            XCTAssertTrue(BoardPlacement.isPinned(defaults))
            clickAI()
            settle(window)
            XCTAssertTrue(window.isVisible)
            XCTAssertTrue(zoom.isVisible)
            XCTAssertTrue(window.childWindows?.first === zoom)
            XCTAssertTrue(board.isOpen)
            XCTAssertTrue(board.window === window)
            XCTAssertTrue(window.contentView === host)
            XCTAssertTrue(firstScroll(in: host) === scroll)
            XCTAssertEqual(window.frame, frame)
            XCTAssertEqual(clip.bounds.origin, offset)
            XCTAssertEqual(model.agentsFeed.state.agentsTab, "local")
            XCTAssertEqual(board.alwaysOnTop, floats)
            XCTAssertEqual(window.level, floats ? .floating : .normal)
        }

        let detachedFrame = window.frame
        controller.returnAgentsToPopover()
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(board.isOpen)
        XCTAssertFalse(BoardPlacement.isPinned(defaults))
        XCTAssertTrue(bubble.isOpen)
        XCTAssertEqual(model.metric, .agents)
        clickAI()
        XCTAssertFalse(bubble.isOpen)
        clickAI()
        XCTAssertTrue(bubble.isOpen)
        XCTAssertFalse(board.isOpen)
        FloatingWindow.pinAgentsBoard(model: model)
        XCTAssertFalse(bubble.isOpen)
        XCTAssertTrue(board.window === window)
        XCTAssertEqual(window.frame, detachedFrame)
        XCTAssertTrue(board.alwaysOnTop)
    }

    @MainActor
    func testAIMenuClicksToggleBubbleWhenBoardIsOnAnotherSpace() throws {
        let app = NSApplication.shared
        let model = MonitorModel.shared
        let board = FloatingWindow.agentsBoard
        let surface = FloatingWindow.shared
        let bubble = TransientPanel.shared
        let defaults = UserDefaults.standard
        let keys = [BoardPlacement.pinnedKey, BoardPlacement.frameKey, BoardWidth.widthKey, "showAIItem"]
        let previous = keys.map { defaults.object(forKey: $0) }
        let (metric, page, showAIItem) = (model.metric, model.page, model.showAIItem)
        model.showAIItem = false
        defer {
            bubble.close()
            surface.close()
            board.close()
            model.metric = metric
            model.page = page
            model.showAIItem = showAIItem
            for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) }
        }

        FloatingWindow.pinAgentsBoard(model: model)
        board.setAlwaysOnTop(false)
        let window = try XCTUnwrap(board.window)
        let host = try XCTUnwrap(window.contentView)
        var boardOnActiveSpace = true
        let controller = MenuBarController(model: model, isBoardWindowOnActiveSpace: {
            XCTAssertTrue($0 === window)
            return boardOnActiveSpace
        })

        func clickAI() {
            XCTAssertTrue(app.sendAction(NSSelectorFromString("aiClicked"), to: controller, from: nil))
        }

        settle(window)
        let frame = window.frame
        boardOnActiveSpace = false
        model.metric = .ram
        model.page = .settings
        surface.open(model: model)
        XCTAssertTrue(surface.isOpen)
        let metricChange = model.$metric.dropFirst().sink { metric in
            if metric == .agents { XCTAssertFalse(surface.isOpen) }
        }
        let pageChange = model.$page.dropFirst().sink { page in
            if page == .main { XCTAssertFalse(surface.isOpen) }
        }
        clickAI()
        XCTAssertFalse(surface.isOpen)
        XCTAssertTrue(bubble.isOpen)
        XCTAssertEqual(model.metric, .agents)
        XCTAssertEqual(model.page, .main)
        metricChange.cancel()
        pageChange.cancel()
        controller.select(metric: .ram)
        XCTAssertTrue(bubble.isOpen)
        XCTAssertEqual(model.metric, .ram)
        controller.select(metric: .ram)
        XCTAssertFalse(bubble.isOpen)

        for page in [Page.settings, .explanation] {
            controller.select(metric: .ram)
            model.page = page
            let bubbleWindow = try XCTUnwrap(bubble.window)
            clickAI()
            XCTAssertTrue(bubble.window === bubbleWindow)
            XCTAssertTrue(bubbleWindow.isVisible)
            XCTAssertEqual(model.metric, .agents)
            XCTAssertEqual(model.page, .main)
            clickAI()
            XCTAssertFalse(bubble.isOpen)
        }
        boardOnActiveSpace = true

        for boardVisible in [true, false] {
            if !boardVisible { clickAI() }
            XCTAssertEqual(window.isVisible, boardVisible)
            boardOnActiveSpace = false

            for bubbleOpen in [true, false] {
                clickAI()
                XCTAssertEqual(bubble.isOpen, bubbleOpen)
                XCTAssertEqual(model.metric, .agents)
                XCTAssertEqual(board.isOpen, boardVisible)
                XCTAssertEqual(window.isVisible, boardVisible)
                XCTAssertTrue(board.window === window)
                XCTAssertTrue(window.contentView === host)
                XCTAssertEqual(window.frame, frame)
                XCTAssertEqual(window.level, .normal)
                XCTAssertTrue(BoardPlacement.isPinned(defaults))
            }

            boardOnActiveSpace = true
        }

        clickAI()
        XCTAssertFalse(bubble.isOpen)
        XCTAssertTrue(board.isOpen)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(board.window === window)
        XCTAssertEqual(window.frame, frame)
    }

    @MainActor
    func testAIMenuProbesHiddenBoardBeforeRestoringIt() throws {
        let app = NSApplication.shared
        let model = MonitorModel.shared
        let board = FloatingWindow.agentsBoard
        let bubble = TransientPanel.shared
        let defaults = UserDefaults.standard
        let keys = [BoardPlacement.pinnedKey, BoardPlacement.frameKey, "showAIItem"]
        let previous = keys.map { defaults.object(forKey: $0) }
        let (metric, page, showAIItem) = (model.metric, model.page, model.showAIItem)
        model.showAIItem = false
        defer {
            bubble.close()
            board.close()
            model.metric = metric
            model.page = page
            model.showAIItem = showAIItem
            for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) }
        }

        FloatingWindow.pinAgentsBoard(model: model)
        board.setAlwaysOnTop(false)
        let window = try XCTUnwrap(board.window)
        let host = try XCTUnwrap(window.contentViewController)
        let number = window.windowNumber
        let frame = window.frame
        var boardOnActiveSpace = true
        var visibilityAtSpaceCheck: [Bool] = []
        let controller = MenuBarController(model: model, isBoardWindowOnActiveSpace: { checkedWindow in
            XCTAssertTrue(checkedWindow === window)
            let visible = checkedWindow.isVisible
            visibilityAtSpaceCheck.append(visible)
            return !visible || boardOnActiveSpace
        })

        func clickAI() {
            XCTAssertTrue(app.sendAction(NSSelectorFromString("aiClicked"), to: controller, from: nil))
        }

        clickAI()
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(board.isOpen)
        boardOnActiveSpace = false
        model.metric = .agents
        model.page = .settings

        for bubbleOpen in [true, false, true] {
            visibilityAtSpaceCheck.removeAll()
            clickAI()
            XCTAssertEqual(visibilityAtSpaceCheck, [true])
            XCTAssertEqual(bubble.isOpen, bubbleOpen)
            XCTAssertEqual(bubble.window?.isVisible ?? false, bubbleOpen)
            XCTAssertEqual(model.page, .main)
            XCTAssertFalse(board.isOpen)
            XCTAssertFalse(window.isVisible)
            XCTAssertTrue(board.window === window)
            XCTAssertTrue(window.contentViewController === host)
            XCTAssertEqual(window.frame, frame)
            XCTAssertTrue(BoardPlacement.isPinned(defaults))
        }

        boardOnActiveSpace = true
        clickAI()
        XCTAssertFalse(bubble.isOpen)
        XCTAssertTrue(board.isOpen)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(board.window === window)
        XCTAssertTrue(window.contentViewController === host)
        XCTAssertEqual(window.windowNumber, number)
        XCTAssertEqual(window.frame, frame)
        clickAI()
        XCTAssertFalse(board.isOpen)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(bubble.isOpen)
    }

    @MainActor
    func testRemoteMenuClicksSwitchHostAndAnchorOnAnotherSpace() throws {
        let app = NSApplication.shared
        let model = MonitorModel.shared
        let board = FloatingWindow.agentsBoard
        let bubble = TransientPanel.shared
        let defaults = UserDefaults.standard
        let keys = [BoardPlacement.pinnedKey, BoardPlacement.frameKey, BoardWidth.widthKey,
                    "showAIItem", "agentsTab"]
        let previous = keys.map { defaults.object(forKey: $0) }
        let (metric, page, tab, showAIItem) = (model.metric, model.page, model.agentsTab, model.showAIItem)
        let (armed, ceiling, hosts, states, minutes, now) =
            (model.armedLeftRunning, model.agentListCeiling, model.remoteHosts,
             model.remoteStates, model.agentSinceMinutes, model.agentHistoryNow)
        let remoteHosts = ["test-alpha", "test-beta"]
        var boardOnActiveSpace = true
        let controller = MenuBarController(model: model, isBoardWindowOnActiveSpace: { _ in boardOnActiveSpace })
        model.showAIItem = false
        model.testSetDisplayState(armedID: nil, listCeiling: ceiling, remoteHosts: remoteHosts,
                                  remoteStates: [], sinceMinutes: [:])
        defer {
            bubble.close()
            board.close()
            model.metric = metric
            model.page = page
            model.agentsTab = tab
            model.showAIItem = showAIItem
            model.testSetDisplayState(armedID: armed, listCeiling: ceiling, remoteHosts: hosts,
                                      remoteStates: states, sinceMinutes: minutes, historyNow: now)
            for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) }
        }

        FloatingWindow.pinAgentsBoard(model: model)
        board.setAlwaysOnTop(true)
        let boardWindow = try XCTUnwrap(board.window)
        let visible = (boardWindow.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1100, height: 800)
        let statusWindow = NSWindow(contentRect: NSRect(x: visible.midX - 90, y: visible.maxY - 24,
                                                        width: 180, height: 24),
                                    styleMask: .borderless, backing: .buffered, defer: false)
        let statusView = try XCTUnwrap(statusWindow.contentView)
        let buttons = remoteHosts.indices.map { index in
            let button = NSStatusBarButton(frame: NSRect(x: 90 * index, y: 0, width: 40, height: 24))
            statusView.addSubview(button)
            return button
        }
        let buttonFrames = buttons.map { button in
            statusWindow.convertToScreen(button.convert(button.bounds, to: nil))
        }
        XCTAssertNotEqual(buttonFrames[0].midX, buttonFrames[1].midX)
        bubble.followMetric(of: model) { [weak controller] in controller?.anchorScreenX(for: $0) }

        func click(_ index: Int) {
            controller.selectRemoteHost(remoteHosts[index], from: buttons[index])
        }
        click(0)
        XCTAssertEqual(model.agentsTab, AgentsLayout.storageKey(.host(remoteHosts[0])))
        XCTAssertTrue(board.window === boardWindow)
        XCTAssertFalse(bubble.isOpen)
        settle(boardWindow)
        let frame = boardWindow.frame

        for boardVisible in [true, false] {
            if !boardVisible {
                XCTAssertTrue(app.sendAction(NSSelectorFromString("aiClicked"), to: controller, from: nil))
            }
            boardOnActiveSpace = false
            controller.select(metric: .ram)
            model.page = .settings
            for index in buttons.indices {
                click(index)
                let window = try XCTUnwrap(bubble.window)
                settle(window)
                XCTAssertTrue(bubble.window === window)
                XCTAssertTrue(window.isVisible)
                XCTAssertEqual(model.metric, .agents)
                XCTAssertEqual(model.page, .main)
                XCTAssertEqual(model.agentsTab, AgentsLayout.storageKey(.host(remoteHosts[index])))
                let anchor = buttonFrames[index]
                XCTAssertEqual(try XCTUnwrap(controller.anchorScreenX(for: .agents)), anchor.midX, accuracy: 0.5)
                XCTAssertEqual(window.frame.maxY, anchor.minY - 2, accuracy: 0.5)
                let inset = BubbleShape.cornerRadius + BubbleShape.arrowWidth / 2
                let arrow = min(max(anchor.midX - window.frame.minX, inset), window.frame.width - inset)
                XCTAssertEqual(bubble.arrow.x, arrow, accuracy: 0.5)
                XCTAssertEqual(board.isOpen, boardVisible)
                XCTAssertEqual(boardWindow.isVisible, boardVisible)
                XCTAssertTrue(board.window === boardWindow)
                XCTAssertEqual(boardWindow.frame, frame)
                XCTAssertEqual(boardWindow.level, .floating)
                XCTAssertTrue(BoardPlacement.isPinned(defaults))
            }
            bubble.close()
            boardOnActiveSpace = true
        }
    }

    @MainActor
    func testRemoteMenuClicksProbeHiddenBoardAndAnchorOffSpace() throws {
        let app = NSApplication.shared
        let model = MonitorModel.shared
        let board = FloatingWindow.agentsBoard
        let surface = FloatingWindow.shared
        let bubble = TransientPanel.shared
        let defaults = UserDefaults.standard
        let keys = [BoardPlacement.pinnedKey, BoardPlacement.frameKey, BoardWidth.widthKey,
                    "showAIItem", "agentsTab", "agentCounterOnlyHosts"]
        let previous = keys.map { defaults.object(forKey: $0) }
        let (metric, page, tab, showAIItem) = (model.metric, model.page, model.agentsTab, model.showAIItem)
        let (armed, ceiling, hosts, states, minutes, now, yielded) =
            (model.armedLeftRunning, model.agentListCeiling, model.remoteHosts,
             model.remoteStates, model.agentSinceMinutes, model.agentHistoryNow, model.remoteItemsYielded)
        let remoteHosts = ["probe-alpha", "probe-beta"]
        defer {
            bubble.close()
            surface.close()
            board.close()
            model.metric = metric
            model.page = page
            model.agentsTab = tab
            model.showAIItem = showAIItem
            model.testSetDisplayState(armedID: armed, listCeiling: ceiling, remoteHosts: hosts,
                                      remoteStates: states, sinceMinutes: minutes, historyNow: now)
            model.remoteItemsYielded = yielded
            for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) }
        }
        defaults.removeObject(forKey: "agentCounterOnlyHosts")
        model.showAIItem = false
        model.remoteItemsYielded = false
        model.testSetDisplayState(armedID: nil, listCeiling: ceiling, remoteHosts: remoteHosts,
                                  remoteStates: [], sinceMinutes: [:])

        FloatingWindow.pinAgentsBoard(model: model)
        board.setAlwaysOnTop(false)
        let boardWindow = try XCTUnwrap(board.window)
        settle(boardWindow)
        let host = try XCTUnwrap(boardWindow.contentViewController)
        let frame = boardWindow.frame
        var boardOnActiveSpace = true
        var visibilityAtSpaceCheck: [Bool] = []
        let visible = (boardWindow.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1100, height: 800)
        let statusWindow = NSWindow(contentRect: NSRect(x: visible.midX - 150, y: visible.maxY - 24,
                                                        width: 300, height: 24),
                                    styleMask: .borderless, backing: .buffered, defer: false)
        let statusView = try XCTUnwrap(statusWindow.contentView)
        var statusButtons: [NSStatusBarButton] = []
        let controller = MenuBarController(model: model, makeStatusItem: { length in
            let button = NSStatusBarButton(frame: NSRect(x: 90 * statusButtons.count, y: 0,
                                                         width: 40, height: 24))
            statusView.addSubview(button)
            statusButtons.append(button)
            return SimulatedStatusItem(button: button, length: length)
        }, isBoardWindowOnActiveSpace: { window in
            XCTAssertTrue(window === boardWindow)
            visibilityAtSpaceCheck.append(window.isVisible)
            return !window.isVisible || boardOnActiveSpace
        })

        XCTAssertTrue(app.sendAction(NSSelectorFromString("aiClicked"), to: controller, from: nil))
        XCTAssertFalse(board.isOpen)
        XCTAssertFalse(boardWindow.isVisible)
        let number = boardWindow.windowNumber
        let screen = boardWindow.screen

        controller.install()
        func remoteButton(for slot: Int) -> NSStatusBarButton? {
            let identifier = NSUserInterfaceItemIdentifier("Headroom.remote.\(slot)")
            return statusButtons.first { $0.identifier == identifier }
        }
        let deadline = Date().addingTimeInterval(2)
        while remoteButton(for: 0) == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let buttons = try remoteHosts.indices.map { try XCTUnwrap(remoteButton(for: $0)) }
        func click(_ button: NSStatusBarButton) throws {
            XCTAssertEqual(model.remoteHosts, remoteHosts)
            XCTAssertTrue(button.target === controller)
            XCTAssertTrue(app.sendAction(try XCTUnwrap(button.action), to: button.target, from: button))
        }

        model.metric = .ram
        model.page = .explanation
        surface.open(model: model)
        XCTAssertTrue(surface.isOpen)

        visibilityAtSpaceCheck.removeAll()
        try click(buttons[0])
        XCTAssertEqual(visibilityAtSpaceCheck, [true])
        XCTAssertTrue(surface.isOpen)
        XCTAssertFalse(bubble.isOpen)
        XCTAssertEqual(model.metric, .agents)
        XCTAssertEqual(model.page, .explanation)
        XCTAssertEqual(model.agentsTab, AgentsLayout.storageKey(.host(remoteHosts[0])))
        XCTAssertFalse(board.isOpen)
        XCTAssertFalse(boardWindow.isVisible)
        model.metric = .ram

        boardOnActiveSpace = false
        for (button, alias) in zip(buttons.reversed(), remoteHosts.reversed()) {
            visibilityAtSpaceCheck.removeAll()
            try click(button)
            XCTAssertEqual(visibilityAtSpaceCheck, [true])
            XCTAssertFalse(surface.isOpen)
            XCTAssertTrue(bubble.isOpen)
            XCTAssertEqual(model.metric, .agents)
            XCTAssertEqual(model.page, .main)
            XCTAssertEqual(model.agentsTab, AgentsLayout.storageKey(.host(alias)))
            let window = try XCTUnwrap(bubble.window)
            let buttonWindow = try XCTUnwrap(button.window)
            let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            XCTAssertEqual(try XCTUnwrap(controller.anchorScreenX(for: .agents)), anchor.midX, accuracy: 0.5)
            XCTAssertEqual(window.frame.maxY, anchor.minY - 2, accuracy: 0.5)
            let inset = BubbleShape.cornerRadius + BubbleShape.arrowWidth / 2
            let arrow = min(max(anchor.midX - window.frame.minX, inset), window.frame.width - inset)
            XCTAssertEqual(bubble.arrow.x, arrow, accuracy: 0.5)
            XCTAssertFalse(board.isOpen)
            XCTAssertFalse(boardWindow.isVisible)
            XCTAssertFalse(boardWindow.isKeyWindow)
            XCTAssertTrue(board.window === boardWindow)
            XCTAssertTrue(boardWindow.contentViewController === host)
            XCTAssertEqual(boardWindow.windowNumber, number)
            XCTAssertEqual(boardWindow.frame, frame)
            XCTAssertEqual(boardWindow.screen, screen)
            XCTAssertTrue(BoardPlacement.isPinned(defaults))
        }
    }

    private final class SimulatedStatusItem: NSStatusItem {
        private let statusButton: NSStatusBarButton
        override var button: NSStatusBarButton? { statusButton }
        override var isVisible: Bool {
            get { itemIsVisible }
            set { itemIsVisible = newValue }
        }
        override var length: CGFloat {
            get { itemLength }
            set { itemLength = newValue }
        }
        private var itemIsVisible = true
        private var itemLength: CGFloat

        init(button: NSStatusBarButton, length: CGFloat) {
            statusButton = button
            itemLength = length
            super.init()
        }
    }

    private func makeReport(count: Int) -> AgentReport {
        AgentReport(chats: (0..<count).map { index in
            AgentChat(id: "board-\(index)", kind: .chat(.claude), project: nil, title: "Chat \(index)",
                      status: .busy, rootPID: 0, rootStartMicroseconds: 0,
                      memberPIDs: [], footprint: 0, cpuPercent: 0)
        }, apps: [])
    }

    @MainActor
    private func settle(_ window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func firstScroll(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { self.firstScroll(in: $0) }.first
    }
}
