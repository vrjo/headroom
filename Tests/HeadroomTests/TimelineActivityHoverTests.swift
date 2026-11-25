import AppKit
import SwiftUI
import XCTest
@testable import Headroom

final class TimelineActivityHoverTests: XCTestCase {
    private let now: TimeInterval = 7200
    private let separator = "\u{1F}"

    private func job(_ extra: [String: Any] = [:]) throws -> SoloActivity.Job {
        var object: [String: Any] = ["id": "job", "project": "Headroom UI", "card": "cycle/@arbeit",
            "role": "sol", "model": "gpt-6.2-sol", "effort": "medium", "host": "local",
            "pid": 123, "started": 6900.0]
        object.merge(extra) { _, new in new }
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(SoloActivity.Job.self, from: data)
    }

    private func row(prompts: Bool = false) -> AgentsTimelineRow {
        AgentsTimelineRow(history: nil, live: .idle, agentsRunning: false, now: now,
                          indent: 0, promptOnHover: prompts)
    }

    private func drawnHit(at point: CGPoint, phases: [Phase] = [], lanes: [AgentLane] = [],
                          tick: TimeInterval? = nil) -> HistoryHover? {
        let size = CGSize(width: 360, height: HistoryGeometry.height(laneCount: lanes.map(\.lane).max() ?? 0))
        return AgentsTimelineRow.drawnHit(at: point, size: size, phases: phases, lanes: lanes,
                                          now: tick ?? now, window: 3600, mainPro: false, mainIsWorker: false)
    }

    func testReviewTargetIsWhitelistedAndNeverBreaksDecoding() throws {
        let missing = try job()
        XCTAssertNil(missing.reviewTarget)
        let accepted: [(String, SoloReviewTarget)] = [
            ("design", .design), ("build", .build), ("plan", .plan), ("review", .review),
            ("milestone", .milestone), (" Design ", .design), ("MILESTONE", .milestone)
        ]
        for (raw, expected) in accepted {
            let decoded = try job(["reviewTarget": raw])
            XCTAssertEqual(decoded.reviewTarget, expected, raw)
        }
        for value in ["image", "foo", "", "design/../x"] as [Any] + [7, NSNull()] as [Any] {
            let decoded = try job(["reviewTarget": value])
            XCTAssertNil(decoded.reviewTarget)
            XCTAssertEqual(decoded.id, "job")
        }
    }

    func testReviewTargetTitles() {
        XCTAssertEqual(SoloReviewTarget.design.title, "Designprüfung")
        XCTAssertEqual(SoloReviewTarget.build.title, "Bauprüfung")
        XCTAssertEqual(SoloReviewTarget.plan.title, "Planprüfung")
        XCTAssertEqual(SoloReviewTarget.review.title, "Review-Abnahme")
        XCTAssertEqual(SoloReviewTarget.milestone.title, "Meilensteinprüfung")
    }

    func testCarryAndParseRoundTripAndLegacyPassThrough() {
        let carried = SoloHoverDetail.carry(label: "Review Mailversand", phase: .review, target: .design)
        XCTAssertEqual(SoloHoverDetail.parse(carried),
                       SoloHoverDetail.Parsed(label: "Review Mailversand", phase: .review, target: .design))
        XCTAssertEqual(SoloHoverDetail.carry(label: "Review Mailversand", phase: nil, target: .design),
                       "Review Mailversand")
        XCTAssertNil(SoloHoverDetail.carry(label: nil, phase: nil, target: nil))
        let build = SoloHoverDetail.carry(label: "Umsetzung Navigation", phase: .build, target: .design)
        XCTAssertNil(SoloHoverDetail.parse(build).target)
        XCTAssertEqual(SoloHoverDetail.parse("Review Mailversand"),
                       SoloHoverDetail.Parsed(label: "Review Mailversand"))
        XCTAssertEqual(SoloHoverDetail.parse(nil), SoloHoverDetail.Parsed())
        XCTAssertEqual(SoloHoverDetail.parse("a" + separator + "b"), SoloHoverDetail.Parsed())
        let foreign = SoloHoverDetail.parse("Test x" + separator + "bogus" + separator + "design")
        XCTAssertEqual(foreign, SoloHoverDetail.Parsed(label: "Test x"))
    }

