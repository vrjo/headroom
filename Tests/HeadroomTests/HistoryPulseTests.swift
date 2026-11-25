import AppKit
import SQLite3
import SwiftUI
import XCTest
@testable import Headroom

final class HistoryPulseTests: XCTestCase {
    private let now: TimeInterval = 1_200
    private let low: TimeInterval = 0
    private let high = HistoryPulse.period / 2

    func testPulseIsSmoothAndRepeats() {
        XCTAssertEqual(HistoryPulse.opacity(at: low), 0.2, accuracy: 0.000_001)
        XCTAssertEqual(HistoryPulse.opacity(at: high), 1, accuracy: 0.000_001)
        XCTAssertEqual(HistoryPulse.opacity(at: high / 2), 0.6, accuracy: 0.000_001)
        XCTAssertEqual(HistoryPulse.opacity(at: high * 1.5), 0.6, accuracy: 0.000_001)
        XCTAssertEqual(HistoryPulse.opacity(at: HistoryPulse.period), 0.2, accuracy: 0.000_001)
    }

    func testClaudeIntermediateEventKeepsTheWholeCurrentTurnOpen() throws {
        var builder = HistoryBuilder()
        builder.add(ScanRecord(kind: .user, time: 1_000, origin: true, human: true, offset: 37), now: 1_085)
        builder.add(ScanRecord(kind: .assistant, time: 1_080, model: .opus, effort: .high), now: 1_085)
        for tick: TimeInterval in [1_080, 1_085] {
            let phases = HistoryRules.phases(builder.history(runs: [], now: tick),
                                             live: .working, agentsRunning: false, now: tick)
            XCTAssertEqual(phases.count, 1)
            let phase = try XCTUnwrap(phases.first)
            XCTAssertEqual(phase.start, 1_000)
            XCTAssertEqual(phase.end, tick)
            XCTAssertEqual(phase.promptOffset, 37)
            XCTAssertTrue(phase.isOpen)
            XCTAssertEqual(HistoryPulse.mainPhase(in: phases, live: .working), 0)
            let hit = AgentsLayout.historyHit(x: 300 - tick + 1_040, y: 16, width: 300,
                phases: phases, lanes: [], now: tick, window: 300)
            XCTAssertEqual(hit?.phase, phase)
        }
    }

    func testNewClaudeTurnKeepsEarlierTaskClosedEvenWithoutDistinctPromptOffsets() throws {
        var builder = HistoryBuilder()
        builder.add(ScanRecord(kind: .user, time: 1_000, origin: true, human: true), now: 1_095)
        builder.add(ScanRecord(kind: .assistant, time: 1_080, model: .opus, effort: .high, endTurn: true), now: 1_095)
        builder.add(ScanRecord(kind: .user, time: 1_080, origin: true, human: true), now: 1_095)
        let atNewTurn = HistoryRules.phases(builder.history(runs: [], now: 1_080), live: .working,
                                             agentsRunning: false, now: 1_080)
        XCTAssertEqual(atNewTurn.count, 1)
        XCTAssertFalse(try XCTUnwrap(atNewTurn.first).isOpen)
        XCTAssertNil(HistoryPulse.mainPhase(in: atNewTurn, live: .working))

        builder.add(ScanRecord(kind: .assistant, time: 1_090, model: .opus, effort: .high), now: 1_095)
        let phases = HistoryRules.phases(builder.history(runs: [], now: 1_095), live: .working,
                                         agentsRunning: false, now: 1_095)
        XCTAssertEqual(phases.map(\.start), [1_000, 1_080])
        XCTAssertEqual(phases.map(\.end), [1_080, 1_095])
        XCTAssertEqual(phases.map(\.isOpen), [false, true])
        XCTAssertEqual(HistoryPulse.mainPhase(in: phases, live: .working), 1)
    }

