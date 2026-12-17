import Foundation
import IOKit.pwr_mgt
import ControlShared

final class Service: NSObject, NSXPCListenerDelegate {
    let queue = DispatchQueue(label: "com.headroom.control.fans", qos: .userInitiated)
    let session: FanSession
    let requirement: String
    let uid: uid_t
    private var connection: io_connect_t = 0
    private var notifier: io_object_t = 0
    private var port: IONotificationPortRef?
    private var timer: DispatchSourceTimer?
    private var signals = [DispatchSourceSignal]()
    private var thermalObserver: NSObjectProtocol?
    private(set) var observingSleep = false

    var monitoring: Bool { timer != nil }

    init(requirement: String, uid: uid_t, session: FanSession) {
        self.requirement = requirement
        self.uid = uid
        self.session = session
    }

    func monitor() {
        // Aufräumen auch ohne angemeldeten Benutzer. Die Uhr läuft über den
        // Ruhezustand hinweg. Ein fehlender Schlaf-Wächter sperrt neue Starts.
        let callback: IOServiceInterestCallback = { context, _, message, argument in
            guard let context else { return }
            let service = Unmanaged<Service>.fromOpaque(context).takeUnretainedValue()
            switch message {
            case 0xE0000270: break // kIOMessageCanSystemSleep
            case 0xE0000280: // kIOMessageSystemWillSleep
                service.session.sleep()
                service.scheduleMonitor()
            case 0xE0000300: // kIOMessageSystemHasPoweredOn
                service.session.wake()
                service.scheduleMonitor()
                return
            default: return
            }
            IOAllowPowerChange(service.connection, Int(bitPattern: argument))
        }
        connection = IORegisterForSystemPower(Unmanaged.passUnretained(self).toOpaque(),
                                               &port, callback, &notifier)
        if let port, connection != 0, notifier != 0 {
            IONotificationPortSetDispatchQueue(port, queue)
            observingSleep = true
        }
        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in
            self?.queue.async { [weak self] in self?.checkSafety() }
        }
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
            source.setEventHandler { [session] in session.terminate(); exit(0) }
            signals.append(source)
            source.resume()
        }
        scheduleMonitor()
    }

    private func checkSafety() {
        session.tick()
        scheduleMonitor()
    }

    // Only arm on the idle -> active transition. Requests must never push
    // the next safety check into the future.
    func scheduleMonitor() {
        guard session.needsMonitor else {
            timer?.cancel()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        source.setEventHandler { [weak self] in self?.checkSafety() }
        source.schedule(deadline: .now() + .milliseconds(750), repeating: .milliseconds(750),
                        leeway: .milliseconds(25))
        timer = source
        source.resume()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == uid else { return false }
        let client = Client(service: self)
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: HeadroomFanProtocolV2.self)
        connection.exportedObject = client
        connection.invalidationHandler = { client.disconnect() }
        connection.interruptionHandler = { client.disconnect() }
        connection.resume()
        return true
    }
}

private final class Client: NSObject, HeadroomFanProtocolV2 {
    private let service: Service
    // Server-issued and bound to this authenticated connection.
    private let id = UUID()
    private var closed = false

    init(service: Service) { self.service = service }

    func disconnect() {
        service.queue.async { [self] in
            closed = true
            service.session.disconnect(id)
            service.scheduleMonitor()
        }
    }

    private func request(_ reply: @escaping (Data) -> Void,
                         _ action: @escaping (FanSession, UUID) -> Bool) {
        service.queue.async { [self] in
            let session = service.session
            let accepted = !closed && action(session, id)
            service.scheduleMonitor()
            let status = session.status(for: id, accepted: accepted)
            reply((try? JSONEncoder().encode(status)) ?? Data())
        }
    }

    func fanStatusV2(reply: @escaping (Data) -> Void) {
        request(reply) { _, _ in true }
    }

    func beginManualV2(rpm: Int, reply: @escaping (Data) -> Void) {
        request(reply) { [service] in $0.begin(rpm, for: $1, observingSleep: service.observingSleep) }
    }

    func updateManualV2(rpm: Int, reply: @escaping (Data) -> Void) {
        request(reply) { $0.update(rpm, for: $1) }
    }

    func heartbeatV2(reply: @escaping (Data) -> Void) {
        request(reply) { $0.heartbeat(for: $1) }
    }

    func restoreAutoV2(reply: @escaping (Data) -> Void) {
        request(reply) { $0.auto(for: $1) }
    }

    // Legacy clients can inspect recovery, but cannot acquire or change a lease.
    func status(reply: @escaping (Int, Bool, String) -> Void) {
        service.queue.async { [service] in reply(0, service.session.recovering, service.session.message) }
    }

    func start(reply: @escaping (Int, Bool, String) -> Void) {
        service.queue.async { [service] in reply(0, service.session.recovering, "Fan boost disabled.") }
    }

    func stop(reply: @escaping (Int, Bool, String) -> Void) { status(reply: reply) }
    func apply(source: Int, mode: Int, reply: @escaping (Bool) -> Void) { reply(false) }
}

@main
enum ControlDaemon {
    static func main() {
        let args = CommandLine.arguments
        guard geteuid() == 0, args.count == 3, args[0] == ControlPaths.binary,
              let requirement = ControlPaths.requirement(args[1]),
              let uid = uid_t(args[2]), uid != 0 else { exit(EX_CONFIG) }

        let smc = AppleSMC()
        let session = FanSession(fans: FanSMC(smc), sensors: ChipSensors(smc), journal: DiskJournal())
        let service = Service(requirement: requirement, uid: uid, session: session)
        service.queue.sync { service.monitor() }
        let listener = NSXPCListener(machServiceName: ControlPaths.label)
        listener.setConnectionCodeSigningRequirement(requirement)
        listener.delegate = service
        listener.resume()
        withExtendedLifetime((listener, service)) { dispatchMain() }
    }
}
