import XCTest
import ProcessCore
@testable import Headroom

final class RunModelTests: XCTestCase {
    func testGptNames() {
        for (raw, name) in [("gpt-6.1-sol", "Sol"), ("gpt-6-astra", "Astra"), ("gpt-10.12-sol", "Sol")] {
            XCTAssertEqual(ModelName.display(raw), name)
        }
    }

    func testGptRejected() {
        for raw in ["gpt-5", "gpt-6.1", "gpt-6.123-sol", "gpt-6.1-SOL", "gpt-6.1-s", "gpt-6.1-abcdefghijklm", "gpt-x-sol", "gpt-6.1-sol-extra"] {
            XCTAssertNil(ModelName.display(raw))
        }
    }

    func testGeminiNames() {
        XCTAssertEqual(ModelName.display("gemini-4-hydrogen-high"), "Hydrogen")
        XCTAssertEqual(ModelName.display("gemini-4-hydrogen"), "Hydrogen")
        XCTAssertNil(ModelName.display("gemini-4-hydrogen-ultra"))
        XCTAssertNil(ModelName.display("gemini-hydrogen"))
    }

    func testTrailingEffort() {
        XCTAssertEqual(ModelName.trailingEffort("gemini-4-hydrogen-xhigh"), "xhigh")
        for raw in ["gemini-4-hydrogen", "gpt-6.1-sol", "gemini-x-hydrogen-high", "gemini-4-hydrogen-ultra", nil] {
            XCTAssertNil(ModelName.trailingEffort(raw))
        }
    }

    func testSubagentToolDefault() throws {
        XCTAssertEqual(SubagentInfo(id: "agent", type: "worker", description: "").tool, .claude)
        let process = ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: 10, startedAtMicroseconds: 1_800_000_000_000_000),
                                      ppid: 99, uid: getuid(), name: "codex", path: "/usr/local/bin/codex",
                                      cwd: "/Users/test/Projects/Cards", footprint: 1024, cpuPercent: 1)
        let report = AgentClassifier.classify([process], sessions: [:], projectSlugs: [], resolver: AgentFixtures.resolver())
        XCTAssertEqual(try XCTUnwrap(report.chats.first?.subagents.first).tool, .codex)
    }

    func testLaneCarriesToolAndSegments() throws {
        let now: TimeInterval = 20_000
        let pieces = [LaneSegment(start: now - 3000, end: now - 2000),
                      LaneSegment(start: now - 1000, end: nil, state: .waiting, effort: .high, model: "Sol")]
        func history(_ segments: [LaneSegment]) -> ChatHistory {
            HistoryBuilder().history(runs: [AgentRun(agentID: "run", start: now - 10_000, end: nil,
                                                     running: true, model: nil, effort: nil, tool: .codex,
                                                     segments: segments)], now: now)
        }
        let lane = try XCTUnwrap(history(pieces).lanes.first)
        XCTAssertEqual(lane.tool, .codex)
        XCTAssertEqual(history(pieces).lanes.flatMap(\.segments), pieces)
        XCTAssertEqual(history(pieces).lanes.map(\.lane), [1, 2])
        let clipped = history([LaneSegment(start: now - 10_000, end: now - 7200),
                               LaneSegment(start: now - 7200, end: now - 1800),
                               LaneSegment(start: now - 100, end: now + 100)])
        XCTAssertEqual(clipped.lanes.first?.segments, [LaneSegment(start: now - 3600, end: now - 1800),
                                                       LaneSegment(start: now - 100, end: now)])
        XCTAssertEqual(history([]).runTotals, [])
    }

    func testLaneTone() {
        func lane(_ tool: AgentTool = .claude, _ model: ModelAlias? = nil) -> AgentLane {
            AgentLane(agentID: "run", lane: 1, start: 0, end: nil, running: true, model: model, effort: nil, tool: tool)
        }
        XCTAssertEqual(lane(.claude, .opus).tone, .model(.opus))
        XCTAssertEqual(lane().tone, .model(.other))
        XCTAssertEqual(lane(.codex).tone, .tool(.codex))
        XCTAssertEqual(lane(.agy).tone, .tool(.agy))
    }
}
