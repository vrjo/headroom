import Foundation
import ChargeLimitShared
import Security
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
    /// `nil`, solange das Gatter nie am Ladestrom bestätigt wurde. Gemerkt wird nur ein
    /// Ja — siehe `verifyGateSemantics`.
    private var gateVerified: Bool?
    /// Die Zahlen der letzten Prüfung, zum Nachlesen in der Konfiguration.
    private var lastCheck: GateCheck?
    private let power = PowerWatch()
    /// Ob die laufende Vollladung schon einmal ein Netzteil gesehen hat. Ohne diese
    /// Unterscheidung ist „noch nie angesteckt" nicht von „abgesteckt worden" zu trennen.
    private var fullChargeSawAdapter = false
    /// Ob die selbsttätige Gatter-Prüfung an diesem Kabel schon lief. Flüchtig und nur
    /// aus der Zustands-Warteschlange berührt; siehe `applyLimit`.
    private var autoCheckedThisPlug = false
    /// Ob gerade eine Messung läuft. **Die einzige Sperre gegen zwei Messungen
    /// gleichzeitig** — und damit auch die, die den Kreis „Prüfung → Ladestrom kommt
    /// zurück → Ereignis → Prüfung" bricht. Nur aus der Zustands-Warteschlange berührt.
    private var verifying = false

    override init() {
        super.init()
        loadConfiguration()
        state.version = ChargeLimit.protocolVersion
        state.supported = smc.available && smc.supportsChargeLimiting()

        // **Fail-safe 1 des Konzepts:** beim Start zuerst in den Werkszustand. Ein
        // Absturz oder Neustart darf nie eine gesperrte Ladung hinterlassen, und der
        // Entlade-Zustand ist flüchtig — er überlebt bewusst keinen Neustart.
        if state.supported {
            smc.restoreDefaults()
            state.proven = gateVerified == true
        }
        // **Hier wird nicht mehr geprüft.** Die frühere Fassung stieß die Messung beim
        // Start an, wenn der Beweis fehlte — und traf damit fast immer den falschen
        // Moment: ohne Ladestrom beweist sie nichts und hinterließ nur einen
        // „not charging"-Eintrag im Prüfprotokoll. Der Auslöser sitzt jetzt in der Regel
        // (`applyLimit`), die ohnehin bei jedem Ereignis läuft und den Ladestand kennt.
        // Steht der Mac beim Start tatsächlich am Ladestrom, greift er sofort — das
        // `applyLimit(reason: "Start")` weiter unten ist genau dieser Fall.

        power.onChange = { [weak self] in self?.applyLimit(reason: "Meldung") }
        power.onWillSleep = { [weak self] in self?.closeForSleep() }
        power.onDidWake = { [weak self] in self?.applyLimit(reason: "Aufwachen") }
        power.start()
        applyLimit(reason: "Start")

        log.notice("""
            Daemon gestartet, uid \(getuid(), privacy: .public), Limit \(self.state.limit, privacy: .public), \
            Gatter \(self.smc.gate?.rawValue ?? "fehlt", privacy: .public), \
            geprüft \(self.gateVerified.map(String.init) ?? "nie", privacy: .public)
            """)
    }

    /// **Die Prüfung des Gatters — am Ladestrom, nicht am Register.**
    ///
    /// Dass der SMC einen Wert annimmt und zurückgibt, beweist nur, dass er ihn
    /// entgegennimmt. Ob `CHTE` das Laden wirklich anhält, sagt allein der Strom aus
    /// dem Netzteil.
    ///
    /// ## Warten statt zählen (gelernt am 17. August 2026)
    ///
    /// Die erste Fassung schrieb, schlief drei Sekunden und las ab. Ergebnis:
    /// „unbrauchbar" — obwohl der Owner mit eigenen Augen gesehen hatte, dass die Ladung
    /// aufhört. Die Batterieanzeige der Registry ist träge; drei Sekunden sind schlicht
    /// zu kurz für sie. Jetzt wird **gewartet, bis sich etwas tut**, bis zu zwölf
    /// Sekunden je Richtung, und beim ersten Anzeichen weitergegangen. Eine feste Frist
    /// misst die Trägheit der Anzeige, nicht die Wirkung des Schlüssels.
    ///
    /// ## Was nicht behauptet wird
    ///
    /// Ohne Netzteil wird **nichts geschrieben**: ohne Ladestrom bedeutet dessen
    /// Ausbleiben nichts. Wird das Kabel mitten in der Messung gezogen, gilt sie als
    /// ungültig. Und **gemerkt wird nur ein Ja**: ein misslungener Versuch heißt „noch
    /// nicht bewiesen", nicht „kaputt" — sonst sperrt eine einzige unglückliche Messung
    /// die Funktion für immer.
    /// **Erwartet einen belegten Platz** (`claimVerification`) und gibt ihn am Ende
    /// wieder frei. Ohne diese Klammer liefen zwei Messungen hintereinander los: die
    /// Prüfung öffnet zum Schluss das Gatter wieder, das Wiederkommen des Ladestroms
    /// meldet sich als Ereignis, und die Regel sah einen ladenden Mac ohne Beweis —
    /// also genau die Lage, in der sie messen lässt. Ein Knopfdruck kostete so zwei
    /// volle Zyklen und vierzig Sekunden unterbrochenes Laden.
    @discardableResult
    private func verifyGateSemantics() -> Bool {
        defer { queue.sync { verifying = false } }
        guard state.supported else { return false }
        guard let before = battery.read(), before.externalConnected, before.charging,
              before.amperage > Self.chargingThreshold
        else {
            queue.sync { record(GateCheck(reason: "not charging")) }
            return false
        }

        // **Erst hier ist die Gelegenheit wirklich verbraucht.** Vorher gesetzt, ginge
        // sie auch dann verloren, wenn dieser Durchlauf gar nichts messen konnte — der
        // Akku war inzwischen voll, das Kabel wieder ab. Dann stünde „prüft sich beim
        // nächsten Ladevorgang" in den Einstellungen, während bis zum nächsten
        // Abstecken nichts mehr geschieht.
        queue.sync { autoCheckedThisPlug = true }

        let closed = smc.write(.chargeGate, 1)
        let during = waitForCurrent(stopped: true)
        let reopened = smc.write(.chargeGate, 0)
        let after = waitForCurrent(stopped: false)

        var check = GateCheck(
            before: before.amperage,
            during: during?.amperage,
            after: after?.amperage,
            wrote: closed && reopened
        )

        // Wurde das Kabel während der Prüfung gezogen, ist gar nichts bewiesen — dann
        // bleibt es ungeprüft, statt das Gatter fälschlich für kaputt zu erklären.
        guard let after, after.externalConnected else {
            smc.restoreDefaults()
            check.reason = "adapter left during the check"
            queue.sync { record(check) }
            applyLimit(reason: "Prüfung abgebrochen")
            return false
        }

        // Drei Ausgänge, nicht zwei. Der mittlere ist der, an dem die erste Fassung
        // gescheitert ist:
        //
        //  * **Bewiesen** — der Strom hörte auf Kommando auf und kam nach dem Öffnen
        //    zurück. Erst das Wiederkommen unterscheidet die Wirkung des Schlüssels von
        //    einem Zufall: hätte macOS in derselben Sekunde von sich aus aufgehört zu
        //    laden, sähe der Anfang genauso aus.
        //  * **Unentschieden** — der Strom hörte auf, kam aber nicht zurück. Genau das
        //    trat am 17. August bei 85 % ein: der Mac wollte ohnehin nicht mehr laden.
        //    Das Gatter steht nachweislich wieder offen (der Write wurde zurückgelesen),
        //    also kann es nicht die Ursache sein — und was keine Ursache ist, darf auch
        //    kein Urteil begründen. Wird später erneut geprüft.
        //  * **Widerlegt** — geschrieben, zurückgelesen, und der Strom floss weiter.
        //    Das ist die einzige Aussage, die den Schlüssel wirklich entlastet oder
        //    belastet.
        let stopped = (during?.amperage ?? Int.max) <= Self.chargingThreshold
        let resumed = after.amperage > Self.chargingThreshold
        let verified = closed && reopened && stopped && resumed
        check.verified = verified
        if !verified {
            check.reason = !closed || !reopened ? "write refused"
                : (!stopped ? "current did not stop" : "charging did not resume — inconclusive")
            smc.restoreDefaults()
        }
        let refuted = closed && reopened && !stopped

        queue.sync {
            // Gemerkt wird ein Ja — und ein echtes Nein. „Unentschieden" wird nicht
            // gemerkt: es ist ein Messergebnis von jetzt, kein Urteil über das Gerät.
            if verified { gateVerified = true } else if refuted { gateVerified = false }
            state.proven = verified
            state.faultCode = refuted ? 2 : 0
            record(check)
        }
        // **Die Prüfung hinterlässt das Gatter offen — das darf sie nicht.** Sie endet
        // mit `CHTE = 0`, weil sie prüfen muss, ob die Ladung wiederkommt. Steht der
        // Akku dabei über dem Limit, wäre danach das Laden freigegeben, obwohl die Regel
        // es verbietet. Deshalb entscheidet die Regel unmittelbar danach neu.
        applyLimit(reason: "nach der Prüfung")
        return verified
    }

    /// Belegt den Platz für eine Messung — oder meldet, dass schon eine läuft.
    ///
    /// Prüfen und Setzen müssen **ein** Schritt sein, sonst belegen zwei Auslöser
    /// denselben Platz. Deshalb liegt beides hier zusammen und nur auf der
    /// Zustands-Warteschlange. Freigegeben wird in `verifyGateSemantics`.
    private func claimVerification() -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !verifying else { return false }
        verifying = true
        return true
    }

    /// Unter dieser Stromstärke gilt „lädt nicht" — ein Akku zieht auch im Erhalt ein
    /// paar Milliampere, und ein Schwellwert von null wäre eine Fangfrage.
    private static let chargingThreshold = 200

    /// Wartet, bis der Ladestrom verschwunden beziehungsweise wiedergekommen ist.
    private func waitForCurrent(stopped: Bool) -> BatteryProbe.Reading? {
        var last: BatteryProbe.Reading?
        for _ in 0..<24 {
            usleep(500_000)
            guard let reading = battery.read() else { continue }
            last = reading
            guard reading.externalConnected else { return reading }
            let low = reading.amperage <= Self.chargingThreshold || !reading.charging
            if low == stopped { return reading }
        }
        return last
    }

    /// Was die Prüfung gemessen hat — in der Konfiguration, nicht im Protokoll.
    ///
    /// Der Daemon ist ad hoc signiert, und seine `os.Logger`-Zeilen erscheinen auf
    /// diesem System nirgends. Ein Befund, den man nicht nachlesen kann, ist kein
    /// Befund; deshalb stehen die Zahlen in der Datei, die ohnehin geschrieben wird.
    struct GateCheck: Codable {
        var before: Int?
        var during: Int?
        var after: Int?
        var wrote = false
        var verified = false
        var reason: String?

        init(before: Int? = nil, during: Int? = nil, after: Int? = nil,
             wrote: Bool = false, reason: String? = nil) {
            self.before = before; self.during = during; self.after = after
            self.wrote = wrote; self.reason = reason
        }
    }

    /// **Nur aus der Zustands-Warteschlange aufzurufen.** Die Konfiguration trägt den
    /// vollständigen Zustand; wird sie von zwei Warteschlangen aus geschrieben, kann die
    /// langsamere Prüfung eine Einstellung überschreiben, die inzwischen jemand gesetzt
    /// hat. Die Datei wäre trotzdem heil — und trotzdem falsch.
    private func record(_ check: GateCheck) {
        dispatchPrecondition(condition: .onQueue(queue))
        lastCheck = check
        saveConfiguration()
    }

    // MARK: Die Regel

    /// **Die eine Stelle, die entscheidet, ob geladen werden darf.**
    ///
    /// Jeder Auslöser — Regler bewegt, Netzteil an- oder abgesteckt, Ladestand einen
    /// Punkt weiter, Aufwachen, Rückfall-Timer — endet hier. Eine Entscheidung an einem
    /// Ort statt fünf verstreuter Sonderfälle, die irgendwann auseinanderlaufen.
    ///
    /// ## Die Regel in Worten
    ///
    /// Ist das Limit aus, bleibt das Gatter offen — dann verhält sich der Mac wie ohne
    /// dieses Programm. Ist die einmalige Vollladung angefordert, ebenso, bis 100 %
    /// erreicht sind oder das Kabel gezogen wird; danach hebt sie sich selbst auf.
    /// Sonst gilt: **ab dem Limit zu, darunter auf** — mit zwei Punkten Abstand nach
    /// unten, damit ein Akku, der zwischen 79 und 80 pendelt, nicht das Gatter im
    /// Sekundentakt klappern lässt.
    ///
    /// ## Was oberhalb des Limits **nicht** passiert
    ///
    /// Das Konzept sah vor, oberhalb des Limits aktiv zu entladen. Dafür müsste der
    /// Netzteil-Eingang abschaltbar sein — auf diesem M4 ist er es nicht, jeder Write
    /// auf `CHIE` wird abgewiesen (gemessen). Oberhalb des Limits wird deshalb nur nicht
    /// geladen; der Ladestand sinkt durch Benutzung. Ehrlicher als ein Schalter, der
    /// nichts bewirkt.
    private func applyLimit(reason: String) {
        queue.sync {
            guard state.supported, let reading = battery.read() else { return }

            // **Die einmalige Vollladung ist eine Absicht, kein Zustand.** Wer sie auf
            // Akku einschaltet, meint „beim nächsten Anstecken bitte ganz voll" — die
            // erste Fassung löschte sie in derselben Sekunde wieder, weil kein Netzteil
            // dranhing. Sie endet deshalb erst, wenn sie erfüllt ist (100 %) oder wenn
            // ein Ladevorgang, den sie begleitet hat, abgebrochen wird.
            if state.fullChargeOverride {
                if reading.externalConnected { fullChargeSawAdapter = true }
                if reading.percent >= 100 {
                    state.fullChargeOverride = false
                    state.fullChargeInterrupted = false
                    fullChargeSawAdapter = false
                    saveConfiguration()
                } else if fullChargeSawAdapter, !reading.externalConnected {
                    // Abgebrochen. Das Fenster soll es sagen können, also wandert es in
                    // den Zustand statt in eine Variable, die niemand liest.
                    state.fullChargeOverride = false
                    state.fullChargeInterrupted = true
                    fullChargeSawAdapter = false
                    saveConfiguration()
                }
            }

            // **Der Beweis holt sich seinen Zeitpunkt selbst.**
            //
            // Die Prüfung kann nur bei fließendem Ladestrom etwas zeigen — und genau
            // diesen Moment traf der frühere Startversuch selten. Also wartet sie
            // darauf: Die Regel läuft bei jedem Ereignis, kennt den Ladestand, und wenn
            // hier gerade geladen wird, ist die Gelegenheit da. Für den Benutzer heißt
            // das, dass „noch nicht bewiesen" ein Übergang ist, der sich von selbst
            // auflöst, statt eines Knopfes, den er drücken müsste.
            //
            // **Einmal je Anstecken** — die Schranke gegen eine Messung im Minutentakt,
            // wenn der Schlüssel wirklich nichts taugt. Und nicht während einer
            // gewollten Vollladung: eine Ausnahme, die der Benutzer angefordert hat,
            // wird nicht von einer Messpause unterbrochen.
            if !reading.externalConnected { autoCheckedThisPlug = false }
            if state.enabled, !state.proven, !state.fullChargeOverride,
               !autoCheckedThisPlug, reading.externalConnected, reading.charging,
               reading.amperage > Self.chargingThreshold, claimVerification() {
                verification.async { [weak self] in self?.verifyGateSemantics() }
            }

            let wanted: Bool
            if !state.enabled || state.fullChargeOverride {
                wanted = false
            } else if reading.percent >= state.limit {
                wanted = true
            } else if reading.percent <= state.limit - Self.limitHysteresis {
                wanted = false
            } else {
                // Im Zwischenband bleibt es, wie es ist.
                wanted = state.paused
            }

            guard wanted != state.paused || wanted != (smc.read(.chargeGate) == 1) else { return }
            if smc.write(.chargeGate, wanted ? 1 : 0) {
                state.paused = wanted
                state.faultCode = 0
            } else {
                state.faultCode = 1
                smc.restoreDefaults()
                state.paused = false
            }
            log.notice("""
                Regel (\(reason, privacy: .public)): \(reading.percent, privacy: .public) %                 von \(self.state.limit, privacy: .public) → Gatter \(wanted ? "zu" : "offen", privacy: .public)
                """)
        }
    }

    /// Zwei Punkte Abstand nach unten. Ohne sie klappert das Gatter an der Schwelle.
    private static let limitHysteresis = 2

    /// **Vor dem Einschlafen zumachen.** Im Schlaf sieht niemand nach, und ein offenes
    /// Gatter lädt stundenlang weiter — die Anforderung, die nicht verletzt werden darf,
    /// ist „im Schlaf nicht über die Schwelle". Also wird geschlossen, solange der Daemon
    /// noch handeln kann; beim Aufwachen entscheidet die Regel neu.
    ///
    /// Der Preis ist ehrlich: im Schlaf wird auch **unterhalb** des Limits nicht geladen.
    /// Die Alternative wäre, den Schlaf zu verhindern, solange geladen wird — das kann
    /// ein zugeklappter Mac nicht, und ein Limit, das beim Zuklappen versagt, wäre keins.
    private func closeForSleep() {
        queue.sync {
            guard state.supported, state.enabled, !state.fullChargeOverride else { return }
            if smc.write(.chargeGate, 1) { state.paused = true }
            log.notice("Schlaf: Gatter geschlossen")
        }
    }

    // MARK: Zustand

    private func loadConfiguration() {
        guard let data = try? Data(contentsOf: configurationURL),
              let stored = try? JSONDecoder().decode(StoredConfiguration.self, from: data)
        else { return }
        state.enabled = stored.enabled
        state.limit = ChargeLimit.clamp(stored.limit)
        gateVerified = stored.gateVerified
        lastCheck = stored.lastCheck
        // `fullChargeOverride` wird bewusst **nicht** geladen: ein Neustart soll immer
        // auf das Limit zurückfallen, nie auf eine vergessene Ausnahme.
    }

    private func saveConfiguration() {
        let stored = StoredConfiguration(
            enabled: state.enabled, limit: state.limit,
            gateVerified: gateVerified, lastCheck: lastCheck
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
        var lastCheck: GateCheck?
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
        }
        // Außerhalb der Sperre: `applyLimit` nimmt sie selbst.
        applyLimit(reason: "Ein/Aus")
        queue.sync { reply(state.dictionary) }
    }

    func setLimit(_ limit: Int, reply: @escaping ([String: NSNumber]) -> Void) {
        queue.sync {
            // Klemmen statt ablehnen — siehe Protokoll-Kommentar.
            state.limit = ChargeLimit.clamp(limit)
            saveConfiguration()
            log.notice("limit = \(self.state.limit, privacy: .public)")
        }
        // **Sofort wirksam.** Wer den Regler bewegt, will das Ergebnis sehen, nicht die
        // nächste Meldung abwarten.
        applyLimit(reason: "Regler")
        queue.sync { reply(state.dictionary) }
    }

    func setFullChargeOverride(_ active: Bool, reply: @escaping ([String: NSNumber]) -> Void) {
        queue.sync {
            state.fullChargeOverride = active
            if active { state.fullChargeInterrupted = false; fullChargeSawAdapter = false }
            log.notice("fullChargeOverride = \(active, privacy: .public)")
        }
        applyLimit(reason: "Einmalig voll")
        queue.sync { reply(state.dictionary) }
    }

    func verifyGate(reply: @escaping ([String: NSNumber]) -> Void) {
        // **Auch von Hand nur eine Messung auf einmal.** Läuft schon eine — etwa die
        // selbsttätige —, wird nicht eingereiht, sondern sofort der Zustand
        // zurückgegeben: eine zweite Messung hinter der ersten hätte das Gatter ein
        // weiteres Mal zugemacht, ohne etwas zu erfahren, was die erste nicht schon
        // misst.
        guard queue.sync(execute: claimVerification) else {
            queue.sync { reply(state.dictionary) }
            return
        }
        // Läuft auf der Prüf-Warteschlange: die Messung dauert Sekunden, und die
        // Zustands-Warteschlange bedient währenddessen weiter alle anderen Befehle.
        verification.async { [weak self] in
            guard let self else { return }
            self.verifyGateSemantics()
            self.queue.sync { reply(self.state.dictionary) }
        }
    }

    /// Sucht die Schlüssel, die den Netzteil-Eingang aussetzen **oder das Laden anhalten**.
    ///
    /// Verfahren je Kandidat: aktuellen Wert merken, Kandidatwert schreiben,
    /// zurücklesen. Blieb er nicht stehen, sofort weiter — dann ist nichts passiert.
    /// Blieb er stehen, wird bis zu zwölf Sekunden auf eine Wirkung gewartet, dann
    /// **bedingungslos** zurückgeschrieben und bis zu zwölf Sekunden auf die Rückkehr
    /// des Ladestroms gewartet, bevor der nächste Kandidat drankommt. Sonst schriebe
    /// man die träge Anzeige des einen Kandidaten dem nächsten zu.
    ///
    /// Zwei Arten von Treffer:
    /// - **TREFFER** — der Strom wird negativ oder das Netzteil verschwindet: der Mac
    ///   läuft am Kabel aus dem Akku (Netzteil-Eingang).
    /// - **LADESTOPP** — das Netzteil bleibt, der Ladestrom fällt auf null und kommt
    ///   nach dem Zurückschreiben wieder (Ladegatter). Gebraucht auf Geräten, die weder
    ///   `CHTE` noch `CH0B`/`CH0C` führen — gemeldet am 30. Oktober 2026 an einem M1
    ///   unter macOS 27.
    ///
    /// Die Suche läuft **alle Kandidaten durch** und hört nicht beim ersten Treffer auf:
    /// `CHIE` steht vorn und setzt womöglich das Netzteil aus, und dahinter läge das
    /// Gatter, nach dem eigentlich gesucht wird.
    ///
    /// Am Ende wird jeder angefasste Schlüssel noch einmal auf seinen Ausgangswert
    /// gesetzt, auch die, bei denen nichts stehen blieb. Das Ergebnis liegt als Datei
    /// neben der Konfiguration, weil das Protokoll dieses Daemons auf diesem System
    /// nirgends erscheint.
    func probeAdapterKeys(reply: @escaping ([String: NSNumber]) -> Void) {
        verification.async { [weak self] in
            guard let self else { return }
            var findings: [[String: String]] = []
            var originals: [ProbeKey: UInt32] = [:]
            for key in ProbeKey.allCases {
                if let value = self.smc.probeRead(key) { originals[key] = value }
            }
            // Die Regel darf währenddessen nicht dazwischenschreiben.
            self.queue.sync { self.verifying = true }
            defer {
                for (key, value) in originals { _ = self.smc.probeWrite(key, value) }
                let payload = try? JSONSerialization.data(
                    withJSONObject: findings, options: [.prettyPrinted, .sortedKeys]
                )
                let url = configurationURL.deletingLastPathComponent()
                    .appendingPathComponent("adapter-probe.json")
                try? payload?.write(to: url, options: .atomic)
                // Lesbar auch ohne Root — sonst kann niemand nachsehen, was gemessen wurde.
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o644], ofItemAtPath: url.path
                )
                self.queue.sync { self.verifying = false }
                self.applyLimit(reason: "Suche beendet")
                self.queue.sync { reply(self.state.dictionary) }
            }

            // **Ohne Ladestrom ist die Suche sinnlos.** Beide Trefferbedingungen messen
            // eine Änderung am Strom; wer nicht lädt, hat keinen, der sich ändern könnte.
            guard let before = self.battery.read(), before.externalConnected,
                  before.amperage > Self.chargingThreshold
            else {
                findings.append(["key": "—", "result": "nicht testbar: lädt nicht am Netzteil"])
                return
            }
            // Ein gesetztes Gatter würde jede Messung verfälschen.
            self.smc.restoreDefaults()
            findings.append([
                "key": "—", "note": "vorher",
                "percent": String(before.percent), "amperage": String(before.amperage),
                "external": String(before.externalConnected)
            ])

            for key in ProbeKey.allCases {
                guard let original = originals[key] else {
                    findings.append(["key": key.rawValue, "result": "nicht vorhanden"])
                    continue
                }
                for value in key.values(current: original) {
                    let attempt = self.smc.probeWrite(key, value)
                    guard attempt.accepted, attempt.readBack == value else {
                        findings.append([
                            "key": key.rawValue, "value": String(value),
                            "result": attempt.accepted ? "nicht stehengeblieben" : "abgelehnt",
                            "readBack": attempt.readBack.map(String.init) ?? "?"
                        ])
                        _ = self.smc.probeWrite(key, original)
                        continue
                    }
                    let during = self.waitForCurrent(stopped: true)
                    _ = self.smc.probeWrite(key, original)
                    let after = self.waitForCurrent(stopped: false)

                    let amperage = during?.amperage ?? 0
                    let external = during?.externalConnected ?? false
                    let adapterOff = amperage < 0 || !external
                    let stopped = external && amperage <= Self.chargingThreshold
                    let resumed = (after?.externalConnected ?? false)
                        && (after?.amperage ?? 0) > Self.chargingThreshold
                    let result = adapterOff ? "TREFFER"
                        : stopped && resumed ? "LADESTOPP"
                        : stopped ? "Stopp ohne Rückkehr"
                        : "wirkungslos"
                    findings.append([
                        "key": key.rawValue, "value": String(value), "result": result,
                        "percent": String(during?.percent ?? -1),
                        "amperage": String(amperage),
                        "after": String(after?.amperage ?? 0),
                        "external": String(external)
                    ])
                    // Kam der Strom nicht zurück, ist jede weitere Messung wertlos.
                    if !resumed {
                        findings.append(["key": "—", "result": "abgebrochen: Ladestrom kam nicht zurück"])
                        return
                    }
                }
            }
        }
    }

    func restoreDefaults(reply: @escaping ([String: NSNumber]) -> Void) {
        queue.sync {
            state.enabled = false
            state.fullChargeOverride = false
            state.paused = false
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

    /// **Wer darf mit einem Root-Daemon sprechen?**
    ///
    /// Vorher: jeder. Der Listener nahm jede Verbindung an und exportierte sofort das
    /// Dienstobjekt — jeder lokale Prozess konnte damit das Ladeverhalten verstellen.
    /// Der enge Zuschnitt des Protokolls begrenzt zwar den Schaden, aber „begrenzt" ist
    /// keine Zugangskontrolle.
    ///
    /// Jetzt muss der Gegenüber als **Headroom** ausweisbar sein: sein Code wird über
    /// die Prozesskennung nachgeschlagen und gegen die Anforderung
    /// `identifier "com.headroom.app" or identifier "com.headroom.mini"` geprüft, bevor
    /// irgendetwas exportiert wird.
    ///
    /// **Was das leistet und was nicht** — beides gehört hierher, weil eine überschätzte
    /// Prüfung schlimmer ist als eine ehrliche: Mit einer Entwickler-ID würde die
    /// Anforderung zusätzlich das Team binden und wäre eine echte Mauer. Mit einer
    /// Ad-hoc-Signatur bleibt sie eine Hürde — wer selbst signiert, kann sich denselben
    /// Bezeichner geben. Und die Kennung eines Prozesses ist nicht fälschungssicher,
    /// solange sie nach dem Verbindungsaufbau nachgeschlagen wird; das Audit-Token wäre
    /// dafür der richtige Weg, ist an `NSXPCConnection` aber nicht öffentlich.
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard Self.isHeadroom(pid: connection.processIdentifier) else {
            log.error("Verbindung abgewiesen, pid \(connection.processIdentifier, privacy: .public)")
            return false
        }
        connection.exportedInterface = NSXPCInterface(with: ChargeLimitDaemonProtocol.self)
        connection.exportedObject = service
        connection.resume()
        log.notice("Verbindung angenommen, pid \(connection.processIdentifier, privacy: .public)")
        return true
    }

    private static func isHeadroom(pid: pid_t) -> Bool {
        let attributes = [kSecGuestAttributePid: NSNumber(value: pid)] as CFDictionary
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess,
              let code
        else { return false }

        // Headroom oder Headroom Mini — beide sprechen dieselben Befehle. Ein Helfer
        // älter als Fassung 7 kennt nur den ersten Namen und weist Mini ab; Mini bietet
        // dann die Aktualisierung an.
        let anyOf = ChargeLimit.clientIdentifiers
            .map { "identifier \"\($0)\"" }
            .joined(separator: " or ")
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(anyOf as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }

        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}

/// **Fail-safe 2:** endet der Daemon — regulär oder durch Signal —, wird der
/// Werkszustand hergestellt. Ein Helfer, der mit gesperrtem Laden verschwindet, ließe
/// einen Mac zurück, der nicht mehr lädt und niemanden mehr hat, der es zurücknimmt.
///
/// **Im Signal-Handler selbst passiert nichts davon.** Ein POSIX-Handler darf nur eine
/// Handvoll Funktionen aufrufen; IOKit, Swift-Objekte und Dispatch gehören nicht dazu.
/// Die erste Fassung legte dort einen `SMCWriter` an und schrieb in den SMC — das kann
/// blockieren, abstürzen oder gar nichts tun, und zwar genau dann, wenn es darauf
/// ankommt. `DispatchSourceSignal` nimmt das Signal stattdessen auf einer Warteschlange
/// entgegen: normaler Code, normale Regeln.
///
/// Was bleibt, wird benannt statt versprochen: gegen `SIGKILL` und einen harten
/// Absturz hilft nichts davon. Dagegen hilft nur, dass der Daemon bei **jedem Start**
/// zuerst den Werkszustand herstellt — der Mac lädt dann spätestens beim nächsten
/// Hochfahren wieder.
let safety = SMCWriter()
atexit { _ = safety.restoreDefaults() }

let signalQueue = DispatchQueue(label: "com.headroom.chargedaemon.signals")
var signalSources: [DispatchSourceSignal] = []
for number in [SIGTERM, SIGINT, SIGHUP] {
    // Die Vorgabe abschalten, sonst beendet sie den Prozess, bevor die Quelle zum Zug
    // kommt.
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: signalQueue)
    source.setEventHandler {
        _ = safety.restoreDefaults()
        exit(0)
    }
    source.resume()
    signalSources.append(source)
}

let delegate = ServiceDelegate()
let listener = NSXPCListener(machServiceName: ChargeLimit.machServiceName)
listener.delegate = delegate
listener.resume()

// Kein Timer, keine Schleife: der Daemon wartet auf Ereignisse und verbraucht dabei
// nichts.
dispatchMain()
