import Foundation

/// V1 remains available to the old app. Its mutation requests are disabled.
@objc public protocol HeadroomControlProtocol {
    func status(reply: @escaping (Int, Bool, String) -> Void)
    func start(reply: @escaping (Int, Bool, String) -> Void)
    func stop(reply: @escaping (Int, Bool, String) -> Void)
    func apply(source: Int, mode: Int, reply: @escaping (Bool) -> Void)
}

/// One persistent XPC connection per client. Only begin can acquire a lease.
/// Each reply contains JSON-encoded FanStatusV2. A failed decode is a failure.
@objc public protocol HeadroomFanProtocolV2: HeadroomControlProtocol {
    func fanStatusV2(reply: @escaping (Data) -> Void)
    func beginManualV2(rpm: Int, reply: @escaping (Data) -> Void)
    func updateManualV2(rpm: Int, reply: @escaping (Data) -> Void)
    func heartbeatV2(reply: @escaping (Data) -> Void)
    func restoreAutoV2(reply: @escaping (Data) -> Void)
}

public struct FanStatusV2: Codable {
    public static let heartbeatSeconds = 5
    public static let leaseSeconds = 15
    public var accepted = false
    public var ownsLease = false
    public var recovering = false
    public var remainingSeconds = 0
    public var minimumRPM: Int?
    public var maximumRPM: Int?
    /// False with neither RPM indicates foreign or unverified control.
    public var automatic = false
    public var manualRPM: Int?
    /// Requested target while waiting for both SMC registers to confirm.
    public var settlingRPM: Int?
    public var actualRPM: [Float] = []
    public var message = ""

    public init() {}
}

public enum ControlPaths {
    public static let label = "com.headroom.control"
    public static let directory = "/Library/PrivilegedHelperTools/\(label)"
    public static let binary = directory + "/HeadroomControlDaemon"
    public static let plist = "/Library/LaunchDaemons/\(label).plist"
    public static let installing = directory + "/installing"
    public static func marker(_ fan: Int) -> String { marker(fan, in: directory) }
    public static func marker(_ fan: Int, in directory: String) -> String {
        directory + "/fan\(fan).pending"
    }

    // Keep the V1 filenames. Even unreadable records and dangling symlinks
    // must block installation until the daemon has verified Auto.
    public static func pending(at path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 || errno != ENOENT
    }

    public static func requirement(_ hash: String) -> String? {
        guard hash.utf8.count == 40, hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { return nil }
        return "identifier \"com.headroom.app\" and cdhash H\"\(hash)\""
    }
}
