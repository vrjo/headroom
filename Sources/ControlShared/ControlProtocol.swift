import Foundation

/// Nur feste Operationen. Die privilegierte Seite validiert auch die beiden
/// Zahlen für die Energieprofile. Es gibt keinen freien SMC- oder Shell-Befehl.
@objc public protocol HeadroomControlProtocol {
    func status(reply: @escaping (Int, Bool, String) -> Void)
    func start(reply: @escaping (Int, Bool, String) -> Void)
    func stop(reply: @escaping (Int, Bool, String) -> Void)
    func apply(source: Int, mode: Int, reply: @escaping (Bool) -> Void)
}

public enum ControlPaths {
    public static let label = "com.headroom.control"
    public static let directory = "/Library/PrivilegedHelperTools/\(label)"
    public static let binary = directory + "/HeadroomControlDaemon"
    public static let plist = "/Library/LaunchDaemons/\(label).plist"
    public static let installing = directory + "/installing"
    public static func marker(_ fan: Int) -> String { directory + "/fan\(fan).pending" }

    public static func arguments(source: Int, mode: Int) -> [String]? {
        guard (0...1).contains(source), (0...2).contains(mode) else { return nil }
        return [source == 0 ? "-c" : "-b", "powermode", String(mode)]
    }

    public static func requirement(_ hash: String) -> String? {
        guard hash.utf8.count == 40, hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { return nil }
        return "identifier \"com.headroom.app\" and cdhash H\"\(hash)\""
    }
}
