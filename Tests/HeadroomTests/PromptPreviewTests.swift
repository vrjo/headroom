import XCTest
import ProcessCore
import HeadroomQueryCore
@testable import Headroom

final class PromptPreviewTests: XCTestCase {
    private func setup() throws -> (sampler: AgentSampler, report: AgentReport, chat: AgentChat, file: URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sessions = base.appendingPathComponent("sessions")
        let projects = base.appendingPathComponent("projects")
        let folder = projects.appendingPathComponent("-Users-test-Preview")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let procStart = "Sat Nov 14 20:49:20 2026"
        let start = try XCTUnwrap(SessionFile.procStartSeconds(procStart)) * 1_000_000
        let process = ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: 7000, startedAtMicroseconds: start),
            ppid: 1, uid: getuid(), name: "claude", path: "/usr/local/bin/claude",
            cwd: "/Users/test/Preview", footprint: 10, cpuPercent: 1)
        try Data("{\"pid\":7000,\"procStart\":\"\(procStart)\",\"status\":\"busy\",\"sessionId\":\"s-preview\"}".utf8)
            .write(to: sessions.appendingPathComponent("7000.json"))
        let file = folder.appendingPathComponent("s-preview.jsonl")
        let text = "{\"type\":\"user\",\"timestamp\":\"2026-11-17T06:00:00Z\",\"message\":{\"content\":\"Plane die Karten für K3 sk-FAKE0000000000000000\"}}\n"
            + "{\"type\":\"assistant\",\"timestamp\":\"2026-11-17T06:00:20Z\",\"message\":{\"model\":\"claude-opus-4-6\"}}\n"
            + "{\"type\":\"user\",\"timestamp\":\"2026-11-17T06:00:40Z\",\"message\":{\"content\":\"Erfinde einen blauen Mond\"}}\n"
        try Data(text.utf8).write(to: file)
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-17T06:01:00Z"))
        let sampler = AgentSampler(sessions: SessionDirectory(url: sessions), projectsDirectory: projects,
            resolver: ProjectResolver(uid: getuid(), fileExists: { _ in false }), scan: { _ in [process] },
            currentDirectory: { _ in "/Users/test/Preview" }, launchEnvironment: { _ in nil }, now: { now })
        let initial = try XCTUnwrap(sampler.run(keepReport: true).report)
        let id = try XCTUnwrap(initial.chats.first?.id)
        let report = try XCTUnwrap(sampler.run(keepReport: true, expanded: [id]).report)
        let chat = try XCTUnwrap(report.chats.first)
        XCTAssertNotNil(chat.history)
        return (sampler, report, chat, file)
    }

    private func checkPositive(_ sampler: AgentSampler, chatID: String) {
        XCTAssertTrue(sampler.promptPreview(chatID: chatID, offset: 0) == "Plane die Karten für K3 [redacted]")
        XCTAssertEqual(sampler.promptReads, 1)
    }

    func testPreviewForKnownOffset() throws {
        let s = try setup()
        let sessionReads = s.sampler.sessionFileReads
        checkPositive(s.sampler, chatID: s.chat.id)
        XCTAssertEqual(s.sampler.sessionFileReads, sessionReads)
        let last = try XCTUnwrap(s.chat.history?.lastPrompt)
        XCTAssertTrue(s.sampler.promptPreview(chatID: s.chat.id, offset: last) == "Erfinde einen blauen Mond")
        XCTAssertEqual(s.sampler.promptReads, 2)
        _ = s.sampler.promptPreview(chatID: s.chat.id, offset: 0)
        XCTAssertEqual(s.sampler.promptReads, 3)
    }

    func testUnknownOffsetReadsNothing() throws {
        let s = try setup()
        XCTAssertTrue(s.sampler.promptPreview(chatID: s.chat.id, offset: 1) == nil)
        XCTAssertTrue(s.sampler.promptPreview(chatID: "unknown", offset: 0) == nil)
        XCTAssertTrue(s.sampler.promptPreview(chatID: s.chat.id, offset: -1) == nil)
        XCTAssertEqual(s.sampler.promptReads, 0)
        checkPositive(s.sampler, chatID: s.chat.id)
    }

    func testOffsetBeyondReadOffsetRefused() throws {
        let s = try setup()
        // Doppelschutz: Die Bereichsgrenze und die Prüfung auf gemerkte Eingabestellen
        // lehnen diese Offsets beide ab. historyCache ist private(set), HistoryEntry
        // ein Werttyp; eine Änderung seiner Kopie erreicht den Sampler nicht.
        // Eine gemerkte Stelle >= readOffset lässt sich deshalb ohne verbotenen
        // Testzugang nicht herstellen. Die Bereichsbedingung ist hier dokumentiert,
        // aber durch diesen Test nicht unabhängig von der Stellenprüfung abgesichert.
        let end = try XCTUnwrap(s.sampler.historyCache[s.chat.id]?.cursor.readOffset)
        XCTAssertGreaterThan(end, 0)
        XCTAssertTrue(s.sampler.promptPreview(chatID: s.chat.id, offset: end) == nil)
        XCTAssertTrue(s.sampler.promptPreview(chatID: s.chat.id, offset: end + 100) == nil)
        XCTAssertEqual(s.sampler.promptReads, 0)
        checkPositive(s.sampler, chatID: s.chat.id)
    }

    func testClosedEntryRefused() throws {
        let s = try setup()
        s.sampler.dropTranscripts()
        XCTAssertNotNil(s.sampler.historyCache[s.chat.id]?.closedAt)
        XCTAssertTrue(s.sampler.promptPreview(chatID: s.chat.id, offset: 0) == nil)
        XCTAssertEqual(s.sampler.promptReads, 0)
        _ = s.sampler.run(keepReport: true, expanded: [s.chat.id])
        checkPositive(s.sampler, chatID: s.chat.id)
    }

    @MainActor
    func testAllowedNeedsAllFour() {
        // Verdrahtung in agentPromptPreview: setting = agentsPromptOnHover,
        // dashboardOpen = agentsDashboardOpen, readsTranscripts =
        // agentCadence.readsTranscripts, showAIItem = showAIItem; danach ausschließlich
        // agentSampler?.promptPreview(chatID: chatID, offset: offset).
        // MonitorModel.init und agentSampler sind privat; vorhandene Testhilfen
        // erlauben weder einen synthetischen Sampler noch dessen Aufrufzähler.
        // Ein nil für einen unbekannten Chat wäre auch ohne Wächter grün und somit
        // keine Positivkontrolle der Modellverdrahtung. Ohne neue Produktions-API:
        // dokumentiert, K10-Test prüft die Verdrahtung mit.
        for bits in 0..<16 {
            let setting = bits & 1 != 0
            let dashboard = bits & 2 != 0
            let reads = bits & 4 != 0
            let shown = bits & 8 != 0
            XCTAssertEqual(MonitorModel.promptPreviewAllowed(setting: setting, dashboardOpen: dashboard,
                readsTranscripts: reads, showAIItem: shown), bits == 15)
        }
        // Benannte Sperren: Schalter aus, Dashboard zu, Board verdeckt, AI-Item aus.
        XCTAssertFalse(MonitorModel.promptPreviewAllowed(setting: false, dashboardOpen: true, readsTranscripts: true, showAIItem: true))
        XCTAssertFalse(MonitorModel.promptPreviewAllowed(setting: true, dashboardOpen: false, readsTranscripts: true, showAIItem: true))
        XCTAssertFalse(MonitorModel.promptPreviewAllowed(setting: true, dashboardOpen: true, readsTranscripts: false, showAIItem: true))
        XCTAssertFalse(MonitorModel.promptPreviewAllowed(setting: true, dashboardOpen: true, readsTranscripts: true, showAIItem: false))
        XCTAssertTrue(MonitorModel.promptPreviewAllowed(setting: true, dashboardOpen: true, readsTranscripts: true, showAIItem: true))
    }

    @MainActor
    func testSettingDefaultsOn() throws {
        let name = "PromptPreviewTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(MonitorModel.promptOnHoverSetting(defaults: defaults))
        MonitorModel.savePromptOnHover(false, defaults: defaults)
        XCTAssertFalse(MonitorModel.promptOnHoverSetting(defaults: try XCTUnwrap(UserDefaults(suiteName: name))))
        MonitorModel.savePromptOnHover(true, defaults: defaults)
        XCTAssertTrue(MonitorModel.promptOnHoverSetting(defaults: defaults))
    }

    @MainActor
    func testSettingReachesFeed() throws {
        let name = "PromptPreviewTests.Feed.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = MonitorModel.shared
        let previous = model.agentsPromptOnHover
        let stored = UserDefaults.standard.object(forKey: "agentsPromptOnHover")
        defer {
            model.agentsPromptOnHover = previous
            UserDefaults.standard.set(stored, forKey: "agentsPromptOnHover")
            model.testSetDashboardOpen(false, board: false)
        }
        model.testSetDashboardOpen(true, board: true)
        MonitorModel.savePromptOnHover(true, defaults: defaults)
        model.agentsPromptOnHover = MonitorModel.promptOnHoverSetting(defaults: defaults)
        XCTAssertTrue(model.agentsFeed.state.promptOnHover)
        MonitorModel.savePromptOnHover(false, defaults: defaults)
        model.agentsPromptOnHover = MonitorModel.promptOnHoverSetting(defaults: defaults)
        XCTAssertFalse(model.agentsFeed.state.promptOnHover)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "agentsPromptOnHover"))
    }

    func testNotStoredAnywhere() throws {
        struct Holder { let text: String }
        let s = try setup()
        let preview = s.sampler.promptPreview(chatID: s.chat.id, offset: 0)
        XCTAssertEqual(s.sampler.promptReads, 1)
        let returned = try XCTUnwrap(preview)
        let input = "Plane die Karten für K3 sk-FAKE0000000000000000"
        let fragment = "Plane die Karten für K3"
        // Dieselbe Hilfe muss verschachtelten Text und den Vorschauwert finden.
        XCTAssertTrue(strings(in: Holder(text: input)).contains(input))
        XCTAssertTrue(strings(in: Holder(text: returned)).contains(returned))
        XCTAssertTrue(strings(in: returned).contains(returned))
        XCTAssertTrue(strings(in: returned).contains { $0.contains(fragment) })
        // Auch einen nur bis zum nächsten Lauf gehaltenen Ergebnis-Cache erkennen.
        let afterPreview = strings(in: s.sampler)
        XCTAssertFalse(afterPreview.contains {
            $0.contains(input) || $0.contains(returned) || $0.contains(fragment)
                || $0.contains("sk-FAKE0000000000000000")
        })
        let report = try XCTUnwrap(s.sampler.run(keepReport: true, expanded: [s.chat.id]).report)
        var feed = AgentsFeedState()
        feed.report = report
        let entry = try XCTUnwrap(s.sampler.historyCache[s.chat.id])
        // Mirror prüft gespeicherte Felder; Inhalte eingefangener Closures bleiben unsichtbar.
        for value: Any in [feed, report, entry, s.sampler] {
            let values = strings(in: value)
            XCTAssertFalse(values.contains {
                $0.contains(input) || $0.contains(returned) || $0.contains(fragment)
                    || $0.contains("sk-FAKE0000000000000000")
            })
        }
    }

    func testQueryOutputWithoutPrompt() throws {
        let s = try setup()
        let preview = try XCTUnwrap(s.sampler.promptPreview(chatID: s.chat.id, offset: 0))
        XCTAssertEqual(s.sampler.promptReads, 1)
        XCTAssertTrue(strings(in: preview).contains(preview))
        let result = QueryState.agents(report: s.report)
        let data = QueryResponse(host: "test", at: 0, system: nil, agents: result.agents, apps: result.apps).encoded()
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("claude"))
        XCTAssertFalse(json.contains(preview))
        XCTAssertFalse(json.contains("Plane die Karten für K3"))
        XCTAssertFalse(json.contains("sk-FAKE0000000000000000"))
    }
}
