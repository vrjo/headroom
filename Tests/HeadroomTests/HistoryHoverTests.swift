import AppKit
import SwiftUI
import XCTest
@testable import Headroom

final class HistoryHoverTests: XCTestCase {
    private let now: TimeInterval = 7200
    private var phase: Phase {
        Phase(start: 4000, end: 4600, state: .working, model: .opus,
              effort: .high, planning: true, promptOffset: 42)
    }
    private func lane(end: TimeInterval? = 5000) -> AgentLane {
        AgentLane(agentID: "agent-fake", lane: 2, start: 4300, end: end,
                  running: end == nil, model: .sonnet, effort: .medium)
    }
    private func hit(_ time: TimeInterval, y: Double, phases: [Phase]? = nil,
                     lanes: [AgentLane] = []) -> HistoryHover? {
        AgentsLayout.historyHit(x: (time - (now - 3600)) / 10, y: y, width: 360,
                                phases: phases ?? [phase], lanes: lanes, now: now)
    }

    func testTimelineRowEqualityTracksPromptSettingAndIgnoresLookupClosure() {
        func row(history: ChatHistory? = ChatHistory(), live: LiveState = .working,
                 agentsRunning: Bool = true, now: TimeInterval? = 7200, indent: CGFloat = 20,
                 hover: HistoryHover? = nil, hoverPrompt: String? = nil,
                 promptOnHover: Bool = false,
                 promptPreview: @escaping (Int64) -> String? = { _ in nil }) -> AgentsTimelineRow {
            AgentsTimelineRow(history: history, live: live, agentsRunning: agentsRunning,
                              now: now, indent: indent, hover: hover, hoverPrompt: hoverPrompt,
                              promptOnHover: promptOnHover, promptPreview: promptPreview)
        }
        let baseline = row()
        var callbackCalled = false
        XCTAssertEqual(baseline, row(promptPreview: { _ in callbackCalled = true; return nil }))
        XCTAssertFalse(callbackCalled)
        XCTAssertNotEqual(baseline, row(history: nil))
        XCTAssertNotEqual(baseline, row(live: .waiting))
        XCTAssertNotEqual(baseline, row(agentsRunning: false))
        XCTAssertNotEqual(baseline, row(now: now + 15))
        XCTAssertNotEqual(baseline, row(now: nil))
        XCTAssertNotEqual(baseline, row(promptOnHover: true))
        XCTAssertNotEqual(baseline, row(indent: 21))
        let hover = HistoryHover(chatID: "chat-fake", phase: phase, agentID: nil)
        XCTAssertNotEqual(baseline, row(hover: hover))
        XCTAssertEqual(row(hover: hover), row(hover: hover, promptPreview: { _ in callbackCalled = true; return nil }))
        XCTAssertNotEqual(row(hover: hover), row(hover: HistoryHover(chatID: "chat-fake", phase: phase,
                                                                  agentID: "agent-fake")))
        XCTAssertNotEqual(row(hover: hover), row(hover: hover, hoverPrompt: "Imaginary task"))
    }

    func testSummaryRowUsesOnlyHistoryAndAxisInputs() {
        func row(history: ChatHistory? = ChatHistory(), live: LiveState = .working,
                 agentsRunning: Bool = true, now: TimeInterval? = 7200, indent: CGFloat = 20,
                 minutes: Int = 60, zone: TimeZone = .gmt) -> AgentsSummaryRow {
            AgentsSummaryRow(history: history, live: live, agentsRunning: agentsRunning,
                             now: now, indent: indent, minutes: minutes, zone: zone)
        }
        let baseline = row()
        XCTAssertEqual(baseline, row())
        XCTAssertNotEqual(baseline, row(history: nil))
        XCTAssertNotEqual(baseline, row(live: .waiting))
        XCTAssertNotEqual(baseline, row(agentsRunning: false))
        XCTAssertNotEqual(baseline, row(now: now + 15))
        XCTAssertNotEqual(baseline, row(now: nil))
        XCTAssertNotEqual(baseline, row(indent: 21))
        XCTAssertNotEqual(baseline, row(minutes: 15))
        XCTAssertNotEqual(baseline, row(zone: TimeZone(secondsFromGMT: 3600) ?? .gmt))
    }

