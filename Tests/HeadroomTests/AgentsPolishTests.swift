import XCTest
import HeadroomQueryCore
@testable import Headroom

final class AgentsPolishTests: XCTestCase {
    private func chat(kind: AgentChat.Kind = .chat(.claude), status: AgentStatus? = .busy,
                      activity: AgentActivity? = .editing, model: String? = "Sonnet 5.5",
                      effort: String? = "medium") -> AgentChat {
        AgentChat(id: "chat", kind: kind, project: nil, title: "Synthetic", status: status,
                  rootPID: 1, rootStartMicroseconds: 1, memberPIDs: [1], footprint: 0,
                  cpuPercent: 0, activity: activity, model: model.map { ModelInfo(model: $0, effort: effort) })
    }
    private func texts(_ c: AgentChat, expanded: Bool = false) -> [String] {
        AgentsLayout.details(c, cores: 10, sinceMinutes: 12, expanded: expanded)
            .map { $0.map(\.text).joined(separator: " · ") }
    }
    private func summary(_ models: [(ModelAlias, Double)] = [], waited: Double = 0,
                         delegated: Double = 0, paused: Double = 0) -> HistorySummary {
        HistorySummary(models: models.map { ModelMinutes(model: $0.0, effort: nil, seconds: $0.1) },
                       waited: waited, delegated: delegated, paused: paused)
    }
    private func remote(_ tool: String = "claude", status: String? = "busy", model: String? = "opus") -> RemoteAgent {
        RemoteAgent(tool: tool, project: nil, chat: "Synthetic", status: status, ram: nil,
                    cpuPct: nil, procs: nil, model: model, effort: nil, subagents: nil)
    }
    func testDetailThreeVariants() {
        XCTAssertEqual(texts(chat(), expanded: true), [
            "Sonnet 5.5 · medium · Bearbeitet · seit 12 Min.",
            "Sonnet · medium · Bearbeitet · seit 12 Min.", "Sonnet · medium · Bearbeitet"])
        XCTAssertEqual(AgentsLayout.detail(chat(), cores: 10, sinceMinutes: 12, expanded: true), texts(chat(), expanded: true)[0])
    }
    func testDetailAgentsOnlyWhenCollapsed() {
        var c = chat(); c.runningAgents = 2
        XCTAssertEqual(texts(c)[0], "Sonnet 5.5 · medium · Bearbeitet · 2 Agenten aktiv · seit 12 Min.")
        XCTAssertEqual(texts(c, expanded: true), texts(chat(), expanded: true))
    }
    func testDetailNoPlaceholder() {
        var c = chat(kind: .chat(.codex), status: nil, activity: nil, model: nil)
        c.runCount = 1
        XCTAssertEqual(AgentsLayout.detail(c, cores: 10), "1 Agent aktiv")
        c.runCount = 0
        XCTAssertEqual(AgentsLayout.detail(c, cores: 10), "")
        XCTAssertEqual(AgentsLayout.details(c, cores: 10), [[], [], []])
    }
    func testDetailWaitingEmphasized() {
        for (activity, text) in [(AgentActivity.waitingForUser, "Wartet auf dich"), (.asking, "Fragt dich")] {
            for parts in AgentsLayout.details(chat(activity: activity), cores: 10) {
                XCTAssertEqual(parts.filter(\.emphasized), [DetailPart(text: text, emphasized: true)])
            }
        }
        XCTAssertTrue(AgentsLayout.details(chat(), cores: 10).flatMap { $0 }.allSatisfy { !$0.emphasized })
    }
    func testDetailChildShareOnlyInFirstTwo() {
        var c = chat(); c.childCPUPercent = 50
        let variants = AgentsLayout.details(c, cores: 10)
        XCTAssertTrue(variants[0].contains(DetailPart(text: "5 %")))
        XCTAssertTrue(variants[1].contains(DetailPart(text: "5 %")))
        XCTAssertFalse(variants[2].contains(DetailPart(text: "5 %")))
        c.activity = nil
        XCTAssertFalse(AgentsLayout.details(c, cores: 10).flatMap { $0 }.contains(DetailPart(text: "5 %")))
    }
    func testDetailLeftRunning() {
        var c = chat(kind: .leftRunning); c.runningAgents = 2; c.childCPUPercent = 50
        XCTAssertEqual(texts(c), Array(repeating: "Läuft weiter · kein Chat verbunden", count: 3))
    }
    func testDetailModelWithoutEffort() {
        XCTAssertEqual(texts(chat(model: "Opus 5.5", effort: nil))[1], "Opus · Bearbeitet · seit 12 Min.")
    }
    func testSummaryLinesThreeVariants() {
        let s = summary([(.fable, 540), (.opus, 1560), (.sonnet, 720)], waited: 480, paused: 300)
        XCTAssertEqual(HistoryText.summaryLines(s), [
            "Fable 9 Min. · Opus 26 Min. · Sonnet 12 Min. · auf dich gewartet 8 Min. · pausiert 5 Min.",
            "Fable 9 · Opus 26 · Sonnet 12 Min. · gewartet 8 Min.", "Opus 26 · Sonnet 12 Min. · gewartet 8 Min."])
    }
    func testSummaryLinesDelegatedKept() {
        let lines = HistoryText.summaryLines(summary([(.opus, 60)], delegated: 240))
        XCTAssertEqual(lines[1], "Opus 1 Min. · delegiert 4 Min.")
        XCTAssertEqual(lines[2], "Opus 1 Min.")
    }
    func testSummaryLinesTopTwoInAppearanceOrder() {
        XCTAssertEqual(HistoryText.summaryLines(summary([(.haiku, 180), (.opus, 1560), (.sonnet, 720)]))[2], "Opus 26 · Sonnet 12 Min.")
        let s = summary([(.haiku, 60), (.opus, 120), (.sonnet, 120), (.haiku, 60), (.other, 0)])
        XCTAssertEqual(HistoryText.summaryLines(s)[2], "Haiku 2 · Opus 2 Min.")
    }
    func testSummaryLinesShortAndLong() {
        XCTAssertEqual(HistoryText.summaryLines(summary([(.opus, 30), (.sonnet, 4500)]))[1], "Opus <1 · Sonnet 75 Min.")
    }
    func testSummaryLinesEmptyAndPausedOnly() {
        XCTAssertEqual(HistoryText.summaryLines(summary()), Array(repeating: "Keine Aktivität in der letzten Stunde", count: 3))
        XCTAssertEqual(HistoryText.summaryLines(summary(paused: 300)), Array(repeating: "pausiert 5 Min.", count: 3))
    }
    func testHeaderTextDropsZeros() {
        for (c, a, w, text) in [(0,3,0,"3 Agenten aktiv"), (0,0,0,"Keine Agenten aktiv"),
            (2,0,0,"2 Chats aktiv"), (1,0,0,"1 Chat aktiv"), (0,0,1,"1 wartet auf dich"),
            (1,1,1,"1 Chat · 1 Agent aktiv · 1 wartet auf dich")] {
            XCTAssertEqual(AgentsCount(chats: c, agents: a, waiting: w).text, text)
        }
    }
    func testChatDotTone() {
        XCTAssertEqual(AgentsLayout.chatDot(chat(model: "Opus 5.5")), .working(.model(.opus)))
        for model in [nil, "Foo 1"] { XCTAssertEqual(AgentsLayout.chatDot(chat(model: model)), .working(.tool(.claude))) }
        XCTAssertEqual(AgentsLayout.chatDot(chat(kind: .chat(.codex), status: nil)), .working(.tool(.codex)))
        XCTAssertEqual(AgentsLayout.chatDot(chat(kind: .chat(.agy))), .working(.tool(.agy)))
        for a in [AgentActivity.waitingForUser, .asking] {
            XCTAssertEqual(AgentsLayout.chatDot(chat(status: .idle, activity: a)), .waiting)
            XCTAssertEqual(AgentsLayout.chatDot(chat(activity: a)), .working(.model(.sonnet)))
        }
        XCTAssertEqual(AgentsLayout.chatDot(chat(status: .idle, activity: nil)), .idle)
        XCTAssertEqual(AgentsLayout.chatDot(chat(kind: .leftRunning)), .leftRunning)
    }
    func testRemoteDotTone() {
        XCTAssertEqual(AgentsLayout.remoteDot(remote()), .working(.model(.opus)))
        for tool in ["codex", "unknown"] { XCTAssertEqual(AgentsLayout.remoteDot(remote(tool)), .working(.tool(.codex))) }
        XCTAssertEqual(AgentsLayout.remoteDot(remote(status: "waiting")), .waiting)
        XCTAssertEqual(AgentsLayout.remoteDot(remote(status: nil)), .idle)
    }
}
