import Foundation
import ControlShared

struct ControlStatus: Equatable, Sendable {
    let installed: Bool
    let ready: Bool
    let remaining: Int
    let recovering: Bool
    let message: String

    init(installed: Bool = false, ready: Bool = false, remaining: Int = 0,
         recovering: Bool = false, message: String = "") {
        self.installed = installed
        self.ready = ready
        self.remaining = remaining
        self.recovering = recovering
        self.message = message
    }
}

enum ControlService {
    private static let channel = ControlChannel()

    static func status() async -> ControlStatus { await request(.status) }
    static func start() async -> ControlStatus { await request(.start) }
    static func stop() async -> ControlStatus { await request(.stop) }
    static func install() async -> ControlStatus { await configure(true) }
    static func remove() async -> ControlStatus { await configure(false) }

    static func apply(_ mode: FanPowerMode, to source: FanPowerSource) async -> Bool {
        guard ControlInstallation.installed else { return false }
        let result: Bool? = await channel.call { helper, reply in
            helper.apply(source: source == .charger ? 0 : 1, mode: mode.rawValue, reply: reply)
        }
        return result == true
    }

    private enum Action { case status, start, stop }

    private static func request(_ action: Action) async -> ControlStatus {
        if action == .status, !ControlInstallation.installed, !ControlInstallation.pending {
            return ControlStatus()
        }
        let result: ControlStatus? = await channel.call { helper, reply in
            let done: (Int, Bool, String) -> Void = { seconds, recovering, message in
                reply(ControlStatus(installed: true, ready: true, remaining: seconds,
                                    recovering: recovering, message: message))
            }
            switch action {
            case .status: helper.status(reply: done)
            case .start: helper.start(reply: done)
            case .stop: helper.stop(reply: done)
            }
        }
        if let result { return result }
        let pending = ControlInstallation.pending
        return ControlStatus(installed: ControlInstallation.installed, recovering: pending,
                             message: pending ? "Helper unreachable. Auto unconfirmed."
                                              : "Helper unavailable. Check Background Items or repair.")
    }

    private static func configure(_ installing: Bool) async -> ControlStatus {
        let error = await ControlInstallation.authorize(install: installing)
        if error.isEmpty { await channel.reset() }
        let result = await status()
        guard !error.isEmpty, !result.recovering else { return result }
        return ControlStatus(installed: result.installed, ready: result.ready, remaining: result.remaining,
                             recovering: result.recovering, message: error)
    }
}

/// Eine Verbindung für die Lebensdauer der App. Ihr Ende beendet auch den
/// Boost. Der Daemon behält unabhängig davon seine eigene Frist.
private actor ControlChannel {
    private var current: NSXPCConnection?

    func reset() {
        current?.invalidate()
        current = nil
    }

    func call<T: Sendable>(_ send: (HeadroomControlProtocol, @escaping (T) -> Void) -> Void) async -> T? {
        let connection: NSXPCConnection
        if let current { connection = current }
        else {
            connection = NSXPCConnection(machServiceName: ControlPaths.label, options: .privileged)
            connection.remoteObjectInterface = NSXPCInterface(with: HeadroomControlProtocol.self)
            connection.resume()
            current = connection
        }
        let result: T? = await withCheckedContinuation { continuation in
            let reply = Once(continuation)
            guard let remote = connection.remoteObjectProxyWithErrorHandler({ _ in reply.finish(nil) })
                    as? HeadroomControlProtocol else { reply.finish(nil); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { reply.finish(nil) }
            send(remote) { reply.finish($0) }
        }
        if result == nil && current === connection { reset() }
        return result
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