    func testTopicDropsOnlyTheMatchingActivityWord() {
        XCTAssertEqual(SoloHoverDetail.topic(label: "Review Mailversand", phase: .review), "Mailversand")
        XCTAssertEqual(SoloHoverDetail.topic(label: "Prüfung Mailversand", phase: .review), "Mailversand")
        XCTAssertEqual(SoloHoverDetail.topic(label: "Review Mailversand", phase: .build), "Review Mailversand")
        XCTAssertNil(SoloHoverDetail.topic(label: "Planung", phase: .plan))
        XCTAssertNil(SoloHoverDetail.topic(label: "  ", phase: .plan))
        XCTAssertEqual(SoloHoverDetail.topic(label: "Mailversand", phase: .image), "Mailversand")
    }

    func testSoloWorkerCarriesExplicitPhaseButKeepsLegacyAndBadgeLabels() throws {
        let explicit = SoloWorker(job: try job(["phase": "review", "reviewTarget": "design",
                                                "taskLabel": "Review Mailversand"]), parentName: nil)
        let carried = SoloHoverDetail.parse(explicit.run?.segments.first?.taskLabel)
        XCTAssertEqual(carried, SoloHoverDetail.Parsed(label: "Review Mailversand", phase: .review, target: .design))
        XCTAssertEqual(explicit.history(now: now).phases.first?.taskLabel, explicit.run?.segments.first?.taskLabel)
        XCTAssertEqual(explicit.taskLabel, "Review Mailversand")
        XCTAssertEqual(explicit.phaseBadge?.topic, "Review Mailversand")

        let legacy = SoloWorker(job: try job(["reviewTarget": "design", "taskLabel": "Review Mailversand"]),
                                parentName: nil)
        XCTAssertEqual(legacy.run?.segments.first?.taskLabel, "Review Mailversand")
        let invalid = SoloWorker(job: try job(["phase": "bogus", "reviewTarget": "design",
                                               "taskLabel": "Review Mailversand"]), parentName: nil)
        XCTAssertEqual(invalid.run?.segments.first?.taskLabel, "Review Mailversand")
    }

    func testHoverTextShowsOneCompactModelActivityAndDuration() {
        let label = SoloHoverDetail.carry(label: "Review Mailversand", phase: .review, target: .design)
        let phase = Phase(start: 4300, end: 4420, state: .working, model: nil, effort: .medium,
                          planning: false, promptOffset: nil, modelName: "Astra", taskLabel: label)
        let hit = HistoryHover(chatID: "", phase: phase, agentID: "solo:job", lane: 1,
                               workerRole: "Sol", workerHost: "Air")
        let text = row().hoverText(for: hit, promptLabel: nil) ?? ""
        XCTAssertEqual(text, "Astra M · Designprüfung Mailversand · 2 Min.")
        XCTAssertFalse(text.contains(separator))
        XCTAssertEqual(row().taskLine(for: hit, promptLabel: nil), "Review Mailversand")
    }

