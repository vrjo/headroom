// Fernantworten werden ausschließlich hier in bereinigte Anzeigewerte überführt (M-N1, K2).
import Foundation

public enum RemoteErrorCode: String, Equatable {
    case tooLarge = "too-large", notJSON = "not-json", badVersion = "bad-version"
    case badSince = "bad-since", badAgents = "bad-agents", unknown
}

public enum RemoteFailure: Error, Equatable {
    case badResponse, badVersion, serverError(RemoteErrorCode)
    case notRunning, notInstalled, unreachable, timeout, failed, unsafeSSHDirectory
}

public struct RemoteSystem: Equatable {
    public var cpuPct: Double?
    public var gpuPct: Double?
    public var cores: Int?
    public var ramUsed: UInt64?
    public var ramTotal: UInt64?
    public var pressure: Int?
    public var swapUsed: UInt64?
    public var watts: Double?
    public var dcInWatts: Double?

    public init(cpuPct: Double?, gpuPct: Double?, cores: Int?, ramUsed: UInt64?, ramTotal: UInt64?, pressure: Int?, swapUsed: UInt64?, watts: Double?, dcInWatts: Double?) {
        self.cpuPct = cpuPct
        self.gpuPct = gpuPct
        self.cores = cores
        self.ramUsed = ramUsed
        self.ramTotal = ramTotal
        self.pressure = pressure
        self.swapUsed = swapUsed
        self.watts = watts
        self.dcInWatts = dcInWatts
    }
}

public struct RemoteAgent: Equatable {
    public var tool: String
    public var project: String?
    public var chat: String
    public var status: String?
    public var ram: UInt64?
    public var cpuPct: Double?
    public var procs: Int?
    public var model: String?
    public var effort: String?
    public var subagents: Int?

