import Foundation
import ChargeLimitShared

/// Die Verbindung zum Ladelimit-Helfer — derselbe Daemon, den auch Headroom einrichtet.
///
/// Die schlanke Fassung von `ChargeLimitClient`: kein `ObservableObject`, keine
/// Veröffentlichung, ein einziger Rückruf. Die Lehren von dort gelten hier unverändert
/// und stehen dort ausführlich — jeder Befehl hat eine Frist, eine Unterbrechung heißt
/// „neu lesen", ein gescheiterter Befehl ist keine kaputte Installation.
///
/// **Gefragt wird nur, wenn das Menü aufgeht.** In der Menüleiste steht nichts vom
/// Helfer, also gibt es im Ruhezustand auch nichts von ihm zu wissen.
@MainActor
final class ChargeHelper {
    /// Ab dieser Fassung nimmt der Helfer Headroom Mini an. Ein älterer weist die
    /// Verbindung ab, bevor er überhaupt antwortet — siehe `ServiceDelegate`.
    static let miniVersion = 7

    private(set) var state = ChargeLimitState()
    /// Hat der Helfer in dieser Sitzung schon einmal geantwortet?
    private(set) var answered = false
    /// Der letzte Fehler beim Sprechen oder Einrichten. `nil`, solange nichts schiefging.
    private(set) var problem: String?
    /// Die Gatterprüfung dauert bis zu zwanzig Sekunden.
    private(set) var checking = false

    var onChange: (() -> Void)?

    private var connection: NSXPCConnection?

    var isInstalled: Bool { ChargeLimitInstaller.isInstalled }

    // MARK: Einrichten

    func install() {
        do {
            try ChargeLimitInstaller.install()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
        // Das Binär hinter der alten Verbindung gibt es nicht mehr.
        drop()
        refresh()
    }

    /// Erst Werkszustand, dann weg — und nach zwei Sekunden weg, auch ohne Antwort.
    /// Warum, steht in `ChargeLimitClient.removeHelper`.
    func remove() {
        var done = false
        let finish = { [weak self] in
            guard let self, !done else { return }
            done = true
            do {
                try ChargeLimitInstaller.remove()
                self.problem = nil
            } catch {
                self.problem = error.localizedDescription
            }
            self.drop()
            self.onChange?()
        }
        send({ $0.restoreDefaults(reply: $1) }) { finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finish() }
    }

    // MARK: Befehle

    func refresh() {
        guard isInstalled else {
            drop()
            onChange?()
            return
        }
        send { $0.getState(reply: $1) }
    }

    func setEnabled(_ enabled: Bool) { send { $0.setEnabled(enabled, reply: $1) } }
    func setLimit(_ limit: Int) { send { $0.setLimit(ChargeLimit.clamp(limit), reply: $1) } }
    func setFullChargeOverride(_ active: Bool) { send { $0.setFullChargeOverride(active, reply: $1) } }

    func verifyGate() {
        guard !checking else { return }
        checking = true
        var settled = false
        let finish = { [weak self] in
            guard let self, !settled else { return }
            settled = true
            self.checking = false
            self.onChange?()
        }
        send({ $0.verifyGate(reply: $1) }) { finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 40) { finish() }
        onChange?()
    }

    // MARK: Suche nach dem Ladegatter

    /// Läuft die Suche gerade? Sie probiert rund zwanzig Schlüssel je bis zu
    /// fünfundzwanzig Sekunden lang.
    private(set) var searching = false

    /// Für Macs, die weder `CHTE` noch `CH0B`/`CH0C` führen: der Helfer probiert die
    /// Kandidaten am Ladestrom durch und schreibt das Ergebnis in eine Datei.
    func searchGate() {
        guard !searching else { return }
        searching = true
        var settled = false
        let finish = { [weak self] in
            guard let self, !settled else { return }
            settled = true
            self.searching = false
            self.onChange?()
        }
        send({ $0.probeAdapterKeys(reply: $1) }) { finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 900) { finish() }
        onChange?()
    }

    /// Was die letzte Suche fand, in einem Satz — `nil`, wenn nie gesucht wurde.
    static func searchSummary() -> String? {
        let url = URL(fileURLWithPath: ChargeLimitInstaller.directory)
            .appendingPathComponent("adapter-probe.json")
        guard let data = try? Data(contentsOf: url),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: String]]
        else { return nil }
        if let hit = rows.first(where: { $0["result"] == "LADESTOPP" }) {
            return "Found: \(hit["key"] ?? "?") = \(hit["value"] ?? "?") stops charging."
        }
        if rows.contains(where: { ($0["result"] ?? "").hasPrefix("nicht testbar") }) {
            return "Could not search: the Mac was not charging."
        }
        if rows.contains(where: { ($0["result"] ?? "").hasPrefix("abgebrochen") }) {
            return "Search stopped: charging did not come back after a test."
        }
        let tried = rows.filter { $0["value"] != nil }.count
        return "No key stopped charging (\(tried) tried)."
    }

    // MARK: Verbindung

    /// Schickt einen Befehl; jede Antwort ist der vollständige Zustand.
    private func send(
        _ command: @escaping (ChargeLimitDaemonProtocol, @escaping ([String: NSNumber]) -> Void) -> Void,
        then completion: (() -> Void)? = nil
    ) {
        let connection = connectIfNeeded()
        let remote = connection.remoteObjectProxyWithErrorHandler { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Hat er nie geantwortet, ist der wahrscheinlichste Grund ein Helfer
                // älter als Fassung 7: der kennt Mini nicht und lässt es nicht herein.
                self.problem = self.answered
                    ? error.localizedDescription
                    : "The helper does not answer — it may be older than Headroom Mini."
                self.onChange?()
            }
        }
        guard let daemon = remote as? ChargeLimitDaemonProtocol else { return }
        command(daemon) { [weak self] dictionary in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.state = ChargeLimitState(dictionary: dictionary)
                self.answered = true
                self.problem = nil
                completion?()
                self.onChange?()
            }
        }
    }

    private func connectIfNeeded() -> NSXPCConnection {
        if let connection { return connection }
        let connection = NSXPCConnection(machServiceName: ChargeLimit.machServiceName, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: ChargeLimitDaemonProtocol.self)
        connection.invalidationHandler = { [weak self] in
            Task { @MainActor [weak self] in self?.connection = nil }
        }
        // Der Helfer stirbt beim Aktualisieren, die Verbindung überlebt das. Beim
        // nächsten Öffnen des Menüs wird ohnehin neu gelesen.
        connection.resume()
        self.connection = connection
        return connection
    }

    private func drop() {
        connection?.invalidate()
        connection = nil
        answered = false
        state = ChargeLimitState()
    }
}
