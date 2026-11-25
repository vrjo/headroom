import Foundation
import HeadroomQueryCore
import ProcessCore
import SQLite3
import XCTest
@testable import Headroom

final class SoloDeviceRowsTests: XCTestCase {
    func testSamplerKeepsFinishedProWorkersInTheirParentMatrix() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let rollouts = home.appendingPathComponent(".codex/sessions")
        let support = home.appendingPathComponent("Library/Application Support/Headroom")
        let live = support.appendingPathComponent("Solo")
        let archive = support.appendingPathComponent("SoloHistory")
        for directory in [rollouts, live, archive] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let parent = UUID().uuidString
        let rollout = rollouts.appendingPathComponent("rollout-\(parent).jsonl")
        let formatter = ISO8601DateFormatter()
        let now = try XCTUnwrap(formatter.date(from: "2026-11-19T10:15:00Z")).timeIntervalSince1970
        var time = now
        func event(_ type: String, at time: TimeInterval) -> String {
            let timestamp = formatter.string(from: Date(timeIntervalSince1970: time))
            return "{\"timestamp\":\"\(timestamp)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"\(type)\"}}\n"
        }
        let start = event("task_started", at: now - 60)
        try Data(start.utf8).write(to: rollout)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(home.appendingPathComponent(".codex/state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE threads(id, name, title, model, reasoning_effort, cwd, archived, originator, source, thread_source, updated_at, rollout_path, agent_nickname);
            CREATE TABLE thread_spawn_edges(parent_thread_id,child_thread_id,status);
            INSERT INTO threads VALUES ('\(parent)','Desktop parent','','astra','high','/test',0,'Codex Desktop','vscode','user',0,'\(rollout.path)',NULL);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)

        func job(_ id: String, role: String = "sol", model: String = "gpt-6.2-sol", host: String = "mac",
                 thread: String?, start: TimeInterval, end: TimeInterval? = nil) throws {
            var value: [String: Any] = ["id": id, "project": "Headroom", "card": id, "role": role, "model": model,
                                        "effort": "high", "host": host, "pid": getpid(), "started": start]
            value["parentThread"] = thread
            value["ended"] = end
            let directory = end == nil ? live : archive
            try JSONSerialization.data(withJSONObject: value).write(to: directory.appendingPathComponent(id + ".json"))
        }
        try job("neon", role: "neon", model: "gemini-3-pro", thread: parent, start: now - 550, end: now - 450)
        try job("sonnet", role: "sonnet", model: "claude-sonnet-4-6", thread: parent, start: now - 400, end: now - 240)
        try job("opus", role: "opus", model: "claude-opus-4-6", thread: parent, start: now - 200, end: now - 120)
        try job("sol", thread: parent, start: now - 3700)
        try job("pro-running", host: "mbp", thread: parent, start: now - 3700)
        try job("pro-finished", host: "mbp", thread: parent, start: now - 960, end: now - 600)
        try job("orphan-recent", thread: nil, start: now - 380, end: now - 280)
        try job("orphan-older", thread: UUID().uuidString, start: now - 1300, end: now - 1200)
        try job("orphan-oldest", thread: nil, start: now - 2500, end: now - 2400)

        let serverPID = getpid() + 100_000
        let cliPID = serverPID + 1
        func process(_ pid: pid_t, parent: pid_t, name: String, path: String) -> ProcessSnapshot {
            ProcessSnapshot(identity: ProcessCore.ProcessIdentity(pid: pid, startedAtMicroseconds: 1_000_000),
                ppid: parent, uid: getuid(), name: name, path: path, cwd: "/Users/test/Headroom",
                footprint: 128, cpuPercent: 2)
        }
        let server = process(serverPID, parent: 1, name: "codex", path: "/Applications/ChatGPT.app/Contents/codex")
        let cli = process(cliPID, parent: getpid(), name: "codex", path: "/usr/local/bin/codex")
        var paths = [rollout.path]
        var processes = [server, cli]
        func makeSampler(localDevice: String = "Air") -> AgentSampler {
            AgentSampler(sessions: SessionDirectory(url: home), projectsDirectory: home,
                scan: { _ in processes }, launchEnvironment: { _ in nil }, openFiles: { _ in paths },
                runHome: home.path, localDevice: localDevice, now: { Date(timeIntervalSince1970: time) })
        }
        let sampler = makeSampler()
        let initial = sampler.run(keepReport: true)
        let report = try XCTUnwrap(initial.report)
        XCTAssertEqual(report.chats.map(\.id), ["desktop:" + parent])
        let chat = try XCTUnwrap(report.chats.first)
        XCTAssertEqual(chat.memberPIDs, [cliPID])
        XCTAssertEqual(chat.footprint, cli.footprint)
        XCTAssertEqual(chat.subagents.map(\.id), ["solo:sol"])
        XCTAssertEqual(Set(chat.pastAgents.map(\.id)), ["solo:neon", "solo:sonnet", "solo:opus", "solo:pro-finished"])
        XCTAssertEqual(chat.workingAgents, 1)
        let lanes = try XCTUnwrap(chat.history?.lanes)
        XCTAssertEqual(lanes.count, 6)
        XCTAssertEqual(Set(lanes.map(\.tool)), [.agy, .claude, .codex])
        XCTAssertEqual(Set(lanes.compactMap(\.workerName)), ["Neon", "Sonnet", "Opus", "Sol"])
        XCTAssertTrue(lanes.allSatisfy { $0.modelName != nil && !$0.segments.isEmpty })
        XCTAssertEqual(lanes.filter { $0.hostLabel == "Pro" }.map(\.agentID).sorted(),
                       ["solo:pro-finished", "solo:pro-running"])
        XCTAssertEqual(lanes.first { $0.agentID == "solo:sol" }?.hostLabel, "Air")
        XCTAssertEqual(Set(AgentsLayout.visibleLanes(chat.history, now: now, minutes: 5).lanes.map(\.agentID)),
                       ["solo:sonnet", "solo:opus", "solo:sol", "solo:pro-running"])
        XCTAssertEqual(AgentsLayout.visibleLanes(chat.history, now: now, minutes: 15).lanes.count, 6)

        func rows() -> [AgentRow] {
            AgentsLayout.allRows(local: report.chats, groups: [:], remote: [], hosts: [],
                frozen: nil, expanded: [chat.id], workers: report.soloWorkers,
                localDevice: "Air").rows
        }
        func deviceRows() -> [String] {
            rows().compactMap {
                switch $0 {
                case .host, .solo: return $0.id
                default: return nil
                }
            }
        }
        XCTAssertEqual(deviceRows(), ["host:local", "host:mbp", "solo:pro-running"])
        XCTAssertEqual(rows().compactMap { row -> String? in
            if case .agent(_, let agent) = row { return agent.id }
            return nil
        }, ["solo:sol"])
        let pro = report.soloWorkers.filter { $0.host == "mbp" }
        XCTAssertEqual(pro.map(\.parentLabel), ["Desktop parent"])
        XCTAssertEqual(pro.map { $0.parentURL?.lastPathComponent }, [parent])
        XCTAssertEqual(initial.summary.localWork, 2)
        XCTAssertEqual(initial.summary.peerWork, 1)
        XCTAssertEqual(AgentsLayout.hostWorking(local: report.chats, remote: [],
            workers: report.soloWorkers.filter { $0.host == "mac" }), 2)
        XCTAssertEqual(AgentsLayout.hostWorking(local: [], remote: [], workers: pro), 1)
        XCTAssertEqual(AgentsCounting.header(local: report.chats, groups: [:], remote: [], workers: report.soloWorkers),
                       AgentsCount(chats: 1, agents: 2, waiting: 0))

        let onPro = try XCTUnwrap(makeSampler(localDevice: "Pro").run(keepReport: true).report?.chats.first)
        XCTAssertEqual(onPro.subagents.map(\.id), ["solo:pro-running"])
        XCTAssertEqual(onPro.history?.lanes.first { $0.agentID == "solo:pro-finished" }?.hostLabel, "Pro")
        XCTAssertEqual(onPro.history?.lanes.first { $0.agentID == "solo:sol" }?.hostLabel, "Air")

        time += 14
        paths = []
        try Data((start + event("task_complete", at: now + 5)).utf8).write(to: rollout)
        let closed = makeSampler().run(keepReport: true)
        let retained = try XCTUnwrap(closed.report?.chats.first)
        XCTAssertEqual(retained.desktopURL?.lastPathComponent, parent)
        XCTAssertEqual(retained.status, .idle)
        XCTAssertEqual(retained.history?.phases.first?.end, now + 5)
        XCTAssertEqual(closed.summary.localWork, 1)

        try job("sol", thread: parent, start: now - 3700, end: now + 10)
        try job("pro-running", host: "mbp", thread: parent, start: now - 3700, end: now + 11)
        try job("pro-short", host: "mbp", thread: parent, start: now + 11, end: now + 12)
        processes = [server]
        let finished = sampler.run(keepReport: true)
        let finishedReport = try XCTUnwrap(finished.report)
        let past = try XCTUnwrap(finishedReport.chats.first)
        XCTAssertTrue(past.subagents.isEmpty)
        XCTAssertEqual(past.pastAgents.filter { $0.id == "solo:sol" }.count, 1)
        XCTAssertFalse(finishedReport.soloWorkers.contains { $0.id == "solo:sol" })
        XCTAssertEqual(finished.summary.localWork, 0)
        XCTAssertEqual(finished.summary.peerWork, 0)
        XCTAssertTrue(finishedReport.soloWorkers.isEmpty)
        XCTAssertEqual(finishedReport.soloHosts, ["mbp"])
        func proHistory(minutes: Int) -> [SoloWorker] {
            AgentsLayout.soloHistory(finishedReport.soloFinishedWorkers, host: "mbp", now: time,
                                     minutes: minutes, localDevice: "Air")
        }
        XCTAssertEqual(AgentsLayout.proHistoryHost(tab: .host("mbp"), hasHostTabs: true, localDevice: "Air"), "mbp")
        XCTAssertEqual(AgentsLayout.proHistoryHost(tab: .local, hasHostTabs: true, localDevice: "Pro"), "local")
        XCTAssertNil(AgentsLayout.proHistoryHost(tab: .local, hasHostTabs: true, localDevice: "Air"))
        XCTAssertEqual(proHistory(minutes: 5).map(\.id), ["solo:pro-short", "solo:pro-running"])
        XCTAssertEqual(proHistory(minutes: 15).map(\.id), ["solo:pro-short", "solo:pro-running", "solo:pro-finished"])
        XCTAssertEqual(proHistory(minutes: 15).map(\.parentLabel), Array(repeating: "Desktop parent", count: 3))
        XCTAssertEqual(proHistory(minutes: 15).map { $0.parentURL?.lastPathComponent }, Array(repeating: parent, count: 3))
        XCTAssertTrue(AgentsLayout.dashboardRows(tab: .host("mbp"), report: finishedReport, remoteStates: [],
            groups: [:], expanded: [], limit: 8, localDevice: "Air").isEmpty)
        for minutes in [5, 15, 30, 60] {
            let all = AgentsLayout.dashboardRows(tab: .all, report: finishedReport, remoteStates: [],
                groups: [:], expanded: [past.id], limit: 8, localDevice: "Air")
            XCTAssertEqual(all.map(\.id), ["host:local", past.id, past.id + "/timeline", past.id + "/summary", "host:mbp"])
            XCTAssertTrue(AgentsLayout.visibleLanes(past.history, now: time, minutes: minutes).lanes.contains {
                $0.agentID == "solo:pro-short" && $0.hostLabel == "Pro"
            })
        }
        let graphNow = AgentsLayout.historyNow(Date(timeIntervalSince1970: time), chats: finishedReport.chats)
        XCTAssertEqual(graphNow, now + 12)
        let recent = AgentsLayout.visibleLanes(past.history, now: graphNow, minutes: 5).lanes
        XCTAssertEqual(Set(recent.filter { $0.hostLabel == "Pro" }.map(\.agentID)),
                       ["solo:pro-running", "solo:pro-short"])
        XCTAssertTrue(recent.filter { $0.hostLabel == "Pro" }.allSatisfy { !$0.running })
        let afterRestart = try XCTUnwrap(makeSampler().run(keepReport: true).report?.chats.first)
        XCTAssertEqual(afterRestart.history?.lanes, past.history?.lanes)

        time = now + 3612
        try job("unresolved-active", host: "mbp", thread: UUID().uuidString, start: time - 5)
        processes = [server, cli]
        let later = makeSampler().run(keepReport: true)
        let expired = try XCTUnwrap(later.report)
        XCTAssertTrue(expired.soloFinishedWorkers.isEmpty)
        XCTAssertTrue(expired.chats.isEmpty)
        XCTAssertEqual(expired.soloWorkers.map(\.id), ["solo:unresolved-active"])
        XCTAssertEqual(later.summary.peerWork, 1)
    }

