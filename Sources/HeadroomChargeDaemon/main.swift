import Foundation
import ChargeLimitShared
import Security
import os

/// Der Ladelimit-Daemon. Läuft als Root, damit er in den SMC schreiben darf — das
/// ist der einzige Grund für seine Existenz, und er tut sonst nichts.
///
/// Registrierung, XPC, Zustandsspeicher, SMC-Allowlist und die ereignisgesteuerte
/// Regel-Engine liegen hier zusammen. Ein 30-Sekunden-Timer dient ausschließlich als
/// Rückfall, falls macOS eine Stromquellenmeldung auslässt; Netzwerkzugriffe gibt es
/// nicht.
let log = Logger(subsystem: "com.headroom.chargedaemon", category: "daemon")

/// Die Konfiguration liegt bei Root, nicht beim Benutzer: der Daemon muss sie beim
/// Systemstart lesen können, lange bevor jemand angemeldet ist.
let configurationURL = URL(fileURLWithPath: "/Library/Application Support/Headroom/charge-limit.json")

/// XPC liefert normale Objective-C-Blöcke ohne Sendable-Markierung. Diese kleine Hülle
/// trägt sie unverändert über unsere serielle Prüf-Warteschlange.
private final class StateReply: @unchecked Sendable {
    let call: ([String: NSNumber]) -> Void
    init(_ call: @escaping ([String: NSNumber]) -> Void) { self.call = call }
}

/// XPC und IOKit rufen den Dienst von mehreren Warteschlangen auf. Sämtlicher
/// veränderlicher Zustand liegt hinter `queue`; der SMCWriter serialisiert seinen
/// eigenen Kanal zusätzlich.
final class ChargeLimitService: NSObject, ChargeLimitDaemonProtocol, @unchecked Sendable {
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
    /// Einstellungswechsel und Schlaf brechen eine Messung kooperativ ab. Nur aus der
    /// Zustands-Warteschlange berührt.
    private var verificationCancelled = false
    private var sleeping = false
    private var probingAdapter = false
    private var probeCancelled = false
    private var shuttingDown = false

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
        power.onDidWake = { [weak self] in self?.didWake() }
        power.start()
        applyLimit(reason: "Start")

