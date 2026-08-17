import Foundation
import ServiceManagement
import ChargeLimitShared

/// Die Programmseite des Ladelimits: hält die Verbindung zum Daemon, spiegelt seinen
/// Zustand ins Modell und führt durch die einmalige Freigabe.
///
/// Warum überhaupt ein Daemon: SMC-Schreibzugriffe brauchen Root. Ohne Helfer gibt es
/// kein Ladelimit — das gilt für jedes Werkzeug dieser Art.
@MainActor
final class ChargeLimitClient: ObservableObject {
    static let shared = ChargeLimitClient()

    /// Wo die Installation gerade steht. Die Oberfläche zeigt genau diesen Zustand,
    /// ohne Dialogkaskade — Fehler stehen als Text da, wo sie entstehen.
    enum Installation: Equatable {
        case notInstalled
        /// Registriert, aber der Benutzer hat noch nicht freigegeben.
        case requiresApproval
        case active
        case failed(String)
    }

    @Published private(set) var installation: Installation = .notInstalled
    @Published private(set) var state = ChargeLimitState()
    /// Wahr, sobald die Verbindung einmal geantwortet hat.
    @Published private(set) var connected = false

    private var connection: NSXPCConnection?
    private var service: SMAppService { SMAppService.daemon(plistName: ChargeLimit.plistName) }

    private init() {
        refreshInstallation()
    }

    // MARK: Installation

    func refreshInstallation() {
        switch service.status {
        case .enabled:
            installation = .active
            connectIfNeeded()
        case .requiresApproval:
            installation = .requiresApproval
        case .notRegistered, .notFound:
            installation = .notInstalled
        @unknown default:
            installation = .notInstalled
        }
    }

    /// Erster Einschaltversuch. `register` meldet auf einem frischen System einen
    /// Fehler **und** setzt den Status auf `requiresApproval` — das ist kein
    /// Widerspruch, sondern der normale Weg: der Eintrag liegt an, der Benutzer muss
    /// ihn noch freigeben. Deshalb wird nach dem Aufruf der Status gelesen, nicht der
    /// Rückgabewert bewertet.
    func install() {
        do {
            try service.register()
        } catch {
            // Bewusst nur protokolliert: der Status darunter sagt die Wahrheit.
            NSLog("Headroom: register() meldete \(error.localizedDescription)")
        }
        refreshInstallation()
        if installation == .notInstalled {
            installation = .failed("Registration did not take effect.")
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// Ob der Eintrag noch beim System liegt. Im Fehlerfall entscheidet das, ob der
    /// Ausweg „entfernen" heißt oder „neu einrichten" — beides gibt es dort, seit ein
    /// Fehler ohne Knopf einmal in eine Sackgasse geführt hat.
    var isRegistered: Bool {
        service.status == .enabled || service.status == .requiresApproval
    }

    /// Entfernt den Helfer wieder. Vorher wird der Werkszustand hergestellt — ein
    /// Daemon, der mit gesetztem Limit verschwindet, hinterließe eine Hardware, die
    /// niemand mehr zurückstellt.
    ///
    /// **Das Entfernen hängt aber nicht an seiner Antwort.** Die erste Fassung meldete
    /// den Helfer erst im Abschluss-Block von `restoreDefaults` ab — und wenn der
    /// Daemon gar nicht erst startet, kommt dieser Block nie. Genau das trat ein:
    /// launchd wies den Auftrag ab, der Knopf tat nichts, und ausgerechnet in dem Fall,
    /// in dem man ihn loswerden will, ließ er sich nicht loswerden. Jetzt gibt es eine
    /// Frist; danach wird abgemeldet, ob geantwortet wurde oder nicht. Sicher ist das,
    /// weil ein Daemon, der nie lief, auch nichts verstellt haben kann — und einer, der
    /// lief, seinen Werkszustand beim Beenden selbst herstellt (`atexit`).
    func removeHelper() {
        var done = false
        func finish() {
            guard !done else { return }
            done = true
            do {
                try service.unregister()
            } catch {
                installation = .failed(error.localizedDescription)
                return
            }
            connection?.invalidate()
            connection = nil
            connected = false
            refreshInstallation()
        }

        restoreDefaults { finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finish() }
    }

    // MARK: Verbindung

    private func connectIfNeeded() {
        guard connection == nil else { return }
        let connection = NSXPCConnection(machServiceName: ChargeLimit.machServiceName, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: ChargeLimitDaemonProtocol.self)
        connection.invalidationHandler = { [weak self] in
            Task { @MainActor in
                self?.connection = nil
                self?.connected = false
            }
        }
        connection.resume()
        self.connection = connection
        refreshState()
    }

    private func proxy(_ body: @escaping (ChargeLimitDaemonProtocol) -> Void) {
        connectIfNeeded()
        guard let connection else { return }
        let remote = connection.remoteObjectProxyWithErrorHandler { [weak self] error in
            Task { @MainActor in
                self?.connected = false
                self?.installation = .failed(error.localizedDescription)
            }
        }
        guard let daemon = remote as? ChargeLimitDaemonProtocol else { return }
        body(daemon)
    }

    private func apply(_ dictionary: [String: NSNumber]) {
        state = ChargeLimitState(dictionary: dictionary)
        connected = true
        if installation != .active { installation = .active }
    }

    // MARK: Befehle

    func refreshState() {
        proxy { daemon in
            daemon.getState { dictionary in
                Task { @MainActor in self.apply(dictionary) }
            }
        }
    }

    func setEnabled(_ enabled: Bool) {
        proxy { daemon in
            daemon.setEnabled(enabled) { dictionary in
                Task { @MainActor in self.apply(dictionary) }
            }
        }
    }

    func setLimit(_ limit: Int) {
        proxy { daemon in
            daemon.setLimit(limit) { dictionary in
                Task { @MainActor in self.apply(dictionary) }
            }
        }
    }

    func setFullChargeOverride(_ active: Bool) {
        proxy { daemon in
            daemon.setFullChargeOverride(active) { dictionary in
                Task { @MainActor in self.apply(dictionary) }
            }
        }
    }

    func restoreDefaults(then completion: (() -> Void)? = nil) {
        proxy { daemon in
            daemon.restoreDefaults { dictionary in
                Task { @MainActor in
                    self.apply(dictionary)
                    completion?()
                }
            }
        }
    }
}
