import Foundation

/// Sämtliche Stellschrauben des Konzepts v1.2 an einer Stelle — Justieren nach dem
/// ersten Anschauen soll ein Ein-Zeilen-Edit sein, keine Suche über Dateien.
enum Tuning {
    /// Owner-Entscheidung: alle Werte im Sekundentakt. Siehe die Begründung am
    /// Timer in `MonitorModel.start()`.
    static let tickInterval: TimeInterval = 1.0
    /// Erlaubt macOS, den Wakeup mit anderen zu bündeln — nimmt dem höheren Takt
    /// einen Teil der Energiekosten.
    static let tickTolerance: TimeInterval = 0.2
    /// Mittel für Punktfarben und Kopfzahlen. Das Diagramm zeichnet ungeglättet.
    static let smoothingTicks = 2
    /// Auslastungsbänder für CPU und GPU in der Menüleiste.
    static let bandYellow = 60.0
    static let bandRed = 85.0
    /// Abstieg erst so viele Punkte unter der Schwelle — gegen Flackern am Rand.
    static let bandHysteresis = 5.0
    /// Totzone der Watt-Anzeige gegen Pendeln am Rundungsrand.
    static let wattsDeadband = 0.75
    /// Dieselbe Idee für Grad. Etwas enger, weil ein Grad hier mehr bedeutet als
    /// ein Watt dort.
    static let temperatureDeadband = 0.6
    /// Bei **geschlossener** Temperatur-Ansicht wird nur noch die Temperatur selbst
    /// gemessen — die zwei Zahlen der Menüleiste. Gemessen am 16. August 2026 auf
    /// diesem M4: `TCMz` und 18 Grafiksensoren kosten **3,67 ms**, die ausführliche
    /// Aufschlüsselung dagegen 16,44 ms und der Takt weitere 1,71 ms. Ohne diese
    /// beiden ist jeder Tick bezahlbar: 3,67 ms je Sekunde sind 0,37 % eines Kerns.
    /// Vorher lief alles zusammen auf jedem dritten Tick.
    static let temperatureEveryNTicks = 1
    /// Solange die Temperatur-Ansicht **offen** ist, wird alles darin doppelt so oft
    /// aufgezeichnet wie der Sekundentakt — Owner-Vorgabe, damit die Kurven etwas
    /// hergeben. Das kostet 18,15 ms je halber Sekunde, also 3,6 % eines Kerns, und
    /// nur solange jemand hinsieht.
    static let thermalTraceInterval: TimeInterval = 0.5
    /// Wie weit die feine Aufzeichnung zurückreicht. Sie beginnt bei jedem Öffnen von
    /// vorn, mehr als drei Minuten kommen also ohnehin selten zusammen.
    static let thermalTraceWindow: TimeInterval = 180
    /// Dieselbe Kurve, die der Metrik-Schalter im Fenster benutzt.
    static let arrowSlide: TimeInterval = 0.16
    /// Wie alt die Werte aus `top` sein dürfen, bevor neu gefragt wird. Ein Lauf kostet
    /// rund 0,9 s Rechenzeit (gemessen bei ~925 Prozessen). Bei geschlossenem Fenster
    /// alle fünf Minuten statt bei jedem Scan: aus 3 % eines Kerns werden 0,3 %.
    static let systemStatsMaxAgeOpen: TimeInterval = 10
    static let systemStatsMaxAgeClosed: TimeInterval = 300
    /// So lange ist ein Programm nach der freundlichen Bitte „scharf“: der nächste
    /// Klick erzwingt. Danach ist ein Klick wieder eine Bitte.
    static let forceArmWindow: TimeInterval = 30
    /// Kleinere Gruppen landen nicht in der Zeitreise. Dieselbe Schwelle wie beim
    /// Leak-Radar: darunter bewegt sich nichts, was einen Sprung erklären könnte.
    static let timelineMinimumBytes: UInt64 = 10 * 1024 * 1024
}

/// Auslastung in Prozent → Ampelband, mit Hysterese.
///
/// Bewusst eine eigene, abhängigkeitsfreie Datei: so lässt sich die Logik einzeln
/// übersetzen und durchrechnen, ohne das ganze Programm zu starten. Bei einem
/// Sekundentakt ist genau das nötig — eine Schwelle, die um ihren Wert pendelt, würde
/// sonst im Sekundentakt die Farbe wechseln, und das fällt erst am fertigen Symbol auf.
enum Band {
    static func validPercent(_ value: Double?) -> Double? {
        guard let value, value.isFinite, (0...100).contains(value) else { return nil }
        return value
    }