    func testHoverTextFallbacks() {
        func hover(_ label: String?, state: PhaseState = .working) -> HistoryHover {
            let phase = Phase(start: 4300, end: 4700, state: state, model: .sonnet, effort: nil,
                              planning: false, promptOffset: nil, taskLabel: label)
            return HistoryHover(chatID: "", phase: phase, agentID: nil)
        }
        let build = SoloHoverDetail.carry(label: "Umsetzung Navigation", phase: .build, target: .design)
        XCTAssertEqual(row().hoverText(for: hover(build), promptLabel: nil), "Sonnet · Umsetzung Navigation · 7 Min.")
        let mismatch = SoloHoverDetail.carry(label: "Review Mailversand", phase: .build, target: nil)
        XCTAssertEqual(row().hoverText(for: hover(mismatch), promptLabel: nil), "Sonnet · Umsetzung Review Mailversand · 7 Min.")
        let image = SoloHoverDetail.carry(label: nil, phase: .image, target: nil)
        XCTAssertEqual(row().hoverText(for: hover(image), promptLabel: nil), "Sonnet · Bildsichtung · 7 Min.")
        XCTAssertEqual(row().hoverText(for: hover("Review Mailversand"), promptLabel: nil), "Sonnet · Review Mailversand · 7 Min.")
        XCTAssertEqual(row().hoverText(for: hover(nil), promptLabel: nil), "Sonnet · 7 Min.")
        XCTAssertEqual(row().hoverText(for: hover(build, state: .stale), promptLabel: nil), "Sonnet · 7 Min.")
        XCTAssertNil(row().hoverText(for: nil, promptLabel: nil))
    }

    func testPromptLabelAppearsOnlyWithOptIn() {
        let plan = SoloHoverDetail.carry(label: nil, phase: .plan, target: nil)
        let phase = Phase(start: 4300, end: 4700, state: .working, model: .opus, effort: nil,
                          planning: false, promptOffset: 5, taskLabel: plan)
        let hit = HistoryHover(chatID: "", phase: phase, agentID: nil)
        XCTAssertEqual(row(prompts: false).hoverText(for: hit, promptLabel: "Planung Zeitachse"), "Opus · Planung · 7 Min.")
        XCTAssertEqual(row(prompts: true).hoverText(for: hit, promptLabel: "Planung Zeitachse"), "Opus · Planung Zeitachse · 7 Min.")
    }

    func testHoverFollowsTheHitAcrossSegmentsOfOneTrackAndGapsStayEmpty() {
        let first = SoloHoverDetail.carry(label: "Review Mailversand", phase: .review, target: .design)
        let second = SoloHoverDetail.carry(label: "Umsetzung Navigation", phase: .build, target: nil)
        let lane = AgentLane(agentID: "solo:sol", lane: 1, start: 4300, end: 5400, running: false,
                             model: nil, effort: nil, tool: .codex,
                             segments: [LaneSegment(start: 4300, end: 4700, model: "Sol", taskLabel: first),
                                        LaneSegment(start: 5000, end: 5400, model: "Sol", taskLabel: second)],
                             modelName: "Sol", workerName: "Sol", host: "mac")
        func hit(_ x: CGFloat, _ y: CGFloat = 38) -> HistoryHover? {
            drawnHit(at: CGPoint(x: x, y: y), lanes: [lane])
        }
        XCTAssertEqual(row().hoverText(for: hit(90), promptLabel: nil), "Sol · Designprüfung Mailversand · 7 Min.")
        XCTAssertEqual(row().hoverText(for: hit(160), promptLabel: nil), "Sol · Umsetzung Navigation · 7 Min.")
        XCTAssertNil(hit(125)) // Time gap between segments on the same track.

        // This track's six-point bar spans y = 35..<41. The surrounding track is empty.
        XCTAssertEqual(hit(90, 35.25)?.agentID, lane.agentID)
        XCTAssertEqual(hit(90, 40.75)?.agentID, lane.agentID)
        XCTAssertNil(hit(90, 34.75))
        XCTAssertNil(hit(90, 41.25))
        XCTAssertNil(hit(90, 26)) // Gap between main and worker tracks.
        XCTAssertNil(hit(70.25, 35.25)) // Inside the bar's rectangle, outside its rounded corner.
    }

