import Foundation
import Darwin

// K1b: absichtlich ohne Logik; die Tests legen den Vertrag für K3 fest.
enum RemoteHostList {
    static let maxHosts = 3
    static let maxIncludeDepth = 3
    static let maxConfigBytes = 256 * 1024
    static let defaultRemotePath = "/Applications/Headroom.app/Contents/MacOS/headroom-query"

    static func isValidAlias(_ alias: String) -> Bool { return false }
    static func isValidRemotePath(_ path: String) -> Bool { return false }
    static func parse(_ text: String) -> (hosts: [String], includes: [String]) { return ([], []) }
    static func aliases(sshDirectory: URL, ownUID: uid_t = getuid()) -> [String] { return [] }
    static func enabled(stored: Any?, available: [String]) -> [String] { return [] }
    static func paths(stored: Any?) -> [String: String] { return [:] }
    static func sshDirectoryIsSafe(_ url: URL, ownUID: uid_t = getuid()) -> Bool { return false }
}
