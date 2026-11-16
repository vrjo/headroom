import Foundation
import ProcessCore

/// Bleibt bei geschlossenem Dashboard erhalten (DASH §5).
struct AgentSummary: Equatable {
    let busyCount: Int
    let footprint: UInt64
    /// nil = noch nicht gemessen (erster Lauf einer ProcessTable hat keinen CPU-Vorlauf).
    let cpuPercent: Double?

    init(report: AgentReport) {
        busyCount = report.busyCount
        footprint = report.footprint
        cpuPercent = report.cpuMeasured ? report.cpuPercent : nil
    }
}

/// Takt der Agentenmessung (DASH §5): aus, solange das AI-Item fehlt; schnell nur bei offenem Dashboard.
enum AgentCadence: Equatable {
    case off, background, foreground

    static func mode(itemShown: Bool, dashboardOpen: Bool) -> AgentCadence {
        guard itemShown else { return .off }
        return dashboardOpen ? .foreground : .background
    }

    var interval: TimeInterval? {
        switch self {
        case .off: return nil
        case .background: return 15
        case .foreground: return 3
        }
    }

    var tolerance: TimeInterval {
        switch self {
        case .off: return 0
        case .background: return 5
        case .foreground: return 0.3
        }
    }
}

/// Ein Besitzer, Hauptfaden. Hält die ProcessTable, solange er lebt (CPU-Vorlauf).
final class AgentSampler {
    static let maxSessionReadsPerRun = 200
    static let cwdRetryRuns = 4

    private let sessions: SessionDirectory
    private let projectsDirectory: URL
    private let resolver: ProjectResolver
    private let scan: (ProcessTable) -> [ProcessSnapshot]
    private let currentDirectory: (pid_t) -> String?

    private var table: ProcessTable?
    /// cwd je Identität; Fehlschläge werden in `cwdMissing` gemerkt, damit nicht jeder Lauf
    /// den teuren Aufruf wiederholt.
    private var cwdCache: [ProcessCore.ProcessIdentity: String] = [:]
    /// Läufe seit dem Fehlschlag; nach `cwdRetryRuns` wird neu gefragt (cwd kann später lesbar sein).
    private var cwdMissing: [ProcessCore.ProcessIdentity: Int] = [:]
    /// Sitzungsdatei je Identität samt mtime – neu gelesen nur bei geänderter mtime.
    private var sessionCache: [ProcessCore.ProcessIdentity: (mtime: Date, file: SessionFile?)] = [:]
    private var slugCache: (mtime: Date?, slugs: Set<String>)?

    private(set) var sessionFileReads = 0
    private(set) var transcriptReads = 0      // Aufrufe von readTail
    private(set) var transcriptAccesses = 0   // jeder Aufruf einer TranscriptDirectory-Methode

    init(sessions: SessionDirectory = .live,
         projectsDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects", isDirectory: true),
         resolver: ProjectResolver = ProjectResolver(),
         scan: @escaping (ProcessTable) -> [ProcessSnapshot] = { $0.scan() },
         currentDirectory: @escaping (pid_t) -> String? = { ProcessTable.currentDirectory($0) }) {
        self.sessions = sessions
        self.projectsDirectory = projectsDirectory
        self.resolver = resolver
        self.scan = scan
        self.currentDirectory = currentDirectory
    }

    var isTableAlive: Bool { table != nil }

    func run(keepReport: Bool) -> (summary: AgentSummary, report: AgentReport?) {
        let result = measure(keepReport: keepReport)
        return (result.0, keepReport ? result.1 : nil)
    }

    /// Wie `run(keepReport: true)`, liefert zusätzlich die frischen Prozesse (mit cwd) für die Quit-Prüfung.
    func runForQuit() -> (summary: AgentSummary, report: AgentReport, processes: [ProcessSnapshot]) {
        let result = measure(keepReport: true)
        return (result.0, result.1, result.2)
    }

    private func measure(keepReport: Bool) -> (AgentSummary, AgentReport, [ProcessSnapshot]) {
        // Ohne Vorlauf liefert die Tabelle CPU 0 – der Lauf meldet das als „nicht gemessen“.
        let firstRun = table == nil
        let table = self.table ?? ProcessTable()
        self.table = table

        let scanned = scan(table)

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

        let sessionFiles = readSessions(for: processes)
        let report = {
            var report = AgentClassifier.classify(processes, sessions: sessionFiles,
                                                  projectSlugs: projectSlugs(), resolver: resolver)
            report.cpuMeasured = !firstRun
            return report
        }()

        // Aufräumen: nur lebende Identitäten und gesehene cwds bleiben im Speicher.
        let alive = Set(processes.map(\.identity))
        cwdCache = cwdCache.filter { alive.contains($0.key) }
        cwdMissing = cwdMissing.filter { alive.contains($0.key) }
        sessionCache = sessionCache.filter { alive.contains($0.key) }
        resolver.retain(cwds: Set(processes.compactMap(\.cwd)))

        return (AgentSummary(report: report), report, processes)
    }

    /// Tabelle und alle Zwischenspeicher weg (AI-Item aus).
    func stop() {
        table = nil
        cwdCache = [:]
        cwdMissing = [:]
        sessionCache = [:]
        slugCache = nil
        resolver.retain(cwds: [])
    }

    /// Transkript- und Subagenten-Cache leeren (Dashboard zu, E15).
    func dropTranscripts() {}  // K3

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
