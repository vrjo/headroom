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

    /// M-LW1: Alle Abweichungen des Lightweight-Modus an einer Stelle.
    enum Light {
        static let systemStatsMaxAgeOpen: TimeInterval = 60      // L3, sonst 10
        static let systemStatsMaxAgeClosed: TimeInterval = 900   // L3, sonst 300
        static let temperatureEveryNTicks = 5                    // L5, sonst 1
        static let thermalTraceInterval: TimeInterval = 1        // L4, sonst 0.5
        static let bubbleEveryNTicks = 2                          // L6
        static let agentBackground: TimeInterval = 30            // L7, sonst 15
        static let agentPinned: TimeInterval = 15                // L7, sonst 10
        static let agentForeground: TimeInterval = 5             // L7, sonst 3
        static let wattsDeadband = 2.0                            // L10, sonst 0.75
    }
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
        guard value.isFinite else { return current }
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

// MARK: - Anteil am ganzen Rechner

/// CPU je Prozess oder Programm als Anteil am **ganzen Rechner**: 100 % = alle Kerne.
///
/// `top` und die Aktivitätsanzeige zählen pro Kern (ein Kern voll = 100 %, auf zehn
/// Kernen also bis 1000 %). Überall sonst in Headroom bedeutet 100 % den ganzen
/// Rechner — diese Umrechnung gilt nur für die Anzeige, die Rohwerte bleiben unberührt.
enum Share {
    /// `cpuPercent` wie `top`, geteilt durch die Kernzahl, auf 0…100 begrenzt.
    /// Eine Kernzahl unter 1 (noch nicht gemessen) zählt wie 1.
    static func percent(cpuPercent: Double, cores: Int) -> Double {
        guard cpuPercent.isFinite else { return 0 }
        return min(max(cpuPercent / Double(max(cores, 1)), 0), 100)
    }

    /// Die Zahl ohne Einheit: ganzzahlig gerundet; alles über 0 und unter 0,5 heißt
    /// „<1“, damit ein arbeitender Prozess nie wie ein ruhender aussieht.
    static func figure(_ share: Double) -> String {
        guard share.isFinite, share > 0 else { return "0" }
        if share < 0.5 { return "<1" }
        return String(Int(share.rounded()))
    }

    /// Anzeigetext, z. B. „12 %“ oder „<1 %“.
    static func label(_ share: Double) -> String { figure(share) + " %" }
}

// MARK: - Last-Farbverlauf der Punkte

/// Farbverlauf der Punkte: Grün (0) → Gelb (0,6) → Rot (1), interpoliert in OKLab.
///
/// OKLab statt RGB, weil eine RGB-Mischung von Grün nach Rot in der Mitte trüb-bräunlich
/// wird; in OKLab bleibt die wahrgenommene Helligkeit gleichmäßig und der Farbton wandert
/// sauber durch Gelb.
enum LoadColor {
    struct RGB: Equatable { var r: Double; var g: Double; var b: Double }
    struct Lab { var L: Double; var a: Double; var b: Double }

    /// Anker in sRGB 0…1 — dieselben Zahlen wie `PressureLevel.nsColor` (HeadroomApp.swift),
    /// damit die Ampelfarben und der Verlauf an den Eckpunkten übereinstimmen.
    static let darkAnchors: [(load: Double, rgb: RGB)] = [
        (0, RGB(r: 0.36, g: 0.94, b: 0.74)),
        (0.6, RGB(r: 0.99, g: 0.80, b: 0.36)),
        (1, RGB(r: 1.00, g: 0.45, b: 0.48))
    ]
    static let lightAnchors: [(load: Double, rgb: RGB)] = [
        (0, RGB(r: 0.05, g: 0.58, b: 0.40)),
        (0.6, RGB(r: 0.80, g: 0.50, b: 0.00)),
        (1, RGB(r: 0.84, g: 0.16, b: 0.20))
    ]

