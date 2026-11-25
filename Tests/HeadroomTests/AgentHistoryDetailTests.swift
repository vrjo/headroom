import AppKit
import SwiftUI
import XCTest
@testable import Headroom

final class AgentHistoryDetailTests: XCTestCase {
    @MainActor
    func testSoloWorkerDetailPulsesOnlyWhileTheFeedJobIsActive() throws {
        let time = Date().timeIntervalSince1970
        var job = SoloActivity.Job(id: "detail-worker", project: "Headroom", card: "@arbeit",
            role: "sol", model: "gpt-6.2-sol", effort: "medium", host: "local", pid: getpid(),
            started: time - 180, taskLabel: "Umsetzung Navigation")
        func row(_ job: SoloActivity.Job) -> AgentsTimelineRow {
            let detail = AgentHistoryDetail(chat: nil, now: time, minutes: .constant(5), promptOnHover: false,
                promptPreview: { _, _ in XCTFail("Solo detail read a prompt"); return nil }, dismiss: {},
                worker: SoloWorker(job: job, parentName: nil))
            return detail.timelineRow(at: time)
        }
        func alpha(_ row: AgentsTimelineRow, pulse: TimeInterval, reduced: Bool = false) throws -> CGFloat {
            var row = row
            row.pulseTime = pulse
            row.reduceMotionOverride = reduced
            let renderer = ImageRenderer(content: row.frame(width: HistoryGeometry.labelWidth + 306))
            let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            return try XCTUnwrap(image.colorAt(x: Int(HistoryGeometry.labelWidth) + 190, y: 13)).alphaComponent
        }
        let active = row(job)
        XCTAssertEqual(active.live, .working)
        XCTAssertEqual(try alpha(active, pulse: 0), 0.2, accuracy: 0.015)
        XCTAssertEqual(try alpha(active, pulse: HistoryPulse.period / 2), 1, accuracy: 0.015)
        XCTAssertEqual(try alpha(active, pulse: 0, reduced: true), 1, accuracy: 0.015)
        let activePhase = try XCTUnwrap(active.history?.phases.first)
        XCTAssertEqual(active.taskLine(for: HistoryHover(chatID: "", phase: activePhase, agentID: nil),
                                       promptLabel: nil), "Umsetzung Navigation")

        job.ended = time - 30
        let ended = row(job)
        XCTAssertEqual(ended.live, .idle)
        XCTAssertEqual(try alpha(ended, pulse: 0), 1, accuracy: 0.015)
        let endedPhase = try XCTUnwrap(ended.history?.phases.first)
        XCTAssertEqual(ended.taskLine(for: HistoryHover(chatID: "", phase: endedPhase, agentID: nil),
                                      promptLabel: nil), "Umsetzung Navigation")

        func missingPID(on host: String) -> SoloActivity.Job {
            SoloActivity.Job(id: job.id, project: job.project, card: job.card, role: job.role,
                model: job.model, effort: job.effort, host: host, pid: .max, started: job.started)
        }
        let deadLocal = row(missingPID(on: "local"))
        XCTAssertEqual(deadLocal.live, .idle)
        XCTAssertEqual(try alpha(deadLocal, pulse: 0), 1, accuracy: 0.015)
        let runningRemote = row(missingPID(on: "remote-test"))
        XCTAssertEqual(runningRemote.live, .working)
        XCTAssertEqual(try alpha(runningRemote, pulse: 0), 0.2, accuracy: 0.015)
    }

    @MainActor
    func testDetailZoomAndBoardHeightUseRepackedVisibleLanes() {
        var chat = AgentChat(id: "detail", kind: .chat(.codex), project: nil, title: "Main", status: .idle,
            rootPID: 0, rootStartMicroseconds: 0, memberPIDs: [], footprint: 0, cpuPercent: 0, role: .main)
        chat.history = HistoryBuilder().history(runs: [
            AgentRun(agentID: "early", start: 800, end: 950, running: false, model: .sonnet, effort: .high),
            AgentRun(agentID: "other", start: 900, end: 1200, running: false, model: .sonnet, effort: .high),
            AgentRun(agentID: "late", start: 1200, end: 1380, running: false, model: .sonnet, effort: .high)
        ], now: 1400)
        let rows: [AgentRow] = [.chat(chat), .timeline(chatID: chat.id), .summary(chatID: chat.id)]
        func lanes(_ minutes: Int) -> Int {
            AgentHistoryDetail(chat: chat, now: 1400, minutes: .constant(minutes), promptOnHover: false,
                promptPreview: { _, _ in nil }, dismiss: {}).laneCount
        }
        XCTAssertEqual(lanes(5), 1)
        XCTAssertEqual(lanes(15), 2)
        let height = { (minutes: Int) in
            AgentsLayout.listHeight(slots: 3, ceiling: 500, rows: rows, now: 1400, minutes: minutes)
        }
        XCTAssertEqual(height(5), AgentsLayout.rowHeight
            + Double(HistoryGeometry.height(laneCount: 1) + HistoryGeometry.summaryHeight))
        XCTAssertEqual(height(15) - height(5), HistoryGeometry.laneHeight + HistoryGeometry.laneGap)
    }