    public init(tool: String, project: String?, chat: String, status: String?, ram: UInt64?, cpuPct: Double?, procs: Int?, model: String?, effort: String?, subagents: Int?) {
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

public struct RemoteApp: Equatable {
    public var name: String
    public var ram: UInt64?
    public var cpuPct: Double?

    public init(name: String, ram: UInt64?, cpuPct: Double?) {
        self.name = name
        self.ram = ram
        self.cpuPct = cpuPct
    }
}

public struct RemoteSnapshot: Equatable {
    public var host: String
    public var receivedAt: Date
    public var clockDiffers: Bool
    public var system: RemoteSystem?
    public var agents: [RemoteAgent]?
    public var apps: [RemoteApp]?

    public init(host: String, receivedAt: Date, clockDiffers: Bool, system: RemoteSystem?, agents: [RemoteAgent]?, apps: [RemoteApp]?) {
        self.host = host
        self.receivedAt = receivedAt
        self.clockDiffers = clockDiffers
        self.system = system
        self.agents = agents
        self.apps = apps
    }
}

public enum QueryDecode {
    public static let maxDepth = 64, textLimit = 80, hostLimit = 40, maxApps = 200
    public static let clockSlack: TimeInterval = 3600

    public static func outcome(exitCode: Int32?, timedOut: Bool, truncated: Bool, stdout: Data,
                               receivedAt: Date) -> Result<RemoteSnapshot, RemoteFailure> {
        if timedOut { return .failure(.timeout) }
        guard let exitCode = exitCode else { return .failure(.failed) }
        // Transportfehler werden nie anhand fremder Inhalte klassifiziert.
        switch exitCode {
        case 0, 1: break
        case 3: return .failure(.notRunning)
        case 127: return .failure(.notInstalled)
        case 255: return .failure(.unreachable)
        default: return .failure(.failed)
        }
        let invalid: RemoteFailure = exitCode == 1 ? .failed : .badResponse
        guard !truncated, stdout.count <= QueryLimits.maxResponseBytes else { return .failure(invalid) }
        let line = stdout.last == 0x0A ? Data(stdout.dropLast()) : stdout
        guard !line.isEmpty, !line.contains(0x0A) else { return .failure(invalid) }
        guard depthIsSafe(line) else { return .failure(invalid) }
        guard let parsed = try? JSONSerialization.jsonObject(with: line, options: []),
              let object = parsed as? [String: Any] else { return .failure(invalid) }

        if exitCode == 1 {
            guard let error = object["error"] as? String,
                  let version = object["v"], QueryWire.integer(version) == 1,
                  hasIntegerVersion(line) else { return .failure(.failed) }
            return .failure(.serverError(RemoteErrorCode(rawValue: error) ?? .unknown))
        }
        guard object["error"] == nil else { return .failure(.badResponse) }
        guard let version = object["v"], QueryWire.integer(version) == 1,
              hasIntegerVersion(line) else { return .failure(.badVersion) }
        // Ein Name, der nach dem Bereinigen leer ist (nur Leerzeichen, Steuerzeichen), gilt als ungültig (Z2).
        guard let rawHost = object["host"] as? String else { return .failure(.badResponse) }
        let host = QueryText.clean(rawHost, maxLength: hostLimit)
        guard !host.isEmpty else { return .failure(.badResponse) }

        let system = (object["system"] as? [String: Any]).map { decodeSystem($0) }
        let cpuLimit = system?.cores.map { Double($0) * 100 * 1.05 }
        let agents = (object["agents"] as? [Any]).map { rows in
            rows.prefix(QueryLimits.maxAgents).compactMap { decodeAgent($0, cpuLimit: cpuLimit) }
        }
        let apps = (object["apps"] as? [Any]).map { rows in
            rows.prefix(maxApps).compactMap { decodeApp($0, cpuLimit: cpuLimit) }
        }
        var clockDiffers = false
        if let rawAt = object["at"], let at = QueryWire.integer(rawAt), at >= 0 {
            clockDiffers = abs(Double(at) - receivedAt.timeIntervalSince1970) > clockSlack
        }
        return .success(RemoteSnapshot(
            host: host, receivedAt: receivedAt,
            clockDiffers: clockDiffers, system: system, agents: agents, apps: apps
        ))
    }

    private static func depthIsSafe(_ line: Data) -> Bool {
        var depth = 0
        var inString = false
        var escaped = false
        for byte in line {
            if inString {
                if escaped { escaped = false }
                else if byte == 0x5C { escaped = true }
                else if byte == 0x22 { inString = false }
                continue
            }
            switch byte {
            case 0x22: inString = true
            case 0x5B, 0x7B:
                depth += 1
                if depth > maxDepth { return false }
            case 0x5D, 0x7D:
                depth -= 1
                if depth < 0 { return false }
            default: break
            }
        }
        return depth == 0 && !inString
    }

    /// Foundation normalisiert etwa 1.0 zu einem Integer-NSNumber. Deshalb wird nach dem
    /// JSON-Parser zusätzlich das Versionsliteral geprüft; auch maskierte Schlüsselnamen gelten.
    private static func hasIntegerVersion(_ line: Data) -> Bool {
        var depth = 0
        var inString = false
        var escaped = false
        var stringData = Data()
        var lastString: String?
        var readingVersion = false
        var literal = Data()
        var valid = false
        for byte in line {
            if inString {
                if depth == 1 { stringData.append(byte) }
                if escaped { escaped = false }
                else if byte == 0x5C { escaped = true }
                else if byte == 0x22 {
                    inString = false
                    if depth == 1 {
                        lastString = (try? JSONSerialization.jsonObject(
                            with: stringData, options: [.fragmentsAllowed]
                        )) as? String
                    }
                }
                continue
            }
            let whitespace = byte == 0x20 || byte == 0x09 || byte == 0x0D || byte == 0x0A
            if readingVersion && depth == 1 {
                if byte == 0x2C || byte == 0x7D || (whitespace && !literal.isEmpty) {
                    valid = literal == Data([0x31])
                    readingVersion = false
                } else if !whitespace {
                    literal.append(byte)
                }
            }
            switch byte {
            case 0x22:
                inString = true
                if depth == 1 { stringData = Data([byte]) }
            case 0x5B, 0x7B: depth += 1
            case 0x5D, 0x7D: depth -= 1
            case 0x3A where depth == 1:
                if lastString == "v" {
                    readingVersion = true
                    literal = Data()
                    valid = false
                }
                lastString = nil
            default: break
            }
        }
        return valid
    }

    private static func number(_ raw: Any?, maximum: Double?) -> Double? {
        guard let raw = raw, let number = raw as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(), let maximum = maximum else { return nil }
        let value = number.doubleValue
        guard value.isFinite, value >= 0, value <= maximum else { return nil }
        return value
    }

    private static func integer(_ raw: Any?, minimum: Int = 0, maximum: Int) -> Int? {
        guard let raw = raw, let value = QueryWire.integer(raw),
              value >= Int64(minimum), value <= Int64(maximum) else { return nil }
        return Int(value)
    }

    private static func bytes(_ raw: Any?) -> UInt64? {
        guard let value = number(raw, maximum: Double(1 << 50)) else { return nil }
        return UInt64(exactly: value)
    }

    private static func text(_ raw: Any?) -> String? {
        guard let value = raw as? String else { return nil }
        return QueryText.clean(value, maxLength: textLimit)
    }

    private static func allowed(_ raw: Any?, values: Set<String>) -> String? {
        guard let value = raw as? String, values.contains(value) else { return nil }
        return QueryText.clean(value, maxLength: textLimit)
    }

    private static func decodeSystem(_ object: [String: Any]) -> RemoteSystem {
        let cores = integer(object["cores"], minimum: 1, maximum: 1024)
        let cpuLimit = cores.map { Double($0) * 100 * 1.05 }
        let pressure = integer(object["pressure"], maximum: 4).flatMap { [1, 2, 4].contains($0) ? $0 : nil }
        return RemoteSystem(
            cpuPct: number(object["cpuPct"], maximum: cpuLimit), gpuPct: number(object["gpuPct"], maximum: 100),
            cores: cores, ramUsed: bytes(object["ramUsed"]), ramTotal: bytes(object["ramTotal"]),
            pressure: pressure, swapUsed: bytes(object["swapUsed"]),
            watts: number(object["watts"], maximum: 2000), dcInWatts: number(object["dcInWatts"], maximum: 2000)
        )
    }

    private static func decodeAgent(_ raw: Any, cpuLimit: Double?) -> RemoteAgent? {
        guard let object = raw as? [String: Any],
              let tool = allowed(object["tool"], values: ["claude", "codex", "agy"]),
              let chat = text(object["chat"]) else { return nil }
        return RemoteAgent(
            tool: tool, project: text(object["project"]), chat: chat,
            status: allowed(object["status"], values: ["busy", "waiting", "idle"]),
            ram: bytes(object["ram"]), cpuPct: number(object["cpuPct"], maximum: cpuLimit),
            procs: integer(object["procs"], maximum: 100_000),
            model: allowed(object["model"], values: ["opus", "sonnet", "haiku", "fable", "sol", "astra"]),
            effort: allowed(object["effort"], values: ["low", "medium", "high", "xhigh", "max"]),
            subagents: integer(object["subagents"], maximum: 10_000)
        )
    }

    private static func decodeApp(_ raw: Any, cpuLimit: Double?) -> RemoteApp? {
        guard let object = raw as? [String: Any], let name = text(object["name"]) else { return nil }
        return RemoteApp(name: name, ram: bytes(object["ram"]), cpuPct: number(object["cpuPct"], maximum: cpuLimit))
    }
}
