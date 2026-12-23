import Foundation
import Security

public enum ChargeLimitXPCConstants {
    public static let serviceLabel = "com.headroom.limithelper"
    public static let binaryName = "HeadroomLimitHelper"
    public static let bundleID = "com.headroom.app"
    public static let binaryPath = "/Library/PrivilegedHelperTools/\(serviceLabel)"
    public static let plistPath = "/Library/LaunchDaemons/\(serviceLabel).plist"
    public static let supportDirectory = "/Library/Application Support/Headroom"
    public static let journalPath = supportDirectory + "/charge-limit-journal.json"
    public static let authPath = supportDirectory + "/limithelper-auth.json"

    // No configurable service name or fallback to the retired chargehelper.
    public static func connection() -> NSXPCConnection {
        let connection = NSXPCConnection(machServiceName: serviceLabel, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: ChargeLimitXPC.self)
        return connection
    }
}

@objc public protocol ChargeLimitXPC {
    func readState(reply: @escaping (Data) -> Void)
    func applyLimit(percent: Int, generation: UInt64, reply: @escaping (Data) -> Void)
    func disable(generation: UInt64, reply: @escaping (Data) -> Void)
}

public enum ChargeLimitHelperErrorCode: String, Codable, Sendable {
    case unsupportedOS, unauthorized, invalidPercent, staleGeneration, externalDivergence
    case incompatibleJournal, unsupportedPreferences, operationFailed, restoreFailed
}

public struct ChargeLimitHelperState: Codable, Equatable, Sendable {
    public let generation: UInt64
    public let lifecycle: JournalLifecycleState
    public let targetPercent: Int?
    public let battLimit: BattLimitSnapshot
    public let externalOverrideDetected: Bool
    public var pendingConfirmation: Bool {
        !externalOverrideDetected && (lifecycle == .applying || lifecycle == .restoring)
    }

    public init(generation: UInt64, lifecycle: JournalLifecycleState, targetPercent: Int?,
                battLimit: BattLimitSnapshot, externalOverrideDetected: Bool = false) {
        self.generation = generation
        self.lifecycle = lifecycle
        self.targetPercent = targetPercent
        self.battLimit = battLimit
        self.externalOverrideDetected = externalOverrideDetected
    }
}

public struct ChargeLimitHelperReply: Codable, Equatable, Sendable {
    public let state: ChargeLimitHelperState?
    public let error: ChargeLimitHelperErrorCode?

    public init(state: ChargeLimitHelperState? = nil, error: ChargeLimitHelperErrorCode? = nil) {
        self.state = state
        self.error = error
    }
}

public struct ChargeLimitPeerPolicy: Codable, Equatable, Sendable {
    public let uid: uid_t
    public let bundleID: String
    public let executablePath: String
    public let teamID: String?
    public let cdHash: Data

    public init(uid: uid_t, bundleID: String, executablePath: String, teamID: String?, cdHash: Data) {
        self.uid = uid
        self.bundleID = bundleID
        self.executablePath = executablePath
        self.teamID = teamID
        self.cdHash = cdHash
    }

    // Use the same signed identity at install time and at connection time.
    public static func inspect(_ code: SecCode, uid: uid_t) throws -> Self {
        var disk: SecStaticCode?
        var info: CFDictionary?
        let flags = SecCSFlags()
        guard SecCodeCheckValidity(code, flags, nil) == errSecSuccess,
              SecCodeCopyStaticCode(code, flags, &disk) == errSecSuccess, let disk,
              SecCodeCopySigningInformation(disk, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let values = info as? [String: Any],
              let id = values[kSecCodeInfoIdentifier as String] as? String, id == ChargeLimitXPCConstants.bundleID,
              let plist = values[kSecCodeInfoPList as String] as? [String: Any],
              plist["CFBundleIdentifier"] as? String == id,
              let hash = values[kSecCodeInfoUnique as String] as? Data, hash.count == 20,
              let url = values[kSecCodeInfoMainExecutable as String] as? URL,
              isCanonicalFile(url.path) else { throw CocoaError(.fileReadNoPermission) }
        let team = values[kSecCodeInfoTeamIdentifier as String] as? String
        if let team {
            var requirement: SecRequirement?
            guard !team.isEmpty,
                  SecRequirementCreateWithString("anchor apple generic" as CFString, flags, &requirement) == errSecSuccess,
                  let requirement, SecCodeCheckValidity(code, flags, requirement) == errSecSuccess
            else { throw CocoaError(.fileReadNoPermission) }
        }
        return Self(uid: uid, bundleID: id, executablePath: url.path, teamID: team, cdHash: hash)
    }

    public static func isCanonicalFile(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.utf8.contains(0),
              let resolved = realpath(path, nil) else { return false }
        defer { free(resolved) }
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var attributes = stat()
        return String(cString: resolved) == path && fstat(fd, &attributes) == 0 &&
            attributes.st_mode & S_IFMT == S_IFREG
    }
}
