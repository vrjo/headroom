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
    /// Temperatur und Taktfrequenz sind die teuersten Messungen des Programms — 19
    /// SMC-Schlüssel und ein IOReport-Durchlauf, zusammen gut zehn Millisekunden.
    /// Beide ändern sich langsam, also laufen sie auf einem eigenen, gröberen Takt:
    /// jeder dritte Tick. Die Zahl ist am Ruheverbrauch ausgerichtet — der Owner hat
    /// ein Prozent als Obergrenze gesetzt, und dabei bleibt Luft.
    static let slowSensorsEveryNTicks = 3
    /// Dieselbe Kurve, die der Metrik-Schalter im Fenster benutzt.
    static let arrowSlide: TimeInterval = 0.16
}

/// Auslastung in Prozent → Ampelband, mit Hysterese.
///
/// Bewusst eine eigene, abhängigkeitsfreie Datei: so lässt sich die Logik einzeln
/// übersetzen und durchrechnen, ohne das ganze Programm zu starten. Bei einem
/// Sekundentakt ist genau das nötig — eine Schwelle, die um ihren Wert pendelt, würde
/// sonst im Sekundentakt die Farbe wechseln, und das fällt erst am fertigen Symbol auf.
enum Band {
    /// Aufwärts sofort bei Erreichen der Schwelle, abwärts erst `bandHysteresis`
    /// Punkte darunter. Ein echter Lastwechsel wird dadurch nicht verzögert — nur der
    /// Rückweg verlangt etwas mehr Abstand, damit er etwas bedeutet.
    static func level(for value: Double, current: PressureLevel) -> PressureLevel {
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
        guard let shown, abs(value - Double(shown)) <= deadband else {
            return Int(value.rounded())
        }
        return shown
    }
}

/// Woher der Strom kommt. Die obere Zeile des Watt-Items trägt diesen Zustand als
/// Farbe — grün, solange der Akku geladen wird, gelb, sobald er den Fehlbetrag deckt.
///
/// Bewusst aus dem gemeldeten Ladezustand und **nicht** aus dem Vergleich der beiden
/// Wattzahlen: am Netz liegen die dicht beieinander und kreuzen sich sekündlich, die
/// Farbe flackerte dann im Takt der Messung. Der Zustand dagegen wechselt, wenn sich
/// wirklich etwas ändert.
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
    /// So viele Ticks — also Sekunden — muss er ununterbrochen anliegen.
    static let deficitDwell = 10

    /// Führt die Zeit mit. Ein Wert je Programmlauf; die Prüfung kommt ohne Uhr aus,
    /// weil ein Tick eine Sekunde ist.
    struct Tracker {
        private var deficitTicks = 0

        mutating func flow(
            charging: Bool, onAC: Bool, dcIn: Double, systemTotal: Double
        ) -> PowerFlow {
            // Lädt der Akku, kommt sicher mehr herein als heraus.
            if charging {
                deficitTicks = 0
                return .gaining
            }
            // Kein Netzteil: der Akku trägt alles, ganz gleich wie viel das ist.
            if !onAC {
                deficitTicks = deficitDwell
                return .losing
            }

            // Am Netz, ohne zu laden. Ein 35-W-Netzteil deckt eine schwere Last nicht,
            // und die Differenz kommt aus dem Akku, obwohl das Kabel steckt — aber nur,
            // wenn das anhält.
            if systemTotal - dcIn > deficitThreshold {
                deficitTicks = min(deficitTicks + 1, deficitDwell)
            } else {
                deficitTicks = 0
            }
            return deficitTicks >= deficitDwell ? .losing : .gaining
        }
    }
}
