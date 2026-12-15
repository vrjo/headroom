import Foundation
import IOKit.pwr_mgt
import ControlShared

private final class Service: NSObject, NSXPCListenerDelegate {
    let queue = DispatchQueue(label: "com.headroom.control.fans", qos: .userInitiated)
    let power = DispatchQueue(label: "com.headroom.control.power")
    let boost: Boost
    let requirement: String
    let uid: uid_t
    private var connection: io_connect_t = 0
    private var notifier: io_object_t = 0
    private var port: IONotificationPortRef?
    private var timer: DispatchSourceTimer?
    private var termination: DispatchSourceSignal?
    private(set) var observingSleep = false

    init(requirement: String, uid: uid_t) {
        self.requirement = requirement
        self.uid = uid
        let origin = ContinuousClock.now
        boost = Boost(fans: FanSMC(), journal: DiskJournal(), now: { origin.duration(to: .now) })
    }

    func monitor() {
        // Aufräumen auch ohne angemeldeten Benutzer. Die Uhr läuft über den
        // Ruhezustand hinweg. Ein fehlender Schlaf-Wächter sperrt neue Starts.
        let callback: IOServiceInterestCallback = { context, _, message, argument in
            guard let context else { return }
            let service = Unmanaged<Service>.fromOpaque(context).takeUnretainedValue()
            switch message {
            case 0xE0000270: break // kIOMessageCanSystemSleep
            case 0xE0000280: service.boost.sleep() // kIOMessageSystemWillSleep
            case 0xE0000300: service.boost.wake(); return // kIOMessageSystemHasPoweredOn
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
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.boost.tick()
            if self.boost.owner == nil && !self.boost.recovering {
                self.timer?.schedule(deadline: .distantFuture)
            }
        }
        self.timer = timer
        if boost.recovering { watch() }
        timer.resume()

        signal(SIGTERM, SIG_IGN)
        let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
        termination.setEventHandler { [boost] in boost.stop(); exit(0) }
        self.termination = termination
        termination.resume()
    }

    // Keine sekündliche Aktivität im Leerlauf. Wenn etwas schiefging,
    // wacht der Timer weiter, bis beide Rückgaben bestätigt sind.
    func watch() {
        timer?.schedule(deadline: .now() + 1, repeating: .seconds(1), leeway: .milliseconds(50))
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == uid else { return false }
        let client = Client(service: self)
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: HeadroomControlProtocol.self)
        connection.exportedObject = client
        connection.invalidationHandler = { client.disconnect() }
        connection.interruptionHandler = { client.disconnect() }
        connection.resume()
        return true
    }
}

private final class Client: NSObject, HeadroomControlProtocol {
    let service: Service
    let id = UUID()
    private var closed = false

    init(service: Service) { self.service = service }

    func disconnect() {
        service.queue.async { [self] in
            closed = true
            service.boost.disconnect(id)
        }
    }

    func status(reply: @escaping (Int, Bool, String) -> Void) {
        service.queue.async { [self] in
            service.boost.tick()
            report(reply)
        }
    }

    private func report(_ reply: (Int, Bool, String) -> Void) {
        let boost = service.boost
        reply(boost.remaining, boost.recovering, boost.message)
    }

    func start(reply: @escaping (Int, Bool, String) -> Void) {
        service.queue.async { [self] in
            guard !closed, service.observingSleep else {
                reply(0, service.boost.recovering, "Sleep monitoring unavailable.")
                return
            }
            let boost = service.boost
            boost.start(for: id)
            if boost.owner != nil || boost.recovering { service.watch() }
            if boost.owner == id {
                // Zusätzlich zum Wächter die genaue Frist einplanen.
                service.queue.asyncAfter(deadline: .now() + .seconds(boost.remaining)) {
                    boost.tick()
                }
            }
            report(reply)
        }
    }

    func stop(reply: @escaping (Int, Bool, String) -> Void) {
        service.queue.async { [self] in
            service.boost.stop()
            report(reply)
        }
    }

    func apply(source: Int, mode: Int, reply: @escaping (Bool) -> Void) {
        guard let arguments = ControlPaths.arguments(source: source, mode: mode)
        else { reply(false); return }
        // pmset darf den Lüfter-Wächter nie blockieren.
        service.power.async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            process.arguments = arguments
            process.environment = [:]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { reply(false); return }
            process.waitUntilExit()
            reply(process.terminationStatus == 0)
        }
    }
}

@main
enum ControlDaemon {
    static func main() {
        let args = CommandLine.arguments
        guard geteuid() == 0, args.count == 3, args[0] == ControlPaths.binary,
              let requirement = ControlPaths.requirement(args[1]),
              let uid = uid_t(args[2]), uid != 0 else { exit(EX_CONFIG) }

        let service = Service(requirement: requirement, uid: uid)
        service.monitor()
        let listener = NSXPCListener(machServiceName: ControlPaths.label)
        listener.setConnectionCodeSigningRequirement(requirement)
        listener.delegate = service
        listener.resume()
        withExtendedLifetime((listener, service)) { dispatchMain() }
    }
}
