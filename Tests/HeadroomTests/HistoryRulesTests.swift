import Foundation
import XCTest
@testable import Headroom

final class HistoryRulesTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0) ?? .gmt

    // Ausschließlich erfundene Strukturwerte, keine Transkriptinhalte.
    private func input(_ time: Double, offset: Int64 = 10, plan: Bool? = nil) -> ScanRecord {
        ScanRecord(kind: .user, time: time, origin: true, human: true, plan: plan, offset: offset)
    }

    private func answer(_ time: Double, model: ModelAlias? = .opus, effort: Effort? = .high,
                        end: Bool = false) -> ScanRecord {
        ScanRecord(kind: .assistant, time: time, model: model, effort: effort, endTurn: end)
    }

    private func build(_ records: [ScanRecord], now: Double = 1000) -> HistoryBuilder {
        var builder = HistoryBuilder()
        for record in records { builder.add(record, now: now) }
        return builder
    }

    private func phase(_ start: Double, _ end: Double, _ state: PhaseState,
                       model: ModelAlias? = .opus, effort: Effort? = .high,
                       planning: Bool = false, prompt: Int64? = nil) -> Phase {
        Phase(start: start, end: end, state: state, model: model, effort: effort,
              planning: planning, promptOffset: prompt)
    }

    private func run(_ id: String = "a", start: Double = 0, end: Double? = nil) -> AgentRun {
        AgentRun(agentID: id, start: start, end: end, running: end == nil, model: .sonnet, effort: .medium)
    }

    private func control(file: StaticString = #filePath, line: UInt = #line) {
        let history = build([input(0), answer(60)]).history(runs: [], now: 1000)
        XCTAssertEqual(history.phases, [phase(0, 60, .working, prompt: 10)], file: file, line: line)
    }

    func testModelAndEffortChange() {
        let history = build([input(0), answer(60, model: .fable), answer(120, effort: .xhigh),
                             answer(180, model: .sonnet, effort: .medium)]).history(runs: [], now: 1000)
        XCTAssertEqual(history.phases, [phase(0, 60, .working, model: .fable, prompt: 10),
                                       phase(60, 120, .working, effort: .xhigh, prompt: 10),
                                       phase(120, 180, .working, model: .sonnet, effort: .medium, prompt: 10)])
        XCTAssertEqual(history.lastModel, .sonnet)
        XCTAssertEqual(history.lastEffort, .medium)
    }

    func testPlanModeMarksPlanning() {
        let history = build([input(0, plan: true), answer(60), input(120, offset: 20), answer(180)])
            .history(runs: [], now: 1000)
        XCTAssertEqual(history.phases.first, phase(0, 60, .working, planning: true, prompt: 10))
        XCTAssertEqual(history.phases.last, phase(120, 180, .working, prompt: 20))
        XCTAssertFalse(history.phases[1].planning)
        XCTAssertNil(history.phases[1].promptOffset)
    }

    func testAbortThenNewInputIsPause() {
        control()
        let history = build([input(0), answer(60), input(240, offset: 20)]).history(runs: [], now: 1000)
        XCTAssertEqual(history.phases.last, phase(60, 240, .paused))
        XCTAssertFalse(history.lastEndedTurn)
    }

    func testWaitingCappedAtFiveMinutes() {
        let history = build([answer(0, end: true), input(600)]).history(runs: [], now: 1000)
        XCTAssertEqual(history.phases, [phase(0, 300, .waiting), phase(300, 600, .paused)])
        XCTAssertEqual(build([answer(0, end: true), input(300)]).history(runs: [], now: 1000).phases,
                       [phase(0, 300, .waiting)])
    }

    func testBackgroundNoticeIsNotInput() {
        control()
        let notice = ScanRecord(kind: .user, time: 60, origin: true, offset: 99)
        let builder = build([input(-60, plan: true), answer(0, end: true), notice])
        let absent = builder.history(runs: [], now: 1000)
        XCTAssertEqual(absent.phases.last, phase(0, 60, .paused))
        XCTAssertEqual(absent.lastPrompt, 10)
        XCTAssertEqual(builder.history(runs: [run(start: 30, end: 40)], now: 1000).phases.last,
                       phase(0, 60, .delegated, planning: true, prompt: 10))
        XCTAssertEqual(builder.history(runs: [run(start: 60, end: 90)], now: 1000).phases.last?.state, .paused)
    }

    func testMetaAndToolResultAreNotInput() {
        control()
        for record in [ScanRecord(kind: .user, time: 60, meta: true, origin: true, human: true, offset: 99),
                       ScanRecord(kind: .user, time: 60, toolResult: true, origin: true, human: true, offset: 99)] {
            let history = build([input(-60, plan: true), answer(0, end: true), record]).history(runs: [], now: 1000)
            XCTAssertEqual(history.lastPrompt, 10)
            XCTAssertTrue(history.lastPlanning)
            XCTAssertEqual(history.phases.last?.state, record.toolResult ? .working : .paused)
        }
        let ignored = [ScanRecord(kind: .other, time: 40), ScanRecord(kind: .assistant, time: nil),
                       ScanRecord(kind: .assistant, time: 50, sidechain: true, model: .haiku)]
        XCTAssertEqual(build([input(0)] + ignored + [answer(60)]), build([input(0), answer(60)]))
    }

    func testBackwardTimeUsesMax() {
        let history = build([input(100), answer(160), answer(120, model: .haiku), answer(220, model: .sonnet)])
            .history(runs: [], now: 1000)
        XCTAssertEqual(history.phases.map(\.start), [100, 160])
        XCTAssertEqual(history.phases.map(\.end), [160, 220])
        XCTAssertEqual(history.lastEvent, 220)
        control()
    }

    func testFutureTimeIsNow() {
        control()
        let builder = build([input(0), answer(2000)], now: 1000)
        XCTAssertEqual(builder.history(runs: [], now: 1000).phases, [phase(0, 1000, .working, prompt: 10)])
        XCTAssertEqual(builder.history(runs: [], now: 900).phases, [phase(0, 900, .working, prompt: 10)])
        XCTAssertTrue(builder.history(runs: [], now: 0).phases.isEmpty)
    }

    func testShortPhaseMerges() {
        let history = build([input(0), answer(60), answer(64, model: .haiku), answer(124, model: .sonnet)])
            .history(runs: [], now: 1000)
        XCTAssertEqual(history.phases, [phase(0, 64, .working, prompt: 10),
                                       phase(64, 124, .working, model: .sonnet, prompt: 10)])
        let first = build([input(0), answer(4, model: .haiku), answer(64)]).history(runs: [], now: 1000)
        XCTAssertEqual(first.phases, [phase(0, 64, .working, prompt: 10)])
        XCTAssertEqual(build([input(0), answer(5, model: .haiku), answer(65)]).history(runs: [], now: 1000).phases.count, 2)
    }

    func testCapsFourHundredPhases() {
        var builder = build([input(0)], now: 3000)
        for index in 1...401 {
            builder.add(answer(Double(index * 6), model: index % 2 == 0 ? .opus : .haiku), now: 3000)
        }
        let history = builder.history(runs: [], now: 3000)
        XCTAssertEqual(history.phases.count, 400)
        XCTAssertEqual(history.phases.first?.start, 6)
        XCTAssertEqual(history.phases.last?.end, 2406)
    }

    func testOldPhasesDropped() {
        control()
        let builder = build([input(0), answer(10), answer(20, model: .sonnet), answer(80, model: .haiku)], now: 3620)
        let history = builder.history(runs: [], now: 3620)
        XCTAssertEqual(history.phases.map(\.end), [20, 80])
        let visible = HistoryRules.phases(history, live: .idle, agentsRunning: false, now: 3620)
        XCTAssertEqual(visible.first?.start, 20)
        XCTAssertTrue(visible.allSatisfy { $0.start >= 20 && $0.end <= 3620 && $0.end > $0.start })
    }

    func testOpenGapWorkingStaleAfterTenMinutes() {
        let history = build([input(0, plan: true), answer(60)]).history(runs: [], now: 1000)
        let phases = HistoryRules.phases(history, live: .working, agentsRunning: false, now: 1000)
        XCTAssertEqual(phases.first, phase(0, 60, .working, planning: true, prompt: 10))
        XCTAssertEqual(phases[1], phase(60, 660, .working, planning: true, prompt: 10))
        XCTAssertEqual(phases.last?.state, .stale)
        XCTAssertEqual(phases.last?.start, 660)
        XCTAssertEqual(phases.last?.end, 1000)
        XCTAssertEqual(HistoryRules.summary(phases).models.first?.seconds, 660)
        XCTAssertFalse(HistoryRules.phases(history, live: .working, agentsRunning: false, now: 660).contains { $0.state == .stale })
        var chat = AgentChat(id: "a", kind: .chat(.claude), project: nil, title: "Task", status: .busy,
                             rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [], footprint: 0, cpuPercent: 0)
        XCTAssertEqual(HistoryRules.live(for: chat), .working)
        for activity in [AgentActivity.waitingForUser, .asking] {
            chat.activity = activity
            XCTAssertEqual(HistoryRules.live(for: chat), .waiting)
        }
        chat = AgentChat(id: "b", kind: .chat(.claude), project: nil, title: "Task", status: nil,
                         rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [], footprint: 0, cpuPercent: 0)
        XCTAssertEqual(HistoryRules.live(for: chat), .idle)
        XCTAssertNil(chat.history)
        XCTAssertTrue(chat.pastAgents.isEmpty)
    }

    func testOpenGapLiveWaiting() {
        let history = build([answer(0)]).history(runs: [], now: 1000)
        XCTAssertEqual(HistoryRules.phases(history, live: .waiting, agentsRunning: true, now: 600),
                       [phase(0, 300, .waiting), phase(300, 600, .paused)])
        XCTAssertEqual(HistoryRules.phases(history, live: .waiting, agentsRunning: false, now: 300),
                       [phase(0, 300, .waiting)])
    }

    func testOpenGapIdleWithAgentsDelegated() {
        let history = build([input(0, plan: true), answer(60)]).history(runs: [], now: 1000)
        XCTAssertEqual(HistoryRules.phases(history, live: .idle, agentsRunning: true, now: 1000).last,
                       phase(60, 1000, .delegated, planning: true, prompt: 10))
        XCTAssertEqual(HistoryRules.phases(history, live: .idle, agentsRunning: false, now: 1000).last,
                       phase(60, 1000, .paused))
    }

    func testNotLoadedLeftEdge() {
        var builder = build([input(100), answer(160)], now: 3600)
        builder.loadedFrom = 100
        let history = builder.history(runs: [], now: 3600)
        XCTAssertEqual(history.loadedFrom, 100)
        XCTAssertEqual(HistoryRules.phases(history, live: .idle, agentsRunning: false, now: 3600).first,
                       phase(0, 100, .notLoaded, model: nil, effort: nil))
        builder.loadedFrom = -10
        XCTAssertFalse(HistoryRules.phases(builder.history(runs: [], now: 3600), live: .idle,
                                          agentsRunning: false, now: 3600).contains { $0.state == .notLoaded })
        XCTAssertTrue(HistoryRules.phases(ChatHistory(), live: .idle, agentsRunning: false, now: 3600).isEmpty)
    }

    func testSixSimultaneousAgentsHaveSixLanes() {
        let runs = ["f", "e", "c", "a", "d", "b"].map { run($0, start: 100) }
        let history = HistoryBuilder().history(runs: runs, now: 1000)
        XCTAssertEqual(history.lanes.map(\.agentID), ["a", "b", "c", "d", "e", "f"])
        XCTAssertEqual(history.lanes.map(\.lane), Array(1...6))
        XCTAssertEqual(history.laneCount, 6)
    }

    func testTenSimultaneousAgentsKeepTenLanes() {
        let runs = "jihgfedcba".map { run(String($0), start: 100) }
        let history = HistoryBuilder().history(runs: runs, now: 1000)
        XCTAssertEqual(history.lanes.map(\.agentID), "abcdefghij".map(String.init))
        XCTAssertEqual(history.lanes.map(\.lane), Array(1...10))
        XCTAssertEqual(history.laneCount, 10)
    }

    func testTimelineHeightFollowsActualLanes() {
        for runs in [[], [run("a", start: 100), run("b", start: 100)]] {
            let history = HistoryBuilder().history(runs: runs, now: 1000)
            XCTAssertEqual(history.lanes.count, runs.count)
            XCTAssertEqual(history.laneCount, runs.count)
            XCTAssertEqual(HistoryGeometry.height(laneCount: history.laneCount), runs.isEmpty ? 24 : 72)
        }
    }

    func testConsecutiveAgentsReuseTheSameLane() {
        let runs = [run("a", start: 100, end: 200), run("b", start: 200, end: 300),
                    run("old", start: -4000, end: -3601)]
        let history = HistoryBuilder().history(runs: runs, now: 1000)
        XCTAssertEqual(history.lanes.map(\.agentID), ["a", "b"])
        XCTAssertEqual(history.lanes.map(\.lane), [1, 1])
        XCTAssertEqual(history.laneCount, 1)
    }

    func testSequentialModelAndReasoningChangesGetSeparateLabelledRows() {
        let samples = [
            LaneSegment(start: 600, end: 700, effort: .high, model: "Astra"),
            LaneSegment(start: 700, end: 800, effort: .high, model: "Sol"),
            LaneSegment(start: 800, end: 850, effort: .medium, model: "Sol"),
            LaneSegment(start: 850, end: 900, effort: .high, model: "Astra"),
            LaneSegment(start: 900, end: 950, effort: .medium, model: "Terra")
        ]
        let worker = AgentRun(agentID: "worker", start: 600, end: 950, running: false,
                              model: nil, effort: nil, tool: .codex, segments: samples)
        let gap = AgentRun(agentID: "gap", start: 720, end: 760, running: false,
                           model: nil, effort: .high, tool: .codex, modelName: "Astra")
        let overlap = AgentRun(agentID: "overlap", start: 860, end: 880, running: false,
                               model: nil, effort: .high, tool: .codex,
                               segments: [LaneSegment(start: 860, end: 880, effort: .high, model: "Astra")],
                               modelName: "Astra")
        let history = HistoryBuilder().history(runs: [worker, gap, overlap], now: 1000)
        XCTAssertEqual(history.laneCount, 5)
        XCTAssertEqual(history.lanes.first { $0.agentID == "gap" }?.lane, 1)
        XCTAssertEqual(history.lanes.first { $0.agentID == "overlap" }?.lane, 2)
        XCTAssertEqual(history.lanes.filter { $0.agentID == "worker" }.map(\.trackLabel),
                       ["Astra H", "Sol H", "Sol M", "Terra M"])
        XCTAssertEqual(history.lanes[0].segments.map(\.start), [600, 850])
        XCTAssertEqual(HistoryGeometry.laneThickness, 6)
        for effort in [nil] + Effort.allCases.map(Optional.some) {
            XCTAssertGreaterThanOrEqual(HistoryGeometry.barHeight(effort), HistoryGeometry.laneThickness + 5)
            XCTAssertLessThanOrEqual(HistoryGeometry.barHeight(effort), HistoryGeometry.band)
        }
        let greens = [HistoryPalette.astra, HistoryPalette.terra, HistoryPalette.sol]
        XCTAssertEqual(HistoryPalette.color("astra", fallback: .tool(.codex)), greens[0])
        XCTAssertEqual(HistoryPalette.color("terra", fallback: .tool(.codex)), greens[1])
        XCTAssertEqual(HistoryPalette.color("sol", fallback: .tool(.codex)), greens[2])
        XCTAssertEqual(Set(greens.map { "\($0)" }).count, 3)
        XCTAssertGreaterThan(HistoryGeometry.laneHeight, HistoryGeometry.textSize)

        func hit(_ time: TimeInterval, _ lane: Int) -> HistoryHover? {
            let x = HistoryGeometry.x(time, now: 1000, width: 300, window: 300)
            return AgentsLayout.historyHit(x: x, y: HistoryGeometry.laneTop(lane) + 1,
                width: 300, phases: [], lanes: history.lanes, now: 1000, window: 300)
        }
        XCTAssertEqual(HistoryGeometry.minuteChoices, [5, 15, 30, 60])
        XCTAssertEqual(HistoryGeometry.divisions(minutes: 5), 5)
        XCTAssertEqual(hit(870, 1)?.agentID, "worker")
        XCTAssertEqual(hit(870, 1)?.phase?.start, 850)
        XCTAssertEqual(hit(870, 2)?.agentID, "overlap")
        XCTAssertNil(hit(880, 2))
        XCTAssertEqual(hit(800, 4)?.phase?.effort, .medium)
        XCTAssertNil(hit(800, 3))
    }

    func testNeonAndHydrogenWorkingPhasesUseSeparateRows() throws {
        let hydrogen = Phase(start: 0, end: 120, state: .working, model: .other, effort: .medium,
                             planning: false, promptOffset: nil, modelName: "Hydrogen")
        let waiting = Phase(start: 120, end: 150, state: .waiting, model: .other, effort: .medium,
                            planning: false, promptOffset: nil, modelName: "Hydrogen")
        let neon = Phase(start: 150, end: 330, state: .working, model: .other, effort: .medium,
                         planning: false, promptOffset: nil, modelName: "Neon")
        let openHydrogen = Phase(start: 330, end: 390, state: .working, model: .other, effort: .high,
                                 planning: false, promptOffset: nil, modelName: "Hydrogen",
                                 isOpen: true)
        let phases = [hydrogen, waiting, neon, openHydrogen]
        let workers = HistoryBuilder.workerLanes([run("worker", start: 100, end: 300)], now: 390)
        let split = HistoryRules.splitGeminiExecutionRow(phases: phases, lanes: workers,
                                                         fallbackModel: "Hydrogen", fallbackEffort: "high")

        XCTAssertEqual(split.mainPhases, [waiting, neon])
        XCTAssertEqual(split.mainModel, "Neon")
        XCTAssertEqual(split.mainEffort, "medium")
        XCTAssertEqual(HistoryText.trackLabel(role: "Main", model: split.mainModel, effort: split.mainEffort),
                       "Main Neon M")
        let hydrogenLane = try XCTUnwrap(split.lanes.first)
        XCTAssertEqual(hydrogenLane.agentID, "agy-hydrogen")
        XCTAssertEqual(hydrogenLane.lane, 1)
        XCTAssertEqual(hydrogenLane.trackLabel, "Hydrogen H")
        XCTAssertEqual(hydrogenLane.tool, .agy)
        XCTAssertEqual(hydrogenLane.host, "local")
        XCTAssertTrue(hydrogenLane.running)
        XCTAssertNil(hydrogenLane.end)
        XCTAssertEqual(hydrogenLane.segments, [
            LaneSegment(start: 0, end: 120, effort: .medium, model: "Hydrogen"),
            LaneSegment(start: 330, end: nil, effort: .high, model: "Hydrogen")
        ])
        var shifted = try XCTUnwrap(workers.first)
        shifted.lane = 2
        XCTAssertEqual(split.lanes, [hydrogenLane, shifted])
        XCTAssertEqual(HistoryRules.summary(phases).models.map(\.seconds), [120, 180, 60])
        XCTAssertEqual(HistoryText.summaryLine(HistoryRules.summary(phases)),
                       "Hydrogen 3 Min. · Neon 3 Min. · auf dich gewartet <1 Min.")
    }

    func testHydrogenWorkingPhasesWithoutNeonKeepOriginalRows() {
        let hydrogen = Phase(start: 0, end: 60, state: .working, model: .other, effort: .high,
                             planning: false, promptOffset: nil, modelName: "Hydrogen")
        let workers = HistoryBuilder.workerLanes([run("worker", start: 30, end: 60)], now: 60)
        let split = HistoryRules.splitGeminiExecutionRow(phases: [hydrogen], lanes: workers,
                                                         fallbackModel: "Hydrogen", fallbackEffort: "high")
        XCTAssertEqual(split.mainPhases, [hydrogen])
        XCTAssertEqual(split.mainModel, "Hydrogen")
        XCTAssertEqual(split.mainEffort, "high")
        XCTAssertEqual(split.lanes, workers)
    }

    func testSummaryOrderAndExclusions() {
        let phases = [phase(0, 60, .working, model: .sonnet), phase(60, 180, .working),
                      phase(180, 240, .working, model: .sonnet), phase(240, 270, .working, model: nil, effort: nil),
                      phase(270, 300, .waiting), phase(300, 340, .delegated), phase(340, 390, .paused),
                      phase(390, 500, .stale), phase(500, 600, .notLoaded)]
        let summary = HistoryRules.summary(phases)
        XCTAssertEqual(summary.models, [ModelMinutes(model: .sonnet, effort: .high, seconds: 120),
                                        ModelMinutes(model: .opus, effort: .high, seconds: 120),
                                        ModelMinutes(model: .other, effort: nil, seconds: 30)])
        XCTAssertEqual(summary.waited, 30)
        XCTAssertEqual(summary.delegated, 40)
        XCTAssertEqual(summary.paused, 50)
    }

    func testSummaryLineText() {
        let summary = HistorySummary(models: [ModelMinutes(model: .opus, effort: .xhigh, seconds: 1560),
                                               ModelMinutes(model: .sonnet, effort: .medium, seconds: 720)],
                                     waited: 480, delegated: 180, paused: 300)
        XCTAssertEqual(HistoryText.summaryLine(summary), "Opus 26 Min. · Sonnet 12 Min. · delegiert 3 Min. · auf dich gewartet 8 Min. · pausiert 5 Min.")
        XCTAssertEqual(HistoryText.summaryLine(HistorySummary(models: [], waited: 0, delegated: 0, paused: 0)), "Keine Aktivität in der letzten Stunde")
        XCTAssertEqual(HistoryText.summaryLine(HistorySummary(models: [ModelMinutes(model: .other, effort: nil, seconds: 30),
                                                                     ModelMinutes(model: .opus, effort: .high, seconds: 0)],
                                                            waited: 0, delegated: 0, paused: 0)), "Other <1 Min.")
        // Gleiches Modell mit zwei Stufen: ein Segment, Sekunden zusammengezählt, Platz des ersten Auftretens.
        XCTAssertEqual(HistoryText.summaryLine(HistorySummary(models: [ModelMinutes(model: .opus, effort: .xhigh, seconds: 900),
                                                                     ModelMinutes(model: .sonnet, effort: .medium, seconds: 720),
                                                                     ModelMinutes(model: .opus, effort: .high, seconds: 660)],
                                                            waited: 0, delegated: 0, paused: 0)), "Opus 26 Min. · Sonnet 12 Min.")
    }

    func testDurationTexts() {
        for (seconds, text) in [(0.0, "<1 Min."), (59, "<1 Min."), (60, "1 Min."), (89, "1 Min."),
                                (90, "2 Min."), (1560, "26 Min."), (3599, "1 Std."), (3600, "1 Std."), (3900, "1 Std. 5 Min.")] {
            XCTAssertEqual(HistoryText.duration(seconds), text)
        }
    }

    func testPhaseHeaderText() {
        XCTAssertEqual(HistoryText.phaseHeader(phase(50640, 52200, .working, effort: .xhigh, planning: true), zone: utc),
                       "Opus · xH · Plant · 14:04–14:30 · 26 Min.")
        for (state, text) in [(PhaseState.working, "Aktiv"), (.waiting, "Wartet auf dich"), (.delegated, "Delegiert"),
                              (.paused, "Pausiert"), (.stale, "Keine Aktivität"), (.notLoaded, "Keine Aktivität")] {
            XCTAssertEqual(HistoryText.phaseHeader(phase(0, 60, state, model: nil, effort: nil), zone: utc),
                           "\(text) · 00:00–00:01 · 1 Min.")
        }
    }

    func testSpanTexts() {
        XCTAssertEqual(HistoryText.clock(50520, zone: utc), "14:02")
        XCTAssertEqual(HistoryText.clock(50520, zone: TimeZone(secondsFromGMT: 3600) ?? utc), "15:02")
        XCTAssertEqual(HistoryText.clock(50520, zone: utc), "14:02")
        XCTAssertEqual(HistoryText.span(51480, 52080, running: false, zone: utc), "14:18–14:28 (10 Min.)")
        XCTAssertEqual(HistoryText.span(52860, 53520, running: true, zone: utc), "seit 14:41 (11 Min.)")
    }

    func testSyntheticKeepsLastModel() {
        control()
        let synthetic = ScanRecord(kind: .assistant, time: 120, synthetic: true, effort: .max)
        let history = build([input(0), answer(60), synthetic]).history(runs: [], now: 1000)
        XCTAssertEqual(history.phases, [phase(0, 120, .working, prompt: 10)])
        XCTAssertEqual(history.lastModel, .opus)
        XCTAssertEqual(history.lastEffort, .high)
        XCTAssertEqual(build([input(0), answer(60), answer(120, model: .sonnet, effort: nil)])
            .history(runs: [], now: 1000).lastEffort, nil)
    }

    func testCandidateStoredAsDelegated() {
        let notice = ScanRecord(kind: .user, time: 60, origin: true)
        let builder = build([answer(0, end: true), notice])
        XCTAssertEqual(builder.phases.last?.state, .delegated)
        XCTAssertEqual(builder.history(runs: [], now: 1000).phases.last?.state, .paused)
        XCTAssertEqual(builder.history(runs: [run()], now: 1000).phases.last?.state, .delegated)
        XCTAssertEqual(builder.phases.last?.state, .delegated)
    }

    func testRunningLaneHasNoEnd() {
        let builder = build([input(0), answer(60)])
        let runs = [run(), run("done", start: 100, end: 160)]
        let history = builder.history(runs: runs, now: 990)
        XCTAssertNil(history.lanes.first?.end)
        XCTAssertEqual(history.lanes.last?.end, 160)
        XCTAssertEqual(history.lanes.map(\.running), [true, false])
        XCTAssertEqual(history.lanes.map(\.lane), [1, 2])
        XCTAssertEqual(history, builder.history(runs: runs, now: 1004))
    }

    func testModelAliasOfDisplay() {
        XCTAssertEqual(ModelAlias.of(display: "Opus 5.5"), .opus)
        XCTAssertEqual(ModelAlias.of(display: "Foo 1"), .other)
        XCTAssertEqual(ModelAlias.of(display: "Sonnet"), .sonnet)
        XCTAssertNil(ModelAlias.of(display: nil))
        XCTAssertNil(ModelAlias.of(display: ""))
        XCTAssertNil(ModelAlias.of(display: "   "))
    }

    func testInputWithoutOriginCounts() {
        let noOrigin = ScanRecord(kind: .user, time: 60, plan: true, offset: 42)
        let history = build([answer(0, end: true), noOrigin, answer(120)]).history(runs: [], now: 1000)
        XCTAssertEqual(history.phases, [phase(0, 60, .waiting), phase(60, 120, .working, planning: true, prompt: 42)])
        XCTAssertEqual(history.lastPrompt, 42)
        XCTAssertTrue(history.lastPlanning)
    }

    func testCompactSummaryIsSystemLine() {
        control()
        let compact = ScanRecord(kind: .user, time: 60, compact: true, plan: false, offset: 99)
        let builder = build([input(-60, plan: true), answer(0, end: true), compact])
        let history = builder.history(runs: [], now: 1000)
        XCTAssertEqual(builder.phases.last?.state, .delegated)
        XCTAssertEqual(history.phases.last?.state, .paused)
        XCTAssertEqual(history.lastPrompt, 10)
        XCTAssertTrue(history.lastPlanning)
        XCTAssertEqual(builder.history(runs: [run()], now: 1000).phases.last,
                       phase(0, 60, .delegated, planning: true, prompt: 10))
    }
}

