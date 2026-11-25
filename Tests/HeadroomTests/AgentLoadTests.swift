import XCTest
import ProcessCore
@testable import Headroom

/// M-A1e K1b: Sollwerte für Lastgruppen (E25, R2), GPU-Rate (E24, R1) und die Zeile „System“ (Entscheidung 5).
/// Alles synthetisch. `cores: 10`, also 100 % roh = 10 % Rechner.
final class AgentLoadTests: XCTestCase {
    private let cores = 10
    private let claudeApp = "/Applications/Claude.app/Contents/MacOS/Claude"
    private let claudeHelper = "/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper"

    // MARK: Hilfen

    private func process(_ pid: pid_t, ppid: pid_t = 1, name: String, path: String, cpu: Double) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: 1_000_000),
            ppid: ppid, uid: getuid(), name: name, path: path,
            cwd: nil, footprint: 10 * 1_048_576, cpuPercent: cpu
        )
    }

    private func claudeRoot(_ pid: pid_t, cpu: Double) -> ProcessSnapshot {
        process(pid, name: "claude", path: "/usr/local/bin/claude", cpu: cpu)
    }

    /// Claude-Chat mit Wurzel und Kindern; die Summen entstehen aus den Prozessen, wie im Klassifizierer.
    private func chat(root: ProcessSnapshot, children: [ProcessSnapshot] = [], project: String) -> AgentChat {
        let childCPU = children.reduce(0) { $0 + $1.cpuPercent }
        return AgentChat(
            id: "chat-\(root.pid)", kind: .chat(.claude),
            project: AgentProject(path: "/Users/test/\(project)", name: project), title: "synthetic",
            status: nil, rootPID: root.pid, rootStartMicroseconds: 1_000_000,
            memberPIDs: ([root.pid] + children.map(\.pid)).sorted(), footprint: 0,
            cpuPercent: root.cpuPercent + childCPU, childCPUPercent: childCPU
        )
    }

    private func load(processes: [ProcessSnapshot] = [], chats: [AgentChat] = [], gpu: [pid_t: Double] = [:],
                      gpuNames: [pid_t: String] = [:], system: [SystemLoad] = [],
                      hostCPU: Double? = nil) -> AgentLoad {
        AgentLoadRules.load(processes: processes, chats: chats, gpu: gpu, gpuNames: gpuNames,
                            system: system, hostCPU: hostCPU, cores: cores)
    }

    private func assertParts(_ parts: [LoadPart], _ expected: [(String, Double)], file: StaticString = #filePath,
                             line: UInt = #line) {
        XCTAssertEqual(parts.map(\.label), expected.map(\.0), file: file, line: line)
        XCTAssertEqual(parts.count, expected.count, file: file, line: line)
        for (part, want) in zip(parts, expected) {
            XCTAssertEqual(part.percent, want.1, accuracy: 1e-9, "\(part.label)", file: file, line: line)
        }
    }

    private func samples(_ pid: pid_t, _ values: [UInt64], name: String = "synthetic") -> [GPUClientSample] {
        values.map { GPUClientSample(pid: pid, name: name, nanoseconds: $0) }
    }

    // MARK: Lastgruppen

    func testClaudeGroupAppAndChats() {
        let app = process(100, name: "Claude", path: claudeApp, cpu: 100)
        let root = claudeRoot(7, cpu: 20)
        let result = load(processes: [app, root], chats: [chat(root: root, project: "Sprachapp")])
        XCTAssertEqual(result.claudeCPU, 12, accuracy: 1e-9)
    }

    func testClaudePartsWindowAndActivity() {
        let app = process(100, name: "Claude", path: claudeApp, cpu: 100)
        let root = claudeRoot(7, cpu: 20)
        let test = process(8, ppid: 7, name: "vitest", path: "/usr/local/bin/vitest", cpu: 40)
        let result = load(processes: [app, root, test],
                          chats: [chat(root: root, children: [test], project: "Sprachapp")])
        assertParts(result.claudeParts, [("window", 10), ("Testing (Sprachapp)", 6)])

        // Ohne E18-Namen unter den Mitgliedern heißt der Chat-Anteil „chat (<Projekt>)“.
        let other = claudeRoot(9, cpu: 20)
        let plain = load(processes: [app, other], chats: [chat(root: other, project: "Shooter")])
        assertParts(plain.claudeParts, [("window", 10), ("chat (Shooter)", 2)])
    }

    func testChatsRowChildren() {
        let rootA = claudeRoot(7, cpu: 10)
        let rootB = claudeRoot(17, cpu: 10)
        let test = process(8, ppid: 7, name: "vitest", path: "/usr/local/bin/vitest", cpu: 40)
        let build = process(18, ppid: 17, name: "swift-build", path: "/usr/bin/swift-build", cpu: 20)
        let result = load(processes: [rootA, rootB, test, build],
                          chats: [chat(root: rootA, children: [test], project: "Sprachapp"),
                                  chat(root: rootB, children: [build], project: "Shooter")])
        XCTAssertEqual(result.chatsCPU, 6, accuracy: 1e-9)
        assertParts(result.chatParts, [("vitest · Sprachapp", 4), ("swift-build · Shooter", 2)])
    }

    func testOtherTopThreeFromTwoPercent() {
        let processes = [
            process(30, name: "ChatGPT", path: "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT", cpu: 30),
            process(31, name: "Mail", path: "/System/Applications/Mail.app/Contents/MacOS/Mail", cpu: 25),
            process(32, name: "foo", path: "/usr/local/bin/foo", cpu: 21),
            process(33, name: "bar", path: "/usr/local/bin/bar", cpu: 19)
        ]
        let result = load(processes: processes)
        assertParts(result.other, [("ChatGPT", 3), ("Mail", 2.5), ("foo", 2.1)])
    }

    func testKernelTaskIsHeat() {
        let result = load(system: [SystemLoad(pid: 0, name: "kernel_task", cpuPercent: 80),
                                   SystemLoad(pid: 150, name: "WindowServer", cpuPercent: 70)])
        assertParts(result.other, [("heat", 8), ("WindowServer", 7)])
    }

    func testWithoutSystemNoHeatButGPU() {
        let result = load(gpu: [88: 9], gpuNames: [88: "WindowServer"], system: [])
        assertParts(result.other, [("WindowServer GPU", 9)])
        XCTAssertFalse(result.other.contains { $0.label == "heat" })
    }

    func testClaudeGPU() {
        let helper = process(101, ppid: 100, name: "Claude Helper", path: claudeHelper, cpu: 1)
        XCTAssertEqual(try XCTUnwrap(load(processes: [helper], gpu: [101: 30]).claudeGPU), 30, accuracy: 1e-9)
        XCTAssertNil(load(processes: [helper], gpu: [:]).claudeGPU)
    }

    // MARK: GPU-Rate

    func testRateFromTwoSamples() {
        var memory = GPURateMemory()
        _ = memory.rates(samples(5, [0]), at: 0)
        let rates = memory.rates(samples(5, [500_000_000]), at: 1)
        XCTAssertEqual(rates.count, 1)
        XCTAssertEqual(rates[5] ?? -1, 50, accuracy: 1e-9)
    }

    func testFirstSampleNoRate() {
        var memory = GPURateMemory()
        XCTAssertTrue(memory.rates(samples(5, [500_000_000]), at: 0).isEmpty)
        // Der erste Lauf liefert keine Rate, merkt sich aber den Stand für den nächsten.
        XCTAssertEqual(memory.rates(samples(5, [1_000_000_000]), at: 1)[5] ?? -1, 50, accuracy: 1e-9)
    }

    func testCounterDropNoRate() {
        var memory = GPURateMemory()
        _ = memory.rates(samples(5, [1_000_000_000]), at: 0)
        XCTAssertNil(memory.rates(samples(5, [500_000_000]), at: 1)[5])
        // Der niedrigere Zähler ist der neue Stand: danach rechnet die Rate wieder.
        XCTAssertEqual(memory.rates(samples(5, [900_000_000]), at: 2)[5] ?? -1, 40, accuracy: 1e-9)
    }

    func testNewPidNoRate() {
        var memory = GPURateMemory()
        _ = memory.rates(samples(5, [0]), at: 0)
        let rates = memory.rates(samples(5, [500_000_000]) + samples(6, [500_000_000]), at: 1)
        XCTAssertNotNil(rates[5])
        XCTAssertNil(rates[6])
    }

    func testRateSumsClientsAndCaps() {
        var memory = GPURateMemory()
        _ = memory.rates(samples(5, [0, 0]), at: 0)
        XCTAssertEqual(memory.rates(samples(5, [400_000_000, 300_000_000]), at: 1)[5] ?? -1, 70, accuracy: 1e-9)

        var capped = GPURateMemory()
        _ = capped.rates(samples(6, [0]), at: 0)
        XCTAssertEqual(capped.rates(samples(6, [3_000_000_000]), at: 1)[6] ?? -1, 100, accuracy: 1e-9)
    }

    func testRateUsesStableClientsWhenOthersAppearAndDisappear() {
        func client(_ id: UInt64, _ nanoseconds: UInt64) -> GPUClientSample {
            GPUClientSample(pid: 5, name: "synthetic", nanoseconds: nanoseconds, registryID: id)
        }
        var memory = GPURateMemory()
        _ = memory.rates([client(1, 500_000_000), client(2, 8_000_000_000), client(3, 200_000_000)], at: 0)
        let rates = memory.rates([client(3, 100_000_000), client(4, 10_000_000_000), client(1, 900_000_000)], at: 1)
        XCTAssertEqual(rates[5] ?? -1, 40, accuracy: 1e-9)
        XCTAssertNil(memory.rates([client(5, 11_000_000_000)], at: 2)[5])
    }

    func testGPUProcessActivityDistinguishesNoCountersFromWarmupAndIdle() {
        var memory = GPURateMemory()
        let reading = samples(5, [100_000_000])
        XCTAssertEqual(memory.processActivity([], at: 0), .unavailable)
        XCTAssertEqual(memory.processActivity(reading, at: 1), .warmingUp)
        XCTAssertEqual(memory.processActivity(reading, at: 2), .idle)
        XCTAssertEqual(memory.processActivity([], at: 3), .unavailable)
        XCTAssertEqual(memory.processActivity(reading, at: 4), .warmingUp)
    }

    func testGPUProcessActivityKeepsOnlyTopDistinctActivePIDs() {
        let pids = (pid_t(1)...pid_t(12)).reversed()
        let baseline = pids.flatMap { samples($0, [0, 0]) }
        let current = pids.flatMap { pid in
            samples(pid, pid == 12 ? [150_000_000, 250_000_000] : [100_000_000, 0], name: "Process \(pid)")
        }
        var memory = GPURateMemory()
        _ = memory.processActivity(baseline + samples(20, [0]), at: 0)
        guard case .ranked(let rows) = memory.processActivity(current + samples(20, [0]), at: 1) else {
            return XCTFail("Expected ranked GPU processes")
        }
        XCTAssertEqual(rows.count, GPUProcessRow.limit)
        XCTAssertEqual(rows.map(\.id), [12, 1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(rows.first?.name, "Process 12")
        XCTAssertEqual(rows.first?.percent ?? -1, 40, accuracy: 1e-9)
    }

    func testParseCreator() throws {
        let parsed = try XCTUnwrap(AgentLoadRules.parseCreator("pid 123, Claude Helper"))
        XCTAssertEqual(parsed.pid, 123)
        XCTAssertEqual(parsed.name, "Claude Helper")
        XCTAssertNil(AgentLoadRules.parseCreator("pid x, a"))
        XCTAssertNil(AgentLoadRules.parseCreator("123"))
        XCTAssertNil(AgentLoadRules.parseCreator(nil))
    }

    // MARK: Sampler

    private final class FakeGPU: GPUClientReading {
        private(set) var reads = 0
        func read() -> [GPUClientSample] {
            reads += 1
            return []
        }
    }

    func testSamplerLoadOnlyWhenOpen() throws {
        let sessions = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentLoadTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: sessions) }
        let fake = FakeGPU()
        let sampler = AgentSampler(
            sessions: SessionDirectory(url: sessions), projectsDirectory: sessions,
            resolver: ProjectResolver(uid: 501, fileExists: { _ in false }),
            scan: { _ in [] }, currentDirectory: { _ in nil }, gpu: fake
        )
        let closed = sampler.run(keepReport: false)
        XCTAssertEqual(fake.reads, 0)
        XCTAssertNil(closed.report)

        _ = sampler.run(keepReport: true)
        let open = sampler.run(keepReport: true)
        XCTAssertEqual(fake.reads, 2)
        XCTAssertNotNil(open.report?.load)
    }

    // MARK: System-CPU

    func testHostShareFromTicks() {
        var memory = HostCPUMemory()
        XCTAssertNil(memory.share(ticks: [0, 0, 0, 0, 0, 0, 0, 0]))
        XCTAssertEqual(memory.share(ticks: [10, 5, 35, 0, 10, 5, 35, 0]) ?? -1, 30, accuracy: 1e-9)
        XCTAssertNil(memory.share(ticks: [10, 5, 35, 0, 10, 5, 35, 0]))
        XCTAssertNil(memory.share(ticks: [0, 0, 0, 0]))
        XCTAssertEqual(memory.share(ticks: [15, 10, 25, 0]) ?? -1, 50, accuracy: 1e-9)
    }

    func testSystemIsHostMinusOwnOnce() throws {
        // Das Kind (PID 8) gehört zu Claude und zu Chats, zählt in „eigen“ aber nur einmal.
        let root = claudeRoot(7, cpu: 20)
        let test = process(8, ppid: 7, name: "vitest", path: "/usr/local/bin/vitest", cpu: 40)
        let gpt = process(9, name: "ChatGPT", path: "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT", cpu: 100)
        let chats = [chat(root: root, children: [test], project: "Sprachapp")]
        let result = load(processes: [root, test, gpt], chats: chats, hostCPU: 40)
        XCTAssertEqual(try XCTUnwrap(result.system), 24, accuracy: 1e-9)
        XCTAssertNil(load(processes: [root, test, gpt], chats: chats, hostCPU: nil).system)
        XCTAssertEqual(try XCTUnwrap(load(processes: [root, test, gpt], chats: chats, hostCPU: 5).system), 0, accuracy: 1e-9)
    }

    func testSystemMinusFreshTopValues() throws {
        let gpt = process(9, name: "ChatGPT", path: "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT", cpu: 100)
        let result = load(processes: [gpt],
                          system: [SystemLoad(pid: 150, name: "WindowServer", cpuPercent: 70),
                                   SystemLoad(pid: 0, name: "kernel_task", cpuPercent: 80)],
                          hostCPU: 40)
        XCTAssertEqual(try XCTUnwrap(result.system), 40 - 10 - 7 - 8, accuracy: 1e-9)
        XCTAssertEqual(result.other.first { $0.label == "WindowServer" }?.percent ?? -1, 7, accuracy: 1e-9)
        XCTAssertEqual(result.other.first { $0.label == "heat" }?.percent ?? -1, 8, accuracy: 1e-9)
    }
}
