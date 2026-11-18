import Foundation
import ProcessCore

/// Bleibt bei geschlossenem Dashboard erhalten (DASH §5).
struct AgentSummary: Equatable {
    let busyCount: Int
    let workingChats: Int
    let footprint: UInt64
    /// nil = noch nicht gemessen (erster Lauf einer ProcessTable hat keinen CPU-Vorlauf).
    let cpuPercent: Double?
    let subagentCount: Int

    init(report: AgentReport, processNames: [pid_t: String] = [:]) {
        workingChats = AgentsCounting.workingChats(report, names: processNames)
        busyCount = report.busyCount
        subagentCount = report.subagentCount
        footprint = report.footprint
        cpuPercent = report.cpuMeasured ? report.cpuPercent : nil
    }
}

/// Takt der Agentenmessung (DASH §5): aus, solange das AI-Item fehlt; schnell nur bei offenem Dashboard.
enum AgentCadence: Equatable {
    case off, background, pinned, foreground

    static func mode(itemShown: Bool, dashboardOpen: Bool) -> AgentCadence {
        guard itemShown else { return .off }
        return dashboardOpen ? .foreground : .background
    }

    /// M-C1: Ein Fernrechner, der die Agenten in den letzten 30 s verlangt hat, hält den Takt auch bei fehlendem
    /// AI-Item im Hintergrundtakt; schnell bleibt er nur bei offenem Dashboard.
    static func mode(itemShown: Bool, dashboardOpen: Bool, remoteDemand: Bool) -> AgentCadence {
        if dashboardOpen && itemShown { return .foreground }
        return itemShown || remoteDemand ? .background : .off
    }

    static func mode(itemShown: Bool, bubbleShowsAgents: Bool, board: BoardDemand,
                     remoteDemand: Bool) -> AgentCadence {
        guard itemShown else { return remoteDemand ? .background : .off }
        if bubbleShowsAgents || board == .touched { return .foreground }
        return board == .shown ? .pinned : .background
    }

    var readsTranscripts: Bool { return self == .foreground || self == .pinned }

    var interval: TimeInterval? {
        interval(lightweight: false)
    }

    func interval(lightweight: Bool) -> TimeInterval? {
        switch self {
        case .off: return nil
        case .background: return lightweight ? Tuning.Light.agentBackground : 15
        case .pinned: return lightweight ? Tuning.Light.agentPinned : 10
        case .foreground: return lightweight ? Tuning.Light.agentForeground : 3
        }
    }

    var tolerance: TimeInterval {
        switch self {
        case .off: return 0
        case .background: return 5
        case .pinned: return 2
        case .foreground: return 0.3
        }
    }
}

enum BoardDemand: Equatable {
    case closed, hidden, shown, touched

    static let touchHold: TimeInterval = 30

    static func of(open: Bool, visible: Bool, touchedAt: Date?, now: Date) -> BoardDemand {
        guard open else { return .closed }
        guard visible else { return .hidden }
        if let touchedAt = touchedAt {
            let age = now.timeIntervalSince(touchedAt)
            if age >= 0 && age < touchHold { return .touched }
        }
        return .shown
    }
}

struct BoardVisibility: Equatable {
    private(set) var reasons: Set<String> = []
    var isVisible: Bool { return reasons.isEmpty }

    mutating func set(_ reason: String, hidden: Bool) {
        if hidden {
            reasons.insert(reason)
        } else {
            reasons.remove(reason)
        }
    }
}

/// Nur Strukturwerte und geprüfte Kennungen; Namen leben getrennt in historyNames.
struct HistoryEntry {
    let slug: String
    let sessionId: String
    var cursor: HistoryCursor
    struct Agent {
        let stamp: FileStamp
        let identity: FileIdentity?
        let start: TranscriptHistoryReader.AgentStart?
        let run: AgentRun?
        let headFailed: Bool
        let tailFailed: Bool
    }
    var agents: [String: Agent] = [:]
    var closedAt: Date? = nil
    var shown: ChatHistory? = nil
    var shownKey: HistoryRefreshKey? = nil
    var agentFolder: Date? = nil
    var agentStamps: [String: FileStamp] = [:]
}

/// Das Ende des letzten Abschnitts und lastEvent dürfen innerhalb eines Schritts weiterlaufen.
struct HistoryRefreshKey: Equatable {
    struct Section: Equatable {
        let start: TimeInterval
        let state: PhaseState
        let model: ModelAlias?
        let effort: Effort?
        let planning: Bool
        let promptOffset: Int64?
    }
    struct Lane: Equatable {
        let agentID: String
        let running: Bool
        let end: TimeInterval?
        let segments: [LaneSegment]
    }
    let step: TimeInterval
    let phaseCount: Int
    let last: Section?
    let loadedFrom: TimeInterval?
    let lanes: [Lane]
}

/// Ein Besitzer, Hauptfaden. Hält die ProcessTable, solange er lebt (CPU-Vorlauf).
final class AgentSampler {
    static let maxSessionReadsPerRun = 200
    static let cwdRetryRuns = 4
    static let launchMaxAttempts = 3
    static let historyBytesPerRun = 2_097_152
    static let historyKeep: TimeInterval = 600
    static let maxHistoryAgents = 40
    static let historyStep: TimeInterval = 15

    private let now: () -> Date
    private(set) var historyCache: [String: HistoryEntry] = [:]
    private(set) var historyNames: [String: [String: SubagentInfo]] = [:]
    private(set) var promptReads = 0
    private(set) var historyBuilds = 0
    private(set) var historyAdvances = 0
    private(set) var historyAgentHeads = 0
    private(set) var historyAgentReads = 0
    private(set) var historyBytesThisRun = 0
    private(set) var metaReadsThisRun = 0
    private var historyRoundRobin = 0
    private(set) var runLedger = RunLedger()
    private(set) var runProbes = 0
    private(set) var runFileOpens = 0