    func testOverlappingMainBarsShowTheVisibleModelsTask() {
        let opus = Phase(start: 4300, end: 4900, state: .working, model: .opus, effort: .high,
                         planning: true, promptOffset: nil, taskLabel: "Planung Zeitachse")
        let sonnet = Phase(start: 4500, end: 5100, state: .working, model: .sonnet, effort: .low,
                           planning: false, promptOffset: nil, taskLabel: "Umsetzung Navigation")
        let phases = [opus, sonnet]
        let aboveOverlap = drawnHit(at: CGPoint(x: 110, y: 11), phases: phases)
        let overlap = drawnHit(at: CGPoint(x: 110, y: 18), phases: phases)
        XCTAssertEqual(aboveOverlap?.phase, opus)
        XCTAssertEqual(overlap?.phase, sonnet)
        XCTAssertEqual(row().hoverText(for: aboveOverlap, promptLabel: nil), "Opus H · Planung Zeitachse · 10 Min.")
        XCTAssertEqual(row().hoverText(for: overlap, promptLabel: nil), "Sonnet L · Umsetzung Navigation · 10 Min.")
    }

    func testOverlappingMinimumWidthWorkerBarsHitTheLastPaintedLane() {
        let opus = AgentLane(agentID: "opus", lane: 1, start: 7100, end: 7101, running: false,
                             model: .opus, effort: nil, host: "mbp")
        let sonnet = AgentLane(agentID: "sonnet", lane: 1, start: 7102, end: 7103, running: false,
                               model: .sonnet, effort: nil, host: "mbp")
        let point = CGPoint(x: 350.05, y: 38)
        XCTAssertEqual(drawnHit(at: point, lanes: [opus])?.agentID, opus.agentID)
        XCTAssertEqual(drawnHit(at: point, lanes: [sonnet])?.agentID, sonnet.agentID)
        XCTAssertEqual(drawnHit(at: point, lanes: [opus, sonnet])?.agentID, sonnet.agentID)
    }

    func testStationaryPointerAtRightEdgeFollowsLiveCodexSegment() {
        let lane = AgentLane(agentID: "solo:sol", lane: 1, start: 7080, end: nil, running: true,
                             model: nil, effort: .medium, tool: .codex,
                             segments: [LaneSegment(start: 7080, end: nil, model: "Sol",
                                                    taskLabel: "Umsetzung Zeitachse")], host: "mac")
        let pointer = CGPoint(x: 359.75, y: 38) // Center of the last pixel at 2× scale.
        for (tick, duration) in [(now, 2), (now + 60, 3), (now + 120, 4)] {
            let hit = drawnHit(at: pointer, lanes: [lane], tick: tick)
            XCTAssertEqual(hit?.agentID, lane.agentID)
            XCTAssertEqual(hit?.phase?.end, tick)
            XCTAssertEqual(row().hoverText(for: hit, promptLabel: nil), "Sol M · Umsetzung Zeitachse · \(duration) Min.")
        }
        XCTAssertNil(drawnHit(at: CGPoint(x: 360.5, y: 38), lanes: [lane]))
    }

    func testRightAxisLabelIsNow() {
        XCTAssertEqual(AgentsSummaryRow.nowAxisLabel, "jetzt")
    }

    func testHoverExcerptKeepsNormalPromptsAndRedactsSensitiveData() {
        XCTAssertEqual(HistoryTaskLabel.hoverExcerpt("Plane die Zeitachse"), "Planung Zeitachse")
        XCTAssertEqual(HistoryTaskLabel.hoverExcerpt("Mach mit Headroom weiter und repariere das Hovern"),
                       "Mach mit Headroom weiter und repariere das Hovern")
        XCTAssertEqual(HistoryTaskLabel.hoverExcerpt("Prüfe /Users/admin/geheim.txt auf Fehler"),
                       "Prüfe auf Fehler")
        XCTAssertEqual(HistoryTaskLabel.hoverExcerpt("Schick eine Mail an maria@example.test wegen Status"),
                       "Schick eine Mail an wegen Status")
        XCTAssertNil(HistoryTaskLabel.hoverExcerpt("Kundendaten exportieren"))
        XCTAssertEqual(AgentsLayout.workerTask("UI/UX Prüfung hell/dunkel", role: nil), "UI/UX Prüfung hell/dunkel")
    }