    /// Aufwärts sofort bei Erreichen der Schwelle, abwärts erst `bandHysteresis`
    /// Punkte darunter. Ein echter Lastwechsel wird dadurch nicht verzögert — nur der
    /// Rückweg verlangt etwas mehr Abstand, damit er etwas bedeutet.
    static func level(for value: Double, current: PressureLevel) -> PressureLevel {
        guard validPercent(value) != nil else { return current }
        let yellow = Tuning.bandYellow
        let red = Tuning.bandRed
        let hysteresis = Tuning.bandHysteresis

        switch current {
        case .critical:
            if value >= red - hysteresis { return .critical }
            return value >= yellow - hysteresis ? .warning : .normal
        case .warning:
            if value >= red { return .critical }
            return value >= yellow - hysteresis ? .warning : .normal
        case .normal:
            if value >= red { return .critical }
            return value >= yellow ? .warning : .normal
        }
    }
}

/// Ganzzahlige Anzeigen in der Menüleiste, mit Totzone.
///
/// Watt und Grad teilen sich die Regel: gewechselt wird erst, wenn der Messwert weit
/// genug von der stehenden Zahl entfernt ist. Zwei Kopien derselben drei Zeilen wären
/// zwei Gelegenheiten, sie unterschiedlich zu justieren.
enum Watts {
    /// Gewechselt wird erst, wenn der Messwert mehr als `wattsDeadband` von der
    /// stehenden Zahl abweicht. Ohne das pendelt eine Leistung um 9,5 W im Sekundentakt
    /// zwischen „9W" und „10W" und die Menüleiste zeichnet dauernd neu — das Gegenstück
    /// zur Hysterese der Punkte.
    static func settle(_ value: Double, shown: Int?) -> Int {
        settle(value, shown: shown, deadband: Tuning.wattsDeadband)
    }

    static func settle(_ value: Double, shown: Int?, deadband: Double) -> Int {
        // `Double` → `Int` trappt außerhalb des darstellbaren Bereichs. Ein
        // beschädigter Sensorwert darf weder Menüleiste noch App beenden.
        guard value.isFinite,
              value >= Double(Int.min), value < Double(Int.max) else {
            return shown ?? 0
        }
        guard let shown, abs(value - Double(shown)) <= deadband else {
            return Int(value.rounded())
        }
        return shown
    }
}

/// Woher der Strom kommt. Die Ladestandszahl der Menüleiste trägt diesen Zustand als
/// Farbe — grün, solange mindestens so viel hereinkommt wie hinausgeht, gelb, sobald
/// der Akku den Fehlbetrag deckt. Gegen das sekündliche Kreuzen der beiden Wattzahlen
/// am Netz schützen Schwelle und Verweildauer in `PowerDirection`.
enum PowerFlow {
    /// Es kommt mindestens so viel herein, wie hinausgeht.
    case gaining
    /// Der Akku deckt den Fehlbetrag — ohne Netzteil immer, am Netz dann, wenn die
    /// Last über dem liegt, was das Netzteil hergibt.
    case losing
}

/// In welche Richtung die Energie fließt — die Farbe der Ladestandszahl.
///
/// Zwei Bedingungen müssen zusammenkommen, bevor aus Grün Gelb wird: der Fehlbetrag
/// muss groß genug **und** lang genug sein. Nur mit der Schwelle gemessen sprang die
/// Farbe schon bei einem einzelnen Ausschlag um — am Netz kreuzen sich Zufluss und
/// Verbrauch ständig, und eine halbe Sekunde Fehlbetrag ist kein Zustand, sondern
/// Rauschen.
///
/// Ohne Netzteil entfällt beides: dort trägt der Akku alles, ab der ersten Sekunde.
enum PowerDirection {
    /// Ab diesem Fehlbetrag zählt die Zeit überhaupt erst mit.
    static let deficitThreshold = 1.0
    /// Sekunden ununterbrochenen Fehlbetrags.
    static let deficitDwell = 10

    struct Tracker {
        /// Größte erlaubte Lücke zwischen zwei beobachteten Defizit-Proben, bevor die
        /// zehn Sekunden ununterbrochenen Zuschusses neu beginnen.
        static let maxObservationGap: TimeInterval = 5

        private var deficitStart: TimeInterval?
        private var lastDeficitAt: TimeInterval?
        private var generation: UInt64?
        private var replayTime: TimeInterval = 0
        private let clock: BatterySampler.SourceClock

        init(clock: BatterySampler.SourceClock = BatterySampler.sourceClock) {
            self.clock = clock
        }

