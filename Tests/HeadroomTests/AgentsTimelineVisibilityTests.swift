import XCTest
@testable import Headroom

final class AgentsTimelineVisibilityTests: XCTestCase {
    func testHiddenTimelineDoesNotPulseDuringActiveWork() {
        XCTAssertFalse(AgentsTimelineRow.shouldPulse(isVisible: false, reduceMotion: false,
                                                     width: 100, activePhase: 0, activeLanes: [1: 0]))
    }

    func testVisibleTimelinePulsesForAnActivePhaseOrLane() {
        XCTAssertTrue(AgentsTimelineRow.shouldPulse(isVisible: true, reduceMotion: false,
                                                    width: 100, activePhase: 0, activeLanes: [:]))
        XCTAssertTrue(AgentsTimelineRow.shouldPulse(isVisible: true, reduceMotion: false,
                                                    width: 100, activePhase: nil, activeLanes: [1: 0]))
    }

    // MARK: Static chart, GPU pulse

    func testHistoryChartHasNoAnimationDrivenTimelineView() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Headroom/AgentsHistoryView.swift")
        let text = try String(contentsOf: source, encoding: .utf8)
        XCTAssertFalse(text.contains("TimelineView(.animation"))
        XCTAssertFalse(text.contains("PulsingTimelineCanvas"))
    }

    func testOrchestratorWorkerActivityTicksEveryFiveSeconds() {
        XCTAssertEqual(OrchestratorWorkerActivity.tickInterval, 5)
    }

    @MainActor
    private func activePhaseBars(now: TimeInterval = 1_000) -> [AgentsTimelineRow.PulseBar] {
        let phase = Phase(start: now - 120, end: now, state: .working, model: .opus, effort: .high,
                          planning: false, promptOffset: nil)
        return AgentsTimelineRow.pulseBars(phases: [phase], lanes: [], now: now, window: 300, width: 300,
                                           tool: .claude, mainPro: false, mainIsWorker: false,
                                           activePhase: 0, activeLanes: [:])
    }

    @MainActor
    func testPulseBarsCoverOnlyTheActiveSegments() {
        XCTAssertEqual(activePhaseBars().count, 1)
        let phase = Phase(start: 880, end: 1_000, state: .working, model: .opus, effort: .high,
                          planning: false, promptOffset: nil)
        XCTAssertTrue(AgentsTimelineRow.pulseBars(phases: [phase], lanes: [], now: 1_000, window: 300, width: 300,
                                                  tool: .claude, mainPro: false, mainIsWorker: false,
                                                  activePhase: nil, activeLanes: [:]).isEmpty)
    }

    @MainActor
    func testPulseLayerStartsAndStopsWithVisibilityAndReduceMotion() throws {
        let bars = activePhaseBars()
        let view = AgentsTimelineRow.PulseBarsLayerView(frame: NSRect(x: 0, y: 0, width: 300, height: 50))
        let key = AgentsTimelineRow.PulseBarsLayerView.animationKey

        // Same inputs `chart(...)` derives: pulse only if visible, motion allowed and something is active.
        func pulse(visible: Bool, reduce: Bool, active: Bool) -> Bool {
            AgentsTimelineRow.shouldPulse(isVisible: visible, reduceMotion: reduce, width: 300,
                                          activePhase: active ? 0 : nil, activeLanes: [:])
        }

        view.apply(bars: bars, animating: pulse(visible: true, reduce: false, active: true))
        XCTAssertEqual(view.barLayers.count, 1)
        let animation = try XCTUnwrap(view.barLayers[0].animation(forKey: key) as? CABasicAnimation)
        XCTAssertEqual(animation.keyPath, "opacity")
        XCTAssertTrue(animation.autoreverses)
        XCTAssertEqual(animation.repeatCount, .infinity)
        XCTAssertFalse(animation.isRemovedOnCompletion)

        view.apply(bars: bars, animating: pulse(visible: false, reduce: false, active: true))
        XCTAssertNil(view.barLayers[0].animation(forKey: key))

        view.apply(bars: bars, animating: pulse(visible: true, reduce: false, active: true))
        XCTAssertNotNil(view.barLayers[0].animation(forKey: key))
        view.apply(bars: bars, animating: pulse(visible: true, reduce: true, active: true))
        XCTAssertNil(view.barLayers[0].animation(forKey: key))

        view.apply(bars: bars, animating: true)
        view.apply(bars: [], animating: pulse(visible: true, reduce: false, active: false))
        XCTAssertTrue(view.barLayers.isEmpty)
    }

    @MainActor
    func testPulseLayerUsesTopLeftCoordinates() throws {
        let bar = AgentsTimelineRow.PulseBar(rect: CGRect(x: 10, y: 8, width: 100, height: 12),
                                             color: .systemOrange, opacity: 1)
        let view = AgentsTimelineRow.PulseBarsLayerView(frame: NSRect(x: 0, y: 0, width: 300, height: 50))
        view.apply(bars: [bar], animating: false)
        XCTAssertEqual(view.barLayers[0].frame, CGRect(x: 10, y: 30, width: 100, height: 12))
    }

    // MARK: Board width

    func testAutomaticWidthOnlyGrowsByTheDeadband() {
        XCTAssertNil(BoardWidth.stabilizedAutomatic(current: 400, required: 405))
        XCTAssertNil(BoardWidth.stabilizedAutomatic(current: 400, required: 411))
        XCTAssertEqual(BoardWidth.stabilizedAutomatic(current: 400, required: 412), 412)
        XCTAssertNil(BoardWidth.stabilizedAutomatic(current: 500, required: 400), "never shrinks while open")
        XCTAssertEqual(BoardWidth.stabilizedAutomatic(current: 895, required: BoardWidth.maximum), BoardWidth.maximum)
    }

    func testAutomaticWidthDoesNotPingPong() {
        var current = BoardWidth.defaultWidth
        var changes = 0
        for required in [430, 392, 428, 410, 431, 400, 429, 395] as [CGFloat] {
            if let next = BoardWidth.stabilizedAutomatic(current: current, required: required) {
                current = next
                changes += 1
            }
        }
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(current, 430)
    }

    func testManualPreferenceIsDetected() throws {
        let suite = "AgentsTimelineVisibilityTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(BoardWidth.Preference(defaults).isManual)
        defaults.set(["adjustment": 40.0], forKey: BoardWidth.widthKey)
        XCTAssertTrue(BoardWidth.Preference(defaults).isManual)
    }

    @MainActor
    func testBoardContentWidthChangeIsSilentWhenStabilizedWidthIsUnchanged() throws {
        let suite = "AgentsTimelineVisibilityTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = FloatingWindow.agentsBoard
        window.resetAutomaticBoardWidth(preference: BoardWidth.Preference(defaults))
        defer { window.resetAutomaticBoardWidth() }

        var signals = 0
        let token = MonitorModel.shared.agentPopoverSizeChanged.sink { signals += 1 }
        defer { token.cancel() }

        window.boardContentWidthChanged(300)           // below the minimum width: nothing to grow
        XCTAssertEqual(signals, 0)
        window.boardContentWidthChanged(500)           // 500 + 2 * inset
        XCTAssertEqual(signals, 1)
        let grown = window.automaticBoardWidth
        XCTAssertEqual(grown, 500 + 2 * BoardWidth.inset)
        window.boardContentWidthChanged(500)           // same width again
        window.boardContentWidthChanged(420)           // shrink
        window.boardContentWidthChanged(505)           // inside the deadband
        XCTAssertEqual(signals, 1)
        XCTAssertEqual(window.automaticBoardWidth, grown)

        window.resetAutomaticBoardWidth(preference: BoardWidth.Preference(defaults))
        XCTAssertEqual(window.automaticBoardWidth, BoardWidth.defaultWidth, "reopen resets the high-water mark")
    }

    @MainActor
    func testManualWidthDisablesRowMeasuringAndAutomaticUpdates() throws {
        let suite = "AgentsTimelineVisibilityTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["adjustment": 60.0], forKey: BoardWidth.widthKey)
        let window = FloatingWindow.agentsBoard
        window.resetAutomaticBoardWidth(preference: BoardWidth.Preference(defaults))
        defer { window.resetAutomaticBoardWidth() }

        XCTAssertFalse(window.measuresBoardRows)
        var signals = 0
        let token = MonitorModel.shared.agentPopoverSizeChanged.sink { signals += 1 }
        defer { token.cancel() }
        window.boardContentWidthChanged(700)
        XCTAssertEqual(signals, 0)
        XCTAssertEqual(window.automaticBoardWidth, BoardWidth.defaultWidth)
    }

    @MainActor
    func testRowMeasuringStopsAtMaximumWidth() throws {
        let suite = "AgentsTimelineVisibilityTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = FloatingWindow.agentsBoard
        window.resetAutomaticBoardWidth(preference: BoardWidth.Preference(defaults))
        defer { window.resetAutomaticBoardWidth() }

        XCTAssertTrue(window.measuresBoardRows)
        window.boardContentWidthChanged(BoardWidth.maximum)
        XCTAssertEqual(window.automaticBoardWidth, BoardWidth.maximum)
        XCTAssertFalse(window.measuresBoardRows)
    }

    func testFitToContentStopsWhenNothingChanged() {
        XCTAssertFalse(FloatingWindow.needsAnotherFitPass(changed: false, remaining: 4))
        XCTAssertTrue(FloatingWindow.needsAnotherFitPass(changed: true, remaining: 4))
        XCTAssertFalse(FloatingWindow.needsAnotherFitPass(changed: true, remaining: 0))
    }

    @MainActor
    func testPanelBodyHeightIsTheRemainderWithoutMeasuring() {
        XCTAssertEqual(AgentsPanelLayout.bodyHeight(total: 500, heading: 80, footer: 40), 380)
        XCTAssertEqual(AgentsPanelLayout.bodyHeight(total: 100, heading: 80, footer: 40), 0)
    }

    // MARK: Explicit feed refresh

    @MainActor
    func testExplicitFeedRefreshPublishesOnlyChangedState() {
        let model = MonitorModel.shared
        defer { model.agentsBoardClosed() }
        model.agentsBoardOpened(visible: true)

        model.refreshAgentsFeed()
        let count = model.agentsFeed.publishCount
        model.refreshAgentsFeed()
        model.refreshAgentsFeed()
        XCTAssertEqual(model.agentsFeed.publishCount, count, "unchanged state is deduplicated")
        XCTAssertTrue(model.agentsFeed.isVisible)

        model.agentsBoardClosed()
        model.refreshAgentsFeed()
        XCTAssertFalse(model.agentsFeed.isVisible)
        XCTAssertEqual(model.agentsFeed.publishCount, count, "a closed dashboard publishes nothing")
    }

    @MainActor
    func testBoardOcclusionUpdatesFeedVisibilityImmediately() {
        let model = MonitorModel.shared
        defer { model.agentsBoardClosed() }

        XCTAssertFalse(model.agentsFeed.isVisible)
        model.agentsBoardOpened(visible: true)
        XCTAssertTrue(model.agentsFeed.isVisible)

        model.agentsBoardOcclusionChanged(visible: false)
        XCTAssertFalse(model.agentsFeed.isVisible)

        model.agentsBoardOcclusionChanged(visible: true, refreshImmediately: false)
        XCTAssertTrue(model.agentsFeed.isVisible)

        model.agentsBoardClosed()
        XCTAssertFalse(model.agentsFeed.isVisible)
    }
}
