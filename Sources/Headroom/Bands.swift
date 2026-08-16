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

/// Die Ganzzahl der Watt-Anzeige, mit Totzone.
enum Watts {
    /// Gewechselt wird erst, wenn der Messwert mehr als `wattsDeadband` von der
    /// stehenden Zahl abweicht. Ohne das pendelt eine Leistung um 9,5 W im Sekundentakt
    /// zwischen „9W" und „10W" und die Menüleiste zeichnet dauernd neu — das Gegenstück
    /// zur Hysterese der Punkte.
    static func settle(_ value: Double, shown: Int?) -> Int {
        guard let shown, abs(value - Double(shown)) <= Tuning.wattsDeadband else {
            return Int(value.rounded())
        }
        return shown
    }
}
