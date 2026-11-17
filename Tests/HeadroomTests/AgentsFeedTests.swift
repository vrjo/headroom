import XCTest
import Combine
import SwiftUI
import AppKit
@testable import Headroom

final class AgentsFeedTests: XCTestCase {
    private let gib: UInt64 = 1_073_741_824

    private func head(cpu: Double = 41.2, used: UInt64 = 12_025_908_428) -> AgentsHeadValues {
        AgentsHeadValues(ramStep: 14, computeStep: 22, computePercent: cpu,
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
        XCTAssertEqual(feed.state.head.computePercent, 41)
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
            XCTAssertEqual(Share.label(try XCTUnwrap(feed.state.head.computePercent)), label)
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
        XCTAssertEqual(feed.state.head.computePercent, 42)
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
    func testOneSecondHeadValuesDoNotPublish() {
        withView { model, host in
            let feed = host.rootView.feed
            let count = feed.publishCount
            let before = feed.state.head
            for cpu in [12.0, 31.0, 74.0] {
                var sample = model.sample
                sample.free += 100_000_000
                model.testSetHeadSources(cpu: cpu, gpu: 0, sample: sample,
                    steps: DotSteps(ram: 14, cpu: 22, gpu: nil, compute: 22))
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
                steps: DotSteps(ram: 14, cpu: 22, gpu: nil, compute: 22))
            settle()
            XCTAssertEqual(feed.publishCount, count)
            // Die RunLoop kann den echten Sekundentakt ausführen und die Quellen überschreiben.
            // Quelle und simulierter Agententakt bleiben deshalb im selben MainActor-Aufruf.
            model.testSetHeadSources(cpu: 74, gpu: 0, sample: sample,
                steps: DotSteps(ram: 14, cpu: 22, gpu: nil, compute: 22))
            model.testApplyAgents(summary: nil, report: report)
            settle()
            XCTAssertEqual(feed.state.head.computePercent, 74)
            XCTAssertEqual(feed.state.head.usedBytes,
                AgentsHeadValues(ramStep: 14, computeStep: 22, computePercent: 74,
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
}
