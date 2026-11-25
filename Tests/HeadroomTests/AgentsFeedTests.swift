import XCTest
import Combine
import SwiftUI
import AppKit
import ProcessCore
@testable import Headroom

final class AgentsFeedTests: XCTestCase {
    private let gib: UInt64 = 1_073_741_824

    private func head(cpu: Double = 41.2, used: UInt64 = 12_025_908_428) -> AgentsHeadValues {
        AgentsHeadValues(ramStep: 14, cpuStep: 22, cpuPercent: cpu,
                         usedBytes: used, totalBytes: 16 * gib, watts: 33, cores: 10)
    }

    @MainActor
    func testRoundingHidesJitter() {
        let feed = AgentsFeed()
        var state = AgentsFeedState()
        state.head = head()
        feed.publish(state)
        let count = feed.publishCount
        state.head = head(cpu: 41.4, used: 12_025_908_428 + 20_000_000)
        feed.publish(state)
        state.head = head(cpu: 41.2, used: 12_025_908_428 - 20_000_000)
        feed.publish(state)
        XCTAssertEqual(feed.publishCount, count)
        XCTAssertEqual(feed.state.head.deviceLoad?.cpuPercent, 41)
        XCTAssertEqual(AgentsLayout.memoryHeader(used: feed.state.head.usedBytes, total: 16 * gib), "11.2 / 16 GB")
    }

    @MainActor
    func testSmallCPUValuesKeepDisplayedPrecision() throws {
        let feed = AgentsFeed()
        var state = AgentsFeedState()
        for (cpu, label, publications) in [(0.3, "<1 %", 1), (0.1, "<1 %", 1),
                                           (0.49, "<1 %", 1), (0, "0 %", 2),
                                           (0.6, "1 %", 3), (1.4, "1 %", 3)] {
            state.head = head(cpu: cpu)
            feed.publish(state)
            XCTAssertEqual(Share.label(try XCTUnwrap(feed.state.head.deviceLoad?.cpuPercent)), label)
            XCTAssertEqual(feed.publishCount, publications)
        }
    }

    @MainActor
    func testVisibleChangePublishes() {
        let feed = AgentsFeed()
        var state = AgentsFeedState()
        state.head = head(cpu: 41)
        feed.publish(state)
        let count = feed.publishCount
        state.head = head(cpu: 42)
        feed.publish(state)
        XCTAssertEqual(feed.publishCount, count + 1)
        XCTAssertEqual(feed.state.head.deviceLoad?.cpuPercent, 42)
    }

    @MainActor
    func testDeviceReadingsPublishAtDisplayedPrecision() {
        let feed = AgentsFeed()
        var state = AgentsFeedState()
        state.head = AgentsHeadValues(cpuPercent: 40.3, gpuPercent: 40.2)
        feed.publish(state)
        state.head = AgentsHeadValues(cpuPercent: 40.2, gpuPercent: 40.3)
        feed.publish(state)
        XCTAssertEqual(feed.publishCount, 1)

        state.head = AgentsHeadValues(cpuPercent: 40.2, gpuPercent: 80)
        feed.publish(state)
        XCTAssertEqual(feed.state.head.deviceLoad?.cpuLabel, "CPU 40 %")
        XCTAssertEqual(feed.state.head.deviceLoad?.gpuLabel, "GPU 80 %")
        XCTAssertEqual(feed.publishCount, 2)
        XCTAssertNil(AgentDeviceLoad(cpu: .nan, gpu: .infinity))
    }

    func testLoadTabKeepsLegacySelectionAndOrder() {
        let saved = Metric.sanitizedOrder(["gpu", "ram", "energy", "cpu", "battery", "thermal"])
        XCTAssertEqual(Metric.resourceOrder(saved), [.gpu, .ram, .energy, .battery, .thermal])
        XCTAssertEqual(saved.filter(Metric.dotMetrics.contains), [.gpu, .ram, .cpu])
        XCTAssertEqual(Metric.loadDetail(savedMetric: .gpu, preference: nil), .gpu)
        XCTAssertEqual(Metric.loadDetail(savedMetric: .cpu, preference: "gpu"), .cpu)
        XCTAssertEqual(Metric.loadDetail(savedMetric: .ram, preference: "gpu"), .gpu)
        XCTAssertEqual(Metric.loadDetail(savedMetric: .ram, preference: "invalid"), .cpu)
    }