    @MainActor
    func testMainCanvasPulsesOnlyOpenWorkAndReduceMotionUsesPeak() throws {
        let history = ChatHistory(phases: [phase(930, 980, .working), phase(980, 1_080, .waiting)],
                                  lastEvent: 1_080, lastModel: .opus, lastEffort: .high)
        let dim = try raster(history, live: .working, at: low)
        let bright = try raster(history, live: .working, at: high)
        let middle = try raster(history, live: .working, at: high / 2)
        let reduced = try raster(history, live: .working, at: low, reduceMotion: true)
        XCTAssertEqual(alpha(dim, 1_145, 16), 0.2, accuracy: 0.015)
        XCTAssertEqual(alpha(middle, 1_145, 16), 0.6, accuracy: 0.015)
        XCTAssertEqual(alpha(bright, 1_145, 16), 1, accuracy: 0.015)
        XCTAssertEqual(pixel(reduced, 1_145, 16), pixel(bright, 1_145, 16))
        XCTAssertEqual(alpha(dim, 950, 16), 1, accuracy: 0.015)
        XCTAssertEqual(alpha(dim, 1_045, 16), 0.3, accuracy: 0.015)
        XCTAssertEqual(pixel(dim, 950, 16), pixel(bright, 950, 16))
        XCTAssertEqual(pixel(dim, 1_045, 16), pixel(bright, 1_045, 16))
        for time in 1_082...1_086 {
            XCTAssertEqual(alpha(dim, time, 16), 0.2 * alpha(bright, time, 16), accuracy: 0.015)
        }
    }

    @MainActor
    func testOnlyWorkerPulsesAfterMainTurnEndsWhileChatIsBusy() throws {
        var history = ChatHistory(phases: [phase(970, now, .working)], lastEndedTurn: true)
        history.lanes = [
            lane("native", tool: .codex, segments: [LaneSegment(start: 1_051)]),
            AgentLane(agentID: "legacy", lane: 2, start: 1_052, end: nil, running: true, model: .sonnet, effort: nil)
        ]
        let dim = try raster(history, live: .working, agentsRunning: true, at: low)
        let bright = try raster(history, live: .working, agentsRunning: true, at: high)
        XCTAssertEqual(alpha(dim, 1_145, 16), 1, accuracy: 0.015)
        XCTAssertEqual(pixel(dim, 1_145, 16), pixel(bright, 1_145, 16))
        for lane in 1...2 {
            XCTAssertEqual(alpha(dim, 1_145, laneY(lane)), 0.2, accuracy: 0.015)
            XCTAssertEqual(alpha(bright, 1_145, laneY(lane)), 1, accuracy: 0.015)
        }

        let state = ChatHistory(lastEvent: 1_080, lastModel: .opus)
        let delegated = try raster(state, live: .idle, agentsRunning: true, at: low)
        let waiting = try raster(state, live: .waiting, at: low)
        let paused = try raster(state, live: .idle, at: low)
        XCTAssertEqual(alpha(delegated, 1_145, 16), 1, accuracy: 0.015)
        XCTAssertEqual(alpha(waiting, 1_145, 16), 0.3, accuracy: 0.015)
        XCTAssertEqual(alpha(paused, 1_145, 16), 0, accuracy: 0.015)
    }

    @MainActor
    func testExternalProHatchAndFillFadeTogetherWhileOutlineAndEarlierWorkStayFixed() throws {
        var history = ChatHistory()
        history.lanes = [lane("solo:external", tool: .agy, host: "mbp", segments: [
            LaneSegment(start: 930, end: 980), LaneSegment(start: 1_043)
        ])]
        let visible = try XCTUnwrap(AgentsLayout.visibleLanes(history, now: now, minutes: 5).lanes.first)
        XCTAssertTrue(visible.isPro)
        let y = laneY(visible.lane)
        let hit = try XCTUnwrap(AgentsLayout.historyHit(x: 245, y: Double(y), width: 300,
                                                       phases: [], lanes: [visible], now: now, window: 300))
        XCTAssertEqual(hit.agentID, visible.agentID)
        let dim = try raster(history, at: low, hover: hit)
        let bright = try raster(history, at: high, hover: hit)
        let reduced = try raster(history, at: low, reduceMotion: true, hover: hit)
        let noHover = try raster(history, at: low)
        let palette = Set((1_141...1_145).map { pixel(bright, $0, y) })
        XCTAssertGreaterThan(palette.count, 1)
        for time in 1_141...1_145 {
            XCTAssertEqual(alpha(dim, time, y), 0.2, accuracy: 0.015)
            XCTAssertEqual(alpha(bright, time, y), 1, accuracy: 0.015)
            XCTAssertEqual(pixel(reduced, time, y), pixel(bright, time, y))
            XCTAssertEqual(pixel(dim, time, y), pixel(noHover, time, y))
        }
        let edge = y - 3
        XCTAssertGreaterThan(alpha(dim, 1_145, edge), alpha(noHover, 1_145, edge) + 0.1)
        XCTAssertEqual(pixel(dim, 950, y), pixel(bright, 950, y))
    }