    func testTaskLabelUsesRecognizedActivityAndTopicWithoutExposingPrompt() {
        XCTAssertEqual(HistoryTaskLabel.fromTask("@review Prüfe den Mailversand"), "Prüfung Mailversand")
        XCTAssertEqual(HistoryTaskLabel.fromTask("Plane die Zeitachse"), "Planung Zeitachse")
        XCTAssertEqual(HistoryTaskLabel.fromTask("Prüfe den Kalenderabgleich auf Doppelbuchungen."),
                       "Prüfung Kalenderabgleich")
        XCTAssertNil(HistoryTaskLabel.fromTask("Prüfe den Ordner /home/admin/Kalender"))
        XCTAssertEqual(HistoryTaskLabel.fromTask("Setze die Hover-Anzeige um."), "Umsetzung Hover-Anzeige")
        XCTAssertEqual(HistoryTaskLabel.fromTask("Review Mailversand mit password=super-secret"), "Review Mailversand")
        XCTAssertNil(HistoryTaskLabel.fromTask("Prüfe password=super-secret"))
        XCTAssertNil(HistoryTaskLabel.fromTask("Prüfe den Vertrag mit Maria"))
        XCTAssertNil(HistoryTaskLabel.fromTask("Plane Layout oder Navigation"))
        XCTAssertNil(HistoryTaskLabel.fromTask("@work @team"))
    }

    func testHistoryTrackDetailsAndPhaseHeader() {
        var sol = phase
        sol.modelName = "Sol"
        sol.effort = .medium
        sol.planning = false
        sol.end = sol.start + 180
        XCTAssertEqual(HistoryText.trackDetails(role: "Sol", host: "Air", model: "sol", effort: "medium"),
                       "Air · Sol · Medium")
        XCTAssertEqual(HistoryText.trackLabel(role: "Sol", model: "Sol", effort: "xhigh"), "Sol xH")
        XCTAssertEqual(HistoryText.trackDetails(role: "Sol", host: "Air", model: "sol", effort: "xhigh"), "Air · Sol · xH")
        XCTAssertEqual(HistoryText.phaseHeader(sol, zone: .gmt, trackModel: "sol", trackEffort: "medium"),
                       "Aktiv · 01:06–01:09 · 3 Min.")
        XCTAssertEqual(HistoryText.phaseHeader(sol, zone: .gmt, trackModel: "Astra", trackEffort: "high"),
                       "Sol · medium · Aktiv · 01:06–01:09 · 3 Min.")
    }

