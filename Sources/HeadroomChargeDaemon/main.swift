import Foundation
import ChargeLimitShared
import os

/// Der Ladelimit-Daemon. Läuft als Root, damit er in den SMC schreiben darf — das
/// ist der einzige Grund für seine Existenz, und er tut sonst nichts.
///
/// **Stand: Schritt 2 des Konzepts.** Registrierung, XPC, Zustandsspeicher und die
/// SMC-Schicht mit Allowlist und Read-back stehen. Die Regel-Engine — wann welches
/// Gatter fällt — kommt in Schritt 3; bis dahin schreibt der Daemon nur bei der
/// einmaligen Selbstprüfung und beim Herstellen des Werkszustands.
///
/// Kein Netzwerk, keine Timer, kein Polling: der Daemon schläft, bis das Programm ihn
/// anspricht. Das Lightweight-Kriterium gilt auch für den Helfer.
let log = Logger(subsystem: "com.headroom.chargedaemon", category: "daemon")

/// Die Konfiguration liegt bei Root, nicht beim Benutzer: der Daemon muss sie beim
/// Systemstart lesen können, lange bevor jemand angemeldet ist.
let configurationURL = URL(fileURLWithPath: "/Library/Application Support/Headroom/charge-limit.json")

final class ChargeLimitService: NSObject, ChargeLimitDaemonProtocol {
    private var state = ChargeLimitState()
    private let queue = DispatchQueue(label: "com.headroom.chargedaemon.state")
    /// Die Prüfung dauert Sekunden — sie darf die XPC-Antworten nicht aufhalten.
    private let verification = DispatchQueue(label: "com.headroom.chargedaemon.verify")
    private let smc = SMCWriter()
    private let battery = BatteryProbe()
    /// `nil`, solange das Gatter nie am Ladestrom bestätigt wurde.
    private var gateVerified: Bool?

    override init() {
        super.init()
        loadConfiguration()
        state.supported = smc.available && smc.supportsChargeLimiting()

        // **Fail-safe 1 des Konzepts:** beim Start zuerst in den Werkszustand. Ein
        // Absturz oder Neustart darf nie eine gesperrte Ladung hinterlassen, und der
        // Entlade-Zustand ist flüchtig — er überlebt bewusst keinen Neustart.
        if state.supported {
            smc.restoreDefaults()
            if gateVerified == false { state.supported = false; state.faultCode = 2 }
            verification.async { [weak self] in self?.verifyGateSemantics() }
        }

        log.notice("""
            Daemon gestartet, uid \(getuid(), privacy: .public), Limit \(self.state.limit, privacy: .public), \
            Gatter \(self.state.supported ? "vorhanden" : "fehlt", privacy: .public), \
            geprüft \(self.gateVerified.map(String.init) ?? "nie", privacy: .public)
            """)
    }

    /// **Die einmalige Prüfung des Gatters — am Ladestrom, nicht am Register.**
    ///
    /// Dass der SMC einen Wert annimmt und zurückgibt, beweist nur, dass er ihn
    /// entgegennimmt. Ob `CHTE` das Laden wirklich anhält, sagt allein der Strom aus
    /// dem Netzteil. Deshalb wird gemessen, statt geschlossen zu werden: Strom lesen,
    /// Gatter zu, drei Sekunden warten, wieder lesen, Gatter auf, noch einmal lesen.
    /// Bestätigt ist es erst, wenn der Strom dazwischen wirklich verschwunden **und**
    /// danach wiedergekommen ist.
    ///
    /// **Ohne Netzteil wird nichts geschrieben und nichts behauptet.** Auf Akku gäbe es
    /// keinen Strom, dessen Ausbleiben etwas bedeuten könnte; die Prüfung wartet dann
    /// auf die nächste Gelegenheit, statt ein Ergebnis zu erfinden. Dasselbe gilt, wenn
    /// jemand mitten in der Prüfung das Kabel zieht.
    ///
    /// Das Ergebnis wird gesichert: einmal je Gerät, nicht bei jedem Start. Eine
    /// Ladeunterbrechung von drei Sekunden ist harmlos, aber sie ist auch nichts, was
    /// man ohne Grund wiederholt.
    private func verifyGateSemantics() {
        guard gateVerified == nil else { return }
        guard let before = battery.read(), before.externalConnected, before.charging,
              before.amperage > 200
        else {
            log.notice("Gatterprüfung vertagt: es wird gerade nicht geladen")
            return
        }

        let closed = smc.write(.chargeGate, 1)
        sleep(3)
        let during = battery.read()
        let reopened = smc.write(.chargeGate, 0)
        sleep(3)
        let after = battery.read()

        log.notice("""
            Gatterprüfung: \(before.amperage, privacy: .public) mA → gesperrt \
            \(during?.amperage ?? -1, privacy: .public) mA → freigegeben \
            \(after?.amperage ?? -1, privacy: .public) mA \
            (schreiben \(closed, privacy: .public)/\(reopened, privacy: .public))
            """)

        // Wurde das Kabel während der Prüfung gezogen, ist gar nichts bewiesen — dann
        // bleibt es ungeprüft, statt das Gatter fälschlich für kaputt zu erklären.
        guard let after, after.externalConnected else {
            smc.restoreDefaults()
            log.notice("Gatterprüfung ungültig: das Netzteil ging während der Messung ab")
            return
        }

        let stopped = (during?.amperage ?? 0) < 200
        let resumed = after.amperage > 200
        let verified = closed && reopened && stopped && resumed
        queue.sync {
            gateVerified = verified
            if !verified {
                state.supported = false
                state.faultCode = 2
                smc.restoreDefaults()
            }
            saveConfiguration()
        }
        log.notice("Gatter \(verified ? "bestätigt" : "unbrauchbar", privacy: .public)")
    }