    @MainActor
    func testTopLevelHoverCalloutEmitsInBoundsAnchorAndRendersOverlay() throws {
        _ = NSApplication.shared
        let phase = Phase(start: now - 420, end: now, state: .working, model: .sonnet, effort: .high,
                          planning: false, promptOffset: 10)
        let worker = AgentRun(agentID: "worker-1", start: now - 300, end: now - 60, running: false,
                              model: .opus, effort: .high, tool: .claude)
        let history = ChatHistory(phases: [phase],
                                  agentLanes: HistoryLanes(lanes: HistoryBuilder.workerLanes([worker], now: now)))
        var received: TimelineHoverCallout?
        let mainHit = HistoryHover(chatID: "chat-1", phase: phase, agentID: nil)
        let view = VStack(spacing: 0) {
            Color.clear.frame(height: 60)
            AgentsTimelineRow(
                history: history, live: .working, agentsRunning: false, now: now,
                indent: 6, mainModel: ModelInfo(model: "Sonnet 4.6", effort: "high"),
                mainHost: "Air", minutes: 15, hover: mainHit,
                hoverPrompt: "Mach mit Headroom weiter und repariere das Hovern",
                promptOnHover: true,
                promptPreview: { _ in "Mach mit Headroom weiter und repariere das Hovern" },
                workerTasks: ["worker-1": "Review UMSCHALTPLAN für MacBook Pro"],
                onHoverCallout: { received = $0 },
                reduceMotionOverride: true
            )
            Color.clear.frame(height: 60)
        }
        .frame(width: 384)
        .coordinateSpace(name: TimelineHoverCallout.coordinateSpace)

        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(x: -4000, y: -4000, width: 384, height: 220),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        let callout = try XCTUnwrap(received, "Hover callout must fire for hovered timeline bar")
        XCTAssertTrue(callout.header.contains("Sonnet H"), callout.header)
        XCTAssertEqual(callout.activity, "Mach mit Headroom weiter und repariere das Hovern")
        XCTAssertGreaterThan(callout.anchor.minX, HistoryGeometry.labelWidth)
        XCTAssertGreaterThanOrEqual(callout.anchor.minY, 55)
        XCTAssertLessThan(callout.anchor.maxX, 384)

        // Overlay renders visibly on top of the dark container without changing container size.
        func snapshot(with overlay: TimelineHoverCallout?) throws -> Data {
            let content = ZStack {
                Color(red: 0.07, green: 0.08, blue: 0.10)
                TimelineHoverOverlay(callout: overlay)
            }
            .frame(width: 384, height: 220)
            .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            XCTAssertEqual(image.pixelsWide, 768)
            XCTAssertEqual(image.pixelsHigh, 440)
            return try XCTUnwrap(image.representation(using: .png, properties: [:]))
        }
        let plain = try snapshot(with: nil)
        let withCard = try snapshot(with: callout)
        XCTAssertNotEqual(plain, withCard)
    }