    @MainActor
    func testDetailDoublesWidthStaysCenteredAndFitsAtScreenEdges() {
        let visible = CGRect(x: 100, y: 50, width: 1300, height: 740)
        let centered = CGRect(x: 600, y: 290, width: 300, height: 300)
        let frame = AgentHistoryDetailWindow.frame(parent: centered, visible: visible, baseWidth: 300, lanes: 4)
        XCTAssertEqual(frame.width, 600)
        XCTAssertEqual(frame.midX, centered.midX)
        XCTAssertEqual(frame.midY, centered.midY)
        XCTAssertEqual(frame.height, 242)

        let left = AgentHistoryDetailWindow.frame(
            parent: CGRect(x: 100, y: 600, width: 300, height: 190), visible: visible, baseWidth: 300, lanes: 50)
        XCTAssertEqual(left.minX, visible.minX)
        XCTAssertEqual(left.height, visible.height)
        XCTAssertTrue(visible.contains(left))

        let right = AgentHistoryDetailWindow.frame(
            parent: CGRect(x: 1100, y: 600, width: 300, height: 190), visible: visible, baseWidth: 300, lanes: 1)
        XCTAssertEqual(right.maxX, visible.maxX)
        XCTAssertTrue(visible.contains(right))
        XCTAssertEqual(AgentHistoryDetailWindow.frame(parent: centered, visible: visible, baseWidth: 800, lanes: 1).width,
                       visible.width)
    }

    @MainActor
    func testInsideClickPassesOutsideClickDismissesAndEscapeIsConsumed() {
        func action(_ type: NSEvent.EventType, key: UInt16 = 0, detail: Bool = false, parent: Bool = false)
            -> AgentHistoryDetailWindow.EventAction {
            AgentHistoryDetailWindow.action(type: type, keyCode: key, inDetail: detail, inParent: parent)
        }
        XCTAssertEqual(action(.leftMouseDown, detail: true), .pass)
        XCTAssertEqual(action(.leftMouseDown, parent: true), .dismiss)
        XCTAssertEqual(action(.rightMouseDown), .dismiss)
        XCTAssertEqual(action(.keyDown, key: 53, parent: true), .dismissAndConsume)
        XCTAssertEqual(action(.keyDown, key: 53, detail: true), .dismissAndConsume)
        XCTAssertEqual(action(.keyDown, key: 53), .pass)
        XCTAssertEqual(action(.keyDown, key: 36, parent: true), .pass)
    }

