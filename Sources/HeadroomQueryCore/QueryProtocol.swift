// Gerüst aus K1a, Inhalt in K2 (M-C1): Konstanten und Typen stehen, die Funktionen sind Stubs ohne Logik.
// Die Tests in QueryProtocolTests sind der Sollwert; sie laufen bis K2 rot.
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
        return ""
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
        return Data()
    }

    public static func parse(_ data: Data, now: Int64) -> Result<QueryRequest, QueryError> {
        return .failure(.notJSON)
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
    public init(cpuPct: Double?, cores: Int, ramUsed: UInt64, ramTotal: UInt64, pressure: Int, swapUsed: UInt64, watts: Double?) {
        self.cpuPct = cpuPct
        self.cores = cores
        self.ramUsed = ramUsed
        self.ramTotal = ramTotal
        self.pressure = pressure
        self.swapUsed = swapUsed
        self.watts = watts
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
    public init(tool: String, project: String?, chat: String, status: String?, ram: UInt64, cpuPct: Double?, procs: Int) {
        self.tool = tool
        self.project = project
        self.chat = chat
        self.status = status
        self.ram = ram
        self.cpuPct = cpuPct
        self.procs = procs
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
        return Data()
    }

    /// `{"error":"<rawValue>","v":1}\n`
    public static func error(_ error: QueryError) -> Data {
        return Data()
    }
}

public enum QueryClient {
    public struct Outcome: Equatable {
        public var stdout: Data
        public var stderr: String
        public var exitCode: Int32
        public init(stdout: Data, stderr: String, exitCode: Int32) {
            self.stdout = stdout
            self.stderr = stderr
            self.exitCode = exitCode
        }
    }

    /// Argumente ohne argv[0]. nil = Aufruf falsch.
    public static func parseArguments(_ arguments: [String]) -> QueryRequest? {
        return nil
    }

    public static func run(arguments: [String], socketPath: String,
                           timeout: TimeInterval = QueryLimits.clientTimeout) -> Outcome {
        return Outcome(stdout: Data(), stderr: "", exitCode: 99)
    }
}
