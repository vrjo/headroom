import XCTest
import HeadroomQueryCore
@testable import Headroom

/// K1c (M-C1): rot, bis K4 `QueryState` füllt.
final class QueryStateTests: XCTestCase {
    private let GiB: UInt64 = 1 << 30
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func chat(_ id: String, kind: AgentChat.Kind = .chat(.claude), project: String? = nil, title: String = "",
                      status: AgentStatus? = nil, members: [pid_t] = [1], footprint: UInt64 = 100,
                      cpu: Double = 0) -> AgentChat {
        AgentChat(id: id, kind: kind,
                  project: project.map { AgentProject(path: "/Users/test/\($0)", name: $0) },
                  title: title, status: status, rootPID: 1, rootStartMicroseconds: 1, memberPIDs: members,
                  footprint: footprint, cpuPercent: cpu)
    }

    private func sample(free: UInt64 = 0, fileBacked: UInt64 = 0, swapUsed: UInt64 = 0,
                        level: PressureLevel = .normal) -> MemorySample {
        MemorySample(time: t0, total: 16 * GiB, appMemory: 0, wired: 0, compressed: 0, cachedFiles: 0,
                     free: free, fileBacked: fileBacked, swapTotal: 0, swapUsed: swapUsed, swapRate: 0, level: level)
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func isNull(_ value: Any?) -> Bool { value is NSNull }

    private func agent(_ title: String = "Physics tuning") -> QueryAgent {
        QueryAgent(tool: "claude", project: nil, chat: title, status: nil, ram: 100, cpuPct: 1, procs: 1)
    }

    // MARK: Abbildung

    func testSystemMapping() {
        var s = sample(free: 2 * GiB, fileBacked: 3 * GiB, swapUsed: GiB, level: .warning)
        s.watts = 18.4
        var cpu = CPUSampler.Reading()
        cpu.usagePercent = 31.25
        cpu.measured = true
        let system = QueryState.system(sample: s, cpu: cpu, cores: 10)
        XCTAssertEqual(system.cpuPct, 312.5)
        XCTAssertEqual(system.cores, 10)
        XCTAssertEqual(system.ramUsed, 11 * GiB)
        XCTAssertEqual(system.ramTotal, 16 * GiB)
        XCTAssertEqual(system.pressure, 2)
        XCTAssertEqual(system.swapUsed, GiB)
        XCTAssertEqual(system.watts, 18.4)
    }

    func testSystemUnmeasured() {
        var cpu = CPUSampler.Reading()
        cpu.usagePercent = 31.25
        cpu.measured = false
        let system = QueryState.system(sample: sample(), cpu: cpu, cores: 10)
        XCTAssertEqual(system.cores, 10)
        XCTAssertNil(system.cpuPct)
        XCTAssertNil(system.watts)
    }

    func testSystemCarriesGPUAndDCIn() {
        var s = sample()
        s.dcInWatts = 67.5
        var gpu = GPUSampler.Reading()
        gpu.available = true
        gpu.utilization = 42.5
        let system = QueryState.system(sample: s, cpu: CPUSampler.Reading(), gpu: gpu, cores: 8)
        XCTAssertEqual(system.gpuPct, 42.5)
        XCTAssertEqual(system.dcInWatts, 67.5)
        gpu.available = false
        let unavailable = QueryState.system(sample: s, cpu: CPUSampler.Reading(), gpu: gpu, cores: 8)
        XCTAssertNil(unavailable.gpuPct)
        XCTAssertEqual(unavailable.dcInWatts, 67.5)
        let missing = QueryState.system(sample: sample(), cpu: CPUSampler.Reading(), cores: 8)
        XCTAssertNil(missing.gpuPct)
        XCTAssertNil(missing.dcInWatts)
    }

    func testAgentsMapModelEffortSubagents() throws {
        for (display, alias) in [("Opus 5.5", "opus"), ("Sonnet 4.5", "sonnet"),
                                 ("Haiku", "haiku"), ("FABLE 1", "fable"), ("Sol", "sol"), ("Astra", "astra")] {
            XCTAssertEqual(QueryState.modelAlias(display), alias)
        }
        for display: String? in [nil, "", "Gpt 5", "opus-extra"] {
            XCTAssertNil(QueryState.modelAlias(display))
        }
        for effort in ["low", "medium", "high", "xhigh", "max"] {
            XCTAssertEqual(QueryState.effortValue(effort), effort)
        }
        for effort: String? in [nil, "", "ultra", "HIGH", " high "] {
            XCTAssertNil(QueryState.effortValue(effort))
        }
        var c = chat("a")
        c.model = ModelInfo(model: "Opus 5.5", effort: "xhigh")
        c.runningAgents = 3
        let mapped = try XCTUnwrap(QueryState.agents(report: AgentReport(chats: [c], apps: [])).agents.first)
        XCTAssertEqual(mapped.model, "opus")
        XCTAssertEqual(mapped.effort, "xhigh")
        XCTAssertEqual(mapped.subagents, 3)
        c.model = ModelInfo(model: "Gpt 5", effort: "ultra")
        for (count, expected) in [(-1, 0), (10_001, 10_000), (Int.max, 10_000)] {
            c.runningAgents = count
            let bounded = try XCTUnwrap(QueryState.agents(report: AgentReport(chats: [c], apps: [])).agents.first)
            XCTAssertNil(bounded.model)
            XCTAssertNil(bounded.effort)
            XCTAssertEqual(bounded.subagents, expected)
        }
        c.model = nil
        c.runningAgents = 0
        let missing = try XCTUnwrap(QueryState.agents(report: AgentReport(chats: [c], apps: [])).agents.first)
        XCTAssertNil(missing.model)
        XCTAssertNil(missing.effort)
        XCTAssertEqual(missing.subagents, 0)
    }

    func testAgentsMapping() {
        let report = AgentReport(
            chats: [
                chat("a", project: "Shooter", title: "Physics tuning", status: .busy, members: [1, 2, 3],
                     footprint: 1_080_000_000, cpu: 25.1),
                chat("b", kind: .chat(.codex), title: "syn\u{0007}thetic", footprint: 500_000_000, cpu: 3.5),
                chat("c", kind: .leftRunning, title: "left")
            ],
            apps: [AgentApp(name: "Claude", memberPIDs: [9], footprint: 700_000_000, cpuPercent: 4.5)],
            cpuMeasured: true)
        let result = QueryState.agents(report: report)
        XCTAssertEqual(result.agents, [
            QueryAgent(tool: "claude", project: "Shooter", chat: "Physics tuning", status: "busy",
                       ram: 1_080_000_000, cpuPct: 25.1, procs: 3),
            QueryAgent(tool: "codex", project: nil, chat: "synthetic", status: nil,
                       ram: 500_000_000, cpuPct: 3.5, procs: 1)
        ])
        XCTAssertEqual(result.apps, [QueryApp(name: "Claude", ram: 700_000_000, cpuPct: 4.5)])
    }

    func testAgentsUnmeasuredCPU() {
        let report = AgentReport(
            chats: [chat("a", title: "one", cpu: 25.1), chat("b", kind: .chat(.codex), title: "two", cpu: 3.5)],
            apps: [AgentApp(name: "Claude", memberPIDs: [9], footprint: 700_000_000, cpuPercent: 4.5)],
            cpuMeasured: false)
        let result = QueryState.agents(report: report)
        XCTAssertEqual(result.agents.count, 2)
        XCTAssertEqual(result.apps.count, 1)
        XCTAssertTrue(result.agents.allSatisfy { $0.cpuPct == nil })
        XCTAssertTrue(result.apps.allSatisfy { $0.cpuPct == nil })
    }

    func testAgentsCap() {
        let chats = (0..<250).map { chat("id\($0)", title: "c\($0)") }
        let result = QueryState.agents(report: AgentReport(chats: chats, apps: []))
        XCTAssertEqual(result.agents.count, 200)
        XCTAssertEqual(result.agents.map(\.chat), (0..<200).map { "c\($0)" })
    }

    // MARK: Bedarf

    func testDemandWindow() {
        let state = QueryState(host: "m4", clock: { self.t0 })
        XCTAssertFalse(state.agentsDemanded(now: t0))
        _ = state.response(for: QueryRequest())
        XCTAssertFalse(state.agentsDemanded(now: t0))
        _ = state.response(for: QueryRequest(agents: true))
        XCTAssertTrue(state.agentsDemanded(now: t0.addingTimeInterval(29.9)))
        XCTAssertFalse(state.agentsDemanded(now: t0.addingTimeInterval(30.1)))
    }

    func testDemandHandlerOnlyForAgents() {
        let state = QueryState(host: "m4", clock: { self.t0 })
        var calls = 0
        state.setDemandHandler { calls += 1 }
        _ = state.response(for: QueryRequest())
        XCTAssertEqual(calls, 0)
        _ = state.response(for: QueryRequest(agents: true))
        _ = state.response(for: QueryRequest(agents: true))
        XCTAssertEqual(calls, 2)
    }

    // MARK: Antwort

    func testResponseContent() throws {
        let state = QueryState(host: "m4", clock: { self.t0 })
        state.update(system: QuerySystem(cpuPct: 10, cores: 8, ramUsed: 1, ramTotal: 2, pressure: 1, swapUsed: 0, watts: nil))
        state.update(agents: [agent()], apps: [])
        let plain = try object(state.response(for: QueryRequest()))
        XCTAssertTrue(isNull(plain["agents"]))
        XCTAssertTrue(isNull(plain["apps"]))
        XCTAssertTrue(plain["system"] is [String: Any])
        XCTAssertEqual((plain["at"] as? NSNumber)?.int64Value, 1_800_000_000)
        XCTAssertEqual(plain["host"] as? String, "m4")
        let full = try object(state.response(for: QueryRequest(agents: true)))
        XCTAssertEqual((full["agents"] as? [Any])?.count, 1)
        XCTAssertEqual((full["apps"] as? [Any])?.count, 0)
    }

    func testResponseBeforeMeasurement() throws {
        let state = QueryState(host: "m4", clock: { self.t0 })
        let json = try object(state.response(for: QueryRequest(agents: true)))
        XCTAssertTrue(isNull(json["system"]))
        XCTAssertTrue(isNull(json["agents"]))
    }

    func testUpdateAgentsNilClears() throws {
        let state = QueryState(host: "m4", clock: { self.t0 })
        state.update(agents: [agent()], apps: [])
        let before = try object(state.response(for: QueryRequest(agents: true)))
        XCTAssertEqual((before["agents"] as? [Any])?.count, 1)
        state.update(agents: nil, apps: nil)
        let after = try object(state.response(for: QueryRequest(agents: true)))
        XCTAssertTrue(isNull(after["agents"]))
    }

    func testHasAgents() {
        let state = QueryState(host: "m4", clock: { self.t0 })
        XCTAssertFalse(state.hasAgents)
        state.update(agents: [], apps: [])
        XCTAssertTrue(state.hasAgents)
        state.update(agents: nil, apps: nil)
        XCTAssertFalse(state.hasAgents)
    }

    func testHostName() {
        let name = QueryState.localHostName()
        XCTAssertFalse(name.isEmpty)
        XCTAssertFalse(name.contains("."))
        XCTAssertLessThanOrEqual(name.count, 60)
        XCTAssertTrue(name.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) })
    }

    func testConcurrentAccess() throws {
        let state = QueryState(host: "m4", clock: { self.t0 })
        let system = QuerySystem(cpuPct: 10, cores: 8, ramUsed: 1, ramTotal: 2, pressure: 1, swapUsed: 0, watts: nil)
        let one = agent()
        DispatchQueue.concurrentPerform(iterations: 1000) { index in
            switch index % 4 {
            case 0: state.update(system: system)
            case 1: state.update(agents: [one], apps: [])
            case 2: _ = state.response(for: QueryRequest(agents: index % 8 == 2))
            default: _ = state.agentsDemanded(now: self.t0)
            }
        }
        let json = try object(state.response(for: QueryRequest(agents: true)))
        XCTAssertEqual(json["host"] as? String, "m4")
    }

    /// E21: nur Modell-/Stufen-Aliase und die Anzahl, keine weiteren Agentendetails.
    func testAgentsNeverCarryAgentDetails() throws {
        var c = chat("a", title: "Physics tuning", footprint: 1_000, cpu: 12)
        c.model = ModelInfo(model: "Opus 5.5", effort: "xhigh")
        c.runningAgents = 2
        c.subagents = [SubagentInfo(id: "a1", type: "umsetzer", description: "private-task-zz")]
        c.activity = .testing
        c.role = .main
        c.childCPUPercent = 7
        var report = AgentReport(chats: [c], apps: [])
        report.load = AgentLoad(other: [LoadPart(label: "loadpart-zz", percent: 5)])
        let result = QueryState.agents(report: report)
        XCTAssertEqual(result.agents.count, 1)
        XCTAssertEqual(result.agents.first?.chat, "Physics tuning")

        let state = QueryState(host: "m4", clock: { self.t0 })
        state.update(agents: result.agents, apps: result.apps)
        let data = state.response(for: QueryRequest(agents: true))
        let json = try object(data)
        let entries = try XCTUnwrap(json["agents"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 1)
        guard entries.count == 1 else { return }
        XCTAssertEqual(Set(entries[0].keys), ["tool", "project", "chat", "status", "ram", "cpuPct", "procs", "model", "effort", "subagents"])
        // Positivkontrolle: die erlaubten Werte kommen wirklich im Socket-JSON an.
        XCTAssertEqual(entries[0]["model"] as? String, "opus")
        XCTAssertEqual(entries[0]["effort"] as? String, "xhigh")
        XCTAssertEqual(entries[0]["subagents"] as? Int, 2)
        XCTAssertEqual(entries[0]["cpuPct"] as? Double, 12)
        XCTAssertEqual(entries[0]["status"] as? String, c.status?.rawValue)
        let text = String(decoding: data, as: UTF8.self)
        for forbidden in ["private-task-zz", "umsetzer", "loadpart-zz", "description", "testing", "main"] {
            XCTAssertFalse(text.contains(forbidden), "Antwort enthält Agentendetail")
        }
    }

    func testRemoteStatusMapsWaitingAndActiveCodexRuns() {
        var waiting = chat("w", status: .idle)
        waiting.activity = .waitingForUser
        var activeCodex = chat("codex-run:/repo", kind: .chat(.codex), status: nil)
        activeCodex.activity = .building
        let result = QueryState.agents(report: AgentReport(chats: [waiting, activeCodex], apps: []))
        XCTAssertEqual(result.agents.map(\.status), ["waiting", "busy"])
    }
}