    @MainActor
    func testClosedWaitingStaleAndStoppedSegmentsStayQuiet() throws {
        let runs = [
            lane("closed", tool: .codex, segments: [LaneSegment(start: 1_040, end: now)]),
            lane("waiting", tool: .agy, segments: [
                LaneSegment(start: 1_000, end: 1_080), LaneSegment(start: 1_080, state: .waiting)
            ]),
            lane("stale", tool: .codex, segments: [
                LaneSegment(start: 1_020, end: 1_080), LaneSegment(start: 1_080, state: .stale)
            ]),
            lane("stopped", tool: .agy, running: false, segments: [LaneSegment(start: 1_070)])
        ]
        var history = ChatHistory(lastEvent: now - 630, lastModel: .opus)
        history.lanes = runs
        let visible = AgentsLayout.visibleLanes(history, now: now, minutes: 5).lanes
        XCTAssertTrue(HistoryPulse.workingLanes(visible, now: now, window: 300).isEmpty)
        let dim = try raster(history, live: .working, at: low)
        let bright = try raster(history, live: .working, at: high)
        XCTAssertEqual(alpha(dim, 1_185, 16), 0.38 * 0.16, accuracy: 0.015)
        XCTAssertEqual(pixel(dim, 1_185, 16), pixel(bright, 1_185, 16))
        let expected = ["closed": 1.0, "waiting": 0.3, "stale": 0.18, "stopped": 1.0]
        for lane in visible {
            let y = laneY(lane.lane)
            XCTAssertEqual(alpha(dim, 1_145, y), try XCTUnwrap(expected[lane.agentID]), accuracy: 0.015)
            XCTAssertEqual(pixel(dim, 1_145, y), pixel(bright, 1_145, y))
        }
    }

    @MainActor
    func testPrebuiltDesktopWorkAndWorkerModelSwitch() throws {
        var open = phase(1_070, now, .working)
        open.isOpen = true
        var history = ChatHistory(phases: [open])
        history.lanes = [lane("switch", tool: .codex, segments: [
            LaneSegment(start: 930, end: 1_040, model: "Sol"),
            LaneSegment(start: 1_040, model: "Astra")
        ])]
        let dim = try raster(history, live: .working, at: low, time: now + 15)
        let bright = try raster(history, live: .working, at: high, time: now + 15)
        XCTAssertEqual(alpha(dim, 1_130, 16), 0.2, accuracy: 0.015)
        XCTAssertEqual(alpha(bright, 1_130, 16), 1, accuracy: 0.015)
        XCTAssertEqual(alpha(dim, 935, laneY(1)), 1, accuracy: 0.015)
        XCTAssertEqual(pixel(dim, 935, laneY(1)), pixel(bright, 935, laneY(1)))
        XCTAssertEqual(alpha(dim, 1_130, laneY(2)), 0.2, accuracy: 0.015)
        XCTAssertEqual(alpha(bright, 1_130, laneY(2)), 1, accuracy: 0.015)
        XCTAssertNotEqual(pixel(bright, 935, laneY(1)), pixel(bright, 1_130, laneY(2)))
    }

    @MainActor
    func testRecentClosedDesktopPhaseDoesNotPulseWhileChatIsBusy() throws {
        let history = ChatHistory(phases: [phase(1_070, now - 1, .working)])
        let dim = try raster(history, live: .working, agentsRunning: true, at: low)
        let bright = try raster(history, live: .working, agentsRunning: true, at: high)
        XCTAssertEqual(alpha(dim, 1_145, 16), 1, accuracy: 0.015)
        XCTAssertEqual(pixel(dim, 1_145, 16), pixel(bright, 1_145, 16))
    }

    func testLaneSelectsTheLastActuallyDrawnSegment() {
        let working = LaneSegment(start: now - 40)
        let future = LaneSegment(start: now + 1, state: .waiting)
        let running = lane("running", tool: .codex, segments: [working, future])
        XCTAssertEqual(HistoryPulse.workingLanes([running], now: now, window: 300), [0: 0])
        for state: LaneSegment.State in [.waiting, .stale] {
            let nonWorking = LaneSegment(start: now - 10, state: state)
            let track = lane("running", tool: .codex, segments: [working, nonWorking])
            XCTAssertTrue(HistoryPulse.workingLanes([track], now: now, window: 300).isEmpty)
        }
    }

