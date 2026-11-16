import XCTest
import Foundation
@testable import Headroom

final class SSHCommandTests: XCTestCase {
    private let path = "/Applications/Headroom.app/Contents/MacOS/headroom-query"
    private let home = "/Users/test"

    // Golden-Werte absichtlich unabhängig von den Produktionskonstanten.
    private let baseArguments = [
        "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3",
        "-o", "ServerAliveInterval=2", "-o", "ServerAliveCountMax=2",
        "-o", "StrictHostKeyChecking=yes", "-o", "UpdateHostKeys=no", "-o", "LogLevel=ERROR",
        "-o", "ClearAllForwardings=yes", "-o", "ForwardAgent=no", "-o", "ForwardX11=no",
        "-o", "PermitLocalCommand=no", "-o", "RequestTTY=no"
    ]
    private let reuseArguments = [
        "-o", "ControlMaster=auto", "-o", "ControlPersist=10m", "-o", "ControlPath=~/.ssh/hr-%C"
    ]

    func testGoldenArguments() throws {
        let invocation = try XCTUnwrap(SSHCommand.query(alias: "mbp", remotePath: path, agents: false,
                                                       home: home, environment: [:]))
        let golden = baseArguments + reuseArguments + ["--", "mbp", "'" + path + "'"]
        XCTAssertTrue(invocation.executable == URL(fileURLWithPath: "/usr/bin/ssh") &&
                      SSHCommand.executable == URL(fileURLWithPath: "/usr/bin/ssh") &&
                      SSHCommand.controlPathOption == "ControlPath=~/.ssh/hr-%C" &&
                      invocation.arguments == golden &&
                      invocation.environment == ["PATH": "/usr/bin:/bin", "HOME": home, "LANG": "C"])
    }

    func testDoubleDashAndNoShell() throws {
        let invocation = try XCTUnwrap(SSHCommand.query(alias: "mbp", remotePath: path, agents: false,
                                                       home: home, environment: [:]))
        let arguments = invocation.arguments
        let separator = try XCTUnwrap(arguments.firstIndex(of: "--"))
        let alias = try XCTUnwrap(arguments.firstIndex(of: "mbp"))
        let remote = "'" + path + "'"
        XCTAssertTrue(alias == separator + 1 &&
                      arguments.filter { $0 == "--" }.count == 1 &&
                      arguments.filter { $0 == "mbp" }.count == 1 &&
                      arguments.filter { $0 == remote }.count == 1 && arguments.last == remote &&
                      arguments.contains(path) == false &&
                      arguments.contains("-c") == false && arguments.contains("sh") == false &&
                      arguments.contains("bash") == false)
    }

    func testSecondDoorRejects() {
        let badAliases = ["a;b", "a b", "-oProxyCommand=x", "-a", "$(x)", "a'b", "",
                          String(repeating: "a", count: 64), "mäc", "*", "?", "!x", "mbp\n"]
        let badPaths = ["/a'b", "/a;b", "/a$b", "/a`b", "/a\\b", "/a/../b", "/a\nb", "rel/x", RemoteHostList.defaultRemotePath + "\n",
                        "/" + String(repeating: "a", count: 201)]
        var checks = badAliases.map {
            SSHCommand.query(alias: $0, remotePath: path, agents: false, home: home, environment: [:]) == nil
        }
        checks += badPaths.map {
            SSHCommand.query(alias: "mbp", remotePath: $0, agents: false, home: home, environment: [:]) == nil
        }
        checks += badPaths.map { SSHCommand.remoteCommand(path: $0, agents: true) == nil }
        checks.append(SSHCommand.remoteCommand(path: path, agents: true) == "'" + path + "' --agents")
        checks.append(SSHCommand.query(alias: "mbp", remotePath: path, agents: false,
                                       home: home, environment: [:]) != nil)
        XCTAssertTrue(checks.allSatisfy { $0 })
    }

