// Protokoll von `headroom-query` (M-C1, K2): Anfrage prüfen, Antwort im Format V1 schreiben.
// Nur Foundation, kein AppKit; Server und Client teilen diese Typen. Der Client steht in QueryClient.swift.
import Foundation

public enum QueryLimits {
    public static let version = 1
    public static let maxRequestBytes = 4096            // inklusive "\n"
    public static let maxResponseBytes = 2 * 1024 * 1024
    public static let maxAgents = 200
    public static let sinceFutureSlack: Int64 = 5       // since > now + 5 → bad-since
    public static let maxPathBytes = 103                // sun_path 104 inkl. NUL
    public static let clientTimeout: TimeInterval = 5
    public static let serverDeadline: TimeInterval = 2  // je Verbindung, gesamt
    public static let agentsDemandWindow: TimeInterval = 30
}

public enum QueryExit {
    public static let ok: Int32 = 0          // Antwort ausgegeben
    public static let failed: Int32 = 1      // Fehlerantwort, kaputte/übergroße/leere Antwort, Zeitlimit, fremde Datei
    public static let usage: Int32 = 2       // Aufruf falsch, nichts gesendet
    public static let notRunning: Int32 = 3  // kein Socket oder niemand hört (NETZ §2)
}

public enum QueryPaths {
    /// <home>/Library/Application Support/Headroom/collector.sock (NETZ §2)
    public static func defaultSocket(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        return home.path + "/Library/Application Support/Headroom/collector.sock"
    }
}

public enum QueryError: String, Error, Equatable, CaseIterable {
    case tooLarge = "too-large", notJSON = "not-json", badVersion = "bad-version"
    case badSince = "bad-since", badAgents = "bad-agents"
}

public struct QueryRequest: Equatable {
    public var agents: Bool
    public var since: Int64?
    public init(agents: Bool = false, since: Int64? = nil) {
        self.agents = agents
        self.since = since
    }

    /// `{"agents":<bool>,"since":<int>,"v":1}\n`; `since` fehlt, wenn nil.
    public func encoded() -> Data {
        var wire = RequestWire()
        wire.agents = agents
        wire.since = since
        return QueryWire.line(wire) ?? Data("{\"agents\":false,\"v\":1}\n".utf8)
    }

    /// Prüft eine Anfrage in fester Reihenfolge: Größe (vor dem Parsen), erste Zeile, JSON, `v`, `agents`, `since`.
    public static func parse(_ data: Data, now: Int64) -> Result<QueryRequest, QueryError> {
        // Größe der ganzen Daten zuerst: nichts Übergroßes erreicht den JSON-Parser.
        guard data.count <= QueryLimits.maxRequestBytes else { return .failure(.tooLarge) }
        // Das erste "\n" beendet die Anfrage; es und alles danach wird verworfen (kein zweites Objekt).
        let line = data.firstIndex(of: 0x0A).map { data.prefix(upTo: $0) } ?? data
        // Grobe Tiefenbremse vor dem Parser: mehr als 64 Klammern (auch in Strings gezählt) gelten als kein JSON.
        guard line.reduce(0, { $0 + ($1 == 0x5B || $1 == 0x7B ? 1 : 0) }) <= 64 else { return .failure(.notJSON) }
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(line), options: []),
              let object = parsed as? [String: Any] else { return .failure(.notJSON) }

        guard let version = object["v"], QueryWire.integer(version) == Int64(QueryLimits.version) else {
            return .failure(.badVersion)
        }

        var agents = false
        if let value = object["agents"] {
            guard let flag = QueryWire.boolean(value) else { return .failure(.badAgents) }
            agents = flag
        }

        var since: Int64?
        if let value = object["since"] {
            // `null` ist kein gültiger Typ: er landet hier als NSNull und scheitert an `integer`.
            let latest = now > Int64.max - QueryLimits.sinceFutureSlack ? Int64.max : now + QueryLimits.sinceFutureSlack
            guard let seconds = QueryWire.integer(value), seconds >= 0, seconds <= latest else {
                return .failure(.badSince)
            }
            since = seconds
        }
        return .success(QueryRequest(agents: agents, since: since))
    }
}