    /// Farbe zu einer Last. Außerhalb von 0…1 und bei nicht endlichen Werten wird
    /// geklemmt, damit ein Messausreißer nie eine Farbe außerhalb des Verlaufs erzeugt.
    static func rgb(for load: Double, dark: Bool) -> RGB {
        let anchors = dark ? darkAnchors : lightAnchors
        let x = load.isFinite ? min(max(load, 0), 1) : 0
        let (lower, upper) = x <= anchors[1].load ? (anchors[0], anchors[1]) : (anchors[1], anchors[2])
        let t = (x - lower.load) / (upper.load - lower.load)
        let a = oklab(lower.rgb)
        let b = oklab(upper.rgb)
        return rgb(Lab(L: a.L + (b.L - a.L) * t,
                       a: a.a + (b.a - a.a) * t,
                       b: a.b + (b.b - a.b) * t))
    }

    /// sRGB → linear → OKLab (Ottosson). Die Mischung muss im linearen Licht beginnen,
    /// nicht im gammakodierten Wert.
    static func oklab(_ c: RGB) -> Lab {
        func linear(_ v: Double) -> Double {
            v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let r = linear(c.r), g = linear(c.g), b = linear(c.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return Lab(L: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                   a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                   b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    /// OKLab → linear → sRGB. Kanäle werden geklemmt, weil eine Mischung knapp außerhalb
    /// des darstellbaren Bereichs landen kann.
    static func rgb(_ lab: Lab) -> RGB {
        let l = pow(lab.L + 0.3963377774 * lab.a + 0.2158037573 * lab.b, 3)
        let m = pow(lab.L - 0.1055613458 * lab.a - 0.0638541728 * lab.b, 3)
        let s = pow(lab.L - 0.0894841775 * lab.a - 1.2914855480 * lab.b, 3)
        func encode(_ v: Double) -> Double {
            let c = v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
            return min(max(c, 0), 1)
        }
        return RGB(r: encode(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                   g: encode(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                   b: encode(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
    }
}

/// 32 Farbstufen; Stufe s steht für load = s / 31.
///
/// Endlich viele Stufen, damit die Menüleiste nur bei einem echten Stufenwechsel neu
/// zeichnet und das Symbol-Cache klein bleibt.
enum LoadStep {
    static let count = 32

    static func step(for load: Double) -> Int {
        guard load.isFinite else { return 0 }
        return Int((min(max(load, 0), 1) * Double(count - 1)).rounded())
    }

    static func load(of step: Int) -> Double {
        Double(min(max(step, 0), count - 1)) / Double(count - 1)
    }
}

/// Hysterese je Punkt: gegen Flackern bei konstanter Last.
///
/// Eine Last, die auf einer Stufengrenze liegt (10,5/31), würde sonst bei jedem Rauschen
/// zwischen zwei Stufen springen und im Sekundentakt neu zeichnen. Kleine Abweichungen
/// müssen deshalb drei Ticks lang gleich bleiben. Ein großer Abstand (mehr als 1,5 Stufen)
/// gilt erst, wenn zwei Ticks in Folge in dieselbe Richtung abweichen: ein einzelner
/// Ausreißer (CPU 6 % ↔ 12 % im Leerlauf) zeichnet nichts, ein echter Sprung kommt im
/// zweiten Tick an.
struct LoadStepTracker {
    private(set) var shown: Int?
    private var pending: Int?
    private var pendingTicks = 0
    /// Richtung (+1/−1) des vorigen Ticks, der weit von der angezeigten Stufe lag.
    private var bigDirection: Int?

    mutating func update(_ load: Double?) -> Int? {
        guard let load, load.isFinite else {
            shown = nil
            resetPending()
            return nil
        }
        let target = LoadStep.step(for: load)
        let position = min(max(load, 0), 1) * Double(LoadStep.count - 1)
        guard let current = shown else {
            shown = target
            resetPending()
            return shown
        }
        if target == current {
            resetPending()
        } else if abs(position - Double(current)) > 1.5 {
            let direction = position > Double(current) ? 1 : -1
            if bigDirection == direction {
                shown = target
                resetPending()
            } else {
                resetPending()
                bigDirection = direction
            }
        } else {
            bigDirection = nil
            if pending == target {
                pendingTicks += 1
            } else {
                pending = target
                pendingTicks = 1
            }
            if pendingTicks >= 3 {
                shown = target
                resetPending()
            }
        }
        return shown
    }

    private mutating func resetPending() {
        pending = nil
        pendingTicks = 0
        bigDirection = nil
    }
}

/// Die Formeln aus dem Konzept §3a, ohne Zusammenlegen von RAM: jede Größe liefert ihre
/// Last 0…1, damit der Verlauf überall dieselbe Skala benutzt.
enum Load {
    /// `usagePercent` ist bereits über alle Kerne gemittelt (0…100).
    static func cpu(percent: Double) -> Double? {
        guard percent.isFinite else { return nil }
        return min(max(percent / 100, 0), 1)
    }

    /// Ohne GPU oder ohne Messwert gibt es keine Last — der Punkt wird grau, nicht grün.
    static func gpu(percent: Double, available: Bool) -> Double? {
        guard available, percent.isFinite else { return nil }
        return min(max(percent / 100, 0), 1)
    }

    /// Belegter Speicher allein wird nie rot (höchstens 0,8): macOS füllt den Speicher
    /// mit Cache, voll ist normal. Rot kommt nur vom Speicherdruck des Kernels.
    static func ram(usedFraction: Double?, pressure: PressureLevel) -> Double {
        let used = usedFraction.flatMap { $0.isFinite ? $0 : nil } ?? 0
        let floor: Double
        switch pressure {
        case .normal: floor = 0
        case .warning: floor = 0.85
        case .critical: floor = 1.0
        }
        return max(min(max(used, 0), 1) * 0.8, floor)
    }

    /// Die Rechenzelle zeigt den Engpass: die höhere von CPU und GPU.
    static func compute(cpu: Double?, gpu: Double?) -> Double? {
        switch (cpu, gpu) {
        case let (c?, g?): return max(c, g)
        case let (c?, nil): return c
        case let (nil, g?): return g
        case (nil, nil): return nil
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
    /// So viele Ticks — also Sekunden — muss er ununterbrochen anliegen.
    static let deficitDwell = 10

    /// Führt die Zeit mit. Ein Wert je Programmlauf; die Prüfung kommt ohne Uhr aus,
    /// weil ein Tick eine Sekunde ist.
    struct Tracker {
        private var deficitTicks = 0

        mutating func flow(
            charging: Bool, onAC: Bool, dcIn: Double?, systemTotal: Double?
        ) -> PowerFlow {
            // Kein Netzteil: der Akku trägt alles, ganz gleich wie viel das ist.
            if !onAC {
                deficitTicks = deficitDwell
                return .losing
            }

            // Ohne beide Messwerte lässt sich am Netz kein Fehlbetrag belegen. Den
            // letzten Verdacht nicht weiterzählen: eine Messlücke ist keine Energie,
            // die nachweislich aus dem Akku kommt. Dann — und nur dann — entscheidet
            // die Meldung des Systems.
            guard let dcIn, let systemTotal,
                  dcIn.isFinite, systemTotal.isFinite else {
                deficitTicks = 0
                return .gaining
            }

            // **Die Messung schlägt die Meldung.** macOS meldet „lädt“ auch dann
            // weiter, wenn die Last über dem liegt, was das Netzteil hergibt, und der
            // Akku die Differenz trägt — gemessen an einem 30-W-Netzteil: 15 Sekunden
            // lang 0,4 bis 3 W Fehlbetrag bei `isCharging = true`. Lädt der Akku
            // wirklich, ist der Zufluss größer als der Verbrauch, und der Fehlbetrag
            // negativ — dann führt dieselbe Rechnung von selbst zu Grün.
            _ = charging

            // Ein 35-W-Netzteil deckt eine schwere Last nicht, und die Differenz kommt
            // aus dem Akku, obwohl das Kabel steckt — aber nur, wenn das anhält.
            if systemTotal - dcIn > deficitThreshold {
                deficitTicks = min(deficitTicks + 1, deficitDwell)
            } else {
                deficitTicks = 0
            }
            return deficitTicks >= deficitDwell ? .losing : .gaining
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