    func testWorkerUsesExecutingDeviceWithOrWithoutRemoteChat() throws {
        let parent = UUID().uuidString
        let pro = SoloActivity.Job(id: "pro", project: "Headroom", card: "Device view", role: "neon",
            model: "gemini-3-pro", effort: "high", host: "mbp", pid: 42,
            parentThread: parent, started: 830, ended: 950)
        var active = SoloActivity.Job(id: "active", project: "Headroom", card: "Tests", role: "sonnet",
            model: "claude-sonnet-4-6", effort: "medium", host: "mbp", pid: 43, started: 975)
        active.parentThread = parent
        let air = SoloActivity.Job(id: "air", project: "Headroom", card: "Board", role: "sol",
            model: "gpt-6.2-sol", effort: "high", host: "mac", pid: 44, started: 900)
        let report = AgentReport(chats: [], apps: [], soloJobs: [pro, active, air], soloParentNames: [parent: "Main chat"])
        let other = RemoteAgent(tool: "codex", project: nil, chat: "Another chat", status: "waiting",
            ram: nil, cpuPct: nil, procs: nil, model: nil, effort: nil, subagents: nil)
        func snapshot(_ agents: [RemoteAgent]) -> RemoteSnapshot {
            RemoteSnapshot(host: "mbp", receivedAt: Date(), clockDiffers: false, system: nil, agents: agents, apps: nil)
        }

        for remotes: [RemoteHostState] in [
            [],
            [RemoteHostState(alias: "mbp")],
            [RemoteHostState(alias: "mbp", status: .offline)],
            [RemoteHostState(alias: "mbp", status: .ok, snapshot: snapshot([]))],
            [RemoteHostState(alias: "mbp", status: .ok, snapshot: snapshot([other]))]
        ] {
            func rows(_ tab: AgentsTab, limit: Int = 8) -> [AgentRow] {
                AgentsLayout.dashboardRows(tab: tab, report: report, remoteStates: remotes, groups: [:],
                    expanded: [], limit: limit, localDevice: "Air")
            }
            let all = rows(.all, limit: 0).map(\.id)
            XCTAssertEqual(Array(all.prefix(3)), ["host:local", "solo:air", "host:mbp"])
            XCTAssertEqual(all.last, "solo:active")
            XCTAssertFalse(all.contains("solo:pro"))
            XCTAssertEqual(all.count, Set(all).count)
            XCTAssertEqual(rows(.local).map(\.id), ["solo:air"])
            let mbp = rows(.host("mbp"))
            let native = mbp.compactMap { row -> RemoteAgentRow? in
                if case .remote(let agent) = row { return agent }
                return nil
            }
            let proCount = AgentsCounting.header(local: [], groups: [:], remote: native,
                workers: report.soloWorkers.filter { $0.host == "mbp" })
            XCTAssertEqual(proCount, AgentsCount(chats: 0, agents: 1, waiting: native.count))
            XCTAssertEqual(mbp.map(\.id), native.map(\.id) + ["solo:active"])
            guard case .solo(let worker) = try XCTUnwrap(mbp.last) else { return XCTFail("Missing Pro worker") }
            XCTAssertEqual(worker.parentLabel, "Main chat")
            XCTAssertEqual(worker.parentURL?.lastPathComponent, parent)
            XCTAssertEqual(worker.history(now: 1000).phases.map(\.start), [975])
            XCTAssertEqual(worker.history(now: 1000).phases.map(\.end), [1000])
            XCTAssertEqual(worker.status, "Aktiv")
        }

        XCTAssertEqual(AgentsLayout.remoteDetail(other), "Wartet auf dich")
        let counts = AgentsCounting.header(local: [], groups: [:], remote: [], workers: report.soloWorkers)
        XCTAssertEqual(counts, AgentsCount(chats: 0, agents: 2, waiting: 0))
        let devices = AgentsCounting.deviceCounts(report, now: 1000, localDevice: "Air")
        XCTAssertEqual(devices.local, 1)
        XCTAssertEqual(devices.peer, 1)
        let proLocal = AgentsLayout.dashboardRows(tab: .local, report: report, remoteStates: [], groups: [:],
            expanded: [], limit: 8, localDevice: "Pro")
        XCTAssertEqual(proLocal.map(\.id), ["solo:active"])
        let countsOnPro = AgentsCounting.deviceCounts(report, now: 1000, localDevice: "Pro")
        XCTAssertEqual(countsOnPro.local, 1)
        XCTAssertEqual(countsOnPro.peer, 1)
        XCTAssertEqual(AgentsLayout.toolCounts(local: [], remote: [], workers: report.soloWorkers).map(\.count), [1, 1, 0])
        let running = try XCTUnwrap(report.soloWorkers.first { $0.job.id == active.id })
        XCTAssertEqual(running.status, "Aktiv")
        XCTAssertEqual(running.history(now: 2000).phases.first?.end, 2000)
        XCTAssertEqual(running.history(now: 2000).phases.first?.state, .working)
        let unresolved = SoloWorker(job: active, parentName: nil)
        XCTAssertNil(unresolved.parentLabel)
        XCTAssertNil(unresolved.parentURL)
        XCTAssertTrue(unresolved.parentContext.hasPrefix("Unbekannter Hauptchat"))
        XCTAssertTrue(unresolved.parentHelp.contains(parent))
        XCTAssertEqual(unresolved.projectLabel, "Headroom")
        XCTAssertEqual(SoloWorker(job: air, parentName: nil).parentContext, "Kein Hauptchat erfasst")
    }
}
