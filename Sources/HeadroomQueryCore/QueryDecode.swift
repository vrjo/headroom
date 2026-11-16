// Gerüst K1a, Inhalt K2 (M-N1)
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
        return .failure(.failed)
    }
}