    // MARK: Zustand

    private func loadConfiguration() {
        guard let data = try? Data(contentsOf: configurationURL),
              let stored = try? JSONDecoder().decode(StoredConfiguration.self, from: data)
        else { return }
        state.enabled = stored.enabled
        state.limit = ChargeLimit.clamp(stored.limit)
        gateVerified = stored.gateVerified
        // `fullChargeOverride` wird bewusst **nicht** geladen: ein Neustart soll immer
        // auf das Limit zurückfallen, nie auf eine vergessene Ausnahme.
    }

    private func saveConfiguration() {
        let stored = StoredConfiguration(
            enabled: state.enabled, limit: state.limit, gateVerified: gateVerified
        )
        do {
            try FileManager.default.createDirectory(
                at: configurationURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try JSONEncoder().encode(stored).write(to: configurationURL, options: .atomic)
        } catch {
            log.error("Konfiguration nicht gesichert: \(error.localizedDescription, privacy: .public)")
        }
    }

    private struct StoredConfiguration: Codable {
        var enabled: Bool
        var limit: Int
        /// `nil` bedeutet „nie am Ladestrom geprüft" — nicht „geprüft und in Ordnung".
        var gateVerified: Bool?
    }

    // MARK: Protokoll

    func getState(reply: @escaping ([String: NSNumber]) -> Void) {
        queue.sync { reply(state.dictionary) }
    }

    func setEnabled(_ enabled: Bool, reply: @escaping ([String: NSNumber]) -> Void) {
        queue.sync {
            state.enabled = enabled
            if !enabled { state.fullChargeOverride = false }
            saveConfiguration()
            log.notice("enabled = \(enabled, privacy: .public)")
            reply(state.dictionary)
        }
    }

    func setLimit(_ limit: Int, reply: @escaping ([String: NSNumber]) -> Void) {
        queue.sync {
            // Klemmen statt ablehnen — siehe Protokoll-Kommentar.
            state.limit = ChargeLimit.clamp(limit)
            saveConfiguration()
            log.notice("limit = \(self.state.limit, privacy: .public)")
            reply(state.dictionary)
        }
    }

    func setFullChargeOverride(_ active: Bool, reply: @escaping ([String: NSNumber]) -> Void) {
        queue.sync {
            state.fullChargeOverride = active
            log.notice("fullChargeOverride = \(active, privacy: .public)")
            reply(state.dictionary)
        }
    }

    func restoreDefaults(reply: @escaping ([String: NSNumber]) -> Void) {
        queue.sync {
            state.enabled = false
            state.fullChargeOverride = false
            if state.supported, !smc.restoreDefaults() {
                state.faultCode = 1
            }
            saveConfiguration()
            log.notice("Werkszustand wiederhergestellt")
            reply(state.dictionary)
        }
    }
}

/// Nimmt Verbindungen an. Ein Delegat, ein Dienst, sonst nichts.
final class ServiceDelegate: NSObject, NSXPCListenerDelegate {
    private let service = ChargeLimitService()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // Prüfung nach bestem verfügbarem Mittel: ohne stabile Signaturidentität ist
        // mehr nicht ehrlich zu versprechen. Der enge Befehlsumfang des Protokolls ist
        // die eigentliche Grenze — mehr als „Ladeverhalten verstellen“ ist über diese
        // Leitung nicht erreichbar.
        connection.exportedInterface = NSXPCInterface(with: ChargeLimitDaemonProtocol.self)
        connection.exportedObject = service
        connection.resume()
        log.notice("Verbindung angenommen, pid \(connection.processIdentifier, privacy: .public)")
        return true
    }
}

/// **Fail-safe 2:** endet der Daemon — regulär oder durch Signal —, wird der
/// Werkszustand hergestellt. Ein Helfer, der mit abgeschaltetem Netzteil-Eingang
/// verschwindet, ließe den Mac auf Akku laufen, ohne dass jemand es zurückstellt.
let safety = SMCWriter()
atexit { _ = safety.restoreDefaults() }
for signalNumber in [SIGTERM, SIGINT, SIGHUP] {
    signal(signalNumber) { _ in
        _ = SMCWriter().restoreDefaults()
        exit(0)
    }
}

let delegate = ServiceDelegate()
let listener = NSXPCListener(machServiceName: ChargeLimit.machServiceName)
listener.delegate = delegate
listener.resume()

// Kein Timer, keine Schleife: der Daemon wartet auf Ereignisse und verbraucht dabei
// nichts.
dispatchMain()
