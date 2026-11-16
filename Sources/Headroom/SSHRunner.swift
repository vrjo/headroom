import Foundation
import Darwin

struct SSHInvocation: Equatable {
    let executable: URL
    let arguments: [String]
    let environment: [String: String]
}

struct TransportResult: Equatable {
    var exitCode: Int32?
    var stdout: Data
    var truncated: Bool
    var timedOut: Bool
}

final class TransportHandle {
    /// Einhängepunkt für den Läufer (K3) und den Fake-Transport der Tests: `cancel()` ruft ihn auf.
    private let onCancel: (() -> Void)?

    init(onCancel: (() -> Void)? = nil) { self.onCancel = onCancel }

    func cancel() { onCancel?() }
}

protocol RemoteTransport: AnyObject {
    func run(_ invocation: SSHInvocation, timeout: TimeInterval,
             completion: @escaping (TransportResult) -> Void) -> TransportHandle
}

// K1b: Konstanten vollständig, Funktionen absichtlich ohne Logik.
enum SSHCommand {
    static let executable = URL(fileURLWithPath: "/usr/bin/ssh")
    static let controlPathOption = "ControlPath=~/.ssh/hr-%C"

    static func connectionReuse(home: String) -> Bool { return false }
    static func remoteCommand(path: String, agents: Bool) -> String? { return nil }
    static func query(alias: String, remotePath: String, agents: Bool, home: String,
                      environment: [String: String]) -> SSHInvocation? { return nil }
    static func exitMaster(alias: String, home: String, environment: [String: String]) -> SSHInvocation? { return nil }
    static func childEnvironment(parent: [String: String], home: String) -> [String: String] { return [:] }
}

final class SSHRunner: RemoteTransport {
    init(killGrace: TimeInterval = 1,
         signal: @escaping (pid_t, Int32) -> Int32 = { Darwin.kill($0, $1) }) {}

    func run(_ invocation: SSHInvocation, timeout: TimeInterval,
             completion: @escaping (TransportResult) -> Void) -> TransportHandle {
        completion(TransportResult(exitCode: nil, stdout: Data(), truncated: false, timedOut: false))
        return TransportHandle()
    }
}