public struct QuerySystem: Equatable {
    public var cpuPct: Double?
    public var cores: Int
    public var ramUsed: UInt64
    public var ramTotal: UInt64
    public var pressure: Int
    public var swapUsed: UInt64
    public var watts: Double?
    public var gpuPct: Double?
    public var dcInWatts: Double?
    public init(cpuPct: Double?, cores: Int, ramUsed: UInt64, ramTotal: UInt64, pressure: Int, swapUsed: UInt64, watts: Double?,
                gpuPct: Double? = nil, dcInWatts: Double? = nil) {
        self.cpuPct = cpuPct
        self.cores = cores
        self.ramUsed = ramUsed
        self.ramTotal = ramTotal
        self.pressure = pressure
        self.swapUsed = swapUsed
        self.watts = watts
        self.gpuPct = gpuPct
        self.dcInWatts = dcInWatts
    }
}

public struct QueryAgent: Equatable {
    public var tool: String
    public var project: String?
    public var chat: String
    public var status: String?
    public var ram: UInt64
    public var cpuPct: Double?
    public var procs: Int
    public var model: String?
    public var effort: String?
    public var subagents: Int
    public init(tool: String, project: String?, chat: String, status: String?, ram: UInt64, cpuPct: Double?, procs: Int,
                model: String? = nil, effort: String? = nil, subagents: Int = 0) {
        self.tool = tool
        self.project = project
        self.chat = chat
        self.status = status
        self.ram = ram
        self.cpuPct = cpuPct
        self.procs = procs
        self.model = model
        self.effort = effort
        self.subagents = subagents
    }
}

public struct QueryApp: Equatable {
    public var name: String
    public var ram: UInt64
    public var cpuPct: Double?
    public init(name: String, ram: UInt64, cpuPct: Double?) {
        self.name = name
        self.ram = ram
        self.cpuPct = cpuPct
    }
}

public struct QueryResponse: Equatable {
    public var host: String
    public var at: Int64
    public var system: QuerySystem?
    public var agents: [QueryAgent]?
    public var apps: [QueryApp]?
    public init(host: String, at: Int64, system: QuerySystem?, agents: [QueryAgent]?, apps: [QueryApp]?) {
        self.host = host
        self.at = at
        self.system = system
        self.agents = agents
        self.apps = apps
    }

    /// Ein JSON-Objekt + "\n". Schlüssel immer alle: v, host, os ("macos"), at, system, agents, apps,
    /// history (null), projectHistory (null). Nicht-endliche Zahlen → null. Sortierte Schlüssel.
    public func encoded() -> Data {
        if let data = QueryWire.line(ResponseWire(self)) { return data }
        // Kodieren scheitert praktisch nie; falls doch, dieselbe Antwort ohne Nutzdaten (kann nicht scheitern).
        let bare = QueryResponse(host: host, at: at, system: nil, agents: nil, apps: nil)
        if let data = QueryWire.line(ResponseWire(bare)) { return data }
        return Data("{\"agents\":null,\"apps\":null,\"at\":\(at),\"history\":null,\"host\":\"mac\",\"os\":\"macos\",\"projectHistory\":null,\"system\":null,\"v\":1}\n".utf8)
    }

    /// `{"error":"<rawValue>","v":1}\n`
    public static func error(_ error: QueryError) -> Data {
        return Data("{\"error\":\"\(error.rawValue)\",\"v\":\(QueryLimits.version)}\n".utf8)
    }
}

// MARK: Kodieren und Lesen (intern)

/// Gemeinsame Hilfen: eine Zeile JSON mit sortierten Schlüsseln, strenge Zahlenprüfung beim Lesen.
enum QueryWire {
    static func line<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var data = try? encoder.encode(value) else { return nil }
        data.append(0x0A)
        return data
    }

    /// Echtes JSON-Bool (CFBoolean); eine Zahl 0/1 zählt nicht.
    static func boolean(_ value: Any) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    /// Ganzzahl ohne Bool, ohne Gleitkomma, verlustfrei in Int64.
    static func integer(_ value: Any) -> Int64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              !CFNumberIsFloatType(number) else { return nil }
        var result: Int64 = 0
        guard CFNumberGetValue(number, .sInt64Type, &result) else { return nil }
        return result
    }

    /// Nicht endliche Zahlen gehen nie ins JSON (JSONEncoder würde werfen): sie werden `null`.
    static func finite(_ value: Double?) -> Double? {
        guard let value = value, value.isFinite else { return nil }
        return value
    }
}

