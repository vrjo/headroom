import Foundation
import ChargeLimitShared

/// Die Programmseite des Ladelimits: hält die Verbindung zum Daemon, spiegelt seinen
/// Zustand ins Modell und führt durch die einmalige Einrichtung.
///
/// Warum überhaupt ein Daemon: SMC-Schreibzugriffe brauchen Root. Ohne Helfer gibt es
/// kein Ladelimit — das gilt für jedes Werkzeug dieser Art.
///
/// Eingerichtet wird er über `ChargeLimitInstaller`, nicht über `SMAppService`; dort
/// steht auch, warum.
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

    private init() {
        // Der Bericht liegt als Datei; ihn erst nach einem neuen Suchlauf zu zeigen,
        // hieße, eine Antwort zu verschweigen, die längst vorliegt — und die Suche
        // dauert Minuten. Wer die Einstellungen öffnet, sieht deshalb sofort, was
        // zuletzt herauskam.
        probeResult = Self.readProbeReport()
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
    /// **Nicht an `connected` gekoppelt.** Die erste Fassung verlangte eine stehende
    /// Verbindung — und der Fehlerpfad setzte `connected` auf falsch, *bevor* er hier
    /// nachfragte. Genau im Fehlerfall, für den die Frage gestellt wird, lautete die
    /// Antwort damit immer „nein". Maßgeblich ist die zuletzt gehörte Fassung: hat der
    /// Helfer je geantwortet, wissen wir, was er spricht; hat er nie geantwortet, ist
    /// `version` null und das heißt „älter als diese Zählung".
    ///
    /// **Gemessen an `requiredVersion`, nicht an `protocolVersion`** — siehe dort. Hier
    /// steht nur die Frage „kann er, was ich von ihm verlange?"; wer die verneint, dem
    /// verbirgt die Oberfläche die Regler, und das ist ein hartes Mittel.
    var needsUpdate: Bool {
        guard ChargeLimitInstaller.isInstalled, everAnswered else { return false }
        return state.version < ChargeLimit.requiredVersion
    }

    /// Ob der Helfer hinter dem Programm zurückliegt, ohne dass etwas fehlte. Das ist
    /// ein Angebot, keine Störung: die Oberfläche bietet die Aktualisierung an und sagt
    /// bis dahin, was der laufende Helfer wirklich tut.
    var helperIsOlderThanApp: Bool {
        guard ChargeLimitInstaller.isInstalled, everAnswered else { return false }
        return state.version < ChargeLimit.protocolVersion
    }

    /// Ob der laufende Helfer das Gatter von selbst prüft (ab Fassung 6). Nur er darf
    /// die Oberfläche das versprechen lassen.
    var helperChecksGateItself: Bool { state.version >= 6 }

    /// Ob der Helfer in dieser Sitzung schon einmal geantwortet hat.
    @Published private(set) var everAnswered = false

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
        everAnswered = true
        if installation != .active { installation = .active }
    }

    // MARK: Befehle

    /// Läuft die Prüfung gerade? Sie dauert bis zu zwanzig Sekunden, und ein Knopf, der
    /// so lange nichts sagt, wirkt kaputt.
    @Published private(set) var checking = false

    /// Der Regler. **Während des Ziehens** wird der Wert nur angezeigt, geschickt wird
    /// er beim Loslassen — sonst ginge bei jedem Bildaufbau ein XPC-Befehl und ein
    /// SMC-Write hinaus, und die Hardware bekäme fünfzig Entscheidungen für eine
    /// Handbewegung.
    @Published var draggedLimit: Int?

    /// Läuft die Schlüsselsuche gerade?
    @Published private(set) var probing = false
    /// Was sie zuletzt gefunden hat, in einem Satz.
    @Published private(set) var probeResult: String?

    /// Sucht den Schlüssel für den Netzteil-Eingang. **Gerüst**, siehe Daemon.
    func probeAdapterKeys() {
        guard !probing else { return }
        probing = true
        probeResult = nil
        var settled = false
        func finish() {
            guard !settled else { return }
            settled = true
            probing = false
            // Nach einem Lauf heißt eine fehlende Datei etwas anderes als vor dem
            // ersten: dann hat der Helfer sie nicht geschrieben.
            probeResult = Self.readProbeReport() ?? "No report was written."
        }
        proxy { daemon in
            daemon.probeAdapterKeys { _ in Task { @MainActor in finish() } }
        }
        // Rund zwanzig Kandidaten, je bis zu fünfundzwanzig Sekunden — plus Luft. Ohne
        // Frist bliebe die Zeile hängen, wenn die Antwort nie kommt.
        DispatchQueue.main.asyncAfter(deadline: .now() + 900) { finish() }
    }

    /// Liest den Bericht, den der Helfer neben seine Konfiguration legt.
    ///
    /// **`nil` heißt „nie gesucht".** Die Unterscheidung zwischen „es gibt keine Datei"
    /// und „die Suche fand nichts" trägt die einzige Aussage, die diese Zeile machen
    /// kann; ein fester Satz für beides wäre in einem der beiden Fälle falsch.
    private static func readProbeReport() -> String? {
        let url = URL(fileURLWithPath: ChargeLimitInstaller.directory)
            .appendingPathComponent("adapter-probe.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: String]]
        else { return "The report could not be read." }

        if let gate = rows.first(where: { $0["result"] == "LADESTOPP" }) {
            return "Found: \(gate["key"] ?? "?") = \(gate["value"] ?? "?") stops charging."
        }
        if let hit = rows.first(where: { $0["result"] == "TREFFER" }) {
            return "Found: \(hit["key"] ?? "?") = \(hit["value"] ?? "?") suspends the adapter."
        }
        // **Der Bericht ist auf Deutsch, die Oberfläche nicht.** Der Grund wurde bisher
        // wörtlich durchgereicht — „nicht testbar: kein Netzteil angeschlossen" stand
        // dann mitten im englischen Text. Seit der Befund schon beim Öffnen der
        // Einstellungen erscheint statt nur direkt nach einer Suche, fällt das jedem auf.
        if rows.contains(where: { ($0["result"] ?? "").hasPrefix("nicht testbar") }) {
            return "Could not search: the Mac was not charging."
        }
        let tried = rows.filter { $0["value"] != nil }.count
        let stuck = rows.filter { $0["result"] == "wirkungslos" }.count
        return "No key worked. \(tried) tried, \(stuck) accepted the value without any effect."
    }

    /// Prüft das Gatter noch einmal — braucht kein Passwort, der Helfer läuft ja schon.
    /// Die Prüfung dauert bis zu zwanzig Sekunden — und wenn die Antwort nie kommt,
    /// weil die Verbindung abbricht, stünde dort für immer „Checking…". Deshalb hat sie
    /// eine Frist: was bis dahin nicht geantwortet hat, gilt als nicht geantwortet.
    func verifyGate() {
        guard !checking else { return }
        checking = true
        var settled = false
        func finish() {
            guard !settled else { return }
            settled = true
            checking = false
        }
        proxy { daemon in
            daemon.verifyGate { dictionary in
                Task { @MainActor in
                    finish()
                    self.apply(dictionary)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 40) { finish() }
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
                Task { @MainActor in
                    self.draggedLimit = nil
                    self.apply(dictionary)
                }
            }
        }
        // **Auch hier eine Frist.** `draggedLimit` ist nur die Zahl unter der Hand;
        // geht die Antwort verloren, bliebe sie für immer stehen und das Fenster zeigte
        // ein Limit an, das der Helfer nie bekommen hat.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.draggedLimit = nil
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
