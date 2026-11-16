import XCTest
import Foundation
import Darwin
@testable import Headroom

final class RemoteHostListTests: XCTestCase {
    private var temporaryRoot: URL?

    override func tearDownWithError() throws {
        if let root = temporaryRoot {
            try FileManager.default.removeItem(at: root)
        }
        temporaryRoot = nil
        try super.tearDownWithError()
    }

    private func makeSSHDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        temporaryRoot = root
        let ssh = root.appendingPathComponent("ssh")
        try FileManager.default.createDirectory(at: ssh, withIntermediateDirectories: false)
        XCTAssertEqual(chmod(ssh.path, 0o700), 0)
        return ssh
    }

    private func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url)
    }

    func testBadAliasesRejected() {
        let invalid = ["a;b", "a b", "-oProxyCommand=x", "-a", "$(x)", "a'b", "",
                       String(repeating: "a", count: 64), "mäc", "*", "?", "!x", "mbp\n"]
        let valid = ["mbp", "hermes-server", String(repeating: "a", count: 63)]
        let rejected = invalid.map { RemoteHostList.isValidAlias($0) }
        let accepted = valid.map { RemoteHostList.isValidAlias($0) }
        XCTAssertTrue(rejected.allSatisfy { $0 == false } && accepted.allSatisfy { $0 })
    }

    func testParseHostLinesOnly() {
        let result = RemoteHostList.parse("""
        Host mbp other
        host=x
          Host *.lan !y
        Match host z
        HostName ignored
        ProxyCommand evil
        Include conf.d/* ok.conf
        """)
        // Keine Config-Inhalte in Fehlermeldungen ausgeben.
        XCTAssertTrue(result.hosts == ["mbp", "other", "x"] && result.includes == ["conf.d/*", "ok.conf"])
    }

    func testIncludeInsideSSHDirectory() throws {
        let ssh = try makeSSHDirectory()
        let conf = ssh.appendingPathComponent("conf.d")
        try FileManager.default.createDirectory(at: conf, withIntermediateDirectories: false)
        try write("Host root\nInclude conf.d/*\n", to: ssh.appendingPathComponent("config"))
        try write("Host first\nInclude level2.conf\n", to: conf.appendingPathComponent("first.conf"))
        try write("Host second\nInclude level3.conf\n", to: ssh.appendingPathComponent("level2.conf"))
        // Tiefe drei und die Dateigrößen-Grenze müssen noch gelesen werden.
        let line = "Host third\n"
        let boundary = line + "#" + String(repeating: "x", count: 256 * 1024 - line.utf8.count - 1)
        try write(boundary, to: ssh.appendingPathComponent("level3.conf"))
        let aliases = RemoteHostList.aliases(sshDirectory: ssh)
        XCTAssertTrue(aliases.count == 4 && Set(aliases) == Set(["root", "first", "second", "third"]))
    }

    func testIncludeOutsideSkipped() throws {
        let ssh = try makeSSHDirectory()
        let root = try XCTUnwrap(temporaryRoot)
        let outside = root.appendingPathComponent("outside.conf")
        try write("Host outside\n", to: outside)
        try FileManager.default.createSymbolicLink(at: ssh.appendingPathComponent("link.conf"), withDestinationURL: outside)
        try write("Host inside\n", to: ssh.appendingPathComponent("ok.conf"))
        let oversized = "Host oversized\n#" + String(repeating: "x", count: 256 * 1024 - 15)
        XCTAssertEqual(oversized.utf8.count, 256 * 1024 + 1)
        try write(oversized, to: ssh.appendingPathComponent("large.conf"))
        try write("Include depth2.conf\n", to: ssh.appendingPathComponent("depth1.conf"))
        try write("Include depth3.conf\n", to: ssh.appendingPathComponent("depth2.conf"))
        try write("Include depth4.conf\n", to: ssh.appendingPathComponent("depth3.conf"))
        try write("Host tooDeep\n", to: ssh.appendingPathComponent("depth4.conf"))
        // Jede unzulässige Quelle einzeln prüfen, damit kein anderer Filter den Fehler verdeckt.
        var checks: [Bool] = []
        for include in ["/etc/hosts", "../outside.conf", "link.conf", "large.conf", "depth1.conf"] {
            try write("Host local\nInclude \(include)\nInclude ok.conf\n", to: ssh.appendingPathComponent("config"))
            checks.append(RemoteHostList.aliases(sshDirectory: ssh) == ["local", "inside"])
        }
        // Fremden Besitz ohne root simulieren; die unveränderte Config hat eine Positivkontrolle.
        checks.append(RemoteHostList.aliases(sshDirectory: ssh, ownUID: getuid() + 1).isEmpty)
        checks.append(RemoteHostList.aliases(sshDirectory: ssh) == ["local", "inside"])
        XCTAssertTrue(checks.allSatisfy { $0 })
    }

    func testEnabledFromDefaults() {
        let available = ["mbp", "other", "third", "fourth", "a;b", "mbp\n"]
        let checks = [
            RemoteHostList.enabled(stored: ["mbp\n", "mbp"], available: available) == ["mbp"],
            RemoteHostList.enabled(stored: nil, available: available).isEmpty,
            RemoteHostList.enabled(stored: "mbp", available: available).isEmpty,
            RemoteHostList.enabled(stored: ["mbp", 7] as [Any], available: available).isEmpty,
            RemoteHostList.enabled(stored: ["third", "a;b", "gone", "mbp", "third", "fourth", "other"],
                                   available: available) == ["third", "mbp", "fourth"],
            RemoteHostList.enabled(stored: ["mbp"], available: available) == ["mbp"]
        ]
        XCTAssertTrue(checks.allSatisfy { $0 })
    }

    func testPathsFromDefaults() {
        let path = "/Applications/Headroom.app/Contents/MacOS/headroom-query"
        let good = ["mbp": path]
        let checks = [
            RemoteHostList.paths(stored: nil).isEmpty,
            RemoteHostList.paths(stored: ["mbp"]).isEmpty,
            RemoteHostList.paths(stored: ["mbp": 7]).isEmpty,
            RemoteHostList.paths(stored: ["mbp": path, "other": 7] as [String: Any]).isEmpty,
            RemoteHostList.paths(stored: good) == good,
            RemoteHostList.paths(stored: ["mbp": path, "mbp\n": path, "other": path + "\n"]) == good,
            RemoteHostList.paths(stored: ["mbp": path, "other": "/a;b", "a;b": path]) == good
        ]
        XCTAssertTrue(checks.allSatisfy { $0 })
    }

    func testRemotePathRule() {
        let invalid = ["/a'b", "/a;b", "/a$b", "/a`b", "/a\\b", "/a/../b", "/a/..", "/../x", "/a\nb", "rel/x",
                       RemoteHostList.defaultRemotePath + "\n",
                       "/" + String(repeating: "a", count: 201)]
        // Die Regex zählt nach dem führenden Slash 1 bis 200 Zeichen.
        let valid = ["/Applications/Headroom.app/Contents/MacOS/headroom-query",
                     "/Users/x/Headroom 2.app/q", "/" + String(repeating: "a", count: 200)]
        let rejected = invalid.map { RemoteHostList.isValidRemotePath($0) }
        let accepted = valid.map { RemoteHostList.isValidRemotePath($0) }
        XCTAssertTrue(rejected.allSatisfy { $0 == false } && accepted.allSatisfy { $0 })
    }

    func testSSHDirectorySafety() throws {
        let ssh = try makeSSHDirectory()
        let root = try XCTUnwrap(temporaryRoot)
        let file = root.appendingPathComponent("file")
        try write("", to: file)
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: ssh)
        var checks = [
            RemoteHostList.sshDirectoryIsSafe(root.appendingPathComponent("missing")) == false,
            RemoteHostList.sshDirectoryIsSafe(file) == false,
            RemoteHostList.sshDirectoryIsSafe(link) == false,
            RemoteHostList.sshDirectoryIsSafe(ssh, ownUID: getuid() + 1) == false
        ]
        for mode in [mode_t(0o775), mode_t(0o777), mode_t(0o702), mode_t(0o700), mode_t(0o755)] {
            XCTAssertEqual(chmod(ssh.path, mode), 0)
            checks.append(RemoteHostList.sshDirectoryIsSafe(ssh) == (mode == 0o700 || mode == 0o755))
        }
        XCTAssertTrue(checks.allSatisfy { $0 })
    }

    func testEnableWithMissingStoredHostKeepsLimit() throws {
        let normal = RemoteHostList.updatedStored(["a", "b"], toggling: "d", enabled: true,
                                                  available: ["a", "b", "d"])
        XCTAssertTrue(normal == ["a", "b", "d"], "Positivkontrolle: Dritter Host wird gespeichert")

        let updated = try XCTUnwrap(RemoteHostList.updatedStored(["a", "b", "c"], toggling: "d", enabled: true,
                                                                available: ["a", "b", "d"]))
        XCTAssertTrue(updated == ["a", "b", "d"], "Fehlender Host muss vor dem Anschalten Platz machen")
        XCTAssertTrue(RemoteHostList.enabled(stored: updated, available: ["a", "b", "c", "d"]) == ["a", "b", "d"],
                      "Wiederkehrender Host darf die Auswahl nicht verdrängen")
        XCTAssertNil(RemoteHostList.updatedStored(["a", "b", "c"], toggling: "d", enabled: true,
                                                  available: ["a", "b", "c", "d"]))

        let oldest = RemoteHostList.updatedStored(["a", "b", "c"], toggling: "d", enabled: true,
                                                  available: ["b", "d"])
        XCTAssertTrue(oldest == ["b", "c", "d"], "Nur den ältesten fehlenden Host entfernen, bis Platz ist")
        let disabled = RemoteHostList.updatedStored(["a", "b", "c"], toggling: "b", enabled: false,
                                                    available: ["b", "d"])
        XCTAssertTrue(disabled == ["a", "c"], "Abschalten entfernt ausschließlich den geschalteten Alias")
    }
}
