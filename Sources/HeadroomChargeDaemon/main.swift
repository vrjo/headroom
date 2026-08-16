import Foundation
import ChargeLimitShared
import os

/// Der Ladelimit-Daemon. Läuft als Root, damit er in den SMC schreiben darf — das
/// ist der einzige Grund für seine Existenz, und er tut sonst nichts.
///
/// **Stand: Schritt 1 des Konzepts — Gerüst ohne SMC.** Registrierung, XPC und der
/// Zustandsspeicher stehen; die vier erlaubten Schlüssel werden noch nicht angefasst.
/// So lässt sich der Freigabe- und Verbindungsweg prüfen, bevor irgendetwas an der
/// Hardware passiert.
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

    override init() {
        super.init()
        loadConfiguration()
        // Schritt 1 kennt die Hardware noch nicht; `supported` bleibt falsch, bis die
        // SMC-Schicht in Schritt 2 dazukommt. Die Oberfläche zeigt dann ehrlich
        // „not supported on this Mac“ statt eines Reglers, der nichts bewirkt.
        state.supported = false
        log.notice("Daemon gestartet, uid \(getuid(), privacy: .public), Limit \(self.state.limit)")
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

let delegate = ServiceDelegate()
let listener = NSXPCListener(machServiceName: ChargeLimit.machServiceName)
listener.delegate = delegate
listener.resume()

// Kein Timer, keine Schleife: der Daemon wartet auf Ereignisse und verbraucht dabei
// nichts.
dispatchMain()
