import AppKit
import SQLite3
import SwiftUI
import XCTest
@testable import Headroom

final class SoloPhaseBadgeRenderTests: XCTestCase {
    @MainActor
    func testChatAndTimelinePairBadgesByWorkerID() throws {
        let (first, second, image, finished, now) = try fixture()
        XCTAssertEqual(first.soloTaskBadges.map(\.id), ["solo:plan", "solo:build", "solo:finished"])
        XCTAssertEqual(second.soloTaskBadges.map(\.id), ["solo:review"])
        XCTAssertEqual(first.model?.model, "Sol")
        XCTAssertEqual(second.model?.model, "Sol")

        let firstTimeline = timeline(chat: first, now: now)
        let secondTimeline = timeline(chat: second, now: now)
        let firstLanes = try XCTUnwrap(firstTimeline.history?.lanes)
        let secondLanes = try XCTUnwrap(secondTimeline.history?.lanes)
        let plan = try XCTUnwrap(firstLanes.first { $0.agentID == "solo:plan" })
        let build = try XCTUnwrap(firstLanes.first { $0.agentID == "solo:build" })
        let review = try XCTUnwrap(secondLanes.first { $0.agentID == "solo:review" })
        XCTAssertEqual(plan.trackLabel, "Astra M")
        XCTAssertEqual(build.trackLabel, plan.trackLabel)
        XCTAssertEqual(review.trackLabel, plan.trackLabel)
        XCTAssertEqual(firstTimeline.workerBadge(for: plan)?.phaseLetter, "P")
        XCTAssertEqual(firstTimeline.workerBadge(for: build)?.phaseLetter, "U")
        XCTAssertEqual(secondTimeline.workerBadge(for: review)?.phaseLetter, "R")
        XCTAssertNil(firstTimeline.workerBadge(for: review))
        XCTAssertNil(secondTimeline.workerBadge(for: plan))
        var stoppedPlan = plan
        stoppedPlan.running = false
        XCTAssertNil(firstTimeline.workerBadge(for: stoppedPlan))
        XCTAssertFalse(firstLanes.contains { $0.agentID == image.id })
        XCTAssertFalse(secondLanes.contains { $0.agentID == image.id })
        XCTAssertNil(firstTimeline.mainWorkerBadge)

        XCTAssertEqual(timeline(worker: image, now: now).mainWorkerBadge?.phaseLetter, "B")
        XCTAssertNil(timeline(worker: finished, now: now).mainWorkerBadge)
        XCTAssertNil(finished.taskBadge)
        var changed = firstTimeline
        changed.workerBadges = []
        XCTAssertNotEqual(firstTimeline, changed)
        let imageTimeline = timeline(worker: image, now: now)
        changed = imageTimeline
        changed.mainWorkerBadge = nil
        XCTAssertNotEqual(imageTimeline, changed)
    }

    func testPhaseLettersModelLabelsAndDetails() {
        let examples: [(SoloTaskPhase, String, String)] = [
            (.plan, "P", "Planung"), (.build, "U", "Umsetzung"), (.review, "R", "Review"),
            (.image, "B", "Bildprüfung"), (.test, "T", "Test")
        ]
        for (phase, letter, title) in examples {
            let badge = SoloTaskBadge(id: "solo:sample", modelInfo: ModelInfo(model: "Sonnet 4.6", effort: "high"),
                                      phase: phase, topic: "Navigation", help: nil)
            XCTAssertEqual(badge.phaseLetter, letter)
            XCTAssertEqual(badge.shortModelLabel, "Sonnet H")
            XCTAssertEqual(badge.phaseDetails, "Sonnet 4.6 · high · \(title) · Navigation")
        }
        let badge = SoloTaskBadge(id: "solo:astra", modelInfo: ModelInfo(model: "Astra", effort: "medium"),
                                  phase: .test, topic: nil, help: nil)
        XCTAssertEqual(badge.shortModelLabel, "Astra M")
        XCTAssertEqual(badge.phaseDetails, "Astra · medium · Test")
    }