    func testDesktopSamplerMarksTheOpenTurnAcrossTheGridAndClosesItOnCompletion() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let directory = home.appendingPathComponent(".codex/sessions")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID().uuidString
        let rollout = directory.appendingPathComponent("rollout-\(id).jsonl")
        let time = floor(Date().timeIntervalSince1970 / 15) * 15
        let formatter = ISO8601DateFormatter()
        func event(_ kind: String, at time: TimeInterval) -> String {
            let timestamp = formatter.string(from: Date(timeIntervalSince1970: time))
            return #"{"timestamp":"\#(timestamp)","type":"event_msg","payload":{"type":"\#(kind)"}}"# + "\n"
        }
        let started = event("task_started", at: time + 1)
        try Data(started.utf8).write(to: rollout)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(home.appendingPathComponent(".codex/state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let schema = """
            CREATE TABLE threads(id, name, title, model, reasoning_effort, cwd, archived, originator, source, thread_source, updated_at, rollout_path, agent_nickname);
            CREATE TABLE thread_spawn_edges(parent_thread_id,child_thread_id,status);
            INSERT INTO threads VALUES ('\(id)','Main','','astra','high','/test',0,'Codex Desktop','vscode','user',0,'\(rollout.path)',NULL);
            """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)

        var sessions = DesktopSessions()
        func sample(_ now: TimeInterval) throws -> AgentChat {
            try XCTUnwrap(sessions.sample(paths: [rollout.path], home: home.path, now: now).chats.first)
        }
        for tick in [time + 2, time + 15, time + 16] {
            let chat = try sample(tick)
            let history = try XCTUnwrap(chat.history)
            XCTAssertEqual(history.phases.last?.start, time + 1)
            XCTAssertEqual(HistoryPulse.mainPhase(in: history.phases, live: HistoryRules.live(for: chat)), 0)
        }
        let stale = try XCTUnwrap(try sample(time + 1 + RunTimelineBuilder.staleAfter + 1).history)
        XCTAssertEqual(stale.phases.last?.state, .stale)
        XCTAssertNil(HistoryPulse.mainPhase(in: stale.phases, live: .working))

        try Data((started + event("task_complete", at: time + 20)).utf8).write(to: rollout)
        let ended = try XCTUnwrap(try sample(time + 21).history)
        XCTAssertEqual(ended.phases.first?.end, time + 20)
        XCTAssertNil(HistoryPulse.mainPhase(in: ended.phases, live: .working))
    }

    private func phase(_ start: TimeInterval, _ end: TimeInterval, _ state: PhaseState) -> Phase {
        Phase(start: start, end: end, state: state, model: .opus, effort: .high, planning: false, promptOffset: nil)
    }

    private func lane(_ id: String, tool: AgentTool, host: String = "mac", running: Bool = true,
                      segments: [LaneSegment]) -> AgentLane {
        AgentLane(agentID: id, lane: 1, start: segments[0].start, end: segments.last?.end,
                  running: running, model: nil, effort: nil, tool: tool, segments: segments, host: host)
    }

    private func laneY(_ lane: Int) -> Int {
        Int(HistoryGeometry.laneTop(lane) + HistoryGeometry.laneHeight / 2)
    }

    @MainActor
    private func raster(_ history: ChatHistory, live: LiveState = .idle, agentsRunning: Bool = false,
                        at pulse: TimeInterval, reduceMotion: Bool = false, hover: HistoryHover? = nil,
                        time: TimeInterval? = nil) throws -> NSBitmapImageRep {
        let time = time ?? now
        let count = AgentsLayout.visibleLanes(history, now: time, minutes: 5).count
        let row = AgentsTimelineRow(history: history, live: live, agentsRunning: agentsRunning, now: time,
                                    indent: 0, tool: .codex, mainHost: "Air", minutes: 5, hover: hover,
                                    pulseTime: pulse, reduceMotionOverride: reduceMotion)
            .environment(\.colorScheme, .dark)
            .frame(width: HistoryGeometry.labelWidth + 300 + 6, height: HistoryGeometry.height(laneCount: count))
        let renderer = ImageRenderer(content: row)
        renderer.scale = 1
        return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
    }

    private func alpha(_ image: NSBitmapImageRep, _ time: Int, _ y: Int) -> Double {
        Double(image.colorAt(x: Int(HistoryGeometry.labelWidth) + time - 900, y: y)?.alphaComponent ?? -1)
    }

    private func pixel(_ image: NSBitmapImageRep, _ time: Int, _ y: Int) -> [Int] {
        var samples = [Int](repeating: 0, count: image.samplesPerPixel)
        image.getPixel(&samples, atX: Int(HistoryGeometry.labelWidth) + time - 900, y: y)
        return samples
    }
}