    private let sessions: SessionDirectory
    private let projectsDirectory: URL
    private let resolver: ProjectResolver
    private let scan: (ProcessTable) -> [ProcessSnapshot]
    private let currentDirectory: (pid_t) -> String?
    private let gpu: GPUClientReading
    private let launchEnvironment: (pid_t) -> ClaudeLaunch?
    private let openFiles: (pid_t) -> [String]?
    private let runHome: String
    private let runUID: uid_t
    private let rolloutBuild: (Int32, FileIdentity, Int64, TimeInterval, TimeInterval, inout Int) -> RolloutCursor?

    private var table: ProcessTable?
    /// K3: Gesamt-CPU des Rechners aus eigenen Δ-Ticks (nicht `CPUSampler`: anderer Takt). Läuft in jedem Lauf,
    /// damit das Δ zum Δ der Prozess-CPU passt; nur Zahlen, kein Inhalt.
    private var hostCPU = HostCPUMemory()
    /// GPU-Zähler der letzten offenen Läufe; leer, sobald das Dashboard zu ist (erster offener Lauf ohne Rate).
    private var gpuRates = GPURateMemory()
    /// cwd je Identität; Fehlschläge werden in `cwdMissing` gemerkt, damit nicht jeder Lauf
    /// den teuren Aufruf wiederholt.
    private var cwdCache: [ProcessCore.ProcessIdentity: String] = [:]
    /// Läufe seit dem Fehlschlag; nach `cwdRetryRuns` wird neu gefragt (cwd kann später lesbar sein).
    private var cwdMissing: [ProcessCore.ProcessIdentity: Int] = [:]
    /// Nur geprüfte Startwerte je lebender Laufidentität; Fehlschläge höchstens dreimal lesen.
    private var launchCache: [ProcessCore.ProcessIdentity: ClaudeLaunch] = [:]
    private var launchMissing: [ProcessCore.ProcessIdentity: (attempts: Int, runs: Int)] = [:]
    /// Sitzungsdatei je Identität samt mtime – neu gelesen nur bei geänderter mtime.
    private var sessionCache: [ProcessCore.ProcessIdentity: (mtime: Date, file: SessionFile?)] = [:]
    private var slugCache: (mtime: Date?, slugs: Set<String>)?
    private let transcripts: TranscriptDirectory
    /// Transkript-Signale je Chat (E15); Schlüssel `AgentChat.id`. Nur Enum-Werte und Pfadteile, kein Text.
    /// `model` ist die zuletzt bekannte feste Form (R5), nie Text aus dem Transkript.
    private var transcriptCache: [String: (slug: String, sessionId: String, stamp: FileStamp,
                                           signals: TranscriptSignals?, model: ModelInfo?)] = [:]
    /// Zähl-Cache je Chat (R3, E22): läuft auch bei geschlossenem Dashboard und überlebt `dropTranscripts()`.
    /// Enthält ids, Stempel, Zähler und feste Formen aus meta.json, keinen Transkript-Inhalt; Freitext
    /// (`description`) nur, solange das Dashboard offen ist (`dropTranscripts()` leert ihn).
    private var agentCountCache: [String: AgentCount] = [:]
    /// Modell je laufendem Agent aus dem Transkript-Ende (nur für aufgeklappte Chats), Schlüssel `<chat>/<agent>`.
    private var agentModelCache: [String: (stamp: FileStamp, model: ModelInfo?)] = [:]

    private struct AgentCount {
        var slug: String
        var sessionId: String
        var folder: Date
        var ids: [String]
        var expired: Set<String>
        /// meta.json-Stempel je abgelaufener id beim Ablauf; ändert er sich, wird die id neu geprüft.
        var expiredMeta: [String: FileStamp] = [:]
        var missing: Set<String>
        var memory: SubagentMemory
        var running: [SubagentInfo]
    }

    private(set) var launchReads = 0
    private(set) var sessionFileReads = 0
    private(set) var transcriptReads = 0      // Aufrufe von readTail
    /// Jeder Aufruf einer TranscriptDirectory-Methode; bei `runningSubagents` zusätzlich je nicht beendeter id
    /// ein Zugriff, weil jede ein `lstat` kostet (beendete ids überspringt das Gedächtnis ohne Zugriff).
    private(set) var transcriptAccesses = 0
    private(set) var subagentAccesses = 0     // +1 je subagentsStamp, +1 je subagentIDs, + scan.lstats + scan.metaReads
    private(set) var agentTailReads = 0       // Aufrufe von agentTail

