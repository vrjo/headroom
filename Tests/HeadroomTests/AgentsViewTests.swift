import XCTest
import SwiftUI
import AppKit
@testable import Headroom

final class AgentsViewTests: XCTestCase {
    private func mib(_ value: UInt64) -> UInt64 { value * 1_048_576 }

    private func chat(_ index: Int) -> AgentChat {
        AgentChat(id: "chat-\(index)", kind: .chat(.claude),
                  project: AgentProject(path: "/Users/test/project\(index)", name: "project\(index)"),
                  title: "Title \(index)", status: index % 2 == 0 ? .busy : .idle,
                  rootPID: pid_t(100 + index), rootStartMicroseconds: 1, memberPIDs: [pid_t(100 + index)],
                  footprint: mib(UInt64(100 + index * 10)), cpuPercent: Double(index))
    }

    private func section(chats: Int?, apps: [AgentApp] = []) -> AgentHostSection {
        AgentHostSection(
            id: "local", name: "This Mac", isLocal: true, ramStep: 10, computeStep: 4,
            computePercent: 12, usedBytes: 11 * 1_073_741_824, totalBytes: 16 * 1_073_741_824,
            watts: 33, cores: 10,
            report: chats.map { count in AgentReport(chats: (0..<count).map(chat), apps: apps) })
    }

    @MainActor
    private func height(_ section: AgentHostSection, rows: Int,
                        ceiling: Double = .greatestFiniteMagnitude) -> CGFloat {
        let view = AgentsDashboard(sections: [section], sort: .memory,
                                   reserve: AgentsReserve(rows: rows, appsLine: true), listCeiling: ceiling)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = [.intrinsicContentSize]
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 384, height: 800),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return host.intrinsicContentSize.height
    }

    /// „Kein Springen“: Die Höhe folgt allein der Reserve, nicht der Zahl der Chats.
    @MainActor
    func testHeightDependsOnlyOnReserve() {
        let apps = [AgentApp(name: "Claude", memberPIDs: [9], footprint: mib(300), cpuPercent: 0)]
        let three = height(section(chats: 3, apps: apps), rows: 12)
        let twelve = height(section(chats: 12, apps: apps), rows: 12)
        let none = height(section(chats: 0), rows: 12)
        let waiting = height(section(chats: nil), rows: 12)
        XCTAssertGreaterThan(three, 100)
        XCTAssertEqual(twelve, three, accuracy: 0.5)
        XCTAssertEqual(none, three, accuracy: 0.5)
        XCTAssertEqual(waiting, three, accuracy: 0.5)
        XCTAssertLessThan(height(section(chats: 3, apps: apps), rows: 3), three)
    }

    /// Jede Zeile ist 40 pt hoch.
    @MainActor
    func testRowIsFortyPoints() {
        let apps = [AgentApp(name: "Claude", memberPIDs: [9], footprint: mib(300), cpuPercent: 0)]
        let four = height(section(chats: 3, apps: apps), rows: 4)
        let three = height(section(chats: 3, apps: apps), rows: 3)
        XCTAssertEqual(four - three, 40, accuracy: 0.5)
    }

    /// Ab dem Deckel scrollt die Liste: 12 Chats unter Deckel 200 sind so hoch wie fünf Plätze.
    @MainActor
    func testListStopsAtCeiling() {
        let apps = [AgentApp(name: "Claude", memberPIDs: [9], footprint: mib(300), cpuPercent: 0)]
        let capped = height(section(chats: 12, apps: apps), rows: 12, ceiling: 200)
        XCTAssertEqual(capped, height(section(chats: 3, apps: apps), rows: 5), accuracy: 0.5)
        XCTAssertLessThan(capped, height(section(chats: 12, apps: apps), rows: 12))
    }
}