    @MainActor
    func testDetailAttachesToDashboardAndDismissesIndependently() throws {
        _ = NSApplication.shared
        let visible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 680)
        let parent = NSWindow(contentRect: CGRect(x: visible.midX - 190, y: visible.midY - 140,
                                                   width: 380, height: 280),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let coordinator = AgentHistoryDetailWindow.Coordinator(visibleFrame: { _ in visible })
        defer {
            coordinator.close()
            parent.close()
        }
        let chat = AgentChat(id: "sample", kind: .chat(.codex), project: nil, title: "Sample",
                             status: .busy, rootPID: 0, rootStartMicroseconds: 0, memberPIDs: [], footprint: 0, cpuPercent: 0)
        var dismissals = 0
        let detail = AgentHistoryDetail(chat: chat, now: 1000, minutes: .constant(5),
                                        promptOnHover: false, promptPreview: { _, _ in nil },
                                        dismiss: { dismissals += 1 })
        parent.orderFrontRegardless()
        coordinator.update(detail, baseWidth: 380, parent: parent)
        let child = try XCTUnwrap(parent.childWindows?.first)
        XCTAssertEqual(child.frame.width, min(760, visible.width))
        XCTAssertFalse(child.canBecomeKey)
        parent.level = .floating
        AgentHistoryDetailWindow.updateLevel(in: parent)
        XCTAssertEqual(child.level, .floating)
        let hidden = try XCTUnwrap(AgentHistoryDetailWindow.orderOut(in: parent))
        parent.orderOut(nil)
        XCTAssertFalse(child.isVisible)
        coordinator.update(detail, baseWidth: 380, parent: parent)
        parent.orderFrontRegardless()
        hidden.restore(to: parent)
        XCTAssertTrue(parent.childWindows?.first === child)
        XCTAssertTrue(child.isVisible)
        XCTAssertTrue(AgentHistoryDetailWindow.dismiss(in: parent))
        XCTAssertEqual(dismissals, 1)
        XCTAssertTrue(parent.childWindows?.isEmpty ?? true)
        XCTAssertTrue(parent.isVisible)
        XCTAssertFalse(AgentHistoryDetailWindow.dismiss(in: parent))

        coordinator.update(detail, baseWidth: 380, parent: parent)
        let reopened = try XCTUnwrap(parent.childWindows?.first)
        XCTAssertFalse(reopened === child)
        parent.close()
        XCTAssertNil(reopened.parent)
        XCTAssertFalse(reopened.isVisible)
    }

    @MainActor
    func testZoomGrowsToScreenAndScrollsAgentLanesAndModelSwitches() throws {
        _ = NSApplication.shared
        let visible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 680)
        let parent = NSWindow(contentRect: CGRect(x: visible.minX, y: visible.maxY - 250, width: 384, height: 250),
            styleMask: .borderless, backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        parent.orderFrontRegardless()
        let coordinator = AgentHistoryDetailWindow.Coordinator(visibleFrame: { _ in visible })
        defer { coordinator.close(); parent.close() }

        var chat = AgentChat(id: "zoom", kind: .chat(.codex), project: nil, title: "Activity",
            status: .idle, rootPID: 0, rootStartMicroseconds: 0, memberPIDs: [], footprint: 0, cpuPercent: 0, role: .main)
        chat.history = HistoryBuilder().history(runs: (0..<36).map { index in
            AgentRun(agentID: "agent-\(index)", start: 1800, end: 2000, running: false, model: .sonnet, effort: .high)
        }, now: 3000)
        chat.history?.modelSwitches = (0..<24).map { index in
            ModelSwitch(time: 1900 + Double(index), from: "Sonnet", to: "Opus")
        }
        func detail(minutes: Int) -> AgentHistoryDetail {
            AgentHistoryDetail(chat: chat, now: 3000, minutes: .constant(minutes), promptOnHover: false,
                promptPreview: { _, _ in nil }, dismiss: {})
        }
        coordinator.update(detail(minutes: 5), baseWidth: 384, parent: parent)
        let zoom = try XCTUnwrap(parent.childWindows?.first)
        XCTAssertLessThan(zoom.frame.height, visible.height)
        coordinator.update(detail(minutes: 60), baseWidth: 384, parent: parent)
        XCTAssertTrue(parent.childWindows?.first === zoom)
        XCTAssertEqual(zoom.frame.height, visible.height)
        XCTAssertTrue(visible.contains(zoom.frame))
        let host = try XCTUnwrap(zoom.contentView)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        func firstScroll(in view: NSView) -> NSScrollView? {
            (view as? NSScrollView) ?? view.subviews.lazy.compactMap { firstScroll(in: $0) }.first
        }
        let scroll = try XCTUnwrap(firstScroll(in: host))
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThanOrEqual(document.bounds.height,
            HistoryGeometry.height(laneCount: 36, modelSwitchCount: 24) + HistoryGeometry.summaryHeight)
        let clip = scroll.contentView
        XCTAssertGreaterThan(document.bounds.height, clip.bounds.height)
        let start = clip.bounds.origin
        let bottom = clip.isFlipped ? document.bounds.maxY - clip.bounds.height : document.bounds.minY
        clip.scroll(to: NSPoint(x: start.x, y: bottom))
        scroll.reflectScrolledClipView(clip)
        XCTAssertNotEqual(clip.bounds.origin, start)
        XCTAssertEqual(clip.bounds.origin.y, bottom, accuracy: 1)
    }
}