    func testDeviceLoadDistinguishesUnmeasuredCPUFromMeasuredZeroInHistory() throws {
        var sample = MemorySample(time: Date(), total: 16, appMemory: 2, wired: 2, compressed: 0,
                                  cachedFiles: 0, free: 12, fileBacked: 0, swapTotal: 0, swapUsed: 0,
                                  swapRate: 0, level: .normal)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let oldSample = try decoder.decode(MemorySample.self, from: encoder.encode(sample))
        XCTAssertNil(oldSample.measuredCPUPercent)
        XCTAssertNil(AgentDeviceLoad(cpu: oldSample.measuredCPUPercent, gpu: oldSample.gpuPercent))

        sample.cpuPercent = 0
        let data = try encoder.encode(sample)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(fields["cpuPercent"] as? Double, 0)
        let decoded = try decoder.decode(MemorySample.self, from: data)
        let load = AgentDeviceLoad(cpu: decoded.measuredCPUPercent, gpu: decoded.gpuPercent)
        XCTAssertEqual(load?.cpuLabel, "CPU 0 %")
        XCTAssertEqual(load?.gpuLabel, "GPU —")
    }

    @MainActor
    func testEqualStateDoesNotFire() {
        let feed = AgentsFeed()
        var events = 0
        let subscription = feed.objectWillChange.sink { events += 1 }
        feed.publish(feed.state)
        XCTAssertEqual(events, 0)
        XCTAssertEqual(feed.publishCount, 0)
        withExtendedLifetime(subscription) {}
    }

    @MainActor
    func testReportChangePublishes() {
        let feed = AgentsFeed()
        var state = AgentsFeedState()
        state.report = AgentReport(chats: [], apps: [])
        feed.publish(state)
        let count = feed.publishCount
        state.report = AgentReport(chats: [], apps: [AgentApp(name: "Claude", memberPIDs: [9],
                                                            footprint: 123_456_789, cpuPercent: 41.234)])
        feed.publish(state)
        XCTAssertEqual(feed.publishCount, count + 1)
        XCTAssertEqual(feed.state.report?.apps.first?.cpuPercent, 41.234)
    }