    @MainActor
    func testRenderNarrowPopover() throws {
        guard let output = ProcessInfo.processInfo.environment["HEADROOM_SNAPSHOTS"] else {
            throw XCTSkip("Set HEADROOM_SNAPSHOTS to render snapshots.")
        }
        let (first, second, image, _, now) = try fixture()
        _ = NSApplication.shared
        let report = AgentReport(chats: [first, second], apps: [])
        let section = AgentHostSection(id: "local", name: "This Mac", isLocal: true, ramStep: nil, cpuStep: nil,
            deviceLoad: nil, usedBytes: nil, totalBytes: nil, watts: nil, cores: 8, report: report)
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let layouts: [(name: String, width: CGFloat, expanded: Set<String>)] = [
            ("collapsed", 360, []), ("expanded", 360, [first.id]), ("compact", 240, [])
        ]
        for (name, width, expanded) in layouts {
            let rows = AgentsLayout.rows(report.chats, groups: [:], expanded: expanded, frozen: nil) + [.solo(image)]
            let view = AgentHostSectionView(section: section, groups: [:], historyNow: now,
                expanded: expanded, reserve: AgentsReserve(rows: 1), allRows: (rows, 0), compact: true)
                .frame(width: width)
                .background(Nebula.void)
                .environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            window.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.width, width)
            let raster = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: raster)
            let data = try XCTUnwrap(raster.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: output).appendingPathComponent("solo-phase-\(name).png"))
        }
    }

    @MainActor
    private func timeline(chat: AgentChat? = nil, worker: SoloWorker? = nil, now: TimeInterval) -> AgentsTimelineRow {
        AgentHistoryDetail(chat: chat, now: now, minutes: .constant(5), promptOnHover: false,
            promptPreview: { _, _ in nil }, dismiss: {}, worker: worker).timelineRow(at: now)
    }

    private func fixture() throws -> (AgentChat, AgentChat, SoloWorker, SoloWorker, TimeInterval) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let codex = home.appendingPathComponent(".codex")
        let rollouts = codex.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: rollouts, withIntermediateDirectories: true)
        let firstID = UUID().uuidString
        let secondID = UUID().uuidString
        let first = rollouts.appendingPathComponent("rollout-\(firstID).jsonl")
        let second = rollouts.appendingPathComponent("rollout-\(secondID).jsonl")
        let now: TimeInterval = 1_794_000_000
        let timestamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: now - 60))
        let turn = """
            {"timestamp":"\(timestamp)","type":"event_msg","payload":{"type":"task_started"}}

            """
        for file in [first, second] { try Data(turn.utf8).write(to: file) }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(codex.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE threads(id, name, title, model, reasoning_effort, cwd, archived, originator, source, thread_source, updated_at, rollout_path, agent_nickname);
            CREATE TABLE thread_spawn_edges(parent_thread_id, child_thread_id, status);
            INSERT INTO threads VALUES
                ('\(firstID)','Navigation Main','','sol','high','/Navigation',0,'Codex Desktop','vscode','user',2,'\(first.path)',NULL),
                ('\(secondID)','Search Main','','sol','medium','/Search',0,'Codex Desktop','vscode','user',1,'\(second.path)',NULL);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        func job(_ id: String, _ phase: SoloTaskPhase, parent: String? = nil, start: TimeInterval,
                 ended: TimeInterval? = nil, host: String = "local", model: String = "gpt-6.2-astra",
                 role: String = "astra") -> SoloActivity.Job {
            SoloActivity.Job(id: id, project: "Headroom", card: "Navigation", role: role, model: model,
                effort: "medium", host: host, pid: getpid(), parentThread: parent,
                started: now - start, ended: ended, phase: phase)
        }
        let finished = job("finished", .test, parent: firstID, start: 120, ended: now - 90)
        let image = job("image", .image, start: 45, host: "mbp", model: "gemini-3-neon", role: "neon")
        let jobs = [
            job("plan", .plan, parent: firstID, start: 70),
            job("build", .build, parent: firstID, start: 65),
            job("review", .review, parent: secondID, start: 50),
            job("old-build", .build, parent: firstID, start: 120, ended: now - 90),
            image, finished
        ]
        var sessions = DesktopSessions()
        let sampled = sessions.sample(paths: [first.path, second.path], home: home.path, now: now,
            soloJobs: jobs, localDevice: "Air")
        let firstChat = try XCTUnwrap(sampled.chats.first { $0.id == "desktop:" + firstID })
        let secondChat = try XCTUnwrap(sampled.chats.first { $0.id == "desktop:" + secondID })
        let imageJob = try XCTUnwrap(sampled.separateJobs.first { $0.id == image.id })
        return (firstChat, secondChat, SoloWorker(job: imageJob, parentName: nil),
                SoloWorker(job: finished, parentName: nil), now)
    }
}