    @MainActor
    func testNonActivatingPanelTrackingAreaFiresSynchronouslyWithoutClick() throws {
        _ = NSApplication.shared
        let phase = Phase(start: now - 420, end: now, state: .working, model: .sonnet, effort: .high,
                          planning: false, promptOffset: 10)
        let worker = AgentRun(agentID: "worker-1", start: now - 300, end: now - 60, running: false,
                              model: .opus, effort: .high, tool: .claude)
        let history = ChatHistory(phases: [phase],
                                  agentLanes: HistoryLanes(lanes: HistoryBuilder.workerLanes([worker], now: now)))
        let hoverModel = TimelineHoverModel()
        var promptReads = 0
        let root = VStack(spacing: 0) {
            Color.clear.frame(height: 50)
            ScrollView(.vertical) {
                AgentsTimelineRow(
                    history: history, live: .working, agentsRunning: false, now: now,
                    indent: 6, mainModel: ModelInfo(model: "Sonnet 4.6", effort: "high"),
                    mainHost: "Air", minutes: 15,
                    promptOnHover: true,
                    promptPreview: { _ in
                        promptReads += 1
                        return "Repariere das Hovern ohne Klick"
                    },
                    workerTasks: ["worker-1": "Review UMSCHALTPLAN für Pro"],
                    hoverModel: hoverModel,
                    hoverOwner: "chat-1",
                    reduceMotionOverride: true
                )
            }
            .frame(height: 120)
        }
        .frame(width: 384, height: 200)
        .overlay {
            TimelineHoverOverlayHost(model: hoverModel)
        }

        let host = NSHostingView(rootView: root)
        let panel = NSPanel(contentRect: CGRect(x: -4000, y: -4000, width: 384, height: 200),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        panel.orderFrontRegardless()
        defer { panel.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        XCTAssertFalse(panel.isKeyWindow, "Panel must remain non-key to prove hover works without clicking")

        func findTracker(in view: NSView) -> TimelineHoverTracker.TrackingView? {
            if let match = view as? TimelineHoverTracker.TrackingView { return match }
            for sub in view.subviews {
                if let match = findTracker(in: sub) { return match }
            }
            return nil
        }
        let tracker = try XCTUnwrap(findTracker(in: host), "TimelineHoverTracker must be mounted")
        tracker.updateTrackingAreas()
        let area = try XCTUnwrap(tracker.trackingAreas.first)
        XCTAssertTrue(area.options.contains(.activeAlways))
        XCTAssertTrue(area.options.contains(.mouseMoved))
        XCTAssertTrue(area.options.contains(.mouseEnteredAndExited))
        XCTAssertTrue(area.options.contains(.inVisibleRect))
        XCTAssertNotNil(hoverModel.overlayView)

        func moveEvent(local: CGPoint) throws -> NSEvent {
            let inWindow = tracker.convert(local, to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(
                with: .mouseMoved, location: inWindow, modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: 0, pressure: 0
            ))
        }

        // Hover running main bar synchronously without clicking.
        let mainY = HistoryGeometry.top + HistoryGeometry.band / 2
        let mainX = tracker.bounds.width * 0.85
        tracker.mouseMoved(with: try moveEvent(local: CGPoint(x: mainX, y: mainY)))
        let mainCallout = try XCTUnwrap(hoverModel.callout)
        XCTAssertTrue(mainCallout.header.contains("Sonnet H"), mainCallout.header)
        XCTAssertEqual(mainCallout.activity, "Repariere das Hovern ohne Klick")
        XCTAssertEqual(promptReads, 1)
        XCTAssertGreaterThanOrEqual(mainCallout.anchor.minY, 45)

        // Gliding across the same bar reuses cached prompt (zero extra reads).
        tracker.mouseMoved(with: try moveEvent(local: CGPoint(x: mainX - 6, y: mainY)))
        XCTAssertEqual(promptReads, 1)

        // Hover past worker lane synchronously.
        let workerY = HistoryGeometry.laneTop(1) + HistoryGeometry.laneHeight / 2
        let workerX = tracker.bounds.width * 0.8
        tracker.mouseMoved(with: try moveEvent(local: CGPoint(x: workerX, y: workerY)))
        let workerCallout = try XCTUnwrap(hoverModel.callout)
        XCTAssertTrue(workerCallout.header.contains("Opus H"), workerCallout.header)
        XCTAssertEqual(workerCallout.activity, "Review UMSCHALTPLAN für Pro")

        // Leaving clears synchronously.
        let exitEvent = try XCTUnwrap(NSEvent.enterExitEvent(
            with: .mouseExited, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: panel.windowNumber, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil
        ))
        tracker.mouseExited(with: exitEvent)
        XCTAssertNil(hoverModel.callout)
    }
}