    func testTaskUsesTheHoveredWorkerInsteadOfItsNeighborOrMain() {
        let first = lane()
        let second = AgentLane(agentID: "other-worker", lane: first.lane, start: 5000, end: 5300,
                               running: false, model: .sonnet, effort: .medium)
        var chat = AgentChat(id: "chat", kind: .chat(.claude), project: nil, title: "Main", status: .busy,
                            rootPID: 0, rootStartMicroseconds: 0, memberPIDs: [], footprint: 0, cpuPercent: 0)
        chat.subagents = [SubagentInfo(id: first.agentID, type: "Agent", description: "Ändere das Layout")]
        let row = AgentsTimelineRow(history: nil, live: .working, agentsRunning: true, now: now,
                                    indent: 0, promptOnHover: false, workerTasks: AgentsLayout.workerTasks(chat))
        let y = HistoryGeometry.laneTop(first.lane) + HistoryGeometry.laneHeight / 2
        XCTAssertEqual(row.taskLine(for: hit(4500, y: y, lanes: [first, second]), promptLabel: nil),
                       "Anpassung Layout")
        XCTAssertNil(row.taskLine(for: hit(5100, y: y, lanes: [first, second]), promptLabel: nil))
        XCTAssertNil(row.taskLine(for: hit(4200, y: 17), promptLabel: "Planung Zeitachse"))
        XCTAssertNil(row.taskLine(for: hit(4900, y: 17), promptLabel: "Planung Zeitachse"))
        chat.pastAgents = [SubagentInfo(id: first.agentID, type: "Agent", description: "Plane die Navigation")]
        XCTAssertTrue(AgentsLayout.workerTasks(chat).isEmpty)

        // Native Claude-Worker wie im Bildschirmfoto: Beschreibungen ohne bekanntes Verb bleiben sichtbar.
        let opus = AgentLane(agentID: "opus-worker", lane: 1, start: 4300, end: 5000,
                             running: false, model: .opus, effort: .high)
        let sonnet = AgentLane(agentID: "sonnet-worker", lane: 2, start: 4300, end: 5000,
                               running: false, model: .sonnet, effort: .medium)
        let silent = AgentLane(agentID: "silent-worker", lane: 2, start: 5000, end: 5300,
                               running: false, model: .sonnet, effort: .medium)
        let unknown = AgentLane(agentID: "unknown-worker", lane: 1, start: 5000, end: 5300,
                                running: false, model: .opus, effort: .high)
        var native = AgentChat(id: "native", kind: .chat(.claude), project: nil, title: "Main", status: .busy,
                               rootPID: 0, rootStartMicroseconds: 0, memberPIDs: [], footprint: 0, cpuPercent: 0)
        native.subagents = [
            SubagentInfo(id: opus.agentID, type: "zweitblick", description: "zweitblick: Plan M2 gegenlesen",
                         model: ModelInfo(model: "Opus 4.7", effort: "high")),
            SubagentInfo(id: sonnet.agentID, type: "oberflaeche", description: "oberflaeche N2b Korn weg vom Raum",
                         model: ModelInfo(model: "Sonnet 4.6", effort: "medium")),
            SubagentInfo(id: silent.agentID, type: "Agent", description: ""),
            SubagentInfo(id: "foreign-prefix", type: "Agent", description: "zweitblick: Ablauf ansehen"),
            SubagentInfo(id: "punctuation", type: "Agent", description: "…"),
            SubagentInfo(id: "secret", type: "Agent", description: "Lies token=abc123def456"),
            SubagentInfo(id: "path", type: "Agent", description: "Lies /Users/admin/notes"),
            SubagentInfo(id: "mail", type: "Agent", description: "Antwort an maria@example.test"),
            SubagentInfo(id: "private", type: "Agent", description: "kundendaten durchsehen"),
            SubagentInfo(id: "solo:worker", type: "Agent", description: "Korn weg vom Raum"),
            SubagentInfo(id: "codex-run", type: "Codex", description: "Korn weg vom Raum", tool: .codex)
        ]
        native.pastAgents = [SubagentInfo(id: opus.agentID, type: "zweitblick",
                                          description: "zweitblick: Plan M2 gegenlesen", finishedAt: 4900)]
        let tasks = AgentsLayout.workerTasks(native)
        XCTAssertEqual(tasks, [
            opus.agentID: "Planung M2 gegenlesen",
            sonnet.agentID: "oberflaeche N2b Korn weg vom Raum",
            "foreign-prefix": "zweitblick: Ablauf ansehen"
        ])
        let nativeRow = AgentsTimelineRow(history: nil, live: .working, agentsRunning: true, now: now,
                                          indent: 0, promptOnHover: false, workerTasks: tasks)
        let lanes = [opus, unknown, sonnet, silent]
        let opusY = HistoryGeometry.laneTop(opus.lane) + HistoryGeometry.laneHeight / 2
        let sonnetY = HistoryGeometry.laneTop(sonnet.lane) + HistoryGeometry.laneHeight / 2
        XCTAssertEqual(hit(4500, y: opusY, lanes: lanes)?.agentID, opus.agentID)
        XCTAssertEqual(nativeRow.taskLine(for: hit(4500, y: opusY, lanes: lanes), promptLabel: nil),
                       "Planung M2 gegenlesen")
        XCTAssertEqual(hit(4500, y: sonnetY, lanes: lanes)?.agentID, sonnet.agentID)
        XCTAssertEqual(nativeRow.taskLine(for: hit(4500, y: sonnetY, lanes: lanes), promptLabel: nil),
                       "oberflaeche N2b Korn weg vom Raum")
        XCTAssertEqual(hit(5100, y: sonnetY, lanes: lanes)?.agentID, silent.agentID)
        XCTAssertNil(nativeRow.taskLine(for: hit(5100, y: sonnetY, lanes: lanes), promptLabel: nil))
        XCTAssertEqual(hit(5100, y: opusY, lanes: lanes)?.agentID, unknown.agentID)
        XCTAssertNil(nativeRow.taskLine(for: hit(5100, y: opusY, lanes: lanes), promptLabel: nil))
        XCTAssertNil(nativeRow.taskLine(for: hit(4200, y: 17), promptLabel: nil))
        native.pastAgents.append(SubagentInfo(id: sonnet.agentID, type: "oberflaeche",
                                              description: "oberflaeche Raster neu", finishedAt: 4800))
        XCTAssertNil(AgentsLayout.workerTasks(native)[sonnet.agentID])
        XCTAssertEqual(AgentsLayout.workerTasks(native)[opus.agentID], "Planung M2 gegenlesen")
    }

