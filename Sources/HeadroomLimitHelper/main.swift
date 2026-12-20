import ChargeLimitCore
import Foundation

// Hold a stable directory lock across journal replacements, including when
// the separate root restore process runs during uninstall.
private func withJournalLock<T>(_ body: () throws -> T) throws -> T {
    let dir = try PrivateFile(path: ChargeLimitXPCConstants.journalPath).directory()
    defer { close(dir) }
    guard flock(dir, LOCK_EX) == 0 else { throw HelperFailure.systemError }
    return try body()
}

final class HelperEndpoint: NSObject, ChargeLimitXPC {
    private let service: HelperService
    private let authorize: () throws -> Void
    private let lockDirectory: Bool

    init(service: HelperService, lockDirectory: Bool = true, authorize: @escaping () throws -> Void) {
        self.service = service
        self.lockDirectory = lockDirectory
        self.authorize = authorize
    }

    private func send(_ reply: (Data) -> Void, _ action: () -> ChargeLimitHelperReply) {
        func checked() -> ChargeLimitHelperReply {
            do { try authorize() } catch { return .init(error: .unauthorized) }
            return action()
        }
        let result: ChargeLimitHelperReply
        do { result = try lockDirectory ? withJournalLock(checked) : checked() }
        catch { result = .init(error: .operationFailed) }
        reply((try? JSONEncoder().encode(result)) ?? Data(#"{"error":"operationFailed"}"#.utf8))
    }

    func readState(reply: @escaping (Data) -> Void) { send(reply) { service.readState() } }

    func applyLimit(percent: Int, generation: UInt64, reply: @escaping (Data) -> Void) {
        send(reply) { service.applyLimit(percent: percent, generation: generation) }
    }

    func disable(generation: UInt64, reply: @escaping (Data) -> Void) {
        send(reply) { service.disable(generation: generation) }
    }
}

final class HelperListener: NSObject, NSXPCListenerDelegate {
    private let service = HelperService()
    private let auth: PeerAuth

    init(auth: PeerAuth = PeerAuth()) { self.auth = auth }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let peer = try? auth.authenticate(connection) else {
            connection.invalidate()
            return false
        }
        let hash = peer.cdHash.map { String(format: "%02x", $0) }.joined()
        connection.setCodeSigningRequirement("cdhash H\"\(hash)\"")
        connection.exportedInterface = NSXPCInterface(with: ChargeLimitXPC.self)
        connection.exportedObject = HelperEndpoint(service: service) { [weak connection, auth] in
            guard let connection, try auth.authenticate(connection) == peer
            else { throw HelperFailure.invalidPeer }
        }
        connection.resume()
        return true
    }
}

private func restoreAndExit() throws -> Bool {
    try withJournalLock {
        let service = HelperService()
        var result = service.disable(generation: 1)
        let deadline = ProcessInfo.processInfo.systemUptime + 75
        while result.state?.pendingConfirmation == true && ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 2)
            result = service.readState()
        }
        return result.error == nil && result.state?.lifecycle == .idle
    }
}

guard geteuid() == 0 else { exit(EX_NOPERM) }
if CommandLine.arguments.dropFirst() == ["--restore-and-exit"] {
    exit((try? restoreAndExit()) == true ? EX_OK : EX_TEMPFAIL)
}
guard CommandLine.arguments.count == 1 else { exit(EX_USAGE) }
let delegate = HelperListener()
let listener = NSXPCListener(machServiceName: ChargeLimitXPCConstants.serviceLabel)
listener.delegate = delegate
listener.resume()
dispatchMain()
