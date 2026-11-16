import XCTest
@testable import Headroom

final class AgentsLayoutTests: XCTestCase {
    private func mib(_ value: UInt64) -> UInt64 { value * 1_048_576 }

    private func chat(_ id: String, project: String? = nil, title: String = "", kind: AgentChat.Kind = .chat(.claude),
                      mib value: UInt64 = 100, cpu: Double = 0, status: AgentStatus? = nil) -> AgentChat {
        AgentChat(id: id, kind: kind,
                  project: project.map { AgentProject(path: "/Users/test/\($0)", name: $0) },
                  title: title, status: status, rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1],
                  footprint: mib(value), cpuPercent: cpu)
    }

    private func agents(_ count: Int) -> [SubagentInfo] {
        (0..<count).map { SubagentInfo(id: String(format: "a%02d", $0), type: "umsetzer", description: "synthetic") }
    }

    /// Chat mit `count` laufenden Subagenten (laufend gezählt und mit Zeilen).
    private func parent(_ id: String, mib value: UInt64 = 100, agents count: Int) -> AgentChat {
        var c = chat(id, mib: value)
        c.runningAgents = count
        c.subagents = agents(count)
        return c
    }

    private func rowIDs(_ chats: [AgentChat], groups: [String: AgentGroup] = [:], expanded: Set<String> = [],
                        frozen: [String]? = nil) -> [String] {
        AgentsLayout.rows(chats, groups: groups, expanded: expanded, frozen: frozen).map(\.id)
    }

    private func app(_ value: UInt64) -> AgentApp {
        AgentApp(name: "Claude", memberPIDs: [9], footprint: mib(value), cpuPercent: 0)
    }

    func testTieBreaksByLabelThenId() {
        let b = chat("1", project: "Shooter", title: "b", mib: 200)
        let a = chat("2", project: "Shooter", title: "a", mib: 200)
        let alpha = chat("3", title: "Alpha", mib: 200)
        XCTAssertEqual(rowIDs([b, a, alpha]), ["3", "2", "1"])

        let x = chat("y", title: "Same", mib: 200)
        let y = chat("x", title: "Same", mib: 200)
        XCTAssertEqual(rowIDs([x, y]), ["x", "y"])
    }

    func testPlanShowsAllChats() {
        let chats = (1...12).map { chat("c\($0)", mib: UInt64(10 * $0), cpu: Double($0)) }
        let rows = rowIDs(chats)
        XCTAssertEqual(rows.count, 12)
        XCTAssertEqual(rows, (1...12).reversed().map { "c\($0)" })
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
        let frozen = rowIDs(first)
        XCTAssertEqual(frozen, ["A", "B", "C", "D"])

        // Die Werte kehren sich um: sortiert wäre D, C, B, A.
        var later = ["A", "B", "C", "D"].enumerated().map { chat($1, mib: UInt64(100 + $0 * 100)) }
        XCTAssertEqual(rowIDs(later), ["D", "C", "B", "A"])
        for _ in 2...4 {
            XCTAssertEqual(rowIDs(later, frozen: frozen), ["A", "B", "C", "D"])
        }

        later.append(chat("E", mib: 1000))
        XCTAssertEqual(rowIDs(later, frozen: frozen), ["A", "B", "C", "D", "E"])

        later.removeAll { $0.id == "B" }
        XCTAssertEqual(rowIDs(later, frozen: frozen), ["A", "C", "D", "E"])
    }

    func testMemoryHeader() {
        let gib: Double = 1_073_741_824
        XCTAssertEqual(AgentsLayout.memoryHeader(used: UInt64(11.2 * gib), total: UInt64(16 * gib)), "11.2 / 16 GB")
        XCTAssertEqual(AgentsLayout.memoryHeader(used: mib(512), total: UInt64(8 * gib)), "0.5 / 8 GB")
    }

    // MARK: M-A1e K1c – Gruppen, Zeilen, Aufklappen

    func testGroupOrder() {
        let working = chat("w", mib: 100, status: .busy)
        var waiting = chat("p", mib: 200, status: .idle)
        waiting.activity = .waitingForUser
        let idle = chat("i", mib: 300, status: .idle)
        let left = chat("l", kind: .leftRunning, mib: 900)
        let bigWorking = chat("w2", mib: 50, status: .busy)
        let bigIdle = chat("i2", mib: 150, status: .idle)
        let all = [left, idle, bigIdle, waiting, bigWorking, working]
        let groups = Dictionary(uniqueKeysWithValues: all.map { ($0.id, AgentsLayout.signal($0)) })
        XCTAssertEqual(groups["w"], .working)
        XCTAssertEqual(groups["p"], .waiting)
        XCTAssertEqual(groups["i"], .idle)
        XCTAssertEqual(groups["l"], .leftRunning)
        XCTAssertEqual(rowIDs(all, groups: groups), ["w", "w2", "p", "i", "i2", "l"])
        XCTAssertTrue(AgentGroup.working < .waiting && AgentGroup.waiting < .idle && AgentGroup.idle < .leftRunning)
    }

    func testHysteresis() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let busy = chat("A", status: .busy)
        let idle = chat("A", status: .idle)
        var memory = AgentGroupMemory()
        XCTAssertEqual(memory.groups(for: [busy], now: t0)["A"], .working)
        XCTAssertEqual(memory.groups(for: [idle], now: t0.addingTimeInterval(9.9))["A"], .working)
        XCTAssertEqual(memory.groups(for: [idle], now: t0.addingTimeInterval(AgentGroupMemory.holdSeconds))["A"], .idle)
        XCTAssertEqual(memory.groups(for: [busy], now: t0.addingTimeInterval(11))["A"], .working)
    }

    func testToolsWithoutStatus() {
        var codex = chat("x", kind: .chat(.codex))
        XCTAssertEqual(AgentsLayout.signal(codex), .idle)
        codex.activity = .testing
        XCTAssertEqual(AgentsLayout.signal(codex), .working)

        var claude = chat("c", status: .idle)
        XCTAssertEqual(AgentsLayout.signal(claude), .idle)
        claude.runningAgents = 2
        XCTAssertEqual(AgentsLayout.signal(claude), .working)
    }

    func testDetailModelActivityAgents() {
        var c = chat("a")
        c.role = .main
        c.model = ModelInfo(model: "Opus 5.5", effort: "high")
        c.activity = .testing
        c.runningAgents = 3
        XCTAssertEqual(AgentsLayout.detail(c, cores: 10), "Opus 5.5 · high · Testing · 3 agents working")
        c.runningAgents = 1
        XCTAssertEqual(AgentsLayout.detail(c, cores: 10), "Opus 5.5 · high · Testing · 1 agent working")
        c.model = nil
        c.runningAgents = 0
        XCTAssertEqual(AgentsLayout.detail(c, cores: 10), "Testing")

        var codex = chat("b", kind: .chat(.codex))
        XCTAssertEqual(AgentsLayout.detail(codex, cores: 10), "—")
        codex.activity = nil
        XCTAssertEqual(AgentsLayout.detail(codex, cores: 10), "—")

        var left = chat("d", kind: .leftRunning)
        left.activity = .testing
        left.model = ModelInfo(model: "Opus 5.5", effort: "high")
        XCTAssertEqual(AgentsLayout.detail(left, cores: 10), "Left running · no chat attached")
    }

    func testDetailChildLoad() {
        var c = chat("a")
        c.activity = .testing
        c.childCPUPercent = 49
        XCTAssertEqual(AgentsLayout.detail(c, cores: 10), "Testing")
        c.childCPUPercent = 50
        XCTAssertEqual(AgentsLayout.detail(c, cores: 10), "Testing · 5 %")
        c.activity = nil
        XCTAssertEqual(AgentsLayout.detail(c, cores: 10), "—")
    }

    func testExpandedRowsStayUnderChat() {
        var a = parent("A", mib: 300, agents: 2)
        a.subagents = [SubagentInfo(id: "x", type: "umsetzer", description: "synthetic"),
                       SubagentInfo(id: "y", type: "umsetzer", description: "synthetic")]
        let b = chat("B", mib: 100)
        XCTAssertEqual(rowIDs([b, a], expanded: ["A"]), ["A", "A/agent/x", "A/agent/y", "B"])
        XCTAssertEqual(rowIDs([b, a], expanded: ["A"], frozen: ["B", "A"]), ["B", "A", "A/agent/x", "A/agent/y"])
    }

    func testEightAgentsThenMore() {
        let a = parent("A", agents: 32)
        let open = AgentsLayout.rows([a], groups: [:], expanded: ["A"], frozen: nil)
        XCTAssertEqual(AgentsLayout.maxAgentRows, 8)
        XCTAssertEqual(open.count, 1 + 8 + 1)
        XCTAssertEqual(open.filter { if case .agent = $0 { return true } else { return false } }.count, 8)
        XCTAssertEqual(open.last, .more(chatID: "A", count: 24))
        XCTAssertEqual(open.last?.id, "A/more")
        XCTAssertEqual(rowIDs([a]), ["A"])
    }

    func testNeededCountsExpanded() {
        let chats = [parent("A", mib: 300, agents: 12), chat("B", mib: 200), chat("C", mib: 100)]
        let report = AgentReport(chats: chats, apps: [])
        XCTAssertEqual(AgentsLayout.needed(for: report, expanded: ["A"]).rows, 3 + 8 + 1)
        XCTAssertEqual(AgentsLayout.needed(for: report, expanded: []).rows, 3)
    }

    func testAgentDetail() {
        let sonnet = SubagentInfo(id: "x", type: "umsetzer", description: "synthetic",
                                  model: ModelInfo(model: "Sonnet", effort: "high"))
        XCTAssertEqual(AgentsLayout.agentDetail(sonnet), "Sonnet · high · Working")
        let plain = SubagentInfo(id: "y", type: "umsetzer", description: "synthetic")
        XCTAssertEqual(AgentsLayout.agentDetail(plain), "Working")
    }

    func testPruneExpanded() {
        let a = parent("A", agents: 2)
        let b = chat("B")
        XCTAssertEqual(AgentsLayout.pruneExpanded(["A", "B", "C"], chats: [a, b]), ["A"])
        XCTAssertEqual(AgentsLayout.pruneExpanded([], chats: [a, b]), [])
    }

    /// Zuklappen lässt die Reserve stehen (R12): die Blase schrumpft nicht.
    func testCollapseKeepsReserve() {
        let chats = [parent("A", mib: 300, agents: 12), chat("B", mib: 200), chat("C", mib: 100)]
        let report = AgentReport(chats: chats, apps: [])
        var reserve = AgentsReserve()
        reserve = reserve.grown(to: AgentsLayout.needed(for: report, expanded: ["A"]))
        XCTAssertEqual(reserve.rows, 3 + 8 + 1)
        reserve = reserve.grown(to: AgentsLayout.needed(for: report, expanded: []))
        XCTAssertEqual(reserve.rows, 12)
    }
}