    func testSoloFeedLabelSurvivesArchiveAndOldRecordsUseOnlyKnownRolesAndProject() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let live = root.appendingPathComponent("Solo")
        let archive = root.appendingPathComponent("SoloHistory")
        for directory in [live, archive] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: root) }
        func publish(_ id: String, card: String, project: String = "Headroom UI", label: String? = nil,
                     ended: TimeInterval? = nil) throws {
            var job: [String: Any] = ["id": id, "project": project, "card": card, "role": "sol",
                "model": "gpt-6.2-sol", "effort": "medium", "host": "remote-test", "pid": Int32.max,
                "started": now - 240]
            job["taskLabel"] = label
            job["ended"] = ended
            let directory = ended == nil ? live : archive
            try JSONSerialization.data(withJSONObject: job).write(to: directory.appendingPathComponent(id + ".json"))
        }
        func jobs() -> [String: SoloWorker] {
            Dictionary(uniqueKeysWithValues: SoloActivity.jobs(live: live, history: archive, now: now)
                .map { ($0.id, SoloWorker(job: $0, parentName: nil)) })
        }
        try publish("worker", card: "cycle/@arbeit", label: "Review Mailversand")
        try publish("filename", card: "cycle/@arbeit", label: "Umsetzung parser.py")
        try publish("filename-private", card: "cycle/K2", label: "Umsetzung /tmp/parser.py")
        try publish("filename-credential", card: "cycle/K3", label: "Umsetzung account.pem")
        try publish("legacy", card: "cycle/@reviews")
        try publish("ambiguous", card: "cycle/K1")
        try publish("private", card: "@plan", project: "/private/home/notes")
        try publish("redacted", card: "@plan", label: "Planung sk-fake-secret-example")
        let running = try XCTUnwrap(jobs()["worker"])
        XCTAssertEqual(running.run?.segments.first?.taskLabel, "Review Mailversand")
        let filename = try XCTUnwrap(jobs()["filename"])
        XCTAssertEqual(filename.run?.segments.first?.taskLabel, "Umsetzung parser.py")
        XCTAssertEqual(filename.history(now: now).phases.first?.taskLabel, "Umsetzung parser.py")
        XCTAssertNil(jobs()["filename-private"]?.taskLabel)
        XCTAssertNil(jobs()["filename-credential"]?.taskLabel)
        XCTAssertEqual(jobs()["legacy"]?.taskLabel, "Review Headroom UI")
        XCTAssertNotNil(jobs()["ambiguous"])
        XCTAssertNil(jobs()["ambiguous"]?.taskLabel)
        XCTAssertNil(jobs()["private"]?.taskLabel)
        XCTAssertEqual(jobs()["redacted"]?.taskLabel, "Planung Headroom UI")

        try publish("worker", card: "cycle/@arbeit", label: "Review Mailversand", ended: now - 20)
        try publish("filename", card: "cycle/@arbeit", label: "Umsetzung parser.py", ended: now - 10)
        XCTAssertEqual(jobs()["filename"]?.job.ended, now - 10)
        XCTAssertEqual(jobs()["filename"]?.history(now: now).phases.first?.taskLabel, "Umsetzung parser.py")
        let finished = try XCTUnwrap(jobs()["worker"])
        XCTAssertEqual(finished.job.ended, now - 20)
        XCTAssertEqual(finished.run?.segments.first?.taskLabel, running.run?.segments.first?.taskLabel)
        XCTAssertEqual(finished.history(now: now).phases.first?.taskLabel, running.run?.segments.first?.taskLabel)
    }

    func testShortClaudeSlotKeepsItsOwnPromptReference() {
        var builder = HistoryBuilder()
        func input(_ time: Double, offset: Int64) -> ScanRecord {
            ScanRecord(kind: .user, time: time, origin: true, human: true, offset: offset)
        }
        for record in [input(4000, offset: 9), ScanRecord(kind: .assistant, time: 4050, endTurn: true),
                       input(4070, offset: 88), ScanRecord(kind: .assistant, time: 4072, endTurn: true)] {
            builder.add(record, now: now)
        }
        let phases = builder.history(runs: [], now: now).phases
        XCTAssertEqual(hit(4040, y: 17, phases: phases)?.phase?.promptOffset, 9)
        XCTAssertEqual(hit(4071, y: 17, phases: phases)?.phase?.promptOffset, 88)
    }

    @MainActor
    func testSwiftUIHighlightsTheHoveredSlotWithoutAddingAFooter() throws {
        let first = AgentRun(agentID: "solo:finished", start: 4300, end: 4700,
            running: false, model: nil, effort: nil, tool: .codex,
            segments: [LaneSegment(start: 4300, end: 4700, taskLabel: "Review Mailversand")])
        let second = AgentRun(agentID: "solo:active", start: 5000, end: nil,
            running: true, model: nil, effort: nil, tool: .codex,
            segments: [LaneSegment(start: 5000, taskLabel: "Umsetzung Navigation")])
        var nextMain = phase
        nextMain.start = 4600
        nextMain.end = 4900
        nextMain.promptOffset = 43
        let history = ChatHistory(phases: [phase, nextMain],
                                  agentLanes: HistoryLanes(lanes: HistoryBuilder.workerLanes([first, second], now: now)))
        let lanes = AgentsLayout.visibleLanes(history, now: now, minutes: 60)
        XCTAssertEqual(lanes.count, 1)
        let workerY = HistoryGeometry.laneTop(1) + HistoryGeometry.laneHeight / 2
        let width = Int(HistoryGeometry.labelWidth) + 360 + 6
        func raster(_ hover: HistoryHover?) throws -> Data {
            let renderer = ImageRenderer(content: AgentsTimelineRow(history: history, live: .idle,
                agentsRunning: true, now: now, indent: 0, mainHost: "Air", hover: hover,
                reduceMotionOverride: true)
                .environment(\.colorScheme, .dark).frame(width: CGFloat(width)))
            let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            XCTAssertEqual(image.pixelsHigh, Int(HistoryGeometry.laneTop(1) + HistoryGeometry.laneHeight))
            return try XCTUnwrap(image.representation(using: .png, properties: [:]))
        }
        let neutral = try raster(nil)
        let finishedHit = hit(4500, y: workerY, lanes: lanes.lanes)
        let activeHit = hit(5700, y: workerY, lanes: lanes.lanes)
        XCTAssertEqual(finishedHit?.phase?.taskLabel, "Review Mailversand")
        XCTAssertEqual(activeHit?.phase?.taskLabel, "Umsetzung Navigation")
        let finished = try raster(finishedHit)
        let active = try raster(activeHit)
        XCTAssertNotEqual(finished, neutral)
        XCTAssertNotEqual(active, neutral)
        XCTAssertNotEqual(active, finished)
        XCTAssertEqual(try raster(hit(4800, y: workerY, lanes: lanes.lanes)), neutral)
    }

    @MainActor
    func testHostedTimelineReadsOnlyTheCurrentNativeSlotWithPermission() {
        _ = NSApplication.shared
        var first = phase
        first.rolloutPrompt = RolloutPrompt(sourceID: "run-one", offset: 42)
        var second = phase
        second.start = 4600
        second.end = 4900
        second.rolloutPrompt = RolloutPrompt(sourceID: "run-two", offset: 42)
        let history = ChatHistory(phases: [first, second])
        var requests: [RolloutPrompt] = []
        func row(_ hover: HistoryHover?, read: Bool) -> some View {
            AgentsTimelineRow(history: history, live: .idle, agentsRunning: false, now: now,
                indent: 0, hover: hover, promptOnHover: read, rolloutPreview: { reference in
                    requests.append(reference)
                    return reference.sourceID == "run-one" ? "Review Mailversand" : "Plane die Zeitachse"
                }).frame(width: 480)
        }
        let firstHit = hit(4200, y: 17, phases: history.phases)
        let secondHit = hit(4750, y: 17, phases: history.phases)
        let host = NSHostingView(rootView: row(firstHit, read: false))
        let panel = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 480, height: 60),
            styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        panel.orderFrontRegardless()
        defer { panel.close() }
        func update(_ next: HistoryHover?, read: Bool) {
            host.rootView = row(next, read: read)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        update(firstHit, read: false)
        XCTAssertTrue(requests.isEmpty)
        update(firstHit, read: true)
        update(secondHit, read: true)
        update(nil, read: true)
        XCTAssertEqual(requests, [first.rolloutPrompt, second.rolloutPrompt].compactMap { $0 })
    }

    func testOverlappingMinimumWidthBarsHitTheTopmostSlot() {
        let first = AgentLane(agentID: "first", lane: 1, start: now - 100, end: now - 99,
                             running: false, model: .opus, effort: nil, host: "Pro")
        let second = AgentLane(agentID: "second", lane: 1, start: now - 98, end: now - 97,
                              running: false, model: .opus, effort: nil, host: "Pro")
        let y = HistoryGeometry.laneTop(1) + HistoryGeometry.laneHeight / 2
        XCTAssertEqual(hit(now - 99.5, y: y, lanes: [first, second])?.agentID, "second")
        XCTAssertNil(hit(now - 150, y: y, lanes: [first, second]))
    }

    func testSameModelOnAirAndProKeepsSeparateTracksAtEveryRange() {
        let segment = LaneSegment(start: now - 180, end: now, effort: .medium, model: "Sol")
        let hosts: [String] = ["mac", "mbp"]
        let runs = hosts.map { host in
            AgentRun(agentID: "solo:sol-\(host)", start: segment.start, end: segment.end, running: false,
                     model: nil, effort: .medium, tool: .codex, segments: [segment],
                     modelName: "Sol", workerName: "Sol", host: host)
        }
        let history = ChatHistory(agentLanes: HistoryLanes(lanes: HistoryBuilder.workerLanes(runs, now: now)))
        for minutes in HistoryGeometry.minuteChoices {
            let lanes = AgentsLayout.visibleLanes(history, now: now, minutes: minutes)
            XCTAssertEqual(lanes.count, 2)
            XCTAssertEqual(Set(lanes.lanes.filter(\.isPro).map(\.agentID)), ["solo:sol-mbp"])
            XCTAssertEqual(Set(lanes.lanes.map(\.trackLabel)), ["Sol M"])
        }
    }

    func testHitMainPhase() {
        let result = hit(4200, y: 3)
        XCTAssertEqual(result?.phase, phase)
        XCTAssertNil(result?.agentID)
        XCTAssertEqual(hit(4000, y: 13)?.phase, phase)
        XCTAssertNil(hit(4600, y: 13))
    }

    func testHitAgentLane() {
        let result = hit(4500, y: HistoryGeometry.laneTop(2) + 1, lanes: [lane()])
        XCTAssertEqual(result?.agentID, "agent-fake")
        XCTAssertEqual(result?.phase?.start, 4300)
        XCTAssertEqual(result?.phase?.end, 5000)
        XCTAssertEqual(result?.phase?.model, .sonnet)
        XCTAssertNil(result?.phase?.promptOffset)
        XCTAssertEqual(hit(4500, y: HistoryGeometry.laneTop(2), lanes: [lane()])?.agentID, "agent-fake")
        XCTAssertNil(hit(4500, y: HistoryGeometry.bandBottom, lanes: [lane()]))
    }

    func testHitRunningLaneUntilNow() {
        XCTAssertEqual(hit(now - 1, y: HistoryGeometry.laneTop(2) + HistoryGeometry.laneHeight - 0.01, lanes: [lane(end: nil)])?.agentID, "agent-fake")
        XCTAssertEqual(hit(now, y: HistoryGeometry.laneTop(2) + HistoryGeometry.laneHeight - 0.01, lanes: [lane(end: nil)])?.phase?.end, now)
        XCTAssertNil(hit(now + 1, y: HistoryGeometry.laneTop(2) + HistoryGeometry.laneHeight - 0.01, lanes: [lane(end: nil)]))
    }

    func testHitSixthLaneAtItsYPosition() {
        let lanes = (1...6).map { number in
            AgentLane(agentID: "agent-\(number)", lane: number, start: 4300, end: 5000,
                      running: false, model: .sonnet, effort: .low)
        }
        let top = HistoryGeometry.laneTop(6)
        XCTAssertEqual(hit(4500, y: top, lanes: lanes)?.agentID, "agent-6")
        XCTAssertNil(hit(4500, y: top - 1, lanes: lanes))
        XCTAssertNil(hit(4500, y: top + HistoryGeometry.laneHeight, lanes: lanes))
    }

    func testHitGapIsNil() {
        XCTAssertNil(hit(4700, y: 5))
        XCTAssertNil(hit(5100, y: HistoryGeometry.laneTop(2) + 1, lanes: [lane()]))
        XCTAssertNil(hit(4500, y: HistoryGeometry.laneTop(2) - 0.01, lanes: [lane()]))
    }

    func testHitOpenGapAtNow() {
        var history = ChatHistory()
        history.lastEvent = now - 60
        history.lastModel = .fable
        history.lastEffort = .max
        history.lastPrompt = 99
        let phases = HistoryRules.phases(history, live: .working, agentsRunning: false, now: now)
        XCTAssertEqual(hit(now, y: 8, phases: phases)?.phase?.promptOffset, 99)
        XCTAssertEqual(hit(now - 30, y: 8, phases: phases)?.phase?.state, .working)
    }

    func testHitOutsideBandsIsNil() {
        let lanes = (1...3).map { number in
            AgentLane(agentID: "agent-\(number)", lane: number, start: 4300, end: 5000,
                      running: false, model: .sonnet, effort: .low)
        }
        let gapPositions: [CGFloat] = [-1.0, 0, 1.99, HistoryGeometry.bandBottom, HistoryGeometry.laneTop(1) - 0.01]
            + (1...3).flatMap { [HistoryGeometry.laneTop($0) + HistoryGeometry.laneHeight, HistoryGeometry.laneTop($0 + 1) - 0.01] }
        for y in gapPositions {
            XCTAssertNil(hit(4500, y: Double(y), lanes: lanes), "y=\(y)")
        }
        for number in 1...3 {
            let top = HistoryGeometry.laneTop(number)
            XCTAssertEqual(hit(4500, y: top, lanes: lanes)?.agentID, "agent-\(number)")
            XCTAssertEqual(hit(4500, y: top + HistoryGeometry.laneHeight - 0.01, lanes: lanes)?.agentID, "agent-\(number)")
        }
        for x in [-1.0, 361, Double.nan, Double.infinity] {
            XCTAssertNil(AgentsLayout.historyHit(x: x, y: 5, width: 360,
                                                 phases: [phase], lanes: [], now: now))
        }
        XCTAssertNil(AgentsLayout.historyHit(x: 0, y: 5, width: 0, phases: [phase], lanes: [], now: now))
    }

    func testStationaryPointerKeepsHittingLiveBarAsItsEndChanges() {
        let point = CGPoint(x: 345, y: 19)
        var moving = phase
        moving.start = now - 300
        for tick in [now, now + 3, now + 10] {
            moving.end = tick
            XCTAssertEqual(AgentsLayout.historyHit(x: point.x, y: point.y, width: 360,
                phases: [moving], lanes: [], now: tick)?.phase, moving)
        }
        moving.state = .paused
        XCTAssertNil(AgentsLayout.historyHit(x: point.x, y: point.y, width: 360,
            phases: [moving], lanes: [], now: moving.end))
    }

    func testHoverDoesNotRetainRawPrompt() {
        struct Control { let text = "Plan the imaginary cards" }
        XCTAssertEqual(strings(in: Control()), ["Plan the imaginary cards"])
        let hover = HistoryHover(chatID: "chat-fake", phase: phase, agentID: "agent-fake")
        XCTAssertEqual(Set(strings(in: hover)), ["chat-fake", "agent-fake"])
    }
}