    func testChildEnvironment() {
        let parent = ["ANTHROPIC_API_KEY": "fixture", "SSH_ASKPASS": "/fixture/askpass", "DISPLAY": ":0",
                      "SSH_AUTH_SOCK": "/fixture/agent", "PATH": "/fixture/bin", "HOME": "/fixture/home", "LANG": "de_DE"]
        let expected = ["PATH": "/usr/bin:/bin", "HOME": home, "LANG": "C", "SSH_AUTH_SOCK": "/fixture/agent"]
        var withoutSocket = parent
        withoutSocket.removeValue(forKey: "SSH_AUTH_SOCK")
        let minimal = ["PATH": "/usr/bin:/bin", "HOME": home, "LANG": "C"]
        let environment = SSHCommand.childEnvironment(parent: parent, home: home)
        let noSocket = SSHCommand.childEnvironment(parent: withoutSocket, home: home)
        let query = SSHCommand.query(alias: "mbp", remotePath: path, agents: false, home: home, environment: parent)
        let exit = SSHCommand.exitMaster(alias: "mbp", home: home, environment: parent)
        XCTAssertTrue(environment == expected && environment.count == 4 && noSocket == minimal && noSocket.count == 3 &&
                      query?.environment == expected && exit?.environment == expected)
    }

    func testControlPathLength() {
        let short = "/" + String(repeating: "a", count: 29)
        let boundary = "/" + String(repeating: "a", count: 36)
        let long = "/" + String(repeating: "a", count: 37)
        let disabled = baseArguments + ["-o", "ControlMaster=no", "-o", "ControlPath=none", "--", "mbp", "'" + path + "'"]
        let golden = baseArguments + reuseArguments + ["--", "mbp", "'" + path + "'"]
        let shortQuery = SSHCommand.query(alias: "mbp", remotePath: path, agents: false, home: short, environment: [:])
        let boundaryQuery = SSHCommand.query(alias: "mbp", remotePath: path, agents: false, home: boundary, environment: [:])
        let longQuery = SSHCommand.query(alias: "mbp", remotePath: path, agents: false, home: long, environment: [:])
        XCTAssertTrue(short.count == 30 && short.count + 9 + 40 + 17 <= 103 &&
                      boundary.count == 37 && boundary.count + 9 + 40 + 17 == 103 &&
                      long.count == 38 && SSHCommand.connectionReuse(home: short) &&
                      SSHCommand.connectionReuse(home: boundary) && SSHCommand.connectionReuse(home: long) == false &&
                      shortQuery?.arguments == golden && boundaryQuery?.arguments == golden && longQuery?.arguments == disabled)
    }

    func testRemoteCommand() {
        let spaced = "/Users/x/Headroom 2.app/q"
        let invocation = SSHCommand.query(alias: "mbp", remotePath: spaced, agents: true, home: home, environment: [:])
        let golden = baseArguments + reuseArguments + ["--", "mbp", "'" + spaced + "' --agents"]
        let checks = [
            SSHCommand.remoteCommand(path: path, agents: false) == "'" + path + "'",
            SSHCommand.remoteCommand(path: path, agents: true) == "'" + path + "' --agents",
            SSHCommand.remoteCommand(path: spaced, agents: true) == "'" + spaced + "' --agents",
            invocation?.arguments == golden,
            invocation?.arguments.contains("UpdateHostKeys=no") == true,
            invocation?.arguments.contains("LogLevel=ERROR") == true,
            invocation?.arguments.contains(where: { $0.contains("--since") }) == false
        ]
        XCTAssertTrue(checks.allSatisfy { $0 })
    }

    func testExitMaster() {
        let invocation = SSHCommand.exitMaster(alias: "mbp", home: home, environment: [:])
        let golden = ["-o", "BatchMode=yes", "-o", "ControlPath=~/.ssh/hr-%C", "-O", "exit", "--", "mbp"]
        var checks = [
            invocation?.arguments == golden,
            invocation?.executable == URL(fileURLWithPath: "/usr/bin/ssh"),
            invocation?.environment == ["PATH": "/usr/bin:/bin", "HOME": home, "LANG": "C"],
            SSHCommand.exitMaster(alias: "mbp", home: "/" + String(repeating: "a", count: 37), environment: [:]) == nil
        ]
        for alias in ["-oProxyCommand=x", "a;b", "a b", "-a", "$(x)", "a'b", "",
                      String(repeating: "a", count: 64), "mäc", "*", "?", "!x", "mbp\n"] {
            checks.append(SSHCommand.exitMaster(alias: alias, home: home, environment: [:]) == nil)
        }
        XCTAssertTrue(checks.allSatisfy { $0 })
    }
}
