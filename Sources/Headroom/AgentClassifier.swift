import Foundation
import ProcessCore

enum AgentTool: String, Equatable {
    case claude, codex, agy
}

struct AgentChat: Equatable, Identifiable {
    enum Kind: Equatable {
        case chat(AgentTool)
        case leftRunning
    }

    let id: String
    let kind: Kind
    let project: AgentProject?
    let title: String
    /// Zustand aus Sitzungsdaten oder einem eindeutig aktiven CLI-Aufruf.
    var status: AgentStatus?
    let rootPID: pid_t
    let rootStartMicroseconds: Int64
    /// Aufsteigend.
    var memberPIDs: [pid_t]
    /// Summe `ri_phys_footprint` der Mitglieder.
    var footprint: UInt64
    /// Summe, roh wie `top`.
    var cpuPercent: Double
    /// M-A1d, gesetzt vom Sampler nur bei offenem Dashboard. Enum/sortierte Namen, keine Zeitstempel:
    /// AgentChat ist Equatable und treibt das Neuzeichnen – nichts darf je Lauf flackern.
    var activity: AgentActivity? = nil
    var role: AgentRole? = nil
    var model: ModelInfo? = nil            // Hauptchat, nur offenes Dashboard (E20)
    var runningAgents = 0                  // laufende Subagenten, auch bei geschlossenem Dashboard (E23, R3)
    var subagents: [SubagentInfo] = []     // nur offenes Dashboard, sortiert (type, id)
    var childCPUPercent: Double = 0        // Summe CPU der Mitglieder ohne Wurzel, roh wie top; nur offen (Ziel 5)

    var desktopURL: URL? = nil
    var desktopIsInteractive = true
    var waitingSince: TimeInterval? = nil
    var parentID: String? = nil
    var runCount = 0
    var workingAgents: Int { runningAgents + runCount }
    var history: ChatHistory? = nil
    var pastAgents: [SubagentInfo] = []
    /// Phasen-Badges aller laufenden Solo-Jobs dieses Chats, stabil sortiert (Desktop-Chats).
    var soloTaskBadges: [SoloTaskBadge] = []

    /// E7: Anteil der ganzen Maschine, nicht eines Kerns.
    func compute(cores: Int) -> Double {
        Share.percent(cpuPercent: cpuPercent, cores: cores)
    }
}

struct AgentApp: Equatable {
    let name: String
    let memberPIDs: [pid_t]
    let footprint: UInt64
    let cpuPercent: Double
}

struct AgentReport: Equatable {
    /// Footprint absteigend, bei Gleichstand `id` aufsteigend.
    var chats: [AgentChat]
    /// Nach Name.
    var apps: [AgentApp]
    /// false im ersten Lauf einer `ProcessTable`: die CPU ist dort noch 0, nicht gemessen.
    var cpuMeasured: Bool = true
    /// Running jobs with their own device row. Local jobs attached to a Desktop chat live in that chat.
    var soloJobs: [SoloActivity.Job] = []
    var soloFinishedJobs: [SoloActivity.Job] = []
    var soloHosts: [String] = []
    var soloParentNames: [String: String] = [:]
    var orchestratorWorkers: [OrchestratorWorkerStatus] = []
    var orchestratorChatIDs: [UUID: String] = [:]
    var soloWorkers: [SoloWorker] {
        soloJobs.filter { $0.ended == nil }
            .sorted { ($0.started ?? 0, $0.id) > ($1.started ?? 0, $1.id) }
            .map(soloWorker)
    }
    var soloFinishedWorkers: [SoloWorker] {
        soloFinishedJobs.map(soloWorker)
    }
    private func soloWorker(_ job: SoloActivity.Job) -> SoloWorker {
        SoloWorker(job: job, parentName: job.parentThread.flatMap { soloParentNames[$0] })
    }
    var load: AgentLoad? = nil             // K1b; nur offenes Dashboard
    var lastWorkByChat: [String: TimeInterval] = [:]
    var recentWorkChatIDs: Set<String> = []

