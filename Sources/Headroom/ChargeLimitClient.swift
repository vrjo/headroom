import Foundation
import ChargeLimitShared

/// Permit exactly one delayed read after a lost connection. A denied XPC
/// request can itself trigger interruption, so firing does not restore the budget.
struct HelperRecovery {
    static let delay: TimeInterval = 2
    private(set) var ticket: UUID?

    mutating func reserve() -> UUID? {
        guard ticket == nil else { return nil }
        let id = UUID()
        ticket = id
        return id
    }

    mutating func reset() { ticket = nil }
}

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
    /// Letzter Fehler eines **Regelbefehls** (Schalter, Regler, Vollladung). Ein
    /// Timeout darf nicht bloß einen Spinner entfernen und so aussehen, als sei die
    /// Aktion erfolgreich gewesen.
    ///
    /// Gesetzt wird er nur, wenn wirklich ein Befehl unterwegs war. Vorher schrieb
    /// schon ein Neustart des Helfers hier „interrupted“ hinein, und die Statuszeile
    /// sagte danach dauerhaft „did not confirm the last change“, obwohl niemand etwas
    /// geändert hatte.
    @Published private(set) var commandError: String?
    /// Fehler der Gatter-Prüfung — getrennt, damit er nur in ihrer eigenen Zeile steht.
    @Published private(set) var checkError: String?
    /// Läuft gerade das Einrichten oder Entfernen? Der Passwortdialog kann beliebig
    /// lange offen stehen; solange sind die Knöpfe gesperrt.
    @Published private(set) var busy = false

    private var connection: NSXPCConnection?
    private var recovery = HelperRecovery()
    /// Kennungen verhindern, dass der Timeout eines alten Befehls einen bereits neu
    /// gestarteten Befehl beendet oder mit einer falschen Fehlermeldung überschreibt.
    private var activeProbeRequest: UUID?
    private var activeCheckRequest: UUID?
    private var activeLimitRequest: UUID?
    /// Schalter, Vollladung und Werkszustand — jeder ändernde Befehl gilt als
    /// unterwegs, bis er beantwortet ist.
    private var activeCommandRequest: UUID?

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
    ///
    /// **Nicht auf dem Haupt-Thread.** Der Passwortdialog blockiert, bis er
    /// beantwortet ist; vorher stand dafür das ganze Programm still — Menüleiste,
    /// Fenster, Messungen, mit einem Loch im Verlauf.
    func install() {
        guard !busy else { return }
        busy = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ChargeLimitInstaller.install() }
            }.value
            busy = false
            switch result {
            case .success:
                installation = .active
                commandError = nil
                // Erst weg, dann neu: das Binär hinter der alten Verbindung gibt es
                // nicht mehr, und ihre Antwort wäre die des Vorgängers.
                dropConnection()
                connectIfNeeded()
                refreshState()
            case .failure(ChargeLimitInstaller.InstallerError.cancelled):
                // **Abbrechen ist eine Antwort, kein Fehler.** Zurück dorthin, wo man
                // vorher stand: ohne Helfer, oder mit dem alten, der weiterläuft.
                installation = ChargeLimitInstaller.isInstalled ? .active : .notInstalled
            case .failure(let error):
                installation = .failed(error.localizedDescription)
            }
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
    ///
    /// **Abbrechen im Passwortdialog nimmt den Werkszustand zurück.** Der wurde schon
    /// vorher hergestellt — und schaltete dabei das Limit aus. Wer abbrach, behielt
    /// einen Helfer mit stumm ausgeschaltetem Limit und lud ab da auf 100 %.
    func removeHelper() {
        guard !busy else { return }
        let wasEnabled = state.enabled
        var done = false
        func finish() {
            guard !done else { return }
            done = true
            busy = true
            Task {
                let result = await Task.detached(priority: .userInitiated) {
                    Result { try ChargeLimitInstaller.remove() }
                }.value
                busy = false
                switch result {
                case .success:
                    installation = .notInstalled
                    commandError = nil
                    dropConnection()
                    refreshInstallation()
                case .failure(ChargeLimitInstaller.InstallerError.cancelled):
                    if wasEnabled { setEnabled(true) }
                case .failure(let error):
                    installation = .failed(error.localizedDescription)
                }
            }
        }

        restoreDefaults { finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finish() }
    }


    // MARK: Verbindung

    private func connectIfNeeded() {
        guard connection == nil else { return }
        let candidate = NSXPCConnection(
            machServiceName: ChargeLimit.machServiceName,
            options: .privileged
        )
        candidate.remoteObjectInterface = NSXPCInterface(with: ChargeLimitDaemonProtocol.self)
        candidate.invalidationHandler = { [weak self, weak candidate] in
            Task { @MainActor in
                guard let self, let candidate, self.connection === candidate else { return }
                self.connection = nil
                self.connected = false
                self.cancelPendingRequests(
                    error: self.commandError ?? "The helper connection closed before replying."
                )
            }
        }
        // **Der Helfer stirbt beim Aktualisieren — und die Verbindung überlebt das.**
        // XPC meldet den Tod des Gegenübers als *Unterbrechung*, nicht als Ungültigkeit:
        // das Objekt bleibt bestehen und verbindet sich beim nächsten Befehl neu. Ohne
        // diesen Griff blieb `connection` gesetzt, `connectIfNeeded` kehrte sofort um,
        // niemand las den Zustand neu — und das Programm hielt den frisch installierten
        // Helfer weiter für den alten. Genau die Schleife, in der man das Passwort
        // beliebig oft eingeben konnte, ohne dass sich etwas änderte.
        candidate.interruptionHandler = { [weak self, weak candidate] in
            Task { @MainActor in
                guard let self, let candidate, self.connection === candidate else { return }
                self.connected = false
                self.cancelPendingRequests(error: "The helper connection was interrupted.")
                guard let ticket = self.recovery.reserve() else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + HelperRecovery.delay) { [weak self, weak candidate] in
                    guard let self, let candidate, self.connection === candidate,
                          self.recovery.ticket == ticket, !self.connected,
                          ChargeLimitInstaller.isInstalled else { return }
                    self.refreshState()
                }
            }
        }
        recovery.reset()
        candidate.resume()
        self.connection = candidate
    }

    /// Wirft die Verbindung weg. Nach einem Austausch des Helfers spricht sie sonst
    /// weiter mit der Vorstellung vom alten.
    private func dropConnection() {
        let oldConnection = connection
        connection = nil
        connected = false
        cancelPendingRequests(error: nil)
        oldConnection?.invalidate()
    }

    @discardableResult
    private func proxy(
        _ body: @escaping (ChargeLimitDaemonProtocol, NSXPCConnection) -> Void
    ) -> NSXPCConnection? {
        connectIfNeeded()
        guard let connection else {
            cancelPendingRequests(error: "The helper connection is unavailable.")
            return nil
        }
        let remote = connection.remoteObjectProxyWithErrorHandler { [weak self] error in
            Task { @MainActor in
                guard let self, self.connection === connection else { return }
                self.connected = false
                self.cancelPendingRequests(error: error.localizedDescription)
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
        guard let daemon = remote as? ChargeLimitDaemonProtocol else {
            cancelPendingRequests(error: "The helper did not provide the expected interface.")
            return nil
        }
        body(daemon, connection)
        return connection
    }

    private func apply(
        _ dictionary: [String: NSNumber],
        from connection: NSXPCConnection,
        clearsCommandError: Bool = false
    ) {
        // Eine Antwort der vorigen Helfer-Verbindung kann nach einer Aktualisierung
        // eintreffen. Ihr Zustand darf die bereits aktive neue Verbindung nicht
        // rückwärts überschreiben.
        guard self.connection === connection else { return }
        recovery.reset()
        state = ChargeLimitState(dictionary: dictionary)
        connected = true
        everAnswered = true
        if clearsCommandError { commandError = nil }
        if installation != .active { installation = .active }
    }

    /// Bricht alles ab, was unterwegs war, und schreibt den Fehler **dorthin, wo er
    /// hingehört** — zur Prüfung, zur Suche oder zum Regelbefehl. Was nicht unterwegs
    /// war, bekommt keinen Fehler.
    private func cancelPendingRequests(error: String?) {
        let commandPending = activeLimitRequest != nil || activeCommandRequest != nil
        let checkPending = activeCheckRequest != nil
        let probePending = activeProbeRequest != nil
        activeProbeRequest = nil
        activeCheckRequest = nil
        activeLimitRequest = nil
        activeCommandRequest = nil
        probing = false
        checking = false
        draggedLimit = nil
        guard let error else { return }
        if commandPending { commandError = error }
        if checkPending { checkError = error }
        if probePending { probeResult = "The search was interrupted: \(error)" }
    }

    // MARK: Befehle

    /// Läuft die Prüfung gerade? Sie dauert bis zu etwa 25 Sekunden, und ein Knopf, der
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
        let request = UUID()
        activeProbeRequest = request
        probing = true
        probeResult = nil
        func finish(timedOut: Bool = false) {
            guard activeProbeRequest == request else { return }
            activeProbeRequest = nil
            probing = false
            // Nach einem Lauf heißt eine fehlende Datei etwas anderes als vor dem
            // ersten: dann hat der Helfer sie nicht geschrieben.
            if timedOut {
                probeResult = "The search timed out before the helper replied."
            } else {
                probeResult = Self.readProbeReport() ?? "No report was written."
            }
        }
        let requestConnection = proxy { daemon, connection in
            daemon.probeAdapterKeys { dictionary in
                Task { @MainActor in
                    guard self.connection === connection,
                          self.activeProbeRequest == request else { return }
                    self.apply(dictionary, from: connection)
                    finish()
                }
            }
        }
        guard let requestConnection else {
            activeProbeRequest = nil
            probing = false
            probeResult = "The search could not be started."
            return
        }
        // Rund zwanzig Kandidaten mal sechs Sekunden — plus Luft. Ohne Frist bliebe die
        // Zeile hängen, wenn die Antwort nie kommt.
        DispatchQueue.main.asyncAfter(deadline: .now() + 200) {
            guard self.connection === requestConnection else { return }
            finish(timedOut: true)
        }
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

        if let hit = rows.first(where: { $0["result"] == "TREFFER" }) {
            return "Found: \(hit["key"] ?? "?") = \(hit["value"] ?? "?") suspends the adapter."
        }
        // Ein abgebrochener Lauf ist kein Ergebnis. Er stand vorher als „No key worked.
        // 3 tried …“ da — als hätte die Suche stattgefunden.
        if rows.isEmpty || rows.contains(where: { $0["result"] == "abgebrochen" }) {
            return "The last search was interrupted before it finished."
        }
        // **Der Bericht ist auf Deutsch, die Oberfläche nicht.** Der Grund wurde bisher
        // wörtlich durchgereicht — „nicht testbar: kein Netzteil angeschlossen" stand
        // dann mitten im englischen Text. Seit der Befund schon beim Öffnen der
        // Einstellungen erscheint statt nur direkt nach einer Suche, fällt das jedem auf.
        if rows.contains(where: { $0["result"] == "nicht testbar: kein Netzteil angeschlossen" }) {
            return "Could not search: the Mac was not plugged in."
        }
        if rows.contains(where: { $0["result"] == "nicht testbar: kein Strommesswert" }) {
            return "Could not search: the battery current reading was unavailable."
        }
        if rows.contains(where: { $0["result"] == "nicht testbar: Akku entlädt bereits" }) {
            return "Could not search safely: the battery was already discharging before the test."
        }
        let tried = rows.filter {
            $0["value"] != nil && $0["result"] != "abgebrochen" && $0["result"] != "Messwert fehlt"
        }.count
        let stuck = rows.filter { $0["result"] == "wirkungslos" }.count
        return "No key worked. \(tried) tried, \(stuck) accepted the value without any effect."
    }

    /// Prüft das Gatter noch einmal — braucht kein Passwort, der Helfer läuft ja schon.
    /// Die Prüfung dauert bis zu etwa 25 Sekunden — und wenn die Antwort nie kommt,
    /// weil die Verbindung abbricht, stünde dort für immer „Checking…". Deshalb hat sie
    /// eine Frist: was bis dahin nicht geantwortet hat, gilt als nicht geantwortet.
    func verifyGate() {
        guard !checking else { return }
        let request = UUID()
        activeCheckRequest = request
        checking = true
        checkError = nil
        func finish(timedOut: Bool = false) {
            guard activeCheckRequest == request else { return }
            activeCheckRequest = nil
            checking = false
            if timedOut {
                checkError = "The charge-gate check timed out before the helper replied."
            }
        }
        let requestConnection = proxy { daemon, connection in
            daemon.verifyGate { dictionary in
                Task { @MainActor in
                    guard self.connection === connection,
                          self.activeCheckRequest == request else { return }
                    finish()
                    self.apply(dictionary, from: connection)
                }
            }
        }
        guard let requestConnection else {
            finish()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 40) {
            guard self.connection === requestConnection else { return }
            finish(timedOut: true)
        }
    }

    func refreshState() {
        proxy { daemon, connection in
            daemon.getState { dictionary in
                Task { @MainActor in self.apply(dictionary, from: connection) }
            }
        }
    }

    func setEnabled(_ enabled: Bool) {
        command { daemon, reply in daemon.setEnabled(enabled, reply: reply) }
    }

    /// Ein ändernder Befehl: gilt als unterwegs, bis er beantwortet ist, und meldet
    /// einen Verbindungsfehler damit dort, wo er hingehört.
    private func command(
        then completion: (() -> Void)? = nil,
        _ send: @escaping (ChargeLimitDaemonProtocol, @escaping ([String: NSNumber]) -> Void) -> Void
    ) {
        let request = UUID()
        activeCommandRequest = request
        commandError = nil
        proxy { daemon, connection in
            send(daemon) { dictionary in
                Task { @MainActor in
                    guard self.connection === connection else { return }
                    if self.activeCommandRequest == request { self.activeCommandRequest = nil }
                    self.apply(dictionary, from: connection, clearsCommandError: true)
                    completion?()
                }
            }
        }
    }

    func setLimit(_ limit: Int) {
        let request = UUID()
        activeLimitRequest = request
        commandError = nil
        let requestConnection = proxy { daemon, connection in
            daemon.setLimit(limit) { dictionary in
                Task { @MainActor in
                    guard self.connection === connection else { return }
                    guard self.activeLimitRequest == request else { return }
                    self.activeLimitRequest = nil
                    self.draggedLimit = nil
                    self.apply(dictionary, from: connection, clearsCommandError: true)
                }
            }
        }
        guard let requestConnection else {
            activeLimitRequest = nil
            draggedLimit = nil
            return
        }
        // **Auch hier eine Frist.** `draggedLimit` ist nur die Zahl unter der Hand;
        // geht die Antwort verloren, bliebe sie für immer stehen und das Fenster zeigte
        // ein Limit an, das der Helfer nie bekommen hat.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.connection === requestConnection,
                  self.activeLimitRequest == request else { return }
            self.activeLimitRequest = nil
            self.draggedLimit = nil
            self.commandError = "The new charge limit was not acknowledged."
        }
    }

    func setFullChargeOverride(_ active: Bool) {
        command { daemon, reply in daemon.setFullChargeOverride(active, reply: reply) }
    }

    func restoreDefaults(then completion: (() -> Void)? = nil) {
        command(then: completion) { daemon, reply in daemon.restoreDefaults(reply: reply) }
    }
}