        log.notice("""
            Daemon gestartet, uid \(getuid(), privacy: .public), Limit \(self.state.limit, privacy: .public), \
            Gatter \(self.state.supported ? "vorhanden" : "fehlt", privacy: .public), \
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
        // Egal an welcher Stelle die Messung endet: die aktuellste Benutzerabsicht
        // gewinnt anschließend. So kann weder ein neuer Grenzwert noch Ausschalten
        // noch Schlaf vom letzten Prüfschritt überschrieben werden.
        defer {
            queue.sync {
                verifying = false
                verificationCancelled = false
            }
            applyLimit(reason: "nach der Prüfung")
        }
        guard !verificationIsCancelled() else { return false }
        guard let before = battery.read(), before.externalConnected, before.charging,
              let beforeCurrent = before.amperage,
              beforeCurrent > Self.chargingThreshold
        else {
            queue.sync { record(GateCheck(reason: "not charging")) }
            return false
        }

        // **Erst hier ist die Gelegenheit wirklich verbraucht.** Vorher gesetzt, ginge
        // sie auch dann verloren, wenn dieser Durchlauf gar nichts messen konnte — der
        // Akku war inzwischen voll, das Kabel wieder ab. Dann stünde „prüft sich beim
        // nächsten Ladevorgang" in den Einstellungen, während bis zum nächsten
        // Abstecken nichts mehr geschieht.
        let closed = queue.sync { () -> Bool in
            guard !verificationCancelled, !sleeping else { return false }
            autoCheckedThisPlug = true
            return writeGateForVerification(paused: true)
        }
        guard closed else {
            if !verificationIsCancelled() {
                queue.sync { record(GateCheck(before: beforeCurrent, reason: "write refused")) }
            }
            return false
        }

        let during = waitForCurrent(stopped: true)
        guard !verificationIsCancelled() else { return false }
        let reopened = queue.sync { writeGateForVerification(paused: false) }
        let after = reopened ? waitForCurrent(stopped: false) : nil

        var check = GateCheck(
            before: beforeCurrent,
            during: during?.amperage,
            after: after?.amperage,
            wrote: closed && reopened
        )

        guard reopened else {
            check.reason = "write refused"
            queue.sync { record(check) }
            return false
        }

        // Wurde das Kabel während der Prüfung gezogen, ist gar nichts bewiesen — dann
        // bleibt es ungeprüft, statt das Gatter fälschlich für kaputt zu erklären.
        guard let after else {
            check.reason = "no battery reading after reopening"
            queue.sync { record(check) }
            return false
        }
        guard after.externalConnected else {
            check.reason = "adapter left during the check"
            queue.sync { record(check) }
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
        let stopped = during.map {
            !$0.charging || (($0.amperage ?? Int.max) <= Self.chargingThreshold)
        } ?? false
        let resumed = after.charging
            && (after.amperage.map { $0 > Self.chargingThreshold } ?? false)
        let verified = closed && reopened && stopped && resumed
        check.verified = verified
        if !verified {
            check.reason = !closed || !reopened ? "write refused"
                : (!stopped ? "current did not stop" : "charging did not resume — inconclusive")
        }
        let refuted = closed && reopened && !stopped

        queue.sync {
            // Gemerkt wird ein Ja — und ein echtes Nein. „Unentschieden" wird nicht
            // gemerkt: es ist ein Messergebnis von jetzt, kein Urteil über das Gerät.
            if verified { gateVerified = true } else if refuted { gateVerified = false }
            state.proven = gateVerified == true
            state.faultCode = refuted ? 2 : 0
            record(check)
        }
        return verified
    }

    private func verificationIsCancelled() -> Bool {
        queue.sync { verificationCancelled || sleeping || shuttingDown || !state.supported }
    }

    /// Absichtliche Prüfschritte laufen ebenfalls über die Zustands-Warteschlange.
    /// Dadurch kann kein normaler Regel-Write zwischen „schließen, messen, öffnen"
    /// geraten. Bei einem Fehler stellt der Helfer sofort den Werkszustand her.
    private func writeGateForVerification(paused: Bool) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        guard verifying, !verificationCancelled, !sleeping, !shuttingDown else { return false }
        if smc.write(.chargeGate, paused ? 1 : 0) {
            state.paused = paused
            state.faultCode = 0
            return true
        }
        state.faultCode = 1
        smc.restoreDefaults()
        state.paused = false
        return false
    }

    /// Belegt den Platz für eine Messung — oder meldet, dass schon eine läuft.
    ///
    /// Prüfen und Setzen müssen **ein** Schritt sein, sonst belegen zwei Auslöser
    /// denselben Platz. Deshalb liegt beides hier zusammen und nur auf der
    /// Zustands-Warteschlange. Freigegeben wird in `verifyGateSemantics`.
    private func claimVerification() -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        guard state.supported, !sleeping, !shuttingDown, !state.fullChargeOverride,
              !verifying, !probingAdapter else {
            return false
        }
        verifying = true
        verificationCancelled = false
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
            guard !verificationIsCancelled() else { return nil }
            guard let reading = battery.read() else { continue }
            last = reading
            guard reading.externalConnected else { return reading }
            if stopped {
                if !reading.charging
                    || (reading.amperage.map { $0 <= Self.chargingThreshold } ?? false) {
                    return reading
                }
            } else if reading.charging,
                      reading.amperage.map({ $0 > Self.chargingThreshold }) == true {
                return reading
            }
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
        var startVerification = false
        queue.sync {
            guard state.supported else { return }

            // Beim geordneten Beenden darf weder ein verspätetes Power-Event noch
            // der Abschluss einer Diagnose das Gatter wieder schließen.
            if shuttingDown {
                enforceGate(paused: false, reason: reason, percent: nil)
                return
            }

            // Im Schlaf gilt eine absichtlich strengere Regel; verspätete Meldungen
            // dürfen den dort gesetzten Zustand nicht wieder überschreiben.
            // Dieselbe Regel wie in `closeForSleep` — vorher stand hier eine eigene, die
            // ein unbewiesenes Gatter im Schlaf doch schloss, sobald eine verspätete
            // Meldung kam. Getestet war nur die andere.
            if sleeping {
                enforceGate(paused: sleepGateShouldPause, reason: reason, percent: nil)
                return
            }

            // Ausschalten braucht keinen Batteriewert. Gerade ein Sensor-Aussetzer darf
            // kein zuvor geschlossenes Gatter stehenlassen.
            //
            // **Aber nur einmal, beim Übergang.** Ist das Limit aus, verhält sich der Mac
            // wie ohne dieses Programm — dazu gehört, ein Gatter nicht ständig zurück-
            // zuschreiben, das ein anderes Werkzeug gesetzt hat. Und eine Prüfung, die
            // jemand bei ausgeschaltetem Limit von Hand startet, schreibt allein; die
            // Ausschalt-Befehle selbst brechen sie ab, nicht jedes Ereignis.
            if !state.enabled {
                power.setBackstopActive(false)
                if verifying { return }
                if state.paused { enforceGate(paused: false, reason: reason, percent: nil) }
                return
            }

            var reading = battery.read()

            // Eine einmalige Vollladung hält das Gatter ebenfalls sicher offen, auch
            // wenn die Batterie-Registry in diesem Moment nicht antwortet.
            if state.fullChargeOverride {
                if verifying { verificationCancelled = true }
                power.setBackstopActive(reading?.externalConnected ?? true)
                if let reading {
                    if reading.externalConnected { fullChargeSawAdapter = true }
                    if reading.percent >= 100 {
                        state.fullChargeOverride = false
                        state.fullChargeInterrupted = false
                        fullChargeSawAdapter = false
                        saveConfiguration()
                    } else if fullChargeSawAdapter, !reading.externalConnected {
                        state.fullChargeOverride = false
                        state.fullChargeInterrupted = true
                        fullChargeSawAdapter = false
                        saveConfiguration()
                    }
                }
                if state.fullChargeOverride {
                    enforceGate(paused: false, reason: reason, percent: reading?.percent)
                    return
                }
            }

            // Während der Messung schreibt ausschließlich die Messung. Änderungen sind
            // schon im Zustand gespeichert und werden an ihrem Ende erneut angewendet.
            if verifying { return }
            if reading == nil { reading = battery.read() }
            guard let reading else { return }

            // Auf Akku kann nichts überladen werden; dort genügen die Meldungen des
            // Systems, und der Helfer wacht nicht alle dreißig Sekunden auf.
            power.setBackstopActive(reading.externalConnected)
            if !reading.externalConnected { autoCheckedThisPlug = false }
            // Der Hinweis „vor dem Vollwerden abgesteckt“ gilt bis zum nächsten
            // Einstecken: dann hält die Grenze wieder, und er hat seinen Zweck erfüllt.
            if reading.externalConnected, state.fullChargeInterrupted {
                state.fullChargeInterrupted = false
            }
            if !state.proven, !autoCheckedThisPlug,
               reading.externalConnected, reading.charging,
               reading.amperage.map({ $0 > Self.chargingThreshold }) == true {
                startVerification = claimVerification()
            }

            // Existenz ist noch kein Wirkungsbeweis. Bis zum erfolgreichen Stromtest
            // bleibt das Gatter offen; die geplante Prüfung übernimmt gleich kontrolliert.
            guard state.proven else {
                enforceGate(paused: false, reason: reason, percent: reading.percent)
                return
            }

            if let wanted = ChargeLimitPolicy.desiredPause(
                enabled: state.enabled,
                fullChargeOverride: state.fullChargeOverride,
                percent: reading.percent,
                limit: state.limit,
                wasPaused: state.paused
            ) {
                enforceGate(paused: wanted, reason: reason, percent: reading.percent)
            }
        }
        if startVerification {
            verification.async { [weak self] in self?.verifyGateSemantics() }
        }
    }

    /// Der einzige normale Schreibpfad. Ein fehlgeschlagenes Lesen ist keine bestätigte
    /// Übereinstimmung; in diesem Fall wird der gewünschte Zustand erneut gesetzt.
    private func enforceGate(paused: Bool, reason: String, percent: Int?) {
        dispatchPrecondition(condition: .onQueue(queue))
        let actual = smc.read(.chargeGate)
        guard state.paused != paused || actual != (paused ? 1 : 0) else { return }
        if smc.write(.chargeGate, paused ? 1 : 0) {
            state.paused = paused
            state.faultCode = 0
        } else {
            state.faultCode = 1
            smc.restoreDefaults()
            // Gelesen, nicht angenommen: misslang auch das Zurücksetzen, steht das
            // Gatter womöglich weiter zu — und die Oberfläche muss das wissen.
            state.paused = smc.read(.chargeGate) == 1
        }
        let measured = percent.map { "\($0) %" } ?? "ohne Ladestand"
        log.notice("""
            Regel (\(reason, privacy: .public)): \(measured, privacy: .public), Limit \
            \(self.state.limit, privacy: .public) → Gatter \(paused ? "zu" : "offen", privacy: .public)
            """)
    }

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
            sleeping = true
            if verifying { verificationCancelled = true }
            if probingAdapter { probeCancelled = true }
            guard state.supported else { return }
            enforceGate(
                paused: sleepGateShouldPause,
                reason: "Schlaf",
                percent: nil
            )
        }
        // Die Adapter-Suche kann gerade einen experimentellen Schlüssel gesetzt haben.
        // Vor der Schlaf-Freigabe warten, bis ihr `defer` ihn zurückgeschrieben hat.
        verification.sync {}
        queue.sync {
            guard state.supported else { return }
            enforceGate(
                paused: sleepGateShouldPause,
                reason: "Schlaf bestätigt",
                percent: nil
            )
        }
    }

    private var sleepGateShouldPause: Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        // Signalpfad und Schlaf-Callback können sich am Ende einer laufenden
        // Diagnose treffen. Beim Beenden gewinnt ausnahmslos der Werkszustand.
        guard !shuttingDown else { return false }
        return ChargeLimitPolicy.desiredPauseDuringSleep(
            enabled: state.enabled,
            fullChargeOverride: state.fullChargeOverride,
            proven: state.proven,
            limit: state.limit
        )
    }

    private func didWake() {
        queue.sync { sleeping = false }
        applyLimit(reason: "Aufwachen")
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
        reply(queue.sync { state.dictionary })
    }

    func setEnabled(_ enabled: Bool, reply: @escaping ([String: NSNumber]) -> Void) {
        var waitForAdapterProbe = false
        queue.sync {
            state.enabled = enabled
            if enabled {
                // Wer einschaltet, bekommt die selbsttätige Prüfung beim nächsten Laden
                // — auch wenn an diesem Kabel schon einmal gemessen wurde.
                autoCheckedThisPlug = false
            } else {
                state.fullChargeOverride = false
                state.fullChargeInterrupted = false
                if verifying { verificationCancelled = true }
            }
            if probingAdapter {
                probeCancelled = true
                waitForAdapterProbe = true
            }
            saveConfiguration()
            log.notice("enabled = \(enabled, privacy: .public)")
        }
        if waitForAdapterProbe { verification.sync {} }
        // Außerhalb der Sperre: `applyLimit` nimmt sie selbst.
        applyLimit(reason: "Ein/Aus")
        reply(queue.sync { state.dictionary })
    }

    func setLimit(_ limit: Int, reply: @escaping ([String: NSNumber]) -> Void) {
        var waitForAdapterProbe = false
        queue.sync {
            // Klemmen statt ablehnen — siehe Protokoll-Kommentar.
            state.limit = ChargeLimit.clamp(limit)
            if probingAdapter {
                probeCancelled = true
                waitForAdapterProbe = true
            }
            saveConfiguration()
            log.notice("limit = \(self.state.limit, privacy: .public)")
        }
        if waitForAdapterProbe { verification.sync {} }
        // **Sofort wirksam.** Wer den Regler bewegt, will das Ergebnis sehen, nicht die
        // nächste Meldung abwarten.
        applyLimit(reason: "Regler")
        reply(queue.sync { state.dictionary })
    }

    func setFullChargeOverride(_ active: Bool, reply: @escaping ([String: NSNumber]) -> Void) {
        var waitForAdapterProbe = false
        queue.sync {
            state.fullChargeOverride = active
            if active {
                state.fullChargeInterrupted = false
                fullChargeSawAdapter = false
                if verifying { verificationCancelled = true }
            }
            if probingAdapter {
                probeCancelled = true
                waitForAdapterProbe = true
            }
            log.notice("fullChargeOverride = \(active, privacy: .public)")
        }
        if waitForAdapterProbe { verification.sync {} }
        applyLimit(reason: "Einmalig voll")
        reply(queue.sync { state.dictionary })
    }

    func verifyGate(reply: @escaping ([String: NSNumber]) -> Void) {
        // **Auch von Hand nur eine Messung auf einmal.** Läuft schon eine — etwa die
        // selbsttätige —, wird nicht eingereiht, sondern sofort der Zustand
        // zurückgegeben: eine zweite Messung hinter der ersten hätte das Gatter ein
        // weiteres Mal zugemacht, ohne etwas zu erfahren, was die erste nicht schon
        // misst.
        guard queue.sync(execute: claimVerification) else {
            reply(queue.sync { state.dictionary })
            return
        }
        // Läuft auf der Prüf-Warteschlange: die Messung dauert Sekunden, und die
        // Zustands-Warteschlange bedient währenddessen weiter alle anderen Befehle.
        let reply = StateReply(reply)
        verification.async { [weak self, reply] in
            guard let self else { return }
            self.verifyGateSemantics()
            let snapshot = self.queue.sync { self.state.dictionary }
            reply.call(snapshot)
        }
    }

    /// Sucht den Schlüssel, der den Netzteil-Eingang aussetzt.
    ///
    /// Verfahren je Kandidat: aktuellen Wert merken, Kandidatwert schreiben,
    /// zurücklesen. Blieb er nicht stehen, sofort weiter — dann ist nichts passiert.
    /// Blieb er stehen, vier Sekunden den Ladestrom beobachten und **bedingungslos**
    /// zurückschreiben. Ein Treffer ist, wenn der Strom negativ wird oder das Netzteil
    /// verschwindet: dann läuft der Mac am Kabel aus dem Akku.
    ///
    /// Am Ende wird jeder angefasste Schlüssel noch einmal auf seinen Ausgangswert
    /// gesetzt, auch die, bei denen nichts stehen blieb. Das Ergebnis liegt als Datei
    /// neben der Konfiguration, weil das Protokoll dieses Daemons auf diesem System
    /// nirgends erscheint.
    func probeAdapterKeys(reply: @escaping ([String: NSNumber]) -> Void) {
        guard queue.sync(execute: claimAdapterProbe) else {
            reply(queue.sync { state.dictionary })
            return
        }
        let reply = StateReply(reply)
        verification.async { [weak self, reply] in
            guard let self else { return }
            var findings: [[String: String]] = []
            // Ein abgebrochener Lauf überschreibt keinen fertigen Bericht — er ist kein
            // Ergebnis, und der vorige Befund wäre sonst verloren.
            var interrupted = false
            var originals: [ProbeKey: UInt32] = [:]
            for key in ProbeKey.allCases {
                if let value = self.smc.probeRead(key) { originals[key] = value }
            }
            defer {
                for (key, value) in originals { _ = self.smc.probeWrite(key, value) }
                if !interrupted {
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
                }
                let snapshot = self.queue.sync { () -> [String: NSNumber] in
                    self.probingAdapter = false
                    self.probeCancelled = false
                    return self.state.dictionary
                }
                reply.call(snapshot)
            }

            guard !self.probeIsCancelled() else { interrupted = true; return }

            // **Ohne Netzteil ist die Suche sinnlos.** Trefferbedingung ist „das Netzteil
            // verschwindet"; läuft der Mac schon auf Akku, wäre der erste Kandidat
            // automatisch ein Treffer, ohne irgendetwas bewirkt zu haben.
            guard let before = self.battery.read(), before.externalConnected else {
                findings.append(["key": "—", "result": "nicht testbar: kein Netzteil angeschlossen"])
                return
            }
            guard let beforeCurrent = before.amperage else {
                findings.append(["key": "—", "result": "nicht testbar: kein Strommesswert"])
                return
            }
            // Wenn der Akku bereits vor dem ersten Write entlädt, erfüllt jeder
            // wirkungslose Kandidat scheinbar die Trefferbedingung. Dieser Ausgangszustand
            // ist nicht messbar und wird ausdrücklich abgebrochen.
            guard beforeCurrent >= -50 else {
                findings.append(["key": "—", "result": "nicht testbar: Akku entlädt bereits"])
                return
            }
            findings.append([
                "key": "—", "note": "vorher",
                "percent": String(before.percent), "amperage": String(beforeCurrent),
                "external": String(before.externalConnected)
            ])

            for key in ProbeKey.allCases {
                guard !self.probeIsCancelled() else {
                    interrupted = true
                    return
                }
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
                    // In kleinen Schritten warten, damit Schlaf oder Entfernen des
                    // Helfers den veränderten Kandidaten binnen 100 ms zurücksetzen.
                    let completed = self.waitForProbeWindow(seconds: 4)
                    let during = completed ? self.battery.read() : nil
                    _ = self.smc.probeWrite(key, original)
                    guard completed else {
                        interrupted = true
                        return
                    }
                    // **Ein verschwundenes Netzteil ist nur dann ein Treffer, wenn es mit
                    // dem Zurückschreiben wiederkommt.** Sonst hat jemand das Kabel
                    // gezogen, und der Bericht nannte einen Schlüssel, der nichts tat.
                    if let during, !during.externalConnected {
                        _ = self.waitForProbeWindow(seconds: 2)
                        guard self.battery.read()?.externalConnected == true else {
                            findings.append([
                                "key": key.rawValue, "value": String(value),
                                "result": "nicht testbar: Netzteil entfernt"
                            ])
                            return
                        }
                    }
                    let hit = during.map {
                        !$0.externalConnected || ($0.amperage.map { $0 < -50 } ?? false)
                    } ?? false
                    let result = during == nil
                        ? "Messwert fehlt"
                        : (hit ? "TREFFER" : "wirkungslos")
                    findings.append([
                        "key": key.rawValue, "value": String(value),
                        "result": result,
                        "percent": String(during?.percent ?? -1),
                        "amperage": during?.amperage.map(String.init) ?? "?",
                        "external": String(during?.externalConnected ?? false)
                    ])
                    if hit { return }
                    guard self.waitForProbeWindow(seconds: 0.5) else { return }
                }
            }
        }
    }

    private func claimAdapterProbe() -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !sleeping, !shuttingDown, !verifying, !probingAdapter else { return false }
        probingAdapter = true
        probeCancelled = false
        return true
    }

    private func probeIsCancelled() -> Bool {
        queue.sync { probeCancelled || sleeping || shuttingDown }
    }

    private func waitForProbeWindow(seconds: Double) -> Bool {
        let steps = max(1, Int((seconds * 10).rounded(.up)))
        for _ in 0..<steps {
            usleep(100_000)
            if probeIsCancelled() { return false }
        }
        return true
    }

    func restoreDefaults(reply: @escaping ([String: NSNumber]) -> Void) {
        queue.sync {
            state.enabled = false
            state.fullChargeOverride = false
            state.fullChargeInterrupted = false
            if verifying { verificationCancelled = true }
            if probingAdapter { probeCancelled = true }
        }
        // Erst alle diagnostischen Writes geordnet zurücknehmen, dann den bekannten
        // Werkszustand setzen. Andernfalls könnte ihr Abschluss danach wieder schreiben.
        verification.sync {}
        let snapshot = queue.sync { () -> [String: NSNumber] in
            if state.supported, !smc.restoreDefaults() {
                state.faultCode = 1
            } else {
                state.faultCode = 0
            }
            state.paused = false
            saveConfiguration()
            log.notice("Werkszustand wiederhergestellt")
            return state.dictionary
        }
        reply(snapshot)
    }

    /// Geordneter Signalpfad: laufende Hardware-Diagnostik nimmt jeden Kandidaten
    /// zurück, bevor der Prozess endet. Die gespeicherte Benutzerabsicht bleibt dabei
    /// erhalten und wird vom nächsten Daemon wieder geladen.
    func prepareForExit() {
        queue.sync {
            shuttingDown = true
            if verifying { verificationCancelled = true }
            if probingAdapter { probeCancelled = true }
        }
        verification.sync {}
        _ = smc.restoreDefaults()
    }
}

/// Nimmt Verbindungen an. Ein Delegat, ein Dienst, sonst nichts.
final class ServiceDelegate: NSObject, NSXPCListenerDelegate {
    private let service = ChargeLimitService()
    /// In einer Developer-ID-Ausgabe muss die App aus demselben Team wie der Helfer
    /// stammen. Ad-hoc-Signaturen haben keine Team-ID; dort bleibt für lokale Builds
    /// der dokumentierte Fallback über die Bundle-Kennung.
    static let daemonTeamID: String? = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        return teamID(of: code)
    }()

    func prepareForExit() { service.prepareForExit() }

    /// **Wer darf mit einem Root-Daemon sprechen?**
    ///
    /// Vorher: jeder. Der Listener nahm jede Verbindung an und exportierte sofort das
    /// Dienstobjekt — jeder lokale Prozess konnte damit das Ladeverhalten verstellen.
    /// Der enge Zuschnitt des Protokolls begrenzt zwar den Schaden, aber „begrenzt" ist
    /// keine Zugangskontrolle.
    ///
    /// Jetzt muss der Gegenüber als **Headroom** ausweisbar sein: sein Code wird über
    /// die Prozesskennung nachgeschlagen und gegen die Anforderung
    /// `identifier "com.headroom.app"` geprüft, bevor irgendetwas exportiert wird.
    ///
    /// **Was das leistet und was nicht** — beides gehört hierher, weil eine überschätzte
    /// Prüfung schlimmer ist als eine ehrliche: Bei einer Developer-ID-Ausgabe bindet
    /// die Prüfung zusätzlich Apples Zertifikatskette und die exakte Team-ID. Mit einer
    /// Ad-hoc-Signatur bleibt sie eine Hürde — wer selbst signiert, kann sich denselben
    /// Bezeichner geben. Gegen das Vertauschen von Prozessen nach dem Verbindungsaufbau
    /// (PID-Wiederverwendung, `exec`) hilft dagegen die Prüfung am Listener: sie läuft
    /// seit macOS 13 öffentlich über das Audit-Token, nicht über die Prozesskennung.
    static var clientRequirement: String {
        let identifier = "identifier \"com.headroom.app\""
        guard let team = daemonTeamID else { return identifier }
        return identifier + " and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // Die eigentliche Prüfung sitzt am Listener (`clientRequirement`) und läuft
        // über das Audit-Token. Diese hier bleibt als zweite Schicht und für das
        // Protokoll.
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

        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(
            clientRequirement as CFString, [], &requirement
        ) == errSecSuccess, let requirement else { return false }

        guard SecCodeCheckValidity(code, [], requirement) == errSecSuccess else { return false }
        guard let expectedTeam = daemonTeamID else { return true }
        return teamID(of: code) == expectedTeam
    }

    private static func teamID(of code: SecCode) -> String? {
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let staticCode else { return nil }
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &information) == errSecSuccess,
              let dictionary = information as? [String: Any]
        else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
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

let delegate = ServiceDelegate()
let signalQueue = DispatchQueue(label: "com.headroom.chargedaemon.signals")
var signalSources: [DispatchSourceSignal] = []
for number in [SIGTERM, SIGINT, SIGHUP] {
    // Die Vorgabe abschalten, sonst beendet sie den Prozess, bevor die Quelle zum Zug
    // kommt.
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: signalQueue)
    source.setEventHandler {
        delegate.prepareForExit()
        exit(0)
    }
    source.resume()
    signalSources.append(source)
}

let listener = NSXPCListener(machServiceName: ChargeLimit.machServiceName)
listener.delegate = delegate
// Geprüft über das Audit-Token der Gegenseite, bevor irgendeine Nachricht ankommt.
listener.setConnectionCodeSigningRequirement(ServiceDelegate.clientRequirement)
listener.resume()

// Keine Schleife: der Daemon wartet auf Ereignisse. Der einzige Timer ist der
// Rückfall in `PowerWatch`, und der läuft nur bei eingeschaltetem Limit am Netzteil.
dispatchMain()
