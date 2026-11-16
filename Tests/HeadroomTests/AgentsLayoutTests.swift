import XCTest
@testable import Headroom

final class AgentsLayoutTests: XCTestCase {
    private func mib(_ value: UInt64) -> UInt64 { value * 1_048_576 }

    private func chat(_ id: String, project: String? = nil, title: String = "", kind: AgentChat.Kind = .chat(.claude),
                      mib value: UInt64 = 100, cpu: Double = 0) -> AgentChat {
        AgentChat(id: id, kind: kind,
                  project: project.map { AgentProject(path: "/Users/test/\($0)", name: $0) },
                  title: title, status: nil, rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1],
                  footprint: mib(value), cpuPercent: cpu)
    }

    private func app(_ value: UInt64) -> AgentApp {
        AgentApp(name: "Claude", memberPIDs: [9], footprint: mib(value), cpuPercent: 0)
    }

    func testSortMemoryAndCompute() {
        let a = chat("A", mib: 300, cpu: 10)
        let b = chat("B", mib: 500, cpu: 5)
        let c = chat("C", mib: 100, cpu: 80)
        XCTAssertEqual(AgentsLayout.sorted([a, b, c], by: .memory).map(\.id), ["B", "A", "C"])
        XCTAssertEqual(AgentsLayout.sorted([a, b, c], by: .compute).map(\.id), ["C", "A", "B"])
    }

    func testTieBreaksByLabelThenId() {
        let b = chat("1", project: "Shooter", title: "b", mib: 200)
        let a = chat("2", project: "Shooter", title: "a", mib: 200)
        let alpha = chat("3", title: "Alpha", mib: 200)
        XCTAssertEqual(AgentsLayout.sorted([b, a, alpha], by: .memory).map(\.id), ["3", "2", "1"])

        let x = chat("y", title: "Same", mib: 200)
        let y = chat("x", title: "Same", mib: 200)
        XCTAssertEqual(AgentsLayout.sorted([x, y], by: .memory).map(\.id), ["x", "y"])
    }

    func testPlanShowsAllChats() {
        let chats = (1...12).map { chat("c\($0)", mib: UInt64(10 * $0), cpu: Double($0)) }
        let plan = AgentsLayout.plan(chats, by: .memory, frozen: nil)
        XCTAssertEqual(plan.rows.count, 12)
        XCTAssertEqual(plan.rows.map(\.id), (1...12).reversed().map { "c\($0)" })
    }

    func testLabelAndToolSuffix() {
        let claude = AgentsLayout.label(chat("a", project: "Shooter", title: "Physics tuning"))
        XCTAssertEqual(claude.main, "Shooter · Physics tuning")
        XCTAssertEqual(claude.tool, "Claude")

        let codex = AgentsLayout.label(chat("b", project: "Shooter", title: "Shooter", kind: .chat(.codex)))
        XCTAssertEqual(codex.main, "Shooter")
        XCTAssertEqual(codex.tool, "Codex")

        let agy = AgentsLayout.label(chat("c", title: "Antigravity", kind: .chat(.agy)))
        XCTAssertEqual(agy.main, "Antigravity")
        XCTAssertEqual(agy.tool, "agy")

        let left = AgentsLayout.label(chat("d", project: "Shooter", title: "left running: node", kind: .leftRunning))
        XCTAssertEqual(left.main, "Shooter · left running: node")
        XCTAssertNil(left.tool)
    }

    func testNeededRows() {
        XCTAssertEqual(AgentsLayout.needed(for: nil), AgentsReserve(rows: 1, appsLine: false))
        XCTAssertEqual(AgentsLayout.needed(for: AgentReport(chats: [], apps: [])),
                       AgentsReserve(rows: 1, appsLine: false))

        let three = (1...3).map { chat("c\($0)") }
        XCTAssertEqual(AgentsLayout.needed(for: AgentReport(chats: three, apps: [app(300)])),
                       AgentsReserve(rows: 3, appsLine: true))

        let twelve = (1...12).map { chat("c\($0)") }
        XCTAssertEqual(AgentsLayout.needed(for: AgentReport(chats: twelve, apps: [])).rows, 12)

        let thirty = (1...30).map { chat("c\($0)") }
        XCTAssertEqual(AgentsLayout.needed(for: AgentReport(chats: thirty, apps: [])).rows, 30)
    }

    func testReserveOnlyGrowsOverThirtySeconds() {
        let counts = [3, 5, 2, 12, 0, 4, 9, 1, 8, 3]
        var reserve = AgentsReserve()
        var rows: [Int] = []
        var apps: [Bool] = []
        for (index, count) in counts.enumerated() {
            let chats = (0..<count).map { chat("c\($0)") }
            // Apps abwechselnd an (gerader Takt) und aus.
            let report = AgentReport(chats: chats, apps: index % 2 == 0 ? [app(300)] : [])
            reserve = reserve.grown(to: AgentsLayout.needed(for: report))
            rows.append(reserve.rows)
            apps.append(reserve.appsLine)
        }
        XCTAssertEqual(rows, [3, 5, 5, 12, 12, 12, 12, 12, 12, 12])
        XCTAssertEqual(apps, Array(repeating: true, count: 10))
        XCTAssertEqual(rows, rows.sorted())
    }

    func testDetailLine() {
        func claude(_ activity: AgentActivity?, role: AgentRole? = .main, agents: [String] = []) -> AgentChat {
            var c = chat("a")
            c.role = role
            c.activity = activity
            c.agents = agents
            return c
        }
        XCTAssertEqual(AgentsLayout.detail(claude(.testing, agents: ["umsetzer", "zweitblick"])),
                       "Main chat · Testing · 2 agents: umsetzer, zweitblick")
        XCTAssertEqual(AgentsLayout.detail(claude(.working, agents: ["a", "b", "c", "d"])),
                       "Main chat · Working · 4 agents: a, b +2")
        XCTAssertEqual(AgentsLayout.detail(claude(.building, agents: ["umsetzer"])),
                       "Main chat · Building · 1 agent: umsetzer")
        XCTAssertEqual(AgentsLayout.detail(claude(nil)), "Main chat · —")

        var codex = chat("b", kind: .chat(.codex))
        codex.activity = .testing
        XCTAssertEqual(AgentsLayout.detail(codex), "Testing")
        codex.activity = nil
        XCTAssertEqual(AgentsLayout.detail(codex), "—")

        XCTAssertEqual(AgentsLayout.detail(claude(nil, role: nil)), "—")
        XCTAssertEqual(AgentsLayout.detail(claude(.building, role: nil)), "Building")

        var left = chat("d", kind: .leftRunning)
        left.activity = .testing
        XCTAssertEqual(AgentsLayout.detail(left), "Left running · no chat attached")
    }

    func testListHeight() {
        XCTAssertEqual(AgentsLayout.rowHeight, 40)
        let unlimited = Double.greatestFiniteMagnitude
        XCTAssertEqual(AgentsLayout.listHeight(slots: 12, ceiling: unlimited), 480)
        XCTAssertEqual(AgentsLayout.listHeight(slots: 12, ceiling: 200), 200)
        XCTAssertEqual(AgentsLayout.listHeight(slots: 2, ceiling: 200), 80)
        XCTAssertEqual(AgentsLayout.listHeight(slots: 12, ceiling: 50), 120)
        XCTAssertEqual(AgentsLayout.listHeight(slots: 1, ceiling: unlimited), 40)
        XCTAssertEqual(AgentsLayout.listHeight(slots: 0, ceiling: unlimited), 40)
    }

    func testActivityTexts() {
        let expected: [AgentActivity: String] = [
            .waitingForUser: "Waiting for you", .asking: "Asks you", .delegating: "Delegating",
            .testing: "Testing", .building: "Building", .git: "Git", .running: "Running command",
            .editing: "Editing", .reading: "Reading", .researching: "Researching", .planning: "Planning",
            .working: "Working", .idle: "Idle"
        ]
        XCTAssertEqual(expected.count, 13)
        XCTAssertEqual(Set(AgentActivity.allCases), Set(expected.keys))
        for (activity, text) in expected {
            XCTAssertEqual(activity.text, text)
        }
        XCTAssertEqual(AgentRole.main.text, "Main chat")
    }

    func testSlots() {
        XCTAssertEqual(AgentsLayout.slots(reserve: AgentsReserve(rows: 5, appsLine: false), used: 3), 5)
        XCTAssertEqual(AgentsLayout.slots(reserve: AgentsReserve(rows: 3, appsLine: false), used: 7), 7)
        XCTAssertEqual(AgentsLayout.slots(reserve: AgentsReserve(rows: 0, appsLine: false), used: 0), 1)
        XCTAssertEqual(AgentsLayout.slots(reserve: AgentsReserve(rows: 1, appsLine: false), used: 0), 1)
    }

    func testFrozenOrderHoldsWhilePointerInside() {
        let first = ["A", "B", "C", "D"].enumerated().map { chat($1, mib: UInt64(400 - $0 * 100)) }
        let frozen = AgentsLayout.ordered(first, by: .memory, frozen: nil).map(\.id)
        XCTAssertEqual(frozen, ["A", "B", "C", "D"])

        // Die Werte kehren sich um: sortiert wäre D, C, B, A.
        var later = ["A", "B", "C", "D"].enumerated().map { chat($1, mib: UInt64(100 + $0 * 100)) }
        XCTAssertEqual(AgentsLayout.sorted(later, by: .memory).map(\.id), ["D", "C", "B", "A"])
        for _ in 2...4 {
            XCTAssertEqual(AgentsLayout.ordered(later, by: .memory, frozen: frozen).map(\.id), ["A", "B", "C", "D"])
        }

        later.append(chat("E", mib: 1000))
        XCTAssertEqual(AgentsLayout.ordered(later, by: .memory, frozen: frozen).map(\.id), ["A", "B", "C", "D", "E"])

        later.removeAll { $0.id == "B" }
        XCTAssertEqual(AgentsLayout.ordered(later, by: .memory, frozen: frozen).map(\.id), ["A", "C", "D", "E"])
    }

    func testMemoryHeader() {
        let gib: Double = 1_073_741_824
        XCTAssertEqual(AgentsLayout.memoryHeader(used: UInt64(11.2 * gib), total: UInt64(16 * gib)), "11.2 / 16 GB")
        XCTAssertEqual(AgentsLayout.memoryHeader(used: mib(512), total: UInt64(8 * gib)), "0.5 / 8 GB")
    }
}
