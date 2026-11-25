import XCTest
import ProcessCore
import HeadroomQueryCore
@testable import Headroom

final class RunViewRulesTests: XCTestCase {
    private let zone = TimeZone(secondsFromGMT: 0)!
    private let now: TimeInterval = 44_160 // 12:16

    private func agent(_ tool: AgentTool = .codex, model: String? = "Sol") -> SubagentInfo {
        SubagentInfo(id: "run", type: tool.rawValue, description: "run",
                     model: model.map { ModelInfo(model: $0, effort: "medium") }, tool: tool)
    }
    private func lane(_ tool: AgentTool = .codex, start: TimeInterval = 43_320,
                      end: TimeInterval? = nil, segments: [LaneSegment] = []) -> AgentLane {
        AgentLane(agentID: "run", lane: 1, start: start, end: end, running: end == nil,
                  model: nil, effort: .medium, tool: tool, segments: segments)
    }
    private func chat(_ id: String = "main", tool: AgentTool = .claude, status: AgentStatus? = .idle) -> AgentChat {
        AgentChat(id: id, kind: .chat(tool), project: nil, title: "Synthetic", status: status,
                  rootPID: 10, rootStartMicroseconds: 1_800_000_000_000_000,
                  memberPIDs: [10], footprint: 100, cpuPercent: 0)
    }
    private func rows(_ chat: AgentChat) -> [AgentRow] {
        AgentsLayout.rows([chat], groups: [:], expanded: [chat.id], frozen: nil)
    }
    func testRunSubagentNames() throws {
        for tool in [AgentTool.codex, .agy] {
            let process = ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: 10, startedAtMicroseconds: 1_800_000_000_000_000),
                ppid: 99, uid: getuid(), name: tool.rawValue, path: "/usr/local/bin/\(tool.rawValue)",
                cwd: "/Users/test/Projects/Shooter", footprint: 10, cpuPercent: 0)
            let report = AgentClassifier.classify([process], sessions: [:], projectSlugs: [], resolver: AgentFixtures.resolver())
            let classified = try XCTUnwrap(report.chats.first?.subagents.first)
            XCTAssertEqual(classified.type, tool.rawValue)
            XCTAssertEqual(classified.description, "run")
            var ledger = RunLedger()
            ledger.observe([ObservedRun(key: "run", tool: tool, ownerID: "claude:parent", start: now-100, pid: 10)], at: now)
            let live = try XCTUnwrap(ledger.agents(owner: "claude:parent").running.first)
            XCTAssertEqual(live.type, tool.rawValue)
            XCTAssertEqual(live.description, "run")
            ledger.observe([], at: now+10)
            XCTAssertEqual(ledger.agents(owner: "claude:parent").past.first?.description, "run")
        }
    }

    func testRunTitle() {
        func check(_ agent: SubagentInfo, name: String, rest: String) {
            let title = AgentsLayout.agentTitle(agent)
            XCTAssertEqual(title.name, name)
            XCTAssertEqual(title.rest, rest)
        }
        check(agent(), name: "Codex", rest: "Sol medium")
        check(agent(model: nil), name: "Codex", rest: "")
        var modelOnly = agent()
        modelOnly.model = ModelInfo(model: "Sol", effort: nil)
        check(modelOnly, name: "Codex", rest: "Sol")
        var effortOnly = agent()
        effortOnly.model = ModelInfo(model: nil, effort: "medium")
        check(effortOnly, name: "Codex", rest: "")
        check(agent(.agy), name: "agy", rest: "")
        check(SubagentInfo(id: "claude", type: "Explore", description: "find tests"),
              name: "Explore", rest: "find tests")
    }

    func testRunDetailWorkingAndStale() {
        var l = lane(segments: [LaneSegment(start: 43_320, end: nil)])
        XCTAssertEqual(AgentsLayout.agentDetail(agent(), lane: l, zone: zone, now: now),
                       "seit 12:02 (14 Min.) · Aktiv")
        l.segments[0].state = .stale
        XCTAssertEqual(AgentsLayout.agentDetail(agent(), lane: l, zone: zone, now: now),
                       "seit 12:02 (14 Min.) · Keine Aktivität")
        XCTAssertEqual(AgentsLayout.agentDetail(agent(model: nil), lane: lane(), zone: zone, now: now),
                       "seit 12:02 (14 Min.) · Aktiv")
    }

    func testAgentDotTones() {
        for l in [nil, lane()] {
            XCTAssertEqual(AgentsLayout.agentDot(agent(.claude, model: "Opus"), lane: l), .model(.opus))
            XCTAssertEqual(AgentsLayout.agentDot(agent(.claude, model: nil), lane: l), .model(.other))
            for model in [nil, "Sol"] {
                XCTAssertEqual(AgentsLayout.agentDot(agent(model: model), lane: l), .tool(.codex))
                XCTAssertEqual(AgentsLayout.agentDot(agent(.agy, model: model), lane: l), .tool(.agy))
            }
        }
    }

    func testCompactTrackLabelsAndFullDetails() {
        XCTAssertEqual(HistoryText.trackLabel(role: "Main", model: "Astra", effort: "high"), "Main Astra H")
        var sol = lane(segments: [LaneSegment(start: now - 1, end: now)])
        sol.modelName = "Sol"
        sol.host = "mac"
        XCTAssertEqual(sol.trackLabel, "Sol M")
        XCTAssertTrue(sol.trackDetails.contains("Air"))
        let neon = AgentLane(agentID: "solo:neon", lane: 2, start: now - 1, end: now, running: false,
            model: nil, effort: .high, tool: .agy, modelName: "Gemini 3 Pro", workerName: "Neon", host: "mbp")
        XCTAssertEqual(neon.trackLabel, "Neon H")
        XCTAssertEqual(HistoryText.trackLabel(role: "AGY", model: "gemini-4-hydrogen-medium",
                                              effort: "medium", worker: true), "Hydrogen M")
        XCTAssertEqual(HistoryText.trackLabel(role: "Agent", model: "Gemini 4 Neon",
                                              effort: "medium"), "Neon M")
        XCTAssertEqual(neon.trackDetails, "Pro · Neon · Gemini 3 Pro · High")
    }

    func testShortProRunCanBeHoveredOverItsVisibleBar() {
        let width: CGFloat = 240
        let segment = LaneSegment(start: now - 2, end: now - 1, state: .waiting, effort: .high, model: "Astra")
        var worker = lane(start: segment.start, end: segment.end, segments: [segment])
        let range = HistoryGeometry.barRange(left: 239.8, right: 239.9, width: width, pro: true)
        XCTAssertEqual(range, 236...240)
        func hit() -> HistoryHover? {
            AgentsLayout.historyHit(x: 237, y: HistoryGeometry.laneTop(worker.lane), width: width,
                                    phases: [], lanes: [worker], now: now)
        }
        worker.host = "mac"
        XCTAssertNil(hit())
        worker.host = "mbp"
        XCTAssertEqual(hit()?.agentID, worker.agentID)
        XCTAssertEqual(hit()?.phase?.state, .waiting)
        XCTAssertEqual(hit()?.phase?.end, segment.end)
    }

    func testStandaloneRowsGetTimeline() {
        var c = chat("codex-run:/Users/test/Projects/Shooter", tool: .codex)
        c.subagents = [agent()]; c.runningAgents = 1; c.history = ChatHistory()
        XCTAssertTrue(AgentsLayout.isStandaloneRun(c))
        XCTAssertTrue(AgentsLayout.canExpand(c))
        XCTAssertEqual(rows(c), [.chat(c), .timeline(chatID: c.id), .summary(chatID: c.id), .agent(chatID: c.id, c.subagents[0])])
        XCTAssertEqual(AgentsLayout.rows([c], groups: [:], expanded: [], frozen: nil), [.chat(c)])
        c.history = nil
        XCTAssertEqual(rows(c), [.chat(c), .agent(chatID: c.id, c.subagents[0])])
        var child = chat("codex-run:@parent", tool: .codex); child.parentID = "parent"
        for var other in [child, chat("codex:/Users/test/Projects/Shooter", tool: .codex), chat("agy-run:/Users/test/Projects/Shooter", tool: .agy)] {
            other.history = ChatHistory()
            XCTAssertFalse(AgentsLayout.isStandaloneRun(other))
            XCTAssertEqual(rows(other), [.chat(other)])
        }
    }

    func testSingleCodexProcessCanExpand() {
        var c = chat("codex:10:1800000000000000", tool: .codex)
        XCTAssertTrue(AgentsLayout.isStandaloneRun(c))
        XCTAssertTrue(AgentsLayout.canExpand(c))
        XCTAssertEqual(rows(c), [.chat(c)])
        c.history = ChatHistory()
        XCTAssertEqual(rows(c), [.chat(c), .timeline(chatID: c.id), .summary(chatID: c.id)])
        for other in [chat("agy:10:1800000000000000", tool: .agy), chat("codex:/Users/test/Projects/Shooter", tool: .codex)] {
            XCTAssertFalse(AgentsLayout.canExpand(other))
        }
    }

    func testRowsOnlyRunningAgents() {
        var c = chat()
        c.role = .main
        c.subagents = [
            SubagentInfo(id: "live-1", type: "zweitblick", description: "Review"),
            SubagentInfo(id: "live-2", type: "umsetzer", description: "Implement"),
        ]
        c.pastAgents = (1...3).map {
            SubagentInfo(id: "past-\($0)", type: "leser", description: "Read")
        }
        XCTAssertEqual(rows(c), [.chat(c), .timeline(chatID: c.id), .summary(chatID: c.id),
                                 .agent(chatID: c.id, c.subagents[0]), .agent(chatID: c.id, c.subagents[1])])
    }

    func testRowsSkipCodexWithoutModel() {
        var c = chat()
        c.runCount = 1
        c.subagents = [agent(model: nil)]
        XCTAssertEqual(rows(c), [.chat(c)])
        XCTAssertFalse(AgentsLayout.canExpand(c))
        c.subagents[0].model = ModelInfo(model: nil, effort: "medium")
        XCTAssertEqual(rows(c), [.chat(c)])
        XCTAssertFalse(AgentsLayout.canExpand(c))
        c.subagents = [agent()]
        XCTAssertEqual(rows(c), [.chat(c), .agent(chatID: c.id, c.subagents[0])])
        XCTAssertTrue(AgentsLayout.canExpand(c))
        c.subagents = [agent(.agy, model: nil)]
        XCTAssertEqual(rows(c), [.chat(c), .agent(chatID: c.id, c.subagents[0])])
        XCTAssertTrue(AgentsLayout.canExpand(c))
    }

    func testCanExpandOnlyPast() {
        var c = chat()
        c.pastAgents = [agent()]
        XCTAssertFalse(AgentsLayout.canExpand(c))
        XCTAssertEqual(rows(c), [.chat(c)])
    }

    func testRunHitOnlyOnSegments() {
        let l = lane(start: 43_200, end: 45_000, segments: [LaneSegment(start: 43_200, end: 43_800), LaneSegment(start: 44_400, end: 45_000)])
        func hit(_ time: TimeInterval, _ lane: AgentLane) -> HistoryHover? {
            AgentsLayout.historyHit(x: time - 41_400, y: HistoryGeometry.laneTop(lane.lane) + HistoryGeometry.laneHeight / 2,
                                    width: 3600, phases: [], lanes: [lane], now: 45_000)
        }
        XCTAssertEqual(hit(43_500, l)?.agentID, "run")
        XCTAssertEqual(hit(43_500, l)?.phase?.start, l.start)
        XCTAssertEqual(hit(43_500, l)?.phase?.end, 43_800)
        XCTAssertNil(hit(44_100, l))
        XCTAssertNotNil(hit(43_200, l))
        XCTAssertNil(hit(43_800, l))
        XCTAssertNotNil(hit(44_400, l))
        XCTAssertNotNil(hit(45_000, l))
        XCTAssertNotNil(hit(44_100, lane(.claude, start: 43_200, end: 45_000)))
        XCTAssertNil(hit(44_100, lane(start: 43_200, end: 45_000)))
    }

    func testLaneBlocks() {
        XCTAssertEqual(AgentsLayout.laneBlocks(lane(.codex), now: now), [])
        XCTAssertEqual(AgentsLayout.laneBlocks(lane(.agy), now: now), [])
        XCTAssertEqual(AgentsLayout.laneBlocks(lane(.claude, end: now - 60), now: now),
                       [LaneSegment(start: 43_320, end: now - 60, state: .working, effort: .medium)])
        XCTAssertEqual(AgentsLayout.laneBlocks(lane(.claude), now: now),
                       [LaneSegment(start: 43_320, end: now, state: .working, effort: .medium)])
        let segments = [LaneSegment(start: 43_320, end: 43_800, effort: .high, model: "Sol"),
                        LaneSegment(start: 44_000, end: nil, state: .stale, effort: .low)]
        for tool in [AgentTool.codex, .agy, .claude] {
            XCTAssertEqual(AgentsLayout.laneBlocks(lane(tool, segments: segments), now: now), segments)
        }
    }

    func testHistoryHitCodexLaneWithoutSegments() {
        func hit(_ tool: AgentTool) -> HistoryHover? {
            let track = lane(tool, start: 43_200, end: 45_000)
            return AgentsLayout.historyHit(x: 2700, y: HistoryGeometry.laneTop(track.lane) + HistoryGeometry.laneHeight / 2,
                                           width: 3600, phases: [], lanes: [track], now: 45_000)
        }
        XCTAssertNil(hit(.codex))
        XCTAssertEqual(hit(.claude)?.agentID, "run")
        XCTAssertEqual(hit(.claude)?.phase?.start, 43_200)
        XCTAssertEqual(hit(.claude)?.phase?.end, 45_000)
    }

    func testAgentLaneHeader() {
        XCTAssertEqual(HistoryText.agentLaneHeader(name: "zweitblick", model: "Opus", effort: "medium", seconds: 120),
                       "zweitblick · Opus · medium · 2 Min.")
        XCTAssertEqual(HistoryText.agentLaneHeader(name: "zweitblick", model: nil, effort: nil, seconds: 120),
                       "zweitblick · 2 Min.")
    }

    func testRunHover() {
        XCTAssertEqual(HistoryText.runHover(lane(), agent: agent(), now: now, zone: zone),
                       ["Codex · Sol · medium · 14 Min.", ""])
        XCTAssertEqual(HistoryText.runHover(lane(.agy, start: 43_620, end: now), agent: nil, now: now, zone: zone),
                       ["agy · medium · 9 Min.", ""])
        let stale = lane(segments: [LaneSegment(start: 43_320, end: nil, state: .stale)])
        XCTAssertEqual(HistoryText.runHover(stale, agent: nil, now: now, zone: zone)[0],
                       "Codex · medium · 14 Min.")
        let custom = SubagentInfo(id: "run", type: "codex", description: "Synthetic task", tool: .codex)
        XCTAssertEqual(HistoryText.runHover(lane(), agent: custom, now: now, zone: zone)[1], "Synthetic task")
    }

    func testRunSummaryLines() {
        XCTAssertEqual(HistoryText.runSummaryLines([RunTotal(name: "Sol", seconds: 840), RunTotal(name: "Astra", seconds: 180)]),
                       ["Sol 14 Min. · Astra 3 Min.", "Sol 14 · Astra 3 Min.", "Sol 14 · Astra 3 Min."])
        XCTAssertEqual(HistoryText.runSummaryLines([RunTotal(name: "Codex", seconds: 840)]), Array(repeating: "Codex 14 Min.", count: 3))
        XCTAssertEqual(HistoryText.runSummaryLines([]), Array(repeating: "Keine Aktivität in der letzten Stunde", count: 3))
        let totals = [RunTotal(name: "First", seconds: 30), RunTotal(name: "Second", seconds: 4500), RunTotal(name: "Third", seconds: 120)]
        XCTAssertEqual(HistoryText.runSummaryLines(totals)[1], "First <1 · Second 75 · Third 2 Min.")
        XCTAssertEqual(HistoryText.runSummaryLines(totals)[2], "Second 75 · Third 2 Min.")
        XCTAssertEqual(HistoryText.runSummaryLines([RunTotal(name: "A", seconds: 60), RunTotal(name: "B", seconds: 60), RunTotal(name: "C", seconds: 60)])[2], "A 1 · B 1 Min.")
    }
}