    init(sessions: SessionDirectory = .live,
         projectsDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true),
         resolver: ProjectResolver = ProjectResolver(),
         scan: @escaping (ProcessTable) -> [ProcessSnapshot] = { $0.scan() },
         currentDirectory: @escaping (pid_t) -> String? = { ProcessTable.currentDirectory($0) },
         gpu: GPUClientReading = IOKitGPUClients(),
         launchEnvironment: @escaping (pid_t) -> ClaudeLaunch? = { LaunchEnvironment.read(pid: $0) },
         openFiles: @escaping (pid_t) -> [String]? = { OpenFiles.vnodePaths(pid: $0) },
         runHome: String = NSHomeDirectory(),
         runUID: uid_t = getuid(),
         rolloutBuild: @escaping (Int32, FileIdentity, Int64, TimeInterval, TimeInterval, inout Int) -> RolloutCursor? = RolloutReader.build,
         now: @escaping () -> Date = Date.init) {
        self.now = now
        self.sessions = sessions
        self.projectsDirectory = projectsDirectory
        self.resolver = resolver
        self.scan = scan
        self.currentDirectory = currentDirectory
        self.gpu = gpu
        self.launchEnvironment = launchEnvironment
        self.openFiles = openFiles
        self.runHome = runHome
        self.runUID = runUID
        self.rolloutBuild = rolloutBuild
        self.transcripts = TranscriptDirectory(url: projectsDirectory)
    }

    /// Liest nur gemerkte Eingabestellen eines noch geöffneten Verlaufs; behält keinen Text.
    func promptPreview(chatID: String, offset: Int64) -> String? {
        guard let entry = historyCache[chatID], entry.closedAt == nil,
              offset >= 0, offset < entry.cursor.readOffset else { return nil }
        let history = entry.cursor.builder.history(runs: [], now: now().timeIntervalSince1970)
        guard entry.cursor.builder.phases.contains(where: { $0.promptOffset == offset })
                || history.lastPrompt == offset,
              let url = transcripts.transcriptURL(slug: entry.slug, sessionId: entry.sessionId) else { return nil }
        promptReads += 1
        return PromptPeek.read(path: url.path, offset: offset, identity: entry.cursor.identity)
    }

    var isTableAlive: Bool { table != nil }

    func run(keepReport: Bool, expanded: Set<String> = [], system: [SystemLoad] = [])
        -> (summary: AgentSummary, report: AgentReport?) {
        let result = run(keepReport: keepReport, remote: false, expanded: expanded, system: system)
        return (result.summary, result.report)
    }

    /// M-C1: Zusätzlich der Bericht für Fernanfragen. Mit `keepReport` derselbe wie `report`; sonst der
    /// unannotierte (`measure` liest ohne `keepReport` keine Transkripte, E15), nur mit der billigen Zählung (E23).
    func run(keepReport: Bool, remote: Bool, expanded: Set<String> = [], system: [SystemLoad] = [])
        -> (summary: AgentSummary, report: AgentReport?, remote: AgentReport?) {
        let result = measure(keepReport: keepReport, expanded: expanded, system: system)
        return (result.0, keepReport ? result.1 : nil, remote ? result.1 : nil)
    }

    /// Wie `run(keepReport: true)`, liefert zusätzlich die frischen Prozesse (mit cwd) für die Quit-Prüfung.
    func runForQuit(expanded: Set<String> = []) -> (summary: AgentSummary, report: AgentReport, processes: [ProcessSnapshot]) {
        let result = measure(keepReport: true, expanded: expanded, system: [])
        return (result.0, result.1, result.2)
    }

    private func measure(keepReport: Bool, expanded: Set<String>,
                         system: [SystemLoad]) -> (AgentSummary, AgentReport, [ProcessSnapshot]) {
        historyBytesThisRun = 0
        metaReadsThisRun = 0
        // Ohne Vorlauf liefert die Tabelle CPU 0 – der Lauf meldet das als „nicht gemessen“.
        let firstRun = table == nil
        let table = self.table ?? ProcessTable()
        self.table = table

        let scanned = scan(table)

        // K3: ein host_processor_info je Lauf (im Prozess, kein Prozessstart), auch bei geschlossenem Dashboard.
        let ticks = HostTicks.read()
        let hostShare = ticks.flatMap { hostCPU.share(ticks: $0) }
        let cores = (ticks?.count ?? 0) / Int(CPU_STATE_MAX)

        // cwd nur für Kandidaten holen, je Identität einmal.
        let candidates = AgentClassifier.cwdCandidates(in: scanned)
        // Nachfahren eines Codex-Servers wechseln mit `cd` das Projekt: bei offenem Dashboard
        // jeden Lauf neu lesen. Wurzeln und der Rest bleiben gecacht.
        let rereads = keepReport ? AgentClassifier.serverDescendants(in: scanned) : []
        var processes: [ProcessSnapshot] = []
        processes.reserveCapacity(scanned.count)
        for process in scanned {
            var cwd = process.cwd
            if cwd == nil, candidates.contains(process.pid) {
                if let cached = cwdCache[process.identity], !rereads.contains(process.pid) {
                    cwd = cached
                } else if let misses = cwdMissing[process.identity], misses < Self.cwdRetryRuns {
                    cwdMissing[process.identity] = misses + 1
                } else {
                    if let fresh = currentDirectory(process.pid) {
                        cwdCache[process.identity] = fresh
                        cwdMissing[process.identity] = nil
                        cwd = fresh
                    } else {
                        cwdMissing[process.identity] = 1
                        // Eine alte Angabe nicht behalten, wenn der Prozess sie nicht mehr hergibt.
                        cwdCache[process.identity] = nil
                    }
                }
            }
            processes.append(ProcessSnapshot(
                identity: process.identity, ppid: process.ppid, uid: process.uid,
                name: process.name, path: process.path, cwd: cwd,
                footprint: process.footprint, cpuPercent: process.cpuPercent
            ))
        }

        let launchCandidates = AgentClassifier.launchCandidates(in: processes)
        var launches: [pid_t: ClaudeLaunch] = [:]
        for process in processes where launchCandidates.contains(process.pid) {
            let identity = process.identity
            if let cached = launchCache[identity] {
                launches[process.pid] = cached
                continue
            }
            let missing = launchMissing[identity]
            if let missing {
                if missing.attempts >= Self.launchMaxAttempts { continue }
                if missing.runs < Self.cwdRetryRuns {
                    launchMissing[identity] = (missing.attempts, missing.runs + 1)
                    continue
                }
            }
            launchReads += 1
            if let launch = launchEnvironment(process.pid) {
                launchCache[identity] = launch
                launchMissing[identity] = nil
                launches[process.pid] = launch
            } else {
                launchMissing[identity] = ((missing?.attempts ?? 0) + 1, 1)
            }
        }

        let sessionFiles = readSessions(for: processes)
        var report = {
            var report = AgentClassifier.classify(processes, sessions: sessionFiles,
                                                  projectSlugs: projectSlugs(), resolver: resolver, launches: launches)
            report.cpuMeasured = !firstRun
            return report
        }()

        // E22/E23: Die Zahl laufender Agenten gibt es in jedem Lauf (auch geschlossen), nur über Ordner- und
        // Dateistempel – kein Transkript-Inhalt.
        countAgents(&report, processes: processes, sessions: sessionFiles)
        let chatIDs = Set(report.chats.map(\.id))
        agentCountCache = agentCountCache.filter { chatIDs.contains($0.key) }

        // Ablauf auch bei geschlossenem Dashboard, bevor ein Wiederöffnen den Stempel löscht.
        let measuredAt = now()
        var observed: [ObservedRun] = []
        for chat in report.chats {
            guard case .chat(let tool) = chat.kind, tool == .codex || tool == .agy else { continue }
            for info in chat.subagents where info.tool != .claude {
                let parts = info.id.split(separator: ":", omittingEmptySubsequences: false)
                guard parts.count == 2, let pid = pid_t(parts[0]), let micros = Int64(parts[1]) else { continue }
                let launch = info.tool == .codex ? launches[pid] : nil
                observed.append(ObservedRun(key: info.id, tool: info.tool, ownerID: chat.parentID ?? chat.id,
                                            start: Double(micros) / 1_000_000, pid: pid,
                                            argvModel: ModelName.display(launch?.codexModel),
                                            argvEffort: launch?.codexEffort.flatMap(Effort.init(rawValue:))))
            }
            let key = "\(chat.rootPID):\(chat.rootStartMicroseconds)"
            if chat.parentID == nil, chat.subagents.isEmpty, chat.id == "\(tool.rawValue):\(key)" {
                let launch = tool == .codex ? launches[chat.rootPID] : nil
                observed.append(ObservedRun(key: key, tool: tool, ownerID: chat.id,
                                            start: Double(chat.rootStartMicroseconds) / 1_000_000, pid: chat.rootPID,
                                            argvModel: ModelName.display(launch?.codexModel),
                                            argvEffort: launch?.codexEffort.flatMap(Effort.init(rawValue:))))
            }
        }
        runLedger.observe(observed, at: measuredAt.timeIntervalSince1970)
        historyCache = historyCache.filter {
            chatIDs.contains($0.key) && ($0.value.closedAt.map { measuredAt.timeIntervalSince($0) <= Self.historyKeep } ?? true)
        }
        historyNames = historyNames.filter { historyCache[$0.key] != nil }
        for id in historyCache.keys where !expanded.contains(id) || !keepReport {
            if historyCache[id]?.closedAt == nil { historyCache[id]?.closedAt = measuredAt }
        }

        // E15: Transkripte nur bei offenem Dashboard anfassen; sonst kein Zugriff und kein Cache.
        if keepReport {
            annotate(&report, processes: processes, sessions: sessionFiles, expanded: expanded)
            attachHistory(&report, processes: processes, sessions: sessionFiles, expanded: expanded, at: measuredAt)
            transcriptCache = transcriptCache.filter { chatIDs.contains($0.key) }
            attachLoad(&report, processes: processes, system: system, hostShare: hostShare,
                       cores: cores > 0 ? cores : ProcessInfo.processInfo.activeProcessorCount)
        } else {
            dropTranscripts()
        }

        report = RunNesting.nest(report)

        // Aufräumen: nur lebende Identitäten und gesehene cwds bleiben im Speicher.
        let alive = Set(processes.map(\.identity))
        cwdCache = cwdCache.filter { alive.contains($0.key) }
        cwdMissing = cwdMissing.filter { alive.contains($0.key) }
        sessionCache = sessionCache.filter { alive.contains($0.key) }
        launchCache = launchCache.filter { alive.contains($0.key) }
        launchMissing = launchMissing.filter { alive.contains($0.key) }
        resolver.retain(cwds: Set(processes.compactMap(\.cwd)))

        let names = Dictionary(processes.map { ($0.pid, $0.name) }, uniquingKeysWith: { first, _ in first })
        return (AgentSummary(report: report, processNames: names), report, processes)
    }

    /// Tabelle und alle Zwischenspeicher weg (AI-Item aus).
    func stop() {
        table = nil
        cwdCache = [:]
        cwdMissing = [:]
        launchCache = [:]
        launchMissing = [:]
        sessionCache = [:]
        slugCache = nil
        agentCountCache = [:]
        hostCPU = HostCPUMemory()
        dropTranscripts()
        historyCache = [:]
        historyNames = [:]
        historyRoundRobin = 0
        resolver.retain(cwds: [])
    }

    /// Transkript- und Agent-Modell-Cache leeren (Dashboard zu, E15). Der Zähl-Cache bleibt (R3), aber ohne
    /// Freitext: `description` wird aus `running` geleert, die Gedächtnis-Einträge fallen weg (ids und Zähler
    /// bleiben); der nächste Zähllauf liest meta.json neu, sodass ein später geöffnetes Dashboard sie wieder hat.
    func dropTranscripts() {
        for var entry in runLedger.entries.values {
            entry.cursor = nil
            entry.lastRead = nil
            runLedger.update(entry)
        }
        historyNames = [:]
        let closed = now()
        for id in historyCache.keys where historyCache[id]?.closedAt == nil {
            historyCache[id]?.closedAt = closed
        }
        transcriptCache = [:]
        gpuRates = GPURateMemory()
        agentModelCache = [:]
        for (key, var entry) in agentCountCache {
            entry.running = entry.running.map {
                SubagentInfo(id: $0.id, type: $0.type, description: "", model: $0.model)
            }
            entry.memory.metas = [:]
            agentCountCache[key] = entry
        }
    }

    // MARK: Last

    /// `childCPUPercent` je Chat und `report.load` (Ziel 5, E24/E25). Nur bei offenem Dashboard; genau ein
    /// `gpu.read()` je Lauf. Die GPU-Rate braucht zwei Läufe, der erste liefert keine.
    private func attachLoad(_ report: inout AgentReport, processes: [ProcessSnapshot], system: [SystemLoad],
                            hostShare: Double?, cores: Int) {
        var cpu: [pid_t: Double] = [:]
        for process in processes { cpu[process.pid] = process.cpuPercent }
        for index in report.chats.indices {
            let chat = report.chats[index]
            report.chats[index].childCPUPercent = chat.memberPIDs.filter { $0 != chat.rootPID }
                .reduce(0) { $0 + (cpu[$1] ?? 0) }
        }
        let samples = gpu.read()
        var names: [pid_t: String] = [:]
        for sample in samples where names[sample.pid] == nil { names[sample.pid] = sample.name }
        let rates = gpuRates.rates(samples, at: ProcessInfo.processInfo.systemUptime)
        report.load = AgentLoadRules.load(processes: processes, chats: report.chats, gpu: rates, gpuNames: names,
                                          system: system, hostCPU: hostShare, cores: cores)
    }

    // MARK: Tätigkeit

    /// Setzt `activity`, `role`, `model` und `subagents` (E12–E20). Nur für offenes Dashboard; liest Transkripte
    /// nur bei geänderter Datei, Agent-Transkripte nur für aufgeklappte Chats.
    private func annotate(_ report: inout AgentReport, processes: [ProcessSnapshot], sessions: [pid_t: SessionFile],
                          expanded: Set<String>) {
        var names: [pid_t: String] = [:]
        var directories: [pid_t: String] = [:]
        for process in processes {
            names[process.pid] = process.name
            if let cwd = process.cwd { directories[process.pid] = cwd }
        }
        var liveAgentKeys = Set<String>()
        for index in report.chats.indices {
            let chat = report.chats[index]
            if case .leftRunning = chat.kind { continue }
            let process = AgentActivityRules.processActivity(names: chat.memberPIDs.compactMap { names[$0] })
            var signals: TranscriptSignals?
            if case .chat(.claude) = chat.kind,
               let session = sessions[chat.rootPID],
               session.matches(startedAtMicroseconds: chat.rootStartMicroseconds) {
                report.chats[index].role = .main
                if let sessionId = session.sessionId, let cwd = directories[chat.rootPID] {
                    let slug = ProjectResolver.slug(cwd)
                    if TranscriptDirectory.isSafeSlug(slug) {
                        let read = transcriptSignals(for: chat.id, slug: slug, sessionId: sessionId)
                        signals = read.signals
                        report.chats[index].model = read.model
                        var running = agentCountCache[chat.id]?.running ?? []
                        if expanded.contains(chat.id) {
                            running = running.map {
                                var agent = $0
                                agent.model = agentModel(for: agent, chatID: chat.id, slug: slug, sessionId: sessionId)
                                return agent
                            }
                        }
                        liveAgentKeys.formUnion(running.map { "\(chat.id)/\($0.id)" })
                        report.chats[index].subagents = running
                    }
                }
            }
            report.chats[index].activity = AgentActivityRules.combine(
                status: chat.status, transcript: signals, process: process)
        }
        // Nur laufende ids behalten.
        agentModelCache = agentModelCache.filter { liveAgentKeys.contains($0.key) }
    }

    /// Zahl laufender Agenten je Claude-Chat mit passender Sitzung (alle Chats, E22). Ordnerstempel in jedem Lauf,
    /// Liste und Dateistempel nur bei Änderung; zählt nur `subagentAccesses`.
    private func countAgents(_ report: inout AgentReport, processes: [ProcessSnapshot],
                             sessions: [pid_t: SessionFile]) {
        var directories: [pid_t: String] = [:]
        for process in processes {
            if let cwd = process.cwd { directories[process.pid] = cwd }
        }
        for index in report.chats.indices {
            let chat = report.chats[index]
            guard case .chat(.claude) = chat.kind,
                  let session = sessions[chat.rootPID],
                  session.matches(startedAtMicroseconds: chat.rootStartMicroseconds),
                  let sessionId = session.sessionId, let cwd = directories[chat.rootPID] else {
                agentCountCache[chat.id] = nil
                continue
            }
            let slug = ProjectResolver.slug(cwd)
            guard TranscriptDirectory.isSafeSlug(slug) else {
                agentCountCache[chat.id] = nil
                continue
            }
            report.chats[index].runningAgents = countAgents(for: chat.id, slug: slug, sessionId: sessionId).count
        }
    }

    private func countAgents(for id: String, slug: String, sessionId: String) -> [SubagentInfo] {
        subagentAccesses += 1
        guard let folder = transcripts.subagentsStamp(slug: slug, sessionId: sessionId) else {
            agentCountCache[id] = nil
            return []
        }
        let cached = agentCountCache[id].flatMap { $0.slug == slug && $0.sessionId == sessionId ? $0 : nil }
        var entry = cached ?? AgentCount(slug: slug, sessionId: sessionId, folder: folder, ids: [],
                                         expired: [], missing: [], memory: SubagentMemory(), running: [])
        // Liste nur bei neuem Ordnerstempel; ein neuer Stempel prüft auch „missing“ wieder (Review 14).
        let folderChanged = cached == nil || entry.folder != folder
        if folderChanged {
            subagentAccesses += 1
            entry.ids = transcripts.subagentIDs(slug: slug, sessionId: sessionId)
            entry.folder = folder
            entry.missing = []
            // Verschwundene ids vergessen (Review: formIntersection).
            entry.expired.formIntersection(entry.ids)
            entry.expiredMeta = entry.expiredMeta.filter { entry.expired.contains($0.key) }
        }
        // Eine abgelaufene id gilt nur, solange ihre meta.json unverändert ist; ein Anhängen an die jsonl ändert
        // den Ordnerstempel nicht. Kein lstat auf die jsonl, nur auf die meta.json.
        for id in entry.expired where transcripts.metaStamp(slug: slug, sessionId: sessionId, id: id)
            != entry.expiredMeta[id] {
            entry.expired.remove(id)
            entry.expiredMeta[id] = nil
        }
        let settled = entry.memory.finished.union(entry.expired).union(entry.missing)
        if folderChanged || !entry.running.isEmpty || entry.ids.contains(where: { !settled.contains($0) }) {
            let scan = transcripts.scanSubagents(slug: slug, sessionId: sessionId, ids: entry.ids,
                                                 skip: entry.expired.union(entry.missing), now: now(),
                                                 memory: &entry.memory)
            entry.expired.formUnion(scan.expired)
            for (id, stamp) in scan.expiredMeta { entry.expiredMeta[id] = stamp }
            entry.missing.formUnion(scan.missing)
            entry.running = scan.running
            subagentAccesses += scan.lstats + scan.metaReads
            metaReadsThisRun += scan.metaReads
        }
        agentCountCache[id] = entry
        return entry.running
    }

    /// Modell eines laufenden Agenten: meta.json zuerst, fehlende Teile aus dem Transkript-Ende (R4).
    private func agentModel(for agent: SubagentInfo, chatID: String, slug: String, sessionId: String) -> ModelInfo? {
        let meta = agent.model
        if let meta, meta.model != nil, meta.effort != nil { return meta }
        let key = "\(chatID)/\(agent.id)"
        var tail: ModelInfo?
        if let cached = agentModelCache[key], cached.model != nil {
            tail = cached.model
        } else {
            transcriptAccesses += 1
            if let stamp = transcripts.agentStamp(slug: slug, sessionId: sessionId, id: agent.id) {
                if let cached = agentModelCache[key], cached.stamp == stamp {
                    tail = cached.model
                } else {
                    transcriptAccesses += 1
                    agentTailReads += 1
                    if let data = transcripts.agentTail(slug: slug, sessionId: sessionId, id: agent.id) {
                        tail = AgentActivityRules.model(tail: data.data, fromFileStart: data.fromFileStart,
                                                        sidechain: true)
                    }
                    agentModelCache[key] = (stamp, tail)
                }
            }
        }
        let merged = ModelInfo(model: meta?.model ?? tail?.model, effort: meta?.effort ?? tail?.effort)
        return merged.model == nil && merged.effort == nil ? nil : merged
    }

    /// Signale und Modell des Transkript-Endes; neu gelesen nur bei geändertem Stempel (mtime, Größe).
    private func transcriptSignals(for id: String, slug: String, sessionId: String)
        -> (signals: TranscriptSignals?, model: ModelInfo?) {
        transcriptAccesses += 1
        guard let stamp = transcripts.stamp(slug: slug, sessionId: sessionId) else {
            transcriptCache[id] = nil
            return (nil, nil)
        }
        let cached = transcriptCache[id].flatMap { $0.slug == slug && $0.sessionId == sessionId ? $0 : nil }
        if let cached, cached.stamp == stamp { return (cached.signals, cached.model) }
        transcriptAccesses += 1
        transcriptReads += 1
        var signals: TranscriptSignals?
        var model = cached?.model
        if let tail = transcripts.readTail(slug: slug, sessionId: sessionId) {
            signals = AgentActivityRules.signals(tail: tail.data, fromFileStart: tail.fromFileStart)
            // R5: Findet das neue Endstück kein Modell, bleibt das zuletzt bekannte.
            model = AgentActivityRules.model(tail: tail.data, fromFileStart: tail.fromFileStart) ?? model
        }
        transcriptCache[id] = (slug, sessionId, stamp, signals, model)
        return (signals, model)
    }

    // MARK: Verlauf

    private func attachHistory(_ report: inout AgentReport, processes: [ProcessSnapshot],
                               sessions: [pid_t: SessionFile], expanded: Set<String>, at date: Date) {
        let time = date.timeIntervalSince1970
        let directories = Dictionary(processes.compactMap { process in
            process.cwd.map { (process.pid, $0) }
        }, uniquingKeysWith: { first, _ in first })
        var eligible: [String: (index: Int, slug: String, sid: String, path: String)] = [:]
        for index in report.chats.indices {
            let chat = report.chats[index]
            guard expanded.contains(chat.id), case .chat(.claude) = chat.kind,
                  let session = sessions[chat.rootPID], session.matches(startedAtMicroseconds: chat.rootStartMicroseconds),
                  let sid = session.sessionId, let cwd = directories[chat.rootPID] else { continue }
            let slug = ProjectResolver.slug(cwd)
            guard TranscriptDirectory.isSafeSlug(slug), TranscriptDirectory.isSafeID(sid),
                  transcripts.stamp(slug: slug, sessionId: sid) != nil,
                  let url = transcripts.transcriptURL(slug: slug, sessionId: sid) else { continue }
            eligible[chat.id] = (index, slug, sid, url.path)
            if let entry = historyCache[chat.id], entry.slug != slug || entry.sessionId != sid {
                historyCache[chat.id] = nil
                historyNames[chat.id] = nil
            }
            historyCache[chat.id]?.closedAt = nil
        }
        let root = RunFile.root(for: .codexRollout, home: runHome)
        if var entry = runLedger.entries.values.filter({
            expanded.contains($0.ownerID) && $0.tool == .codex && $0.end == nil && $0.probe.state == .searching
        }).min(by: { $0.key < $1.key }) {
            entry.probe.record(RunFile.match(openFiles(entry.pid) ?? [], kind: .codexRollout, root: root, uid: runUID))
            runProbes += 1
            runLedger.update(entry)
        }
        // Fertige Einträge und Neuaufbauten nach .rebuild warten bis zum nächsten Abtastlauf.
        var finished = Set<String>()
        // Noch ladende Einträge setzen in Schritt (3) am selben Deskriptor fort.
        var openedFiles: [String: RunFileOpened] = [:]
        defer { for file in openedFiles.values { close(file.descriptor) } }
        func readRuns(budget: inout Int) {
            let candidates = runLedger.entries.values.filter {
                guard expanded.contains($0.ownerID), !finished.contains($0.key) else { return false }
                if case .found = $0.probe.state { return true }
                return false
            }.sorted {
                if ($0.end == nil) != ($1.end == nil) { return $0.end == nil }
                if $0.lastRead != $1.lastRead { return ($0.lastRead ?? -.infinity) < ($1.lastRead ?? -.infinity) }
                return $0.key < $1.key
            }
            for var entry in candidates {
                guard budget > 0, case .found(let path) = entry.probe.state else { continue }
                entry.lastRead = time
                if openedFiles[entry.key] == nil {
                    runFileOpens += 1
                    openedFiles[entry.key] = RunFile.open(path, kind: .codexRollout, root: root, uid: runUID)
                }
                if let file = openedFiles[entry.key] {
                    if var cursor = entry.cursor {
                        switch RolloutReader.advance(&cursor, descriptor: file.descriptor, identity: file.identity,
                                                     size: file.size, now: time, budget: &budget) {
                        case .rebuild:
                            entry.cursor = nil
                            finished.insert(entry.key)
                        case .advanced, .unchanged:
                            entry.cursor = cursor
                        }
                    } else {
                        entry.cursor = rolloutBuild(file.descriptor, file.identity, file.size, entry.start, time, &budget)
                        if entry.cursor == nil { entry.probe.giveUp() }
                    }
                } else {
                    entry.probe.giveUp()
                    entry.cursor = nil
                }
                if entry.cursor?.loaded == true { finished.insert(entry.key) }
                runLedger.update(entry)
            }
        }
        var budget = Self.historyBytesPerRun
        let allowance = min(524_288, budget)
        var quarter = allowance
        readRuns(budget: &quarter)
        budget -= allowance - quarter
        let ids = eligible.keys.sorted()
        let loaded = ids.filter { historyCache[$0]?.cursor.loaded == true }
        let loading = ids.filter { historyCache[$0]?.cursor.loaded == false }
        var rotated = loading
        if !loading.isEmpty {
            let offset = historyRoundRobin % loading.count
            rotated = Array(loading[offset...]) + Array(loading[..<offset])
            historyRoundRobin = (offset + 1) % loading.count
        }
        for id in loaded + rotated {
            guard budget > 0, var entry = historyCache[id], let target = eligible[id] else { continue }
            switch TranscriptHistoryReader.advance(&entry.cursor, path: target.path, now: time, budget: &budget) {
            case .rebuild:
                historyCache[id] = nil
                historyNames[id] = nil
            case .advanced:
                historyAdvances += 1
                historyCache[id] = entry
            case .unchanged:
                historyCache[id] = entry
            }
        }
        for id in ids where historyCache[id] == nil {
            guard budget > 0, let target = eligible[id] else { continue }
            historyBuilds += 1
            if let cursor = TranscriptHistoryReader.build(path: target.path, now: time, budget: &budget) {
                historyCache[id] = HistoryEntry(slug: target.slug, sessionId: target.sid, cursor: cursor)
            }
        }
        for id in ids {
            guard let target = eligible[id], var entry = historyCache[id] else { continue }
            if budget > 0 {
                updateHistoryAgents(&entry, chat: report.chats[target.index], budget: &budget, now: time)
            }
            historyCache[id] = entry
        }
        readRuns(budget: &budget)
        for id in ids {
            guard let target = eligible[id], var entry = historyCache[id] else { continue }
            var runs = entry.agents.values.compactMap(\.run).sorted { $0.agentID < $1.agentID }
            if entry.cursor.loaded {
                // Derselbe 15-s-Schritt wie in `history(runs:now:)`, sonst fehlt einer Bahn bis zu 15 s ihre Listenzeile.
                let step = floor(time / Self.historyStep) * Self.historyStep
                let past = pastHistoryAgents(runs, chatID: id, entry: entry, now: step)
                let models = Dictionary(past.compactMap { info in info.model.map { (info.id, $0) } },
                                        uniquingKeysWith: { first, _ in first })
                for index in runs.indices where !runs[index].running {
                    if let model = models[runs[index].agentID] {
                        runs[index].model = ModelAlias.of(display: model.model)
                        runs[index].effort = model.effort.flatMap(Effort.init(rawValue:))
                    }
                }
                runs += runLedger.runs(owner: id, now: step)
                let last = entry.cursor.builder.phases.last.map {
                    HistoryRefreshKey.Section(start: $0.start, state: $0.state, model: $0.model,
                        effort: $0.effort, planning: $0.planning, promptOffset: $0.promptOffset)
                }
                let key = HistoryRefreshKey(step: step, phaseCount: entry.cursor.builder.phases.count,
                    last: last, loadedFrom: entry.cursor.builder.loadedFrom,
                    lanes: runs.map { HistoryRefreshKey.Lane(agentID: $0.agentID, running: $0.running, end: $0.end, segments: $0.segments) })
                if key != entry.shownKey {
                    entry.shown = entry.cursor.builder.history(runs: runs, now: step)
                    entry.shownKey = key
                }
                report.chats[target.index].history = entry.shown
                let combined = past + runLedger.agents(owner: id).past
                let lanes = entry.shown?.lanes ?? []
                report.chats[target.index].pastAgents = combined.enumerated().sorted {
                    let a = $0, b = $1
                    let left = lanes.first { $0.agentID == a.element.id }?.end ?? -.infinity
                    let right = lanes.first { $0.agentID == b.element.id }?.end ?? -.infinity
                    return left == right ? a.offset < b.offset : left > right
                }.map(\.element)
            }
            historyCache[id] = entry
        }
        let step = floor(time / Self.historyStep) * Self.historyStep
        for index in report.chats.indices {
            let chat = report.chats[index]
            if chat.kind == .chat(.codex), chat.parentID == nil, expanded.contains(chat.id) {
                report.chats[index].history = runLedger.standaloneHistory(owner: chat.id, now: step)
            }
            let running = runLedger.agents(owner: chat.parentID ?? chat.id).running
            for agentIndex in chat.subagents.indices where chat.subagents[agentIndex].tool != .claude {
                if let info = running.first(where: { $0.id == chat.subagents[agentIndex].id }) {
                    report.chats[index].subagents[agentIndex].model = info.model
                }
            }
        }
        historyBytesThisRun = Self.historyBytesPerRun - budget
    }

    /// Dateikennung ohne Inhaltslesung; Ersetzen einer Datei invalidiert auch den gemerkten Kopf.
    private func historyIdentity(path: String) -> FileIdentity? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        guard let file = FileIdentity.of(descriptor: descriptor), file.regular else { return nil }
        return file.identity
    }

    private func updateHistoryAgents(_ entry: inout HistoryEntry, chat: AgentChat,
                                     budget: inout Int, now: TimeInterval) {
        guard let count = agentCountCache[chat.id] else {
            entry.agents = [:]
            entry.agentStamps = [:]
            return
        }
        let running = Dictionary(chat.subagents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let changed = entry.agentFolder != count.folder
        let known = Set(count.ids)
        entry.agentStamps = entry.agentStamps.filter { known.contains($0.key) }
        for id in count.ids where changed || running[id] != nil || entry.agents[id]?.run?.running == true
            || entry.agents[id]?.headFailed == true || entry.agents[id]?.tailFailed == true {
            entry.agentStamps[id] = transcripts.agentStamp(slug: entry.slug, sessionId: entry.sessionId, id: id)
        }
        entry.agentFolder = count.folder
        let newest = entry.agentStamps.filter { $0.value.modified.timeIntervalSince1970 >= now - HistoryBuilder.window }
            .sorted { $0.value.modified == $1.value.modified ? $0.key < $1.key : $0.value.modified > $1.value.modified }
            .prefix(Self.maxHistoryAgents)
        let selected = Set(newest.map(\.key))
        entry.agentStamps = entry.agentStamps.filter { selected.contains($0.key) }
        entry.agents = entry.agents.filter { selected.contains($0.key) }
        historyNames[chat.id] = historyNames[chat.id]?.filter { selected.contains($0.key) }
        for (id, stamp) in newest {
            guard budget > 0 else { break }
            let cached = entry.agents[id]
            guard let path = transcripts.agentFilePath(slug: entry.slug, sessionId: entry.sessionId, id: id) else { continue }
            let identity = historyIdentity(path: path)
            let sameIdentity = cached?.identity == identity
            let unchanged = cached?.stamp == stamp && sameIdentity
            if unchanged, cached?.run?.running == false, running[id] == nil { continue }
            var start = sameIdentity ? cached?.start : nil
            var headFailed = unchanged && cached?.headFailed == true
            var tailFailed = unchanged && cached?.tailFailed == true
            if start == nil && !headFailed {
                let available = budget
                historyAgentHeads += 1
                start = TranscriptHistoryReader.agentStart(path: path, budget: &budget)
                // Nur vollständige Fehlversuche merken; Restbudget wird im nächsten Lauf nachgeholt.
                let required = min(stamp.size, Int64(TranscriptHistoryReader.maxHead))
                headFailed = start == nil && (budget > 0 || Int64(available) >= required)
            }
            var run = cached?.run
            if cached?.start != start || !sameIdentity || (running[id] == nil && !unchanged) { run = nil }
            if let start {
                if let info = running[id] {
                    run = AgentRun(agentID: id, start: start.start, end: nil, running: true,
                        model: ModelAlias.of(display: info.model?.model), effort: info.model?.effort.flatMap(Effort.init(rawValue:)))
                    tailFailed = false
                } else if budget > 0 && !tailFailed && (!unchanged || run == nil || run?.running == true || cached?.start != start) {
                    let available = budget
                    historyAgentReads += 1
                    run = TranscriptHistoryReader.agentRun(path: path, id: id, start: start, budget: &budget)
                    let required = min(stamp.size, Int64(TranscriptDirectory.tailBytes))
                    tailFailed = run == nil && (budget > 0 || Int64(available) >= required)
                }
            } else {
                run = nil
            }
            // Nur Stempel, Kennung und Strukturwerte halten, keinen gelesenen Text.
            entry.agents[id] = HistoryEntry.Agent(stamp: stamp, identity: identity, start: start, run: run,
                                                  headFailed: headFailed, tailFailed: tailFailed)
        }
    }

    private func pastHistoryAgents(_ runs: [AgentRun], chatID: String, entry: HistoryEntry, now: TimeInterval) -> [SubagentInfo] {
        var result: [SubagentInfo] = []
        for run in runs.filter({ !$0.running && ($0.end ?? -.infinity) >= now - HistoryBuilder.window }).sorted(by: {
            $0.end == $1.end ? $0.agentID < $1.agentID : ($0.end ?? 0) > ($1.end ?? 0)
        }) {
            var info = historyNames[chatID]?[run.agentID]
            if info == nil && metaReadsThisRun < TranscriptDirectory.maxMetaFiles {
                metaReadsThisRun += 1
                if let read = transcripts.meta(slug: entry.slug, sessionId: entry.sessionId, id: run.agentID) {
                    info = SubagentInfo(id: run.agentID, type: read.meta.name,
                        description: read.meta.description, model: read.meta.model)
                    historyNames[chatID, default: [:]][run.agentID] = info
                }
            }
            if var info {
                let model = ModelInfo(model: info.model?.model ?? run.model?.display,
                                      effort: info.model?.effort ?? run.effort?.rawValue)
                info.model = model.model == nil && model.effort == nil ? nil : model
                result.append(info)
            }
        }
        return result
    }

    // MARK: Zwischenspeicher

    private func readSessions(for processes: [ProcessSnapshot]) -> [pid_t: SessionFile] {
        var result: [pid_t: SessionFile] = [:]
        var reads = 0
        // Feste Reihenfolge, damit die Obergrenze von Lauf zu Lauf dieselben Sitzungen zuerst nimmt.
        for process in processes.filter({ $0.name == "claude" }).sorted(by: { $0.pid < $1.pid }) {
            guard let mtime = sessions.modificationDate(pid: process.pid) else { continue }
            if let cached = sessionCache[process.identity], cached.mtime == mtime {
                if let file = cached.file { result[process.pid] = file }
                continue
            }
            guard reads < Self.maxSessionReadsPerRun else { continue }
            reads += 1
            sessionFileReads += 1
            let file = sessions.read(pid: process.pid)
            sessionCache[process.identity] = (mtime, file)
            if let file { result[process.pid] = file }
        }
        return result
    }

    /// Namen der Projektordner unter ~/.claude/projects; nur bei geänderter Ordner-mtime neu gelesen.
    private func projectSlugs() -> Set<String> {
        let attributes = try? FileManager.default.attributesOfItem(atPath: projectsDirectory.path)
        let mtime = attributes?[.modificationDate] as? Date
        if let cache = slugCache, cache.mtime == mtime { return cache.slugs }
        var slugs: Set<String> = []
        if mtime != nil,
           let names = try? FileManager.default.contentsOfDirectory(atPath: projectsDirectory.path) {
            slugs = Set(names)
        }
        slugCache = (mtime, slugs)
        return slugs
    }
}
