import Foundation
import ServiceManagement
import ChargeLimitShared

/// Die Programmseite des Ladelimits: hält die Verbindung zum Daemon, spiegelt seinen
/// Zustand ins Modell und führt durch die einmalige Einrichtung.
///
/// Warum überhaupt ein Daemon: SMC-Schreibzugriffe brauchen Root. Ohne Helfer gibt es
/// kein Ladelimit — das gilt für jedes Werkzeug dieser Art.
///
/// Eingerichtet wird er über `ChargeLimitInstaller`, nicht über `SMAppService`; dort
/// steht auch, warum. Von `SMAppService` bleibt genau eine Aufgabe: die alte, nie
/// gestartete Registrierung wieder loszuwerden.
@MainActor
final class ChargeLimitClient: ObservableObject {
    static let shared = ChargeLimitClient()

    /// Wo die Installation gerade steht. Die Oberfläche zeigt genau diesen Zustand,
    /// ohne Dialogkaskade — Fehler stehen als Text da, wo sie entstehen.
    enum Installation: Equatable {
        case notInstalled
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
        // Die Datei auf der Platte ist die Wahrheit: liegt die Plist, kennt launchd den
        // Dienst. Was der Daemon dann sagt, entscheidet sich an der Verbindung.
        if ChargeLimitInstaller.isInstalled {
            if installation != .active { installation = .active }
            connectIfNeeded()
            // Auch bei bestehender Verbindung: der Zustand kann sich hinter dem Rücken
            // des Programms geändert haben — ein Neustart des Helfers, ein Austausch,
            // ein Werkszustand von außen.
            refreshState()
        } else if case .failed = installation {
            // Eine Fehlermeldung bleibt stehen, bis jemand handelt — sonst verschwände
            // sie beim nächsten Blick auf die Ansicht, ohne dass sich etwas geändert hat.
        } else {
            installation = .notInstalled
        }
    }

    /// Richtet den Helfer ein: einmal Administrator-Passwort, dann läuft er.
    func install() {
        // Die alte, nie gestartete `SMAppService`-Registrierung zuerst wegräumen. Sonst
        // bliebe ein Auftrag zurück, den launchd im Sekundentakt zu starten versucht und
        // der denselben Mach-Dienst beansprucht wie der neue.
        try? legacyService.unregister()

        do {
            try ChargeLimitInstaller.install()
            installation = .active
            // Erst weg, dann neu: das Binär hinter der alten Verbindung gibt es nicht
            // mehr, und ihre Antwort wäre die des Vorgängers.
            dropConnection()
            connectIfNeeded()
        } catch {
            installation = .failed(error.localizedDescription)
        }
    }

    /// Ob der laufende Helfer hinter diesem Programm zurückliegt.
    ///
    /// Gemessen an dem, was er **spricht**, nicht an seinem Zeitstempel. Die erste
    /// Fassung verglich die Änderungsdaten von Bündel und Installation — und meldete
    /// nach jedem Neubau des Programms einen Helfer als veraltet, dessen Quelltext sich
    /// gar nicht geändert hatte. Ein Neubau schreibt das Binär neu und signiert es neu;
    /// beides sagt nichts darüber, ob der Helfer kann, was von ihm verlangt wird. Die
    /// Protokollfassung sagt genau das, und nur sie hat Folgen.
    var needsUpdate: Bool {
        guard ChargeLimitInstaller.isInstalled, connected else { return false }
        return state.version < ChargeLimit.protocolVersion
    }

    /// Ob überhaupt etwas installiert ist. Im Fehlerfall entscheidet das, ob der Ausweg
    /// „entfernen" heißt oder „neu einrichten" — beides gibt es dort, seit ein Fehler
    /// ohne Knopf einmal in eine Sackgasse geführt hat.
    var isRegistered: Bool { ChargeLimitInstaller.isInstalled }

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
            try? legacyService.unregister()
            do {
                try ChargeLimitInstaller.remove()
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

    private var legacyService: SMAppService { SMAppService.daemon(plistName: ChargeLimit.plistName) }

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
        // **Der Helfer stirbt beim Aktualisieren — und die Verbindung überlebt das.**
        // XPC meldet den Tod des Gegenübers als *Unterbrechung*, nicht als Ungültigkeit:
        // das Objekt bleibt bestehen und verbindet sich beim nächsten Befehl neu. Ohne
        // diesen Griff blieb `connection` gesetzt, `connectIfNeeded` kehrte sofort um,
        // niemand las den Zustand neu — und das Programm hielt den frisch installierten
        // Helfer weiter für den alten. Genau die Schleife, in der man das Passwort
        // beliebig oft eingeben konnte, ohne dass sich etwas änderte.
        connection.interruptionHandler = { [weak self] in
            Task { @MainActor in
                self?.connected = false
                self?.refreshState()
            }
        }
        connection.resume()
        self.connection = connection
        refreshState()
    }

    /// Wirft die Verbindung weg. Nach einem Austausch des Helfers spricht sie sonst
    /// weiter mit der Vorstellung vom alten.
    private func dropConnection() {
        connection?.invalidate()
        connection = nil
        connected = false
    }

    private func proxy(_ body: @escaping (ChargeLimitDaemonProtocol) -> Void) {
        connectIfNeeded()
        guard let connection else { return }
        let remote = connection.remoteObjectProxyWithErrorHandler { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                self.connected = false
                // **Ein Befehl, der scheitert, ist keine kaputte Installation.** Die
                // erste Fassung warf beides in denselben Zustand — und weil der
                // Fehlerzustand nur „entfernen" anbietet, verlor man dabei genau den
                // Ausweg, der geholfen hätte: aktualisieren. Kennt der Helfer den Befehl
                // nicht, ist er schlicht älter als dieses Programm, und das ist eine
                // Aufforderung, keine Störung.
                if self.needsUpdate {
                    self.installation = .active
                } else {
                    self.installation = .failed(error.localizedDescription)
                }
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

    /// Läuft die Prüfung gerade? Sie dauert bis zu zwanzig Sekunden, und ein Knopf, der
    /// so lange nichts sagt, wirkt kaputt.
    @Published private(set) var checking = false

    /// Hält das Laden an oder gibt es frei.
    func setChargingPaused(_ paused: Bool) {
        proxy { daemon in
            daemon.setChargingPaused(paused) { dictionary in
                Task { @MainActor in self.apply(dictionary) }
            }
        }
    }

    /// Setzt den Netzteil-Eingang aus oder gibt ihn frei.
    func setAdapterSuspended(_ suspended: Bool) {
        proxy { daemon in
            daemon.setAdapterSuspended(suspended) { dictionary in
                Task { @MainActor in self.apply(dictionary) }
            }
        }
    }

    /// Prüft das Gatter noch einmal — braucht kein Passwort, der Helfer läuft ja schon.
    func verifyGate() {
        guard !checking else { return }
        checking = true
        proxy { daemon in
            daemon.verifyGate { dictionary in
                Task { @MainActor in
                    self.checking = false
                    self.apply(dictionary)
                }
            }
        }
    }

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
