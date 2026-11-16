import XCTest
@testable import Headroom

/// M-A1e K1a: Sollwerte für Modellname, Stufe und die Modell-Zeile im Transkript-Ende (E20, E21).
/// Alles synthetisch: Zeilen entstehen im Speicher, kein Dateizugriff.
final class AgentWorkTests: XCTestCase {
    // MARK: Hilfen

    private func line(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    private func user() -> String {
        line(["type": "user", "message": ["role": "user", "content": "synthetic"]])
    }

    /// assistant-Zeile; effort nil = Feld fehlt.
    private func assistant(_ model: String, effort: Any? = nil, sidechain: Bool? = nil) -> String {
        let content: [[String: Any]] = [["type": "text", "text": "synthetic"]]
        let message: [String: Any] = ["model": model, "role": "assistant", "stop_reason": "tool_use", "content": content]
        var object: [String: Any] = ["type": "assistant", "message": message]
        if let effort { object["effort"] = effort }
        if let sidechain { object["isSidechain"] = sidechain }
        return line(object)
    }

    private func model(_ lines: [String], start: Bool = true) -> ModelInfo? {
        AgentActivityRules.model(tail: Data(lines.joined().utf8), fromFileStart: start)
    }

    // MARK: Tests

    func testModelNameFromIDs() {
        XCTAssertEqual(ModelName.display("claude-opus-5-5"), "Opus 5.5")
        XCTAssertEqual(ModelName.display("claude-fable-5-2"), "Fable 5.2")
        XCTAssertEqual(ModelName.display("claude-haiku-4-5-20251001"), "Haiku 4.5")
        XCTAssertEqual(ModelName.display("claude-opus-4"), "Opus 4")
        XCTAssertEqual(ModelName.display("sonnet"), "Sonnet")
        XCTAssertEqual(ModelName.display("opus"), "Opus")
        let rejected: [String?] = ["<synthetic>", "inherit", "default", "gpt-5", "claude-opus-5-5-x",
                                   "claude-OPUS-5-5", "", nil, String(repeating: "a", count: 200)]
        for raw in rejected {
            XCTAssertNil(ModelName.display(raw), "sollte nil sein: \(raw ?? "nil")")
        }
    }

    func testEffortValues() {
        for value in ["low", "medium", "high", "xhigh", "max"] {
            XCTAssertEqual(ModelName.effort(value), value)
        }
        let rejected: [Any?] = ["HIGH", "turbo", "", 3, nil]
        for raw in rejected {
            XCTAssertNil(ModelName.effort(raw), "sollte nil sein: \(String(describing: raw))")
        }
    }

    func testModelText() {
        XCTAssertEqual(ModelName.text(ModelInfo(model: "Opus 5.5", effort: "high")), "Opus 5.5 · high")
        XCTAssertEqual(ModelName.text(ModelInfo(model: "Opus 5.5", effort: nil)), "Opus 5.5")
        XCTAssertNil(ModelName.text(ModelInfo(model: nil, effort: "high")))
        XCTAssertNil(ModelName.text(nil))
    }

    func testLastAssistantLineWins() {
        let info = model([assistant("claude-opus-5-5", effort: "high"), assistant("claude-sonnet-5-5", effort: "low")])
        XCTAssertEqual(info, ModelInfo(model: "Sonnet 5.5", effort: "low"))
    }

    func testSyntheticSkipped() {
        let info = model([assistant("claude-opus-5-5", effort: "high"), assistant("<synthetic>")])
        XCTAssertEqual(info, ModelInfo(model: "Opus 5.5", effort: "high"))
    }

    func testNoRealAssistantIsNil() {
        XCTAssertNil(model([user(), assistant("<synthetic>")]))
        XCTAssertNil(AgentActivityRules.model(tail: Data(), fromFileStart: true))
        // Gegenprobe: dieselben Zeilen mit einer echten assistant-Zeile davor haben ein Modell.
        XCTAssertEqual(model([assistant("claude-opus-5-5"), user(), assistant("<synthetic>")])?.model, "Opus 5.5")
    }

    func testEffortMissingOrBroken() {
        XCTAssertEqual(model([assistant("claude-opus-5-5")]), ModelInfo(model: "Opus 5.5", effort: nil))
        XCTAssertEqual(model([assistant("claude-opus-5-5", effort: 5)]), ModelInfo(model: "Opus 5.5", effort: nil))
    }

    func testCutFirstLineIgnored() {
        let lines = [assistant("claude-opus-5-5", effort: "high")]
        XCTAssertNil(model(lines, start: false))
        // Gegenprobe: mit Dateianfang ist dieselbe Zeile vollständig und zählt.
        XCTAssertEqual(model(lines, start: true)?.model, "Opus 5.5")
    }

    func testSidechainIgnored() {
        let info = model([assistant("claude-opus-5-5", effort: "high"),
                          assistant("claude-sonnet-5-5", effort: "low", sidechain: true)])
        XCTAssertEqual(info, ModelInfo(model: "Opus 5.5", effort: "high"))
    }

    func testAgentDescriptionClean() {
        XCTAssertEqual(AgentActivityRules.agentDescription("a\u{7}b\u{1B}c"), "abc")
        XCTAssertEqual(AgentActivityRules.agentDescription(String(repeating: "x", count: 500)),
                       String(repeating: "x", count: 40))
        XCTAssertEqual(AgentActivityRules.agentDescription(nil), "")
    }
}