    // Die Arbeitszeitstempel steuern das Aufklappen, ohne den Bericht neu zu zeichnen.
    static func == (lhs: AgentReport, rhs: AgentReport) -> Bool {
        lhs.chats == rhs.chats && lhs.apps == rhs.apps && lhs.cpuMeasured == rhs.cpuMeasured
            && lhs.soloJobs == rhs.soloJobs && lhs.soloFinishedJobs == rhs.soloFinishedJobs && lhs.soloHosts == rhs.soloHosts
            && lhs.soloParentNames == rhs.soloParentNames && lhs.load == rhs.load
            && lhs.orchestratorWorkers == rhs.orchestratorWorkers && lhs.orchestratorChatIDs == rhs.orchestratorChatIDs
            && lhs.recentWorkChatIDs == rhs.recentWorkChatIDs
    }

    var busyCount: Int { chats.filter { $0.status == .busy }.count }
    /// Nur Chats – die App-Grundlast steht nicht im Summenwert des AI-Items.
    var footprint: UInt64 { chats.reduce(0) { $0 + $1.footprint } }
    var cpuPercent: Double { chats.reduce(0) { $0 + $1.cpuPercent } }
    var subagentCount: Int { chats.reduce(0) { $0 + $1.workingAgents } }
}

/// Teilt die Prozesse des eigenen Nutzers auf Chats und App-Grundlast auf (LITE §3).
/// Reine Funktion über eine Liste: kein Dateizugriff außer über den injizierten `resolver`.
enum AgentClassifier {
    static let appNames: Set<String> = ["Claude", "ChatGPT", "Gemini", "Antigravity"]

    private static let serverApp = "ChatGPT"
    /// Festes lokales Anzeigeformat; ein Formatter für alle Läufe statt je Messung neu.
    private static let runTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private struct RunGroupKey: Hashable {
        let tool: AgentTool
        let path: String?
        let parentID: String?
    }
    /// Systemdienste mit ppid 1 sind keine zurückgelassenen Entwicklerprozesse.
    /// Terminal-Multiplexer sind nie „left running“: Sie laufen absichtlich mit ppid 1 weiter und
    /// beherbergen Chats. Quit würde sonst (M-A1b) alle Chats darin mitbeenden.
    private static let hostNames: Set<String> = ["tmux", "screen", "mosh-server", "zellij"]
    private static let systemPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"]

    // MARK: Begriffe

    private static let claudeDesktopSSHPath = #//Users/[^/]+/\.claude/remote/ccd-cli/[0-9]+\.[0-9]+\.[0-9]+-[0-9a-f]+/#

    /// ProcessTable meldet bei Claude Desktop über SSH den Versionsdateinamen als Prozessnamen.
    static func isClaude(_ process: ProcessSnapshot) -> Bool {
        process.name == "claude" || process.path.wholeMatch(of: claudeDesktopSSHPath) != nil
    }

    private static func tool(of process: ProcessSnapshot, launch: ClaudeLaunch?) -> AgentTool? {
        if isClaude(process) { return .claude }
        switch process.name {
        case "agy": return .agy
        case "codex": return isServer(process, launch: launch) ? nil : .codex
        default: return nil
        }
    }

    /// Der Codex-Server der ChatGPT-App bedient alle Threads über einen Prozess. Darum
    /// kann man Chats nur über das Arbeitsverzeichnis seiner Nachfahren trennen.
    /// Nur Ordner, in denen ein Thread wirklich arbeitet, werden zum Projekt-Eimer eines Servers:
    /// unter einem Benutzerordner (nicht der Home-Ordner selbst, nicht versteckt wie `~/.codex`)
    /// oder ein Claude-Scratchpad. Helfer in `/Library`, `/` oder Plugin-Caches sind Grundlast der
    /// App – gemessen 2026-11-16: sonst entsteht ein Schein-Projekt „Library“ mit 360 MB.
    static func isProjectLocation(_ cwd: String) -> Bool {
        if cwd.hasPrefix("/private/tmp/claude-") { return true }
        let parts = cwd.split(separator: "/")
        guard parts.count >= 3, parts[0] == "Users" else { return false }
        // `~/Library` ist App-Datenablage (Application Support, Caches), nie ein Projekt.
        return !parts[1].hasPrefix(".") && !parts[2].hasPrefix(".") && parts[2] != "Library"
    }

