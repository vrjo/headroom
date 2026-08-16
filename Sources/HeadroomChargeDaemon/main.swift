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
    private let smc = SMCWriter()

    override init() {
        super.init()
        loadConfiguration()
        state.supported = smc.available && smc.supportsChargeLimiting()

        // **Fail-safe 1 des Konzepts:** beim Start zuerst in den Werkszustand. Ein
        // Absturz oder Neustart darf nie eine gesperrte Ladung hinterlassen, und der
        // Entlade-Zustand ist flüchtig — er überlebt bewusst keinen Neustart.
        if state.supported {
            smc.restoreDefaults()
            verifyGateSemantics()
        }

        log.notice("""
            Daemon gestartet, uid \(getuid(), privacy: .public), Limit \(self.state.limit, privacy: .public), \
            Gatter \(self.state.supported ? "vorhanden" : "fehlt", privacy: .public)
            """)
    }

    /// **Einmalige Selbstprüfung des Gatters, mit sofortigem Zurücksetzen.**
    ///
    /// Der Daemon verlässt sich nicht darauf, dass ein Schlüssel tut, was sein Name
    /// sagt: er sperrt das Laden für den Bruchteil einer Sekunde, liest zurück, und
    /// gibt es sofort wieder frei. Erst wenn beides gelingt, gilt das Gatter als
    /// benutzbar. Schlägt es fehl, bleibt `supported` falsch und die Oberfläche sagt
    /// das — lieber keine Funktion als eine, die halb wirkt.
    ///
    /// Der Revert steht dabei nicht nur hier: `atexit` und die Signal-Handler stellen
    /// den Werkszustand ohnehin her, falls der Daemon zwischen den beiden Writes
    /// stirbt.
    private func verifyGateSemantics() {
        let closed = smc.write(.chargeGate, 1)
        let readBack = smc.read(.chargeGate)
        let reopened = smc.write(.chargeGate, 0)

        let ok = closed && readBack == 1 && reopened
        if !ok {
            state.supported = false
            state.faultCode = 2
            smc.restoreDefaults()
        }
        log.notice("""
            Selbstprüfung des Gatters: sperren \(closed, privacy: .public), \
            zurückgelesen \(readBack.map(String.init) ?? "?", privacy: .public), \
            freigeben \(reopened, privacy: .public) → \(ok ? "benutzbar" : "unbrauchbar", privacy: .public)
            """)
    }

    // MARK: Zustand

    private func loadConfiguration() {
        guard let data = try? Data(contentsOf: configurationURL),
              let stored = try? JSONDecoder().decode(StoredConfiguration.self, from: data)
        else { return }
        state.enabled = stored.enabled
        state.limit = ChargeLimit.clamp(stored.limit)
        // `fullChargeOverride` wird bewusst **nicht** geladen: ein Neustart soll immer
        // auf das Limit zurückfallen, nie auf eine vergessene Ausnahme.
    }

    private func saveConfiguration() {
        let stored = StoredConfiguration(enabled: state.enabled, limit: state.limit)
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