private struct RequestWire: Encodable {
    var agents = false
    var since: Int64?

    private enum Keys: String, CodingKey { case v, agents, since }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        try container.encode(QueryLimits.version, forKey: .v)
        try container.encode(agents, forKey: .agents)
        if let since = since { try container.encode(since, forKey: .since) }
    }
}

/// Jeder Schlüssel steht immer drin (Format V1): bewusst `encode`/`encodeNil`, nie `encodeIfPresent`.
private struct ResponseWire: Encodable {
    let response: QueryResponse
    init(_ response: QueryResponse) { self.response = response }

    private enum Keys: String, CodingKey {
        case v, host, os, at, system, agents, apps, history, projectHistory
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        try container.encode(QueryLimits.version, forKey: .v)
        try container.encode(response.host, forKey: .host)
        try container.encode("macos", forKey: .os)
        try container.encode(response.at, forKey: .at)
        if let system = response.system {
            try container.encode(SystemWire(system), forKey: .system)
        } else {
            try container.encodeNil(forKey: .system)
        }
        if let agents = response.agents {
            try container.encode(agents.map { AgentWire($0) }, forKey: .agents)
        } else {
            try container.encodeNil(forKey: .agents)
        }
        if let apps = response.apps {
            try container.encode(apps.map { AppWire($0) }, forKey: .apps)
        } else {
            try container.encodeNil(forKey: .apps)
        }
        try container.encodeNil(forKey: .history)
        try container.encodeNil(forKey: .projectHistory)
    }
}

private struct SystemWire: Encodable {
    let value: QuerySystem
    init(_ value: QuerySystem) { self.value = value }

    private enum Keys: String, CodingKey { case cpuPct, cores, ramUsed, ramTotal, pressure, swapUsed, watts, gpuPct, dcInWatts }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        try encodeNumber(QueryWire.finite(value.cpuPct), in: &container, forKey: .cpuPct)
        try container.encode(value.cores, forKey: .cores)
        try container.encode(value.ramUsed, forKey: .ramUsed)
        try container.encode(value.ramTotal, forKey: .ramTotal)
        try container.encode(value.pressure, forKey: .pressure)
        try container.encode(value.swapUsed, forKey: .swapUsed)
        try encodeNumber(QueryWire.finite(value.watts), in: &container, forKey: .watts)
        try encodeNumber(QueryWire.finite(value.gpuPct), in: &container, forKey: .gpuPct)
        try encodeNumber(QueryWire.finite(value.dcInWatts), in: &container, forKey: .dcInWatts)
    }
}

private struct AgentWire: Encodable {
    let value: QueryAgent
    init(_ value: QueryAgent) { self.value = value }

    private enum Keys: String, CodingKey { case tool, project, chat, status, ram, cpuPct, procs, model, effort, subagents }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        try container.encode(value.tool, forKey: .tool)
        try encodeText(value.project, in: &container, forKey: .project)
        try container.encode(value.chat, forKey: .chat)
        try encodeText(value.status, in: &container, forKey: .status)
        try container.encode(value.ram, forKey: .ram)
        try encodeNumber(QueryWire.finite(value.cpuPct), in: &container, forKey: .cpuPct)
        try container.encode(value.procs, forKey: .procs)
        try encodeText(value.model, in: &container, forKey: .model)
        try encodeText(value.effort, in: &container, forKey: .effort)
        try container.encode(value.subagents, forKey: .subagents)
    }
}

private struct AppWire: Encodable {
    let value: QueryApp
    init(_ value: QueryApp) { self.value = value }

    private enum Keys: String, CodingKey { case name, ram, cpuPct }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        try container.encode(value.name, forKey: .name)
        try container.encode(value.ram, forKey: .ram)
        try encodeNumber(QueryWire.finite(value.cpuPct), in: &container, forKey: .cpuPct)
    }
}

private func encodeNumber<K: CodingKey>(_ value: Double?, in container: inout KeyedEncodingContainer<K>,
                                        forKey key: K) throws {
    if let value = value { try container.encode(value, forKey: key) } else { try container.encodeNil(forKey: key) }
}

private func encodeText<K: CodingKey>(_ value: String?, in container: inout KeyedEncodingContainer<K>,
                                      forKey key: K) throws {
    if let value = value { try container.encode(value, forKey: key) } else { try container.encodeNil(forKey: key) }
}