    static func isServer(_ process: ProcessSnapshot, launch: ClaudeLaunch? = nil) -> Bool {
        process.name == "codex" && process.path.contains("/ChatGPT.app/")
            && (launch?.codexMode ?? .appServer) == .appServer
    }

    /// Erster Pfadteil, der auf `.app` endet (ohne Endung, Groß/klein genau).
    private static func bundle(of process: ProcessSnapshot) -> String? {
        for part in process.path.split(separator: "/") where part.hasSuffix(".app") {
            return String(part.dropLast(4))
        }
        return nil
    }

    /// Kandidat für Regel 3 – ohne den cwd zu prüfen (den liest erst der Sampler).
    private static func isOrphanCandidate(_ process: ProcessSnapshot) -> Bool {
        guard process.ppid == 1, !process.path.isEmpty, !process.path.contains(".app/"),
              !hostNames.contains(process.name) else { return false }
        return !systemPrefixes.contains { process.path.hasPrefix($0) }
    }

    private static func hasUsableCwd(_ process: ProcessSnapshot) -> String? {
        guard let cwd = process.cwd, !cwd.isEmpty, cwd != "/" else { return nil }
        return cwd
    }

    /// Nächste Wurzel oder nächster Codex-Server auf dem Weg über `ppid` nach oben
    /// (der Prozess selbst eingeschlossen). Der Besucht-Satz bricht Zyklen ab.
    private static func anchor(of process: ProcessSnapshot, in byPID: [pid_t: ProcessSnapshot],
                               launches: [pid_t: ClaudeLaunch]) -> ProcessSnapshot? {
        var current = process
        var visited = Set<pid_t>()
        while visited.insert(current.pid).inserted {
            let launch = launches[current.pid]
            if tool(of: current, launch: launch) != nil || isServer(current, launch: launch) { return current }
            guard let parent = byPID[current.ppid] else { return nil }
            current = parent
        }
        return nil
    }

    private static func byPID(_ processes: [ProcessSnapshot]) -> [pid_t: ProcessSnapshot] {
        var result: [pid_t: ProcessSnapshot] = [:]
        for process in processes { result[process.pid] = process }
        return result
    }

    // MARK: Kandidaten

    /// CLI candidates only. Bundled Codex needs argv to distinguish server and CLI roles.
    static func launchCandidates(in processes: [ProcessSnapshot]) -> Set<pid_t> {
        Set(processes.filter { $0.name == "codex" || $0.name == "agy" || isClaude($0) }.map(\.pid))
    }

    /// PIDs, deren cwd gebraucht wird. `proc_pidinfo(PROC_PIDVNODEPATHINFO)` ist der teuerste
    /// Einzelaufruf – alle anderen Prozesse bleiben ungefragt.
    static func cwdCandidates(in processes: [ProcessSnapshot], launches: [pid_t: ClaudeLaunch] = [:]) -> Set<pid_t> {
        let lookup = byPID(processes)
        var result = Set<pid_t>()
        for process in processes {
            let launch = launches[process.pid]
            if tool(of: process, launch: launch) != nil {
                result.insert(process.pid)
            } else if isServer(process, launch: launch) {
                continue
            } else if let owner = anchor(of: process, in: lookup, launches: launches) {
                // Nur Nachfahren eines Servers kommen hier an (Wurzeln gelten oben schon).
                if isServer(owner, launch: launches[owner.pid]) { result.insert(process.pid) }
            } else if isOrphanCandidate(process) {
                result.insert(process.pid)
            }
        }
        return result
    }