        mutating func flow(
            charging: Bool, onAC: Bool, dcIn: Double?, systemTotal: Double?
        ) -> PowerFlow {
            // Der Live-Sampler läuft schon vor der ersten Anzeige. Meldungen
            // und Timer können denselben Messwert beliebig oft vorlegen.
            if let source = clock.sample() {
                if generation != source.generation {
                    deficitStart = nil
                    lastDeficitAt = nil
                    generation = source.generation
                }
                return flow(charging: charging, onAC: onAC, dcIn: dcIn, systemTotal: systemTotal,
                            now: source.uptime)
            }
            // Kompatibilität für eigenständige Folgen von Ein-Sekunden-Proben
            // ohne gestarteten Live-Sampler. Jede Probe schließt ein Intervall ab.
            if deficitStart == nil {
                deficitStart = replayTime
                lastDeficitAt = replayTime
            }
            replayTime += Tuning.tickInterval
            return flow(charging: charging, onAC: onAC, dcIn: dcIn, systemTotal: systemTotal,
                        now: replayTime)
        }

        mutating func flow(
            charging: Bool, onAC: Bool, dcIn: Double?, systemTotal: Double?, now: TimeInterval
        ) -> PowerFlow {
            guard onAC else {
                deficitStart = nil
                lastDeficitAt = nil
                return .losing
            }
            // IOPS meldet selbst dann „lädt“, wenn der Akku am Netz zuschießt.
            // Nur eine Lücke, ein Quellenwechsel oder ein Ende des Defizits
            // unterbricht die Messung.
            guard now.isFinite, let dcIn, let systemTotal,
                  dcIn.isFinite, dcIn >= 0, systemTotal.isFinite, systemTotal >= 0,
                  systemTotal - dcIn > deficitThreshold else {
                deficitStart = nil
                lastDeficitAt = nil
                return .gaining
            }
            guard let start = deficitStart, let last = lastDeficitAt,
                  now >= start, now >= last, now - last <= Self.maxObservationGap else {
                deficitStart = now
                lastDeficitAt = now
                return .gaining
            }
            lastDeficitAt = now
            return now - start >= Double(deficitDwell) ? .losing : .gaining
        }
    }
}

/// Hält den letzten gültigen Messwert einer Sensorzeile kurz fest.
///
/// ## Warum es das braucht
///
/// Ein SMC-Lesevorgang schlägt gelegentlich fehl — nicht, weil der Sensor fort wäre,
/// sondern weil der Controller in dieser Millisekunde beschäftigt war. Vorher galt ein
/// einziger solcher Aussetzer als „Temperatur nicht verfügbar": die Zeile wurde auf
/// `nil` gesetzt, das Menüleisten-Item **entfernt** und beim nächsten guten Wert neu
/// angelegt. Sichtbar war das als Anzeige, die verschwindet und wiederkommt — und weil
/// macOS ein neu angelegtes Item links außen einsetzt, ordnete sich dabei jedes Mal die
/// ganze Leiste um.
///
/// ## Die Regel
///
/// Ein frischer Wert gilt sofort. Fehlt er, wird der letzte gültige weitergezeigt —
/// höchstens `grace` Sekunden und höchstens `misses` Fehlschläge lang. Erst danach gibt
/// es nichts mehr zu zeigen, und dann ist es auch wirklich keine Störung mehr, sondern
/// ein Sensor, der nicht mehr antwortet.
///
/// Jede Zeile hat ihre eigene Erinnerung. Fällt die Grafiktemperatur aus, ist das kein
/// Grund, auch die des Prozessors zu verwerfen.
struct SensorHold {
    /// So lange darf ein alter Wert einspringen. Temperatur und Leistung ändern sich in
    /// dieser Zeit kaum — ein halbe Minute alter Wert ist näher an der Wahrheit als gar
    /// keiner.
    static let grace: TimeInterval = 30
    /// So viele Fehlschläge hintereinander sind noch eine Störung. Danach ist es ein
    /// Befund.
    static let misses = 5

    private var value: Double?
    private var stamp = Date.distantPast
    private var missCount = 0

    /// Was angezeigt werden soll: der frische Wert, der kurz gehaltene alte, oder nichts.
    mutating func update(_ fresh: Double?) -> Double? {
        if let fresh, fresh.isFinite {
            value = fresh
            stamp = Date()
            missCount = 0
            return fresh
        }
        missCount += 1
        guard missCount < Self.misses, Date().timeIntervalSince(stamp) < Self.grace else {
            value = nil
            return nil
        }
        return value
    }
}
