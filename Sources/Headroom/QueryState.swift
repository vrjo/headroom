import Foundation
import HeadroomQueryCore

/// Zustand für den Abfrage-Socket (M-C1). Der Server-Faden sieht nur diese Klasse, nie `MonitorModel`: Der
/// Hauptfaden schreibt fertige Werte hinein (`update`), der Server liest sie in `response(for:)`.
/// Hinter dem `NSLock` liegen nur Zuweisungen und Kopien – keine Messung, kein Dateizugriff, keine
/// Hauptfaden-Synchronisation –, damit `respond` des Servers nie blockiert. Die Agentenliste bleibt nur, solange
/// der Hauptfaden sie liefert (`update(agents: nil, …)` gibt sie frei); `QueryState` hält nie einen `AgentReport`.
final class QueryState {
    private let host: String
    private let clock: () -> Date

    // Alles Folgende hinter `lock`.
    private let lock = NSLock()
    private var system: QuerySystem?
    private var agents: [QueryAgent]?
    private var apps: [QueryApp]?
    private var lastDemand: Date?
    private var demandHandler: (() -> Void)?

    init(host: String = QueryState.localHostName(), clock: @escaping () -> Date = Date.init) {
        self.host = host
        self.clock = clock
    }

    /// Rechnername bis zum ersten ".", bereinigt; leer → "mac".
    static func localHostName() -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count - 1) == 0 else { return "mac" }
        let full = String(cString: buffer)
        let short = full.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let cleaned = AgentText.clean(short)
        return cleaned.isEmpty ? "mac" : cleaned
    }

    func setDemandHandler(_ handler: @escaping () -> Void) {
        lock.lock()
        demandHandler = handler
        lock.unlock()
    }

    func update(system: QuerySystem?) {
        lock.lock()
        self.system = system
        lock.unlock()
    }

    func update(agents: [QueryAgent]?, apps: [QueryApp]?) {
        lock.lock()
        self.agents = agents
        self.apps = apps
        lock.unlock()
    }

    var hasAgents: Bool {
        lock.lock()
        defer { lock.unlock() }
        return agents != nil
    }

    func agentsDemanded(now: Date) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let last = lastDemand else { return false }
        return now.timeIntervalSince(last) < QueryLimits.agentsDemandWindow
    }

    /// Notiert bei `request.agents` den Bedarf (vor dem Bauen), baut die Antwort aus einer Kopie des Zustands und
    /// ruft danach den Handler – außerhalb des Locks, denn er springt auf den Hauptfaden.
    func response(for request: QueryRequest) -> Data {
        let moment = clock()
        lock.lock()
        if request.agents { lastDemand = moment }
        let system = self.system
        let agents = request.agents ? self.agents : nil
        let apps = request.agents ? self.apps : nil
        let handler = request.agents ? demandHandler : nil
        lock.unlock()

        let data = QueryResponse(host: host, at: Int64(moment.timeIntervalSince1970),
                                 system: system, agents: agents, apps: apps).encoded()
        handler?()
        return data
    }

    /// `usagePercent` ist der Anteil der ganzen Maschine (0–100); roh wie `top` (100 = ein Kern) ist er mal Kerne.
    static func system(sample: MemorySample, cpu: CPUSampler.Reading, cores: Int) -> QuerySystem {
        return QuerySystem(cpuPct: cpu.measured ? cpu.usagePercent * Double(cores) : nil,
                           cores: cores, ramUsed: sample.used, ramTotal: sample.total,
                           pressure: sample.level.rawValue, swapUsed: sample.swapUsed, watts: sample.watts)
    }

    /// Nur die festen Felder aus „Abbildung (fest)“ (E21/Format V1): nie `subagents`, `model`, `runningAgents`,
    /// `activity`, `role`, `childCPUPercent`, `load`. „left running“-Zeilen gehören nicht in die Liste.
    static func agents(report: AgentReport) -> (agents: [QueryAgent], apps: [QueryApp]) {
        var agents: [QueryAgent] = []
        for chat in report.chats {
            guard case .chat(let tool) = chat.kind else { continue }
            if agents.count >= QueryLimits.maxAgents { break }
            agents.append(QueryAgent(
                tool: tool.rawValue,
                project: chat.project.map { AgentText.clean($0.name) },
                chat: AgentText.clean(chat.title),
                status: chat.status?.rawValue,
                ram: chat.footprint,
                cpuPct: report.cpuMeasured ? chat.cpuPercent : nil,
                procs: chat.memberPIDs.count))
        }
        let apps = report.apps.map {
            QueryApp(name: AgentText.clean($0.name), ram: $0.footprint, cpuPct: report.cpuMeasured ? $0.cpuPercent : nil)
        }
        return (agents, apps)
    }
}
