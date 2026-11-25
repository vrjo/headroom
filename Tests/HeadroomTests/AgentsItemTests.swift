import XCTest
import AppKit
@testable import Headroom

final class AgentsItemTests: XCTestCase {
    func testDeviceCountsAndUnknownState() {
        XCTAssertEqual(AIItemImage.text(nil), "AI –|–")
        XCTAssertEqual(AIItemImage.text(AIWorking(chats: 1, subagents: 1, remote: 0)), "AI 2|0")
        XCTAssertEqual(AIItemImage.text(AIWorking(chats: 5, subagents: 0, remote: 7)), "AI 5|7")
        XCTAssertEqual(AIItemImage.text(AIWorking(chats: 0, subagents: 0)), "AI 0|–")
        let onPro = AIWorking(chats: 2, subagents: 0, remote: 3, localIsPro: true)
        XCTAssertEqual(AIItemImage.text(onPro), "AI 3|2")
        XCTAssertTrue(AIItemImage.tooltip(onPro).contains("Air 3 · Pro 2"))
        XCTAssertTrue(AIItemImage.tooltip(AIWorking(chats: 2, subagents: 0, remote: 1)).contains("Pro 1"))
    }

    func testUnavailablePeerDashAndTooltip() {
        var working = AIWorking(chats: 1, subagents: 0, peerUnreachable: true)
        XCTAssertEqual(AIItemImage.text(working), "AI 1|–")
        XCTAssertEqual(AIItemImage.tooltip(working), "AI agents · Air 1 · Pro nicht erreichbar")
        working.localIsPro = true
        XCTAssertEqual(AIItemImage.text(working), "AI –|1")
        working.showPeerWhenUnavailable = false
        XCTAssertEqual(AIItemImage.text(working), "AI 1")
        working.remote = 0
        XCTAssertEqual(AIItemImage.text(working), "AI 0|1")
    }

    func testAttachedRemoteJobCountsOnlyOnItsHost() {
        let job = SoloActivity.Job(id:"job", project:"Demo", card:"K1", role:"neon",
                                   model:"gemini", effort:"high", host:"mbp", pid:1)
        let helper = AgentChat(id:"generic", kind:.chat(.codex), project:nil, title:"Test runner",
            status:nil, rootPID:2, rootStartMicroseconds:0, memberPIDs:[2], footprint:10, cpuPercent:120,
            activity:.testing)
        var main = AgentChat(id:"main", kind:.chat(.codex), project:nil, title:"Demo", status:.busy,
            rootPID:0, rootStartMicroseconds:0, memberPIDs:[], footprint:0, cpuPercent:0)
        main.desktopURL = URL(string:"codex://threads/demo")
        main.runningAgents = 1
        main.subagents = [SubagentInfo(id:"job", type:"Neon", description:"", tool:.agy)]
        let counts = AgentsCounting.deviceCounts(AgentReport(chats:[helper,main], apps:[], soloJobs:[job]), now:0, localDevice: "Air")
        XCTAssertEqual(counts.local,1)
        XCTAssertEqual(counts.peer,1)
        XCTAssertFalse(AgentsCounting.liveChat(helper, at:0))
    }

    @MainActor
    func testImageTracksCurrentTextWidth() {
        let one = AIWorking(chats: 3, subagents: 0, remote: 0)
        let two = AIWorking(chats: 12, subagents: 0, remote: 34)
        XCTAssertEqual(AIItemImage.text(two), "AI 12|34")
        XCTAssertLessThan(AIItemImage.image(one).size.width, AIItemImage.image(two).size.width)
        XCTAssertLessThan(AIItemImage.image(nil).size.width, AIItemImage.image(two).size.width)
        let font = MenuBarImages.font(ofSize: MenuBarImages.singleLineSize)
        for working in [one, two, nil, AIWorking(chats: 9, subagents: 0)] {
            let measured = MenuBarImages.width(of: AIItemImage.text(working), attributes: [.font: font])
            XCTAssertEqual(AIItemImage.image(working).size.width, ceil(measured) + 2)
        }
    }

    @MainActor
    func testStatusItemLengthMatchesImage() throws {
        guard CGMainDisplayID() != 0 else { throw XCTSkip("The status bar requires a WindowServer display.") }
        _ = NSApplication.shared
        let one = AIWorking(chats: 3, subagents: 0, remote: 0)
        let two = AIWorking(chats: 12, subagents: 0, remote: 34)
        let statusBar = NSStatusBar.system
        let item = statusBar.statusItem(withLength: 80)
        defer { statusBar.removeStatusItem(item) }
        for working in [one, two, nil, one] {
            AIItemImage.apply(working, to: item)
            let width = AIItemImage.image(working).size.width
            XCTAssertEqual(item.length, width)
            XCTAssertEqual(item.button?.image?.size.width, width)
        }
    }

}