    @MainActor
    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
    }

    @MainActor
    private func withView(_ check: (MonitorModel, NSHostingView<AgentsView>) -> Void) {
        _ = NSApplication.shared
        let model = MonitorModel.shared
        let shown = model.showAIItem
        let tab = model.agentsTab
        let keep = model.agentsKeepExpanded
        let sample = model.sample
        let cpu = model.displayCPU
        let gpu = model.displayGPU
        let steps = model.menuBar.steps
        let ceiling = model.agentListCeiling
        let hosts = model.remoteHosts
        let states = model.remoteStates
        model.showAIItem = false
        model.agentsKeepExpanded = false
        model.agentsTab = "all"
        let host = NSHostingView(rootView: AgentsView(model: model, explain: {}))
        host.sizingOptions = [.intrinsicContentSize]
        model.agentsDashboardOpened()
        host.layoutSubtreeIfNeeded()
        settle()
        defer {
            model.agentsDashboardClosed()
            model.testSetDisplayState(armedID: nil, listCeiling: ceiling, remoteHosts: hosts,
                                       remoteStates: states, sinceMinutes: [:])
            model.agentsTab = tab
            model.agentsKeepExpanded = keep
            model.testSetHeadSources(cpu: cpu, gpu: gpu, sample: sample, steps: steps)
            model.showAIItem = shown
        }
        check(model, host)
    }

    @MainActor
    func testViewFollowsTabAndExpandChange() {
        withView { model, host in
            let feed = host.rootView.feed
            var count = feed.publishCount
            model.selectAgentsTab("local", surface: .bubble)
            settle()
            XCTAssertEqual(feed.state.agentsTab, "local")
            XCTAssertEqual(feed.publishCount, count + 1)
            count = feed.publishCount
            model.testSetExpanded(["synthetic"])
            settle()
            XCTAssertEqual(feed.state.expanded, ["synthetic"])
            XCTAssertEqual(feed.publishCount, count + 1)
        }
    }

    @MainActor
    func testInlineToggleAndKeepExpandedRespectManualCollapse() {
        withView { model, host in
            let chat = AgentChat(id: "recent-chat", kind: .chat(.claude), project: nil, title: "Chat",
                status: .busy, rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1],
                footprint: 100, cpuPercent: 0, role: .main)
            let work = [chat.id: Date().timeIntervalSince1970]
            model.testApplyAgents(summary: nil, report: AgentReport(chats: [chat], apps: [], lastWorkByChat: work))
            settle()
            let feed = host.rootView.feed
            XCTAssertTrue(feed.state.expanded.contains(chat.id))
            model.toggleAgentChat(chat.id, surface: .bubble)
            settle()
            XCTAssertFalse(feed.state.expanded.contains(chat.id))
            model.setAgentsKeepExpanded(true, surface: .bubble)
            settle()
            XCTAssertTrue(feed.state.keepExpanded)
            XCTAssertFalse(feed.state.expanded.contains(chat.id))
            model.toggleAgentChat(chat.id, surface: .bubble)
            settle()
            XCTAssertTrue(feed.state.expanded.contains(chat.id))
            model.setAgentsKeepExpanded(false, surface: .bubble)
            settle()
            XCTAssertFalse(feed.state.keepExpanded)
            XCTAssertTrue(feed.state.expanded.contains(chat.id))
        }
    }

    @MainActor
    func testPopoverSignalsHeightChangeWhenRowsDisappear() {
        withView { model, host in
            let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 384, height: 500),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            let chats = (1...3).map { index in
                AgentChat(id: "row-\(index)", kind: .chat(.claude), project: nil, title: "Chat",
                          status: .busy, rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1],
                          footprint: 100, cpuPercent: 0)
            }
            model.testApplyAgents(summary: nil, report: AgentReport(chats: chats, apps: []))
            settle()
            host.layoutSubtreeIfNeeded()
            let before = host.intrinsicContentSize.height
            var events = 0
            let subscription = model.agentPopoverSizeChanged.sink { events += 1 }
            model.testApplyAgents(summary: nil, report: AgentReport(chats: Array(chats.prefix(1)), apps: []))
            settle()
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(before - host.intrinsicContentSize.height, 80, accuracy: 0.5)
            XCTAssertGreaterThan(events, 0)
            withExtendedLifetime(subscription) {}
        }
    }

    @MainActor
    func testOneSecondHeadValuesDoNotPublish() {
        withView { model, host in
            let feed = host.rootView.feed
            let count = feed.publishCount
            let before = feed.state.head
            for cpu in [12.0, 31.0, 74.0] {
                var sample = model.sample
                sample.free += 100_000_000
                model.testSetHeadSources(cpu: cpu, gpu: 0, sample: sample,
                    steps: DotSteps(ram: 14, cpu: 22, gpu: 30, compute: 30))
                settle()
            }
            XCTAssertEqual(feed.publishCount, count)
            XCTAssertEqual(feed.state.head, before)
        }
    }

    @MainActor
    func testHeadValuesFollowAgentTick() {
        withView { model, host in
            let feed = host.rootView.feed
            let report = AgentReport(chats: [], apps: [])
            model.testApplyAgents(summary: nil, report: report)
            settle()
            let count = feed.publishCount
            var sample = model.sample
            sample.free += 200_000_000
            model.testSetHeadSources(cpu: 74, gpu: 0, sample: sample,
                steps: DotSteps(ram: 14, cpu: 22, gpu: 30, compute: 30))
            settle()
            XCTAssertEqual(feed.publishCount, count)
            // Die RunLoop kann den echten Sekundentakt ausführen und die Quellen überschreiben.
            // Quelle und simulierter Agententakt bleiben deshalb im selben MainActor-Aufruf.
            model.testSetHeadSources(cpu: 74, gpu: 0, sample: sample,
                steps: DotSteps(ram: 14, cpu: 22, gpu: 30, compute: 30))
            model.testApplyAgents(summary: nil, report: report)
            settle()
            XCTAssertEqual(feed.state.head.deviceLoad?.cpuPercent, 74)
            XCTAssertEqual(feed.state.head.cpuStep, 22)
            XCTAssertEqual(feed.state.head.usedBytes,
                AgentsHeadValues(ramStep: 14, cpuStep: 22, cpuPercent: 74,
                    usedBytes: sample.used, totalBytes: sample.total, watts: nil, cores: 1).usedBytes)
            XCTAssertEqual(feed.publishCount, count + 1)
        }
    }

    @MainActor
    func testViewFollowsRemainingDisplayState() {
        withView { model, host in
            let states = [RemoteHostState(alias: "synthetic", status: .offline)]
            model.testSetDisplayState(armedID: "quit-test", listCeiling: 240,
                remoteHosts: ["synthetic"], remoteStates: states, sinceMinutes: ["chat": 7])
            model.setAgentsKeepExpanded(true, surface: .bubble)
            settle()
            let state = host.rootView.feed.state
            XCTAssertEqual(state.armedID, "quit-test")
            XCTAssertEqual(state.listCeiling, 240)
            XCTAssertEqual(state.remoteHosts, ["synthetic"])
            XCTAssertEqual(state.remoteStates, states)
            XCTAssertEqual(state.sinceMinutes, ["chat": 7])
            XCTAssertTrue(state.keepExpanded)
        }
    }

    @MainActor
    func testClosedDashboardStopsObserving() {
        withView { model, host in
            let feed = host.rootView.feed
            model.agentsDashboardClosed()
            let count = feed.publishCount
            model.agentsTab = "local"
            model.testSetExpanded(["closed"])
            settle()
            XCTAssertEqual(feed.publishCount, count)
        }
    }

    private final class HistoryClock {
        var date = Date(timeIntervalSince1970: 1_794_890_010)
    }

    private func historyLine(_ date: Date, user: Bool = false) -> String {
        let timestamp = ISO8601DateFormatter().string(from: date)
        return "{\"type\":\"\(user ? "user" : "assistant")\",\"timestamp\":\"\(timestamp)\",\"effort\":\"high\",\"message\":{\"model\":\"claude-opus-4-6\",\"content\":\"Plane die Karten für K6\"}}\n"
    }

    private func historySetup() throws -> (sampler: AgentSampler, clock: HistoryClock, file: URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let sessions = base.appendingPathComponent("sessions")
        let projects = base.appendingPathComponent("projects")
        let folder = projects.appendingPathComponent("-Users-test-History")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clock = HistoryClock()
        let procStart = "Sat Nov 14 20:49:20 2026"
        let start = try XCTUnwrap(SessionFile.procStartSeconds(procStart)) * 1_000_000
        let processes = [ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: 7000, startedAtMicroseconds: start),
            ppid: 1, uid: getuid(), name: "claude", path: "/usr/local/bin/claude",
            cwd: "/Users/test/History", footprint: 10, cpuPercent: 1)]
        try Data("{\"pid\":7000,\"procStart\":\"\(procStart)\",\"status\":\"busy\",\"sessionId\":\"s-0\"}".utf8)
            .write(to: sessions.appendingPathComponent("7000.json"))
        let file = folder.appendingPathComponent("s-0.jsonl")
        let text = historyLine(clock.date.addingTimeInterval(-100), user: true)
            + historyLine(clock.date.addingTimeInterval(-80))
            + historyLine(clock.date.addingTimeInterval(-60))
        try Data(text.utf8).write(to: file)
        let sampler = AgentSampler(sessions: SessionDirectory(url: sessions), projectsDirectory: projects,
            resolver: ProjectResolver(uid: getuid(), fileExists: { _ in false }),
            scan: { _ in processes }, currentDirectory: { _ in "/Users/test/History" },
            launchEnvironment: { _ in nil }, runHome: sessions.path, now: { clock.date })
        return (sampler, clock, file)
    }

    func testHistoryNowNilWithoutHistory() throws {
        let s = try historySetup()
        let report = try XCTUnwrap(s.sampler.run(keepReport: true).report)
        XCTAssertFalse(report.chats.isEmpty)
        XCTAssertTrue(report.chats.allSatisfy { $0.history == nil })
        XCTAssertNil(AgentsLayout.historyNow(s.clock.date, chats: []))
        XCTAssertNil(AgentsLayout.historyNow(s.clock.date, chats: report.chats))
    }

    func testHistoryNowRoundsToFifteen() throws {
        let s = try historySetup()
        let ids = Set(try XCTUnwrap(s.sampler.run(keepReport: true).report).chats.map(\.id))
        let report = try XCTUnwrap(s.sampler.run(keepReport: true, expanded: ids).report)
        XCTAssertNotNil(report.chats.first?.history)
        let minute: TimeInterval = 1_794_890_040
        XCTAssertEqual(AgentsLayout.historyNow(Date(timeIntervalSince1970: minute + 7), chats: report.chats), minute)
        XCTAssertEqual(AgentsLayout.historyNow(Date(timeIntervalSince1970: minute + 16), chats: report.chats), minute + 15)
    }

    @MainActor
    func testFeedPublishesOnlyOnHistoryNowStep() throws {
        let s = try historySetup()
        let ids = Set(try XCTUnwrap(s.sampler.run(keepReport: true).report).chats.map(\.id))
        // Die echte Systemlast des Rechners schwankt von Lauf zu Lauf und gehört nicht zu dieser Prüfung.
        func steady(_ run: (summary: AgentSummary, report: AgentReport?)) -> AgentReport? {
            var report = run.report
            report?.load = nil
            return report
        }
        let first = s.sampler.run(keepReport: true, expanded: ids)
        let firstReport = try XCTUnwrap(steady(first))
        XCTAssertNotNil(firstReport.chats.first?.history)
        let firstDate = s.clock.date
        s.clock.date.addTimeInterval(2)
        let handle = try FileHandle(forWritingTo: s.file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(historyLine(s.clock.date.addingTimeInterval(-5)).utf8))
        try handle.close()
        let second = s.sampler.run(keepReport: true, expanded: ids)
        XCTAssertEqual(steady(second), steady(first))
        XCTAssertEqual(s.sampler.historyAdvances, 1)
        let secondDate = s.clock.date
        s.clock.date.addTimeInterval(15)
        let third = s.sampler.run(keepReport: true, expanded: ids)
        XCTAssertNotEqual(steady(third)?.chats.first?.history, firstReport.chats.first?.history)
        withView { model, host in
            model.testApplyAgents(summary: first.summary, report: steady(first), now: firstDate)
            let feed = host.rootView.feed
            let count = feed.publishCount
            XCTAssertEqual(feed.state.historyNow, firstDate.timeIntervalSince1970)
            model.testApplyAgents(summary: second.summary, report: steady(second), now: secondDate)
            XCTAssertEqual(feed.publishCount, count)
            model.testApplyAgents(summary: third.summary, report: steady(third), now: s.clock.date)
            XCTAssertEqual(feed.publishCount, count + 1)
            XCTAssertEqual(feed.state.historyNow, firstDate.timeIntervalSince1970 + 15)
            model.testApplyAgents(summary: nil, report: nil, now: s.clock.date)
            XCTAssertNil(feed.state.historyNow)
        }
    }

}