extension HistoryRulesTests {
    func testSelectedWindowPacksIntersectingSegmentsAgain() {
        let now: TimeInterval = 4000
        func run(_ id: String, _ model: String, _ segments: [LaneSegment], running: Bool = false) -> AgentRun {
            AgentRun(agentID: id, start: segments[0].start, end: segments.last?.end, running: running,
                     model: nil, effort: .high, tool: .codex, segments: segments, modelName: model, host: "mbp")
        }
        let runs = [
            run("hour", "Old", [LaneSegment(start: 1000, end: 1100)]),
            run("half-hour", "Old", [LaneSegment(start: 2500, end: 2600)]),
            run("quarter-hour", "Old", [LaneSegment(start: 3100, end: 3200)]),
            run("first", "Sol", [LaneSegment(start: 3200, end: 3500), LaneSegment(start: 3800, end: 3850)]),
            run("gap", "Sol", [LaneSegment(start: 3450, end: 3500), LaneSegment(start: 3900, end: 3950, state: .waiting)]),
            run("live", "Sol", [LaneSegment(start: 3920, end: nil)], running: true),
            run("edge", "Astra", [LaneSegment(start: 3600, end: 3700), LaneSegment(start: 4000, end: nil)])
        ]
        let history = HistoryBuilder().history(runs: runs, now: now)
        let windows = [5, 15, 30, 60].map { AgentsLayout.visibleLanes(history, now: now, minutes: $0) }
        XCTAssertEqual(windows.map(\.count), [2, 4, 4, 4])
        let lanes = windows[0].lanes
        XCTAssertEqual(lanes.map(\.agentID), ["first", "gap", "live"])
        XCTAssertEqual(lanes.map(\.lane), [1, 1, 2])
        XCTAssertEqual(lanes.map(\.trackLabel), Array(repeating: "Sol H", count: 3))
        XCTAssertTrue(lanes.allSatisfy { $0.hostLabel == "Pro" })
        XCTAssertEqual(lanes.map(\.running), [false, false, true])
        XCTAssertEqual(lanes.first?.segments.map(\.start), [3800])

        func hit(_ time: TimeInterval, row: Int) -> HistoryHover? {
            AgentsLayout.historyHit(x: time - 3700, y: HistoryGeometry.laneTop(row) + 1,
                width: 300, phases: [], lanes: lanes, now: now, window: 300)
        }
        XCTAssertNil(hit(3870, row: 1))
        XCTAssertEqual(hit(3930, row: 1)?.agentID, "gap")
        let waiting = hit(3930, row: 1)?.phase
        XCTAssertEqual(waiting?.state, .waiting)
        XCTAssertTrue(HistoryText.runHover(lanes[1], agent: nil, now: now, phase: waiting)[0]
            .contains("Wartet auf dich"))
        XCTAssertEqual(hit(3930, row: 2)?.phase?.state, .working)
        XCTAssertNil(hit(3950, row: 1))
        XCTAssertEqual(hit(now, row: 2)?.agentID, "live")
        XCTAssertNil(hit(3930, row: 3))
    }
}