    /// PIDs der Nachfahren eines Codex-Servers (ohne ihn selbst), die als Kandidaten gelten.
    static func serverDescendants(in processes: [ProcessSnapshot],
                                  launches: [pid_t: ClaudeLaunch] = [:]) -> Set<pid_t> {
        let lookup = byPID(processes)
        var result = Set<pid_t>()
        for process in processes {
            let launch = launches[process.pid]
            guard tool(of: process, launch: launch) == nil, !isServer(process, launch: launch) else { continue }
            if let owner = anchor(of: process, in: lookup, launches: launches),
               isServer(owner, launch: launches[owner.pid]) { result.insert(process.pid) }
        }
        return result
    }

    // MARK: Klassifizieren

    private static func sums(_ members: [ProcessSnapshot]) -> (pids: [pid_t], footprint: UInt64, cpu: Double) {
        var footprint: UInt64 = 0
        var cpu = 0.0
        for member in members {
            footprint &+= member.footprint
            cpu += member.cpuPercent
        }
        return (members.map(\.pid).sorted(), footprint, cpu)
    }

    static func classify(_ processes: [ProcessSnapshot], sessions: [pid_t: SessionFile],
                         projectSlugs: Set<String>, resolver: ProjectResolver,
                         launches: [pid_t: ClaudeLaunch] = [:], requireSessionMatch: Bool = false) -> AgentReport {
        let lookup = byPID(processes)

        // Wurzeln und ihre Projekte zuerst: Scratchpad-Ordner werden gegen sie aufgelöst.
        // Zwei Durchgänge, weil eine Wurzel selbst im Scratchpad stehen kann.
        let roots = processes.filter { tool(of: $0, launch: launches[$0.pid]) != nil }.sorted { $0.pid < $1.pid }
        var rootProjects: [pid_t: AgentProject] = [:]
        var pendingScratch: [(ProcessSnapshot, String)] = []
        for root in roots {
            guard let cwd = hasUsableCwd(root) else { continue }
            switch resolver.resolve(cwd) {
            case .project(let project): rootProjects[root.pid] = project
            case .scratchpad(let slug): pendingScratch.append((root, slug))
            }
        }
        let directProjects = roots.compactMap { rootProjects[$0.pid] }
        func scratchProject(_ slug: String) -> AgentProject {
            for project in directProjects {
                let projectSlug = ProjectResolver.slug(project.path)
                if projectSlug == slug || slug.hasPrefix(projectSlug + "--claude-worktrees-") {
                    return project
                }
            }
            return AgentProject(path: "/private/tmp/claude-\(resolver.uid)/\(slug)", name: "scratchpad")
        }
        for (root, slug) in pendingScratch { rootProjects[root.pid] = scratchProject(slug) }

        func project(forCwd cwd: String) -> AgentProject {
            switch resolver.resolve(cwd) {
            case .project(let project): return project
            case .scratchpad(let slug): return scratchProject(slug)
            }
        }

        // Zuordnung jedes Prozesses zu genau einem Ort (Regel 5: keine PID doppelt).
        var rootMembers: [pid_t: [ProcessSnapshot]] = [:]
        var serverGroups: [String: (project: AgentProject, members: [(process: ProcessSnapshot, server: ProcessSnapshot)])] = [:]
        var appMembers: [String: [ProcessSnapshot]] = [:]
        var unassigned: [ProcessSnapshot] = []

        for process in processes {
            guard let owner = anchor(of: process, in: lookup, launches: launches) else {
                unassigned.append(process)
                continue
            }
            if tool(of: owner, launch: launches[owner.pid]) != nil {
                // Regel 1: Mitglied der nächsten Wurzel.
                rootMembers[owner.pid, default: []].append(process)
            } else if process.pid == owner.pid {
                // Regel 2: der Server selbst ist Grundlast der App, nicht eines Chats.
                appMembers[serverApp, default: []].append(process)
            } else if let cwd = hasUsableCwd(process), isProjectLocation(cwd) {
                // Regel 2: ein Server bedient alle Threads, darum nach eigenem cwd teilen.
                let found = project(forCwd: cwd)
                var group = serverGroups[found.path] ?? (found, [])
                group.members.append((process, owner))
                serverGroups[found.path] = group
            } else {
                appMembers[serverApp, default: []].append(process)
            }
        }

        // Regel 3: Waisen in einem bekannten Projekt. „Bekannt“ = Projekt einer Wurzel dieses
        // Laufs oder ein Projekt, das Claude schon einmal geöffnet hatte (~/.claude/projects).
        let knownPaths = Set(rootProjects.values.map(\.path))
        var children: [pid_t: [ProcessSnapshot]] = [:]
        for process in processes { children[process.ppid, default: []].append(process) }
        // Eine Waise mit einer Agenten-Wurzel oder einem Codex-Server unter sich beherbergt Chats
        // (z. B. ein `node`, das eine Shell mit `claude` hält) und ist nie „left running“.
        func hostsAgent(_ process: ProcessSnapshot) -> Bool {
            var stack = [process]
            var visited = Set<pid_t>()
            while let current = stack.popLast() {
                guard visited.insert(current.pid).inserted else { continue }
                for child in children[current.pid] ?? [] {
                    let launch = launches[child.pid]
                    if tool(of: child, launch: launch) != nil || isServer(child, launch: launch) { return true }
                    stack.append(child)
                }
            }
            return false
        }
        var orphans: [pid_t: (process: ProcessSnapshot, project: AgentProject)] = [:]
        for process in unassigned where isOrphanCandidate(process) && !hostsAgent(process) {
            guard let cwd = hasUsableCwd(process) else { continue }
            let found = project(forCwd: cwd)
            if knownPaths.contains(found.path) || projectSlugs.contains(ProjectResolver.slug(found.path)) {
                orphans[process.pid] = (process, found)
            }
        }
        var orphanMembers: [pid_t: [ProcessSnapshot]] = [:]
        for process in unassigned {
            if orphans[process.pid] != nil {
                orphanMembers[process.pid, default: []].append(process)
                continue
            }
            // Nachfahren einer Waise gehören zu ihr; sonst bleibt der Prozess bei Regel 4.
            var current = process
            var visited = Set<pid_t>()
            var owner: pid_t?
            while visited.insert(current.pid).inserted, let parent = lookup[current.ppid] {
                if orphans[parent.pid] != nil { owner = parent.pid; break }
                current = parent
            }
            if let owner {
                orphanMembers[owner, default: []].append(process)
            } else if let name = nearestBundle(of: process, in: lookup), appNames.contains(name) {
                // Regel 4: übrige Prozesse zählen zur App ihres nächsten Bundles.
                appMembers[name, default: []].append(process)
            }
            // Regel 5: alles andere fehlt im Bericht.
        }

        var chats: [AgentChat] = []
        var runGroups: [RunGroupKey: (project: AgentProject?, roots: [ProcessSnapshot], members: [ProcessSnapshot])] = [:]

        func validSession(_ chat: ProcessSnapshot) -> SessionFile? {
            guard let session = sessions[chat.pid],
                  session.matches(startedAtMicroseconds: chat.identity.startedAtMicroseconds) else { return nil }
            return session
        }

        let claudeRoots = roots.filter(isClaude)
        func parentID(for root: ProcessSnapshot) -> String? {
            guard let launch = launches[root.pid] else { return nil }
            // Die ganze Kette zählt: Ein alter Starter darf keine wiederverwendete Chat-PID erben.
            var top = root
            var visited: Set<pid_t> = [root.pid]
            var ancestors = Set<pid_t>()
            while let parent = lookup[top.ppid], parent.pid > 1, visited.insert(parent.pid).inserted {
                ancestors.insert(parent.pid)
                top = parent
            }
            func eligible(_ chat: ProcessSnapshot) -> Bool {
                if ancestors.contains(chat.pid) { return true }
                // Ohne Vorfahren schützt nur eine gültige, passende Sitzung vor PID-Wiederverwendung.
                if top.pid == root.pid {
                    guard let sessionID = launch.sessionID else { return false }
                    return validSession(chat)?.sessionId == sessionID
                }
                return chat.identity.startedAtMicroseconds <= top.identity.startedAtMicroseconds
            }
            func id(_ chat: ProcessSnapshot) -> String {
                "claude:\(chat.pid):\(chat.identity.startedAtMicroseconds)"
            }
            // Regel 1: PID einer Claude-Wurzel, optional zusätzlich an die Sitzung gebunden.
            if let pid = launch.pid, let chat = claudeRoots.first(where: { $0.pid == pid }), eligible(chat),
               !(requireSessionMatch && launch.sessionID != nil && validSession(chat)?.sessionId != launch.sessionID) {
                return id(chat)
            }
            // Regel 2: Nur eine eindeutige, zum Prozessstart passende Sitzung genügt.
            guard let sessionID = launch.sessionID else { return nil }
            let matches = claudeRoots.filter { eligible($0) && validSession($0)?.sessionId == sessionID }
            return matches.count == 1 ? id(matches[0]) : nil
        }

        func launchModel(of root: ProcessSnapshot) -> ModelInfo? {
            guard let launch = launches[root.pid], let model = ModelName.display(launch.codexModel) else { return nil }
            return ModelInfo(model: model, effort: launch.codexEffort)
        }

        for root in roots {
            let launch = launches[root.pid]
            guard let tool = tool(of: root, launch: launch), let members = rootMembers[root.pid] else { continue }
            let found = rootProjects[root.pid]
            let parent = tool == .claude ? nil : parentID(for: root)
            if tool != .claude, parent != nil || found != nil {
                let key = RunGroupKey(tool: tool, path: parent == nil ? found?.path : nil, parentID: parent)
                var group = runGroups[key] ?? (found, [], [])
                // Wurzeln sind nach PID sortiert: Das erste vorhandene Projekt vertritt die Gruppe.
                if group.project == nil { group.project = found }
                group.roots.append(root)
                group.members.append(contentsOf: members)
                runGroups[key] = group
                continue
            }
            let total = sums(members)
            var status: AgentStatus?
            var title: String?
            var activity: AgentActivity?
            var model: ModelInfo?
            if tool == .claude {
                // Die Sitzungsdatei gilt nur mit passender Startzeit – sonst hat eine
                // wiederverwendete PID die Datei eines längst beendeten Chats geerbt.
                if let session = sessions[root.pid],
                   session.matches(startedAtMicroseconds: root.identity.startedAtMicroseconds) {
                    status = session.status
                    title = session.title
                }
                if launch?.isPrintMode == true {
                    if status != .idle {
                        status = .busy
                        activity = .working
                    }
                    model = launchModel(of: root)
                }
                if title == nil {
                    if let cwd = hasUsableCwd(root) {
                        title = AgentText.clean((cwd as NSString).lastPathComponent)
                    }
                    if title?.isEmpty ?? true { title = "Claude Code" }
                }
            } else {
                title = found?.name ?? (tool == .codex ? "Codex" : "Antigravity")
                if tool == .codex, launch?.codexMode == .cli {
                    status = .busy
                    activity = .working
                    model = launchModel(of: root)
                }
            }
            chats.append(AgentChat(
                id: "\(tool.rawValue):\(root.pid):\(root.identity.startedAtMicroseconds)",
                kind: .chat(tool), project: found, title: title ?? "", status: status,
                rootPID: root.pid, rootStartMicroseconds: root.identity.startedAtMicroseconds,
                memberPIDs: total.pids, footprint: total.footprint, cpuPercent: total.cpu,
                activity: activity, model: model))
        }

        for (key, group) in runGroups {
            // Kleinste PID vertritt die Gruppe; Agentenzeilen folgen Startzeit und dann PID.
            guard let first = group.roots.min(by: { $0.pid < $1.pid }) else { continue }
            let total = sums(group.members)
            let runs = group.roots.sorted {
                ($0.identity.startedAtMicroseconds, $0.pid) < ($1.identity.startedAtMicroseconds, $1.pid)
            }
            let agents = runs.map { root in
                let start = root.identity.startedAtMicroseconds
                return SubagentInfo(id: "\(root.pid):\(start)", type: key.tool.rawValue,
                                    description: "run", model: key.tool == .codex ? launchModel(of: root) : nil,
                                    tool: key.tool)
            }
            let firstModel = agents.first?.model
            let model = agents.allSatisfy { $0.model == firstModel } ? firstModel : nil
            let activeCLI = key.tool == .codex && runs.contains { launches[$0.pid]?.codexMode == .cli }
            chats.append(AgentChat(
                id: "\(key.tool.rawValue)-run:\(key.parentID.map { "@" + $0 } ?? key.path ?? "")", kind: .chat(key.tool), project: group.project,
                title: group.project?.name ?? (key.tool == .codex ? "Codex" : "Antigravity"), status: activeCLI ? .busy : nil,
                rootPID: first.pid, rootStartMicroseconds: first.identity.startedAtMicroseconds,
                memberPIDs: total.pids, footprint: total.footprint, cpuPercent: total.cpu,
                activity: activeCLI ? .working : nil, model: model, runningAgents: runs.count,
                subagents: agents, parentID: key.parentID))
        }

        for group in serverGroups.values {
            // Kleinste PID als Stellvertreter: stabil, solange der Chat lebt.
            guard let first = group.members.min(by: { $0.process.pid < $1.process.pid }) else { continue }
            let total = sums(group.members.map(\.process))
            chats.append(AgentChat(
                id: "codex:\(group.project.path)", kind: .chat(.codex), project: group.project,
                title: group.project.name, status: nil,
                rootPID: first.server.pid, rootStartMicroseconds: first.server.identity.startedAtMicroseconds,
                memberPIDs: total.pids, footprint: total.footprint, cpuPercent: total.cpu))
        }

        for (pid, entry) in orphans {
            guard let members = orphanMembers[pid] else { continue }
            let total = sums(members)
            let start = entry.process.identity.startedAtMicroseconds
            chats.append(AgentChat(
                id: "left:\(pid):\(start)", kind: .leftRunning, project: entry.project,
                title: AgentText.clean("left running: \(entry.process.name)"), status: nil,
                rootPID: pid, rootStartMicroseconds: start,
                memberPIDs: total.pids, footprint: total.footprint, cpuPercent: total.cpu))
        }

        chats.sort { ($0.footprint, $1.id) > ($1.footprint, $0.id) }

        let apps = appMembers.map { name, members -> AgentApp in
            let total = sums(members)
            return AgentApp(name: name, memberPIDs: total.pids, footprint: total.footprint, cpuPercent: total.cpu)
        }.sorted { $0.name < $1.name }

        return AgentReport(chats: chats, apps: apps)
    }

    /// Bundle des nächsten Vorfahren (der Prozess selbst eingeschlossen), der eines hat.
    private static func nearestBundle(of process: ProcessSnapshot, in lookup: [pid_t: ProcessSnapshot]) -> String? {
        var current = process
        var visited = Set<pid_t>()
        while visited.insert(current.pid).inserted {
            if let name = bundle(of: current) { return name }
            guard let parent = lookup[current.ppid] else { return nil }
            current = parent
        }
        return nil
    }
}
