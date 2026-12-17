import Foundation
import ControlShared

enum FanRequest: Equatable {
    case status, begin(Int), update(Int), heartbeat, releaseToAuto
}

@MainActor
protocol FanService {
    var installed: Bool { get }
    var pending: Bool { get }
    func request(_ action: FanRequest) async -> FanStatusV2?
    func disconnect()
}

@MainActor
final class ControlService: FanService {
    var installed: Bool { ControlInstallation.installed }
    var pending: Bool { ControlInstallation.pending }
    private var current: NSXPCConnection?
    private var sequence = 0

    func disconnect() {
        sequence += 1
        current?.invalidate()
        current = nil
    }

    func request(_ action: FanRequest) async -> FanStatusV2? {
        sequence += 1
        let ticket = sequence
        let connection: NSXPCConnection
        if let current { connection = current }
        else {
            connection = NSXPCConnection(machServiceName: ControlPaths.label, options: .privileged)
            connection.remoteObjectInterface = NSXPCInterface(with: HeadroomFanProtocolV2.self)
            connection.resume()
            current = connection
        }
        let data: Data? = await withCheckedContinuation { continuation in
            let once = Once(continuation)
            guard let remote = connection.remoteObjectProxyWithErrorHandler({ _ in once.finish(nil) })
                    as? HeadroomFanProtocolV2 else { once.finish(nil); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 4) { once.finish(nil) }
            let reply: (Data) -> Void = { once.finish($0) }
            switch action {
            case .status: remote.fanStatusV2(reply: reply)
            case .begin(let rpm): remote.beginManualV2(rpm: rpm, reply: reply)
            case .update(let rpm): remote.updateManualV2(rpm: rpm, reply: reply)
            case .heartbeat: remote.heartbeatV2(reply: reply)
            case .releaseToAuto: remote.restoreAutoV2(reply: reply)
            }
        }
        // An older timeout must never sever a newer lease on this connection.
        guard sequence == ticket else { return nil }
        guard let data, let state = try? JSONDecoder().decode(FanStatusV2.self, from: data) else {
            disconnect()
            return nil
        }
        return state
    }
}

private final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?
    init(_ continuation: CheckedContinuation<T?, Never>) { self.continuation = continuation }

    func finish(_ result: T?) {
        lock.lock()
        let next = continuation
        continuation = nil
        lock.unlock()
        next?.resume(returning: result)
    }
}
