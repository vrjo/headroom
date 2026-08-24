import Foundation
import SwiftUI
import AppKit
import ServiceManagement

/// Die drei Seiten des Fensters.
enum Page { case main, settings, explanation }

/// Was das Fenster gerade zeigt. Alle drei teilen sich Diagramm-Zeitachse,
/// Gestaltung und — wo es sie gibt — die Programmliste.
enum Metric: String, CaseIterable, Identifiable {
    case ram, cpu, gpu, energy, battery, thermal
    var id: String { rawValue }
    var label: String {
        switch self {
        // „POWER" statt „ENERGY": angezeigt werden Watt, also eine Leistung.
        case .energy: return "POWER"
        // Kurz, weil sechs Segmente in 384 Punkte müssen.
        case .thermal: return "TEMP"
        default: return rawValue.uppercased()
        }
    }

    /// Die Metriken mit einem Punkt in der Menüleiste. Die Energie hat dort kein
    /// Ampelband — sie bekommt ein eigenes Item mit Zahlen, weil „viel Watt" für sich
    /// genommen weder gut noch schlecht ist.
    static let dotMetrics: [Metric] = [.ram, .cpu, .gpu]
}

/// Ein Punkt der feinen Temperatur-Aufzeichnung.
///
/// Bewusst **nicht** in `MemorySample`: die läuft im Sekundentakt, wird auf die Platte
/// geschrieben und trägt zwanzig Felder, die hier keinen Wert hätten. Hier stehen genau
/// die fünf Größen, die die Temperatur-Ansicht zeichnet — und weil die Aufzeichnung mit
/// dem Fenster beginnt und endet, gehört sie auch in keine Datei.
struct ThermalPoint {
    let time: Date
    /// Heißester Kern; die weiße Kurve.
    var cpu: Double?
    /// Heißeste Stelle der Grafik. Ohne eigene Kurve — sie steht im Kopf und am Balken.
    var gpu: Double?
    var eGHz: Double?
    var pGHz: Double?
    /// Für das Ampelband hinter der Kurve.
    var thermal: PressureLevel
}

/// Wie weit Diagramm und Aufzeichnung zurückreichen. Vier Stunden sind die
/// Obergrenze — was älter ist, wird gelöscht, nicht nur ausgeblendet.
enum HistorySpan: Int, CaseIterable, Identifiable {
    case min15 = 15
    case min30 = 30
    case min60 = 60
    case min120 = 120
    case min240 = 240

    var id: Int { rawValue }
    var seconds: TimeInterval { TimeInterval(rawValue) * 60 }
    var label: String {
        switch self {
        case .min15, .min30: return "\(rawValue) minutes"
        case .min60: return "1 hour"
        case .min120: return "2 hours"
        case .min240: return "4 hours"
        }
    }

    /// Kurzform für die Segmentwahl in den Einstellungen.
    var short: String { rawValue < 60 ? "\(rawValue)m" : "\(rawValue / 60)h" }
}

/// Zustand der aufklappbaren Abschnitte beim Öffnen.
enum SectionStart: String, CaseIterable, Identifiable {
    case remember
    case collapsed
    case expanded

    var id: String { rawValue }
    var label: String {
        switch self {
        case .remember: return "Last used state"
        case .collapsed: return "Always collapsed"
        case .expanded: return "Always expanded"
        }
    }

    var short: String {
        switch self {
        case .remember: return "Last used"
        case .collapsed: return "Collapsed"
        case .expanded: return "Expanded"
        }
    }
}

/// Die Farben der Menüleisten-Punkte, alle drei in einem Wert.
///
/// `Equatable`, damit die Zuweisung im Tick vergleichen kann: gemessen wird jede
/// Sekunde, zugewiesen nur bei echter Änderung. Sonst zeichnete die Menüleiste rund um
/// die Uhr im Sekundentakt neu, obwohl sich die Farben fast nie ändern.
struct DotColors: Equatable {
    var ram: PressureLevel = .normal
    var cpu: PressureLevel = .normal
    var gpu: PressureLevel = .normal
}

/// Die zwei Zahlen des Watt-Items, gerundet wie sie dort stehen.
struct WattsReadout: Equatable {
    /// Was das Netzteil liefert. Ohne Netzteil 0 — das ist die Antwort und kein Grund,
    /// die Zeile auszublenden.
    var dcIn: Int
    var systemTotal: Int
}

/// Die zwei Zahlen des Temperatur-Items, gerundet wie sie dort stehen.
///
/// Beide sind **einzeln** optional. Fällt ein Sensor aus, steht in seiner Zeile ein
/// Strich — die andere Zeile und das Item bleiben. Vorher zog ein fehlender Wert die
/// ganze Anzeige mit sich.
struct TemperatureReadout: Equatable {
    var cpu: Int?
    var gpu: Int?
}

/// Der Ladestand, wie er in der Menüleiste steht.
struct BatteryReadout: Equatable {
    var charge: Int
    /// Ob gerade etwas hereinkommt. Färbt die Zahl.
    var flow: PowerFlow

    /// Grün, solange mindestens so viel hereinkommt wie hinausgeht — ob das Laden oder
    /// bloßes Decken ist, ändert für den Ladestand nichts. Gelb, sobald der Akku
    /// zuzahlt. Rot, wenn er dabei unter ein Fünftel fällt: dann ist es keine Frage
    /// des Zustands mehr, sondern der verbleibenden Zeit.
    var level: PressureLevel {
        if flow == .gaining { return .normal }
        return charge <= 20 ? .critical : .warning
    }
}

/// Trägt allein, was in der Menüleiste steht. Bewusst ein eigenes Objekt: die
/// Menüleiste beobachtet nur dieses, nie das gesamte Modell — sonst zöge jede Messung
/// einen Neuaufbau der Symbole nach sich.
final class MenuBarState: ObservableObject {
    @Published fileprivate(set) var dots = DotColors()
    /// `nil`, wenn die Anzeige abgeschaltet ist oder der Mac keine Leistung meldet.
    @Published fileprivate(set) var watts: WattsReadout?
    /// `nil` ohne Akku oder bei abgeschalteter Anzeige.
    @Published fileprivate(set) var battery: BatteryReadout?
    /// `nil`, wenn die Anzeige aus ist oder der Mac keine Sensoren meldet.
    @Published fileprivate(set) var temperature: TemperatureReadout?
}

@MainActor
final class MonitorModel: ObservableObject {
    static let shared = MonitorModel()

    // MARK: Messwerte

    let menuBar = MenuBarState()

    @Published private(set) var sample: MemorySample
    @Published private(set) var history: [MemorySample] = []
    @Published private(set) var groups: [AppGroup] = []
    @Published private(set) var verdicts: [String: LeakVerdict] = [:]
    /// Verlaufskurve je Gruppe, fertig auf 0…1 normiert. Einmal pro Messung berechnet
    /// statt bei jedem Bildaufbau.
    @Published private(set) var sparklines: [String: [Double]] = [:]
    /// Vollständiger Verlauf, aber nur für aufgeklappte Gruppen — für alle 24 auf
    /// Vorrat zu halten wäre Verschwendung.
    @Published private(set) var detailSeries: [String: [HistoryPoint]] = [:]
    /// Welche Seite das Fenster zeigt. Im Modell, damit das schwebende Panel und das
    /// Menüleisten-Fenster denselben Zustand teilen.
    @Published var page: Page = .main

    /// Gewählter Messwert, über Sitzungen hinweg gemerkt.
    @Published var metric: Metric {
        didSet {
            defaults.set(metric.rawValue, forKey: "metric")
            releaseTimeline()
            refreshProcesses()
            updateThermalTrace()
        }
    }

    /// Prozessor- und Grafikwerte der letzten Messung.
    @Published private(set) var cpu = CPUSampler.Reading()
    @Published private(set) var gpu = GPUSampler.Reading()
    /// Wärmezustand des Systems, auf die Ampelskala abgebildet. Für Prozessor und
    /// Grafik das, was der Speicherdruck für den Arbeitsspeicher ist.
    @Published private(set) var thermal: PressureLevel = .normal
    /// Leistungsaufnahme aus dem SMC. Auf Rechnern ohne die Schlüssel bleibt
    /// `available` falsch, und die Anzeigen dazu entfallen.
    @Published private(set) var power = PowerSampler.Reading()
    /// Akku und Netzteil. Wird von macOS gemeldet, nicht abgefragt — und zusätzlich
    /// im Takt aufgefrischt, solange die Energie-Ansicht offen ist.
    @Published private(set) var battery = BatterySampler.Reading()
    /// Chiptemperatur. Bei geschlossener Ansicht knapp und im Sekundentakt, bei
    /// offener ausführlich und doppelt so oft — siehe `updateThermalTrace`.
    @Published private(set) var thermalReading = ThermalSampler.Reading()
    /// Mittlerer Takt beider Cluster. Aus IOReport, siehe `FrequencySampler`. Wird
    /// **nur** bei offener Temperatur-Ansicht gemessen und ist sonst leer: er steht
    /// nirgends sonst, und eine stehengebliebene Zahl wäre schlechter als keine.
    @Published private(set) var frequency = FrequencySampler.Reading()
    /// Die feine Aufzeichnung der Temperatur-Ansicht. Beginnt bei jedem Öffnen von
    /// vorn und läuft nur, solange die Ansicht offen ist.
    @Published private(set) var thermalTrace: [ThermalPoint] = []
    /// Programme, die seit mindestens drei Minuten ununterbrochen einen vollen Kern
    /// auslasten — das CPU-Gegenstück zum Leak-Radar. Wert: Dauer in Sekunden.
    @Published private(set) var runaways: [String: TimeInterval] = [:]
    private var highSince: [String: Date] = [:]

    @Published var expanded: Set<String> = []

    /// Ampelfarbe der gerade gezeigten Ansicht: Speicherdruck im RAM-Modus,
    /// Wärmezustand bei Prozessor und Grafik.
    var stateLevel: PressureLevel { metric == .ram ? sample.level : thermal }

    // MARK: Zeitreise

    /// Gesetzt, solange ein vergangener Zeitpunkt betrachtet wird. Die Liste zeigt dann
    /// den damaligen Stand statt des aktuellen.
    @Published private(set) var timeline: TimelineState?
    /// Festgehalten per Klick — sonst würde der Stand verschwinden, sobald die Maus das
    /// Diagramm verlässt, und man käme gar nicht bis zur Liste.
    @Published private(set) var pinned = false
    private var inspectedIndex: Int?

    // MARK: Einstellungen

    @Published var notifyOnPressure: Bool {
        didSet { defaults.set(notifyOnPressure, forKey: "notifyOnPressure") }
    }
    /// Aus: nur Programme. An: zusätzlich System- und Hintergrunddienste.
    @Published var showEverything: Bool {
        didSet {
            defaults.set(showEverything, forKey: "showEverything")
            refreshProcesses()
        }
    }
    @Published var mergeByTeamID: Bool {
        didSet {
            defaults.set(mergeByTeamID, forKey: "mergeByTeamID")
            refreshProcesses()
        }
    }
    @Published var protectedGroups: Set<String> {
        didSet { defaults.set(Array(protectedGroups), forKey: "protectedGroups") }
    }
    @Published var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: "launchAtLogin")
            applyLaunchAtLogin()
        }
    }
    @Published var historySpan: HistorySpan {
        didSet {
            defaults.set(historySpan.rawValue, forKey: "historySpan")
            applyHistorySpan()
        }
    }
    @Published var sectionStart: SectionStart {
        didSet { defaults.set(sectionStart.rawValue, forKey: "sectionStart") }
    }

    /// Die Reihenfolge der Ansichten, vom Benutzer gezogen.
    ///
    /// **Eine** Liste für alles: den Schalter im Fenster, die Punkte in der Menüleiste
    /// und damit auch den Pfeil, der auf den Punkt der laufenden Ansicht zeigt. Zwei
    /// getrennte Sortierungen hätten genau einen Effekt — der Pfeil zeigte irgendwann
    /// auf den falschen Punkt.
    @Published var metricOrder: [Metric] {
        didSet { defaults.set(metricOrder.map(\.rawValue), forKey: "metricOrder") }
    }

    /// Verschiebt eine Ansicht an eine Stelle. Herausnehmen und neu einsetzen, nicht
    /// tauschen: beim Tausch überspränge das Segment dazwischenliegende, sobald man
    /// über mehrere zieht.
    func moveMetric(_ metric: Metric, to index: Int) {
        guard let from = metricOrder.firstIndex(of: metric),
              from != index, metricOrder.indices.contains(index) else { return }
        var order = metricOrder
        order.remove(at: from)
        order.insert(metric, at: index)
        metricOrder = order
    }

    /// Wie die Items zuletzt in der Menüleiste standen, von links nach rechts.
    ///
    /// Bewusst kein `@Published`: daran hängt keine Anzeige. Es ist die Erinnerung, an
    /// der sich entscheidet, ob jemand seine Symbole umgeräumt hat — und nur dann
    /// ziehen die Segmente nach. Siehe `MenuBarController.adoptMenuBarArrangement`.
    var menuBarArrangement: [String] {
        didSet { defaults.set(menuBarArrangement, forKey: "menuBarArrangement") }
    }

    /// Wahr, wenn macOS unser Punkte-Item ausblendet, weil in der Menüleiste kein
    /// Platz mehr ist. Kein Fehler des Programms — aber etwas, das man sagen muss,
    /// statt den Benutzer rätseln zu lassen, wohin die Punkte verschwunden sind.
    @Published var dotsHidden = false

    /// Welche Punkte in der Menüleiste stehen. Als Menge statt drei Schalter, damit
    /// „wie viele sind noch an" eine Frage an einen Wert ist und nicht an drei.
    @Published var visibleDots: Set<Metric> {
        didSet { defaults.set(visibleDots.map(\.rawValue), forKey: "visibleDots") }
    }

    /// Die Watt-Anzeige in der Menüleiste.
    @Published var showWatts: Bool {
        didSet { defaults.set(showWatts, forKey: "showWatts") }
    }
    /// Die Temperatur in der Menüleiste.
    @Published var showTemperature: Bool {
        didSet {
            defaults.set(showTemperature, forKey: "showTemperature")
            updateTemperatureReadout()
        }
    }
    /// Der Ladestand in der Menüleiste.
    @Published var showBattery: Bool {
        didSet {
            defaults.set(showBattery, forKey: "showBattery")
            updateBatteryReadout()
        }
    }

    func showsDot(for metric: Metric) -> Bool { visibleDots.contains(metric) }

    /// Der letzte aktive Punkt lässt sich nicht abschalten. Ein Programm, das
    /// ausschließlich in der Menüleiste lebt, wäre ohne Item unerreichbar — es liefe
    /// weiter, ohne Fenster und ohne Weg zurück zu den Einstellungen.
    func canHideDot(_ metric: Metric) -> Bool {
        !(visibleDots.count == 1 && visibleDots.contains(metric))
    }

    func setDot(_ metric: Metric, visible: Bool) {
        if visible {
            visibleDots.insert(metric)
        } else if canHideDot(metric) {
            visibleDots.remove(metric)
        }
    }

    // Beide Abschnitte starten zugeklappt — das Fenster zeigt dann nur Ampel und
    // Diagramm. Wer aufklappt und offen lässt, findet es beim nächsten Mal offen vor.
    /// Die Zahlen-Tafel ist standardmäßig aus — die meisten Blicke gelten dem
    /// Diagramm und der Liste.
    @Published var showDetails: Bool {
        didSet { defaults.set(showDetails, forKey: "showDetails") }
    }
    @Published var programsExpanded: Bool {
        didSet { defaults.set(programsExpanded, forKey: "programsExpanded") }
    }
    /// Höhe der Programmliste, per Griff am unteren Rand zu ziehen. Bewusst ohne
    /// `didSet`: während des Ziehens ändert sie sich mit jedem Bild, und sie dabei
    /// jedes Mal zu sichern wäre reine Schreiblast ohne Nutzen.
    @Published var listHeight: Double

    func persistListHeight() {
        defaults.set(listHeight, forKey: "listHeight")
    }

    static let minimumListHeight: Double = 140
    static let maximumListHeight: Double = 720

    // MARK: Innereien

    private let sampler = MemorySampler()
    private let cpuSampler = CPUSampler()
    private let gpuSampler = GPUSampler()
    private let powerSampler = PowerSampler()
    private let batterySampler = BatterySampler()
    /// Je Zeile eine eigene Erinnerung — siehe `SensorHold`.
    private var cpuTemperatureHold = SensorHold()
    private var gpuTemperatureHold = SensorHold()
    private var systemWattsHold = SensorHold()

    private let thermalSampler = ThermalSampler()
    private let frequencySampler = FrequencySampler()
    private var thermalTimer: Timer?
    private var tickCount = 0
    private var powerDirection = PowerDirection.Tracker()
    private let scanner = ProcessScanner()
    private let radar = LeakRadar()
    private let recorder = TimelineRecorder()
    private let notifier = Notifier()
    private let defaults = UserDefaults.standard

    private var pressureTimer: Timer?
    private var processTimer: Timer?
    private var isPopoverOpen = false
    private var lastPersist = Date.distantPast

    /// So viele Punkte hat das Diagramm, unabhängig vom eingestellten Rückblick.
    static let historyLength = 450
    /// Der Messtakt für alles, was in der Menüleiste steht.
    ///
    /// Bis v1.1 waren das vier Sekunden, ausdrücklich um Aufwachvorgänge zu sparen.
    /// Diese Abwägung hat der Owner umgedreht: gemessen wird jede Sekunde, weil die
    /// Punkte eine *aktuelle* Auslastung zeigen sollen und nicht einen bis zu vier
    /// Sekunden alten Stand. Den Preis dämpfen zwei Dinge — die Timer-Toleranz, mit
    /// der macOS den Wakeup an andere anhängen darf, und die Regel, dass ein Tick nur
    /// dann etwas zeichnen lässt, wenn sich eine Farbe wirklich geändert hat.
    /// Den Takt später „zur Optimierung" wieder zu verlängern, wäre das stille
    /// Zurückdrehen dieser Entscheidung.
    private let pressureInterval = Tuning.tickInterval
    /// Abstand der Diagrammpunkte: das Fenster auf 450 Punkte verteilt, aber nie
    /// dichter als gemessen wird. So bleiben Zeichenaufwand und Speicher gleich,
    /// egal ob 15 Minuten oder 4 Stunden eingestellt sind.
    private var historyPointInterval: TimeInterval {
        max(pressureInterval, historySpan.seconds / Double(Self.historyLength))
    }
    private let foregroundScanInterval: TimeInterval = 3
    /// Bei geschlossenem Fenster seltener, aber nicht zu selten: die Zeitreise kann nur
    /// zeigen, was auch aufgezeichnet wurde. Ein Scan kostet 4 ms, alle 30 Sekunden ist
    /// das nicht messbar.
    private let backgroundScanInterval: TimeInterval = 30
    /// So viele Punkte hat die Verlaufskurve in der Liste. Ein Punkt je Minute —
    /// die kleine Kurve zeigt also die letzten 40 Minuten, das große Diagramm beim
    /// Aufklappen dagegen den vollen Verlauf bis 24 Stunden. Deshalb sehen die
    /// beiden Kurven unterschiedlich aus.
    static let sparklineMinutes = 40

    /// Die Einstellungen hängen an der Bundle-ID. Nach der Umbenennung wäre die alte
    /// Ablage verwaist — Schutzliste, Abschnittszustände und Listenhöhe wären
    /// scheinbar weg. Deshalb einmalig die bekannten Schlüssel übernehmen; fremde
    /// Schlüssel bleiben unangetastet.
    private static func adoptLegacySettings() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "adoptedLegacySettings") else { return }
        defer { defaults.set(true, forKey: "adoptedLegacySettings") }

        guard let legacy = UserDefaults(suiteName: "de.rammonitor.app") else { return }
        for key in ["notifyOnPressure", "showEverything", "mergeByTeamID", "protectedGroups",
                    "sectionStart", "showDetails", "programsExpanded", "listHeight"] {
            guard defaults.object(forKey: key) == nil,
                  let value = legacy.object(forKey: key) else { continue }
            defaults.set(value, forKey: key)
        }
    }

    private init() {
        Self.adoptLegacySettings()

        notifyOnPressure = defaults.bool(forKey: "notifyOnPressure")
        showEverything = defaults.bool(forKey: "showEverything")
        mergeByTeamID = defaults.bool(forKey: "mergeByTeamID")
        protectedGroups = Set(defaults.stringArray(forKey: "protectedGroups") ?? [])
        // **Der Wunsch zählt, nicht der Zufall.** Vorher spiegelte der Schalter nur,
        // was das System gerade meldet — wer ihn einschaltete, während die Anmeldung
        // scheiterte (etwa weil zwei Kopien des Programms um die Kennung stritten),
        // fand ihn beim nächsten Start einfach wieder aus, ohne ein Wort. Jetzt wird
        // der Wunsch gespeichert und bei jedem Start erneut angewendet; erst wenn er
        // erfüllt ist, zeigt der Schalter an.
        launchAtLogin = defaults.object(forKey: "launchAtLogin") as? Bool
            ?? (SMAppService.mainApp.status == .enabled)
        sectionStart = SectionStart(rawValue: defaults.string(forKey: "sectionStart") ?? "") ?? .remember
        // Voreinstellung: alle drei. Eine leere gespeicherte Menge — etwa aus einer
        // von Hand bearbeiteten Ablage — würde das Programm unerreichbar machen und
        // wird deshalb wie „nichts gespeichert" behandelt.
        let storedDots = (defaults.array(forKey: "visibleDots") as? [String] ?? [])
            .compactMap(Metric.init(rawValue:))
        visibleDots = storedDots.isEmpty ? Set(Metric.dotMetrics) : Set(storedDots)
        // Die gespeicherte Reihenfolge wird nicht geglaubt, sondern geprüft:
        // Unbekanntes und Doppeltes fällt weg, Fehlendes kommt hinten an. Eine später
        // hinzukommende siebte Ansicht erscheint dadurch von selbst, statt an einer
        // alten Liste hängenzubleiben — und eine von Hand verdorbene Ablage kann keine
        // Ansicht verschwinden lassen.
        var order: [Metric] = []
        for metric in (defaults.array(forKey: "metricOrder") as? [String] ?? [])
            .compactMap(Metric.init(rawValue:)) where !order.contains(metric) {
            order.append(metric)
        }
        metricOrder = order + Metric.allCases.filter { !order.contains($0) }
        menuBarArrangement = defaults.stringArray(forKey: "menuBarArrangement") ?? []
        showWatts = defaults.object(forKey: "showWatts") as? Bool ?? true
        showBattery = defaults.object(forKey: "showBattery") as? Bool ?? true
        showTemperature = defaults.object(forKey: "showTemperature") as? Bool ?? true
        historySpan = HistorySpan(rawValue: defaults.integer(forKey: "historySpan")) ?? .min30
        // Beim allerersten Start: Programme offen, Details zu. Sobald jemand selbst
        // auf- oder zuklappt, wird der Wert geschrieben und gewinnt ab dann.
        showDetails = defaults.bool(forKey: "showDetails")
        programsExpanded = defaults.object(forKey: "programsExpanded") as? Bool ?? true
        listHeight = defaults.object(forKey: "listHeight") as? Double ?? 280
        metric = Metric(rawValue: defaults.string(forKey: "metric") ?? "") ?? .ram

        sample = sampler.sample()
        history = Self.loadHistory()
        recorder.load()
        notifier.activate()
        applyHistorySpan()
        // Den gespeicherten Autostart-Wunsch durchsetzen. Ein Programm, das nach einem
        // gescheiterten Versuch nie wieder fragt, wirkt wie eines, das nicht kann.
        if launchAtLogin { applyLaunchAtLogin() }
        start()
    }

    // MARK: Takt

    private func start() {
        pressureTimer = Timer.scheduledTimer(withTimeInterval: pressureInterval, repeats: true) { [weak self] _ in
            // Erst binden, dann übergeben: `self?` direkt im nebenläufigen Task ist
            // ein Zugriff auf eine veränderliche Größe und unter Swift 5.9 ein Fehler.
            guard let self else { return }
            Task { @MainActor in self.tickPressure() }
        }
        // Der Sekundentakt braucht keine Sekundengenauigkeit. Mit der Toleranz darf
        // macOS den Wakeup an einen ohnehin fälligen anhängen, was den Großteil der
        // Energiekosten des kürzeren Takts wieder einspart.
        pressureTimer?.tolerance = Tuning.tickTolerance
        // Der Akku meldet sich von selbst; abgefragt wird er nur bei offener Ansicht.
        batterySampler.start { [weak self] in
            guard let self else { return }
            self.battery = self.batterySampler.reading
            // Der Ladestand kommt allein aus diesen Meldungen — im Sekundentakt
            // abgefragt würde er nichts Neues sagen und nur Registry-Zugriffe kosten.
            self.updateBatteryReadout()
        }
        // Einmal von Hand: `start` füllt den Sampler, meldet sich aber erst wieder,
        // wenn sich etwas ändert — und bis der Ladestand um ein Prozent springt, kann
        // eine Viertelstunde vergehen. Ohne diese Zeile fehlte das Symbol so lange.
        battery = batterySampler.reading
        updateBatteryReadout()
        // Auch bei geschlossenem Fenster mitschreiben — sonst hätte der Leak-Radar
        // keinen Verlauf und könnte gar nichts erkennen.
        scheduleProcessTimer(interval: backgroundScanInterval)
        tickPressure()
        refreshProcesses()
    }

    private func scheduleProcessTimer(interval: TimeInterval) {
        processTimer?.invalidate()
        processTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.refreshProcesses() }
        }
    }

    private func tickPressure() {
        var fresh = sampler.sample()

        // Prozessor und Grafik im selben Takt — alle drei Kurven teilen sich damit
        // dieselben Zeitpunkte, und der Zeiger über dem Diagramm trifft immer einen
        // Messwert, egal welche Ansicht gerade gewählt ist.
        let cpuReading = cpuSampler.sample()
        let gpuReading = gpuSampler.sample()
        fresh.cpuPercent = cpuReading.usagePercent
        fresh.gpuPercent = gpuReading.utilization
        cpu = cpuReading
        gpu = gpuReading
        thermal = .fromThermal(ProcessInfo.processInfo.thermalState)

        // Spannung, Strom und die Registry des Akkus nur, solange jemand hinsieht:
        // sie stehen ausschließlich in der Energie-Ansicht. Die drei Leistungswerte
        // laufen immer mit, weil sie in die Menüleiste gehören.
        let showingEnergy = isPopoverOpen && (metric == .energy || metric == .battery)
        power = powerSampler.sample(detailed: showingEnergy)
        if showingEnergy {
            batterySampler.refresh()
            battery = batterySampler.reading
        }
        fresh.watts = power.systemTotal
        fresh.dcInWatts = power.dcIn
        // Der Ladestand kommt aus den Meldungen des Systems und steht deshalb auch bei
        // geschlossenem Fenster bereit — die Kurve hat damit keine Löcher.
        fresh.batteryPercent = battery.available ? battery.charge : nil
        fresh.cpuTemperature = thermalReading.cpuMax
        fresh.gpuTemperature = thermalReading.gpuMax
        fresh.thermal = thermal

        sample = fresh

        // Gemessen wird immer, aufgezeichnet nur im Punktabstand des Fensters.
        if history.last.map({ fresh.time.timeIntervalSince($0.time) >= historyPointInterval }) ?? true {
            history.append(fresh)
            trimHistory()
        }

        // Bei geschlossener Temperatur-Ansicht bleibt von den teuren Messungen nur die
        // Temperatur selbst übrig — zwei Zahlen für die Menüleiste. Die Aufschlüsselung
        // und der Takt stehen ausschließlich in jener Ansicht und werden deshalb auch
        // nur dort gemessen. Ist sie offen, misst ihr eigener, feinerer Takt beides,
        // und hier wäre es doppelt.
        tickCount += 1
        if thermalTimer == nil,
           tickCount % Tuning.temperatureEveryNTicks == 0 || !thermalReading.available {
            thermalReading = thermalSampler.sample()
            updateTemperatureReadout()
        }

        updateSmoothedReadings(cpu: cpuReading.usagePercent, gpu: gpuReading.utilization)
        updateMenuBar(ram: fresh.level)
        updateWatts()
        // Auch im Takt, nicht nur bei Systemmeldungen: der Ladestand selbst ändert
        // sich langsam, die Flussrichtung aber sofort — bleibt sie stehen, zeigt die
        // Batterie grün, während die Wattzeile daneben schon gelb meldet, dass der
        // Akku zuzahlt. Kostet nichts: beide Werte liegen längst vor.
        updateBatteryReadout()
        notifier.evaluate(
            level: fresh.level,
            topGroup: groups.first { $0.killable },
            enabled: notifyOnPressure
        )
    }

    // MARK: Die feine Aufzeichnung der Temperatur-Ansicht

    /// Startet oder beendet den zweiten Takt.
    ///
    /// Er läuft ausschließlich, solange die Temperatur-Ansicht offen ist, und beginnt
    /// bei jedem Öffnen mit leerem Diagramm — Owner-Vorgabe. Das ist auch das ehrlichere
    /// Bild: was zwischen zwei Sitzungen geschah, hat niemand gemessen, und eine Kurve,
    /// die über die Lücke hinwegzeichnet, behauptete es trotzdem.
    private func updateThermalTrace() {
        let wanted = isPopoverOpen && metric == .thermal
        guard wanted != (thermalTimer != nil) else { return }

        guard wanted else {
            thermalTimer?.invalidate()
            thermalTimer = nil
            // Der Takt wird jetzt nicht mehr gemessen. Ihn stehenzulassen hieße, eine
            // Minuten alte Zahl weiter als aktuell auszugeben.
            frequency = FrequencySampler.Reading()
            return
        }

        thermalTrace.removeAll()
        frequencySampler.reset()
        let timer = Timer(timeInterval: Tuning.thermalTraceInterval, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.tickThermal() }
        }
        // Ohne `.common` steht die Aufzeichnung still, solange jemand die Liste scrollt.
        RunLoop.main.add(timer, forMode: .common)
        thermalTimer = timer
        tickThermal()
    }

    private func tickThermal() {
        thermalReading = thermalSampler.sample(detailed: true)
        frequency = frequencySampler.sample()
        updateTemperatureReadout()

        let now = Date()
        thermalTrace.append(ThermalPoint(
            time: now,
            cpu: thermalReading.cpuMax,
            gpu: thermalReading.gpuMax,
            eGHz: frequency.eCluster,
            pGHz: frequency.pCluster,
            thermal: thermal
        ))
        let cutoff = now.addingTimeInterval(-Tuning.thermalTraceWindow)
        if let first = thermalTrace.first, first.time < cutoff {
            thermalTrace.removeAll { $0.time < cutoff }
        }
    }

    // MARK: Glättung und Bänder

    /// Die letzten Sekundenwerte, aus denen das Mittel entsteht. Bewusst klein: zwei
    /// Ticks sind ein Zwei-Sekunden-Fenster — ruhig genug gegen einzelne Ausreißer,
    /// schnell genug, dass ein echter Lastwechsel binnen ein bis zwei Sekunden ankommt.
    private var recentCPU: [Double] = []
    private var recentGPU: [Double] = []

    /// Was Kopfzahlen und Punktfarben zeigen: das Mittel der letzten beiden Ticks.
    /// Das **Diagramm** greift weiter auf `sample` zu und zeichnet die ungeglätteten
    /// Sekundenwerte — die Kurve soll die Wahrheit zeigen; nur die Anzeigen, die man
    /// abliest, sollen nicht zittern.
    @Published private(set) var displayCPU: Double = 0
    @Published private(set) var displayGPU: Double = 0

    private func updateSmoothedReadings(cpu: Double, gpu: Double) {
        func push(_ value: Double, into buffer: inout [Double]) -> Double {
            buffer.append(value)
            if buffer.count > Tuning.smoothingTicks { buffer.removeFirst() }
            return buffer.reduce(0, +) / Double(buffer.count)
        }
        displayCPU = push(cpu, into: &recentCPU)
        displayGPU = push(gpu, into: &recentGPU)
    }

    /// Der Wärmezustand fließt bewusst **nicht** mehr in die Menüleiste ein. Bis v1.1
    /// zeigte der eine Punkt `max(Druck, Wärme)`; jetzt sagen die Punkte „wie
    /// ausgelastet", und wie es dem Mac dabei geht, sagen die Thermal-Bänder hinter
    /// den Kurven im Fenster.
    private func updateMenuBar(ram: PressureLevel) {
        let next = DotColors(
            ram: ram,
            cpu: Band.level(for: displayCPU, current: menuBar.dots.cpu),
            gpu: Band.level(for: displayGPU, current: menuBar.dots.gpu)
        )
        // Nur bei echter Änderung zuweisen: im Leerlauf zeichnet die Menüleiste damit
        // gar nichts, obwohl jede Sekunde gemessen wird.
        if menuBar.dots != next {
            menuBar.dots = next
        }
    }

    private func updateBatteryReadout() {
        guard showBattery, battery.available else {
            if menuBar.battery != nil { menuBar.battery = nil }
            return
        }
        let next = BatteryReadout(
            charge: Int(battery.charge.rounded()),
            flow: powerDirection.flow(
                charging: battery.isCharging,
                onAC: battery.onAC,
                dcIn: power.dcIn ?? 0,
                systemTotal: power.systemTotal ?? 0
            )
        )
        if menuBar.battery != next { menuBar.battery = next }
    }

    /// **Ein Aussetzer ist keine Abwesenheit.** Jede Zeile hält ihren letzten guten Wert
    /// kurz fest; erst wenn beide dauerhaft schweigen, verschwindet das Item. Siehe
    /// `SensorHold`.
    private func updateTemperatureReadout() {
        guard showTemperature, thermalReading.available else {
            if menuBar.temperature != nil { menuBar.temperature = nil }
            return
        }
        let cpu = cpuTemperatureHold.update(thermalReading.cpuMax)
        let gpu = gpuTemperatureHold.update(thermalReading.gpuMax)
        guard cpu != nil || gpu != nil else {
            if menuBar.temperature != nil { menuBar.temperature = nil }
            return
        }
        let current = menuBar.temperature
        let next = TemperatureReadout(
            cpu: cpu.map { Watts.settle($0, shown: current?.cpu, deadband: Tuning.temperatureDeadband) },
            gpu: gpu.map { Watts.settle($0, shown: current?.gpu, deadband: Tuning.temperatureDeadband) }
        )
        if current != next { menuBar.temperature = next }
    }

    /// Die zwei Zahlen des Watt-Items. Gerundet wird in `Watts.settle`.
    /// Dieselbe Behandlung wie bei der Temperatur: ein einzelner misslungener Lesevorgang
    /// darf die Anzeige nicht entfernen.
    private func updateWatts() {
        guard showWatts, power.available,
              let system = systemWattsHold.update(power.systemTotal) else {
            if menuBar.watts != nil { menuBar.watts = nil }
            return
        }
        let dcIn = power.dcIn ?? 0
        let current = menuBar.watts
        let next = WattsReadout(
            dcIn: Watts.settle(dcIn, shown: current?.dcIn),
            systemTotal: Watts.settle(system, shown: current?.systemTotal)
        )
        if current != next { menuBar.watts = next }
    }

    func refreshProcesses() {
        // Systemprozesse kosten einen top-Aufruf im Hintergrund — nur erheben, wenn
        // eine Ansicht sie auch zeigt: die RAM-Liste per Einstellung, die CPU-Liste
        // immer, sobald das Fenster offen ist.
        let includeSystem = showEverything || (isPopoverOpen && metric == .cpu)
        let scanned = scanner.scan(includeSystem: includeSystem, mergeByTeamID: mergeByTeamID)
        groups = scanned
        // Wer nicht mehr in der Liste steht, ist beendet — und damit nicht mehr für
        // einen Hard Close vorgemerkt.
        if !forceArmed.isEmpty { forceArmed.formIntersection(Set(scanned.map(\.id))) }
        radar.record(scanned)
        recorder.record(scanned)
        // Ein festgehaltener Zeitpunkt bleibt stehen; nur die Kennzeichnung „beendet“
        // kann sich ändern, wenn inzwischen ein Programm verschwunden ist.
        if pinned { refreshTimeline() }

        var freshVerdicts: [String: LeakVerdict] = [:]
        var freshLines: [String: [Double]] = [:]
        var freshDetails: [String: [HistoryPoint]] = [:]
        for group in scanned {
            if let verdict = radar.verdict(for: group) { freshVerdicts[group.id] = verdict }
            if let line = normalisedHistory(for: group) { freshLines[group.id] = line }
            if expanded.contains(group.id) {
                freshDetails[group.id] = radar.history(for: group)
            }
        }
        verdicts = freshVerdicts
        sparklines = freshLines
        detailSeries = freshDetails
        updateRunaways(scanned)
        persistIfDue()
    }

    /// Dauerhaft hohe CPU ist das Gegenstück zum Speicherleck: nicht „wer ist gerade
    /// beschäftigt“ — das ist jeder Compiler —, sondern „wer kommt seit Minuten nicht
    /// zur Ruhe“. Ein Programm wird gemeldet, wenn es ununterbrochen mindestens einen
    /// vollen Kern auslastet, drei Minuten lang. Kurze Spitzen fallen durch das Raster,
    /// eine hängengebliebene Schleife nicht.
    private func updateRunaways(_ scanned: [AppGroup]) {
        let now = Date()
        var fresh: [String: TimeInterval] = [:]
        for group in scanned where group.killable {
            if group.cpu >= 95 {
                let since = highSince[group.id] ?? now
                highSince[group.id] = since
                let duration = now.timeIntervalSince(since)
                if duration >= 180 { fresh[group.id] = duration }
            } else {
                highSince.removeValue(forKey: group.id)
            }
        }
        if runaways != fresh { runaways = fresh }
    }

    /// Beide Aufzeichnungen einmal je Minute sichern. Nur beim regulären Beenden zu
    /// speichern reicht nicht: ein Abschuss, ein Absturz oder eine Abmeldung ließe die
    /// Zeitreise mit einer Lücke zurück — und das Hauptdiagramm käme von der Platte
    /// zurück, ohne dass es dazu Schnappschüsse gäbe.
    private func persistIfDue() {
        guard Date().timeIntervalSince(lastPersist) > 60 else { return }
        lastPersist = Date()
        Self.saveHistory(history)
        recorder.save()
    }

    /// Der jüngste Abschnitt des Verlaufs, auf 0…1 gestaucht. Der Maßstab ist die
    /// Gruppe selbst — die Kurve zeigt die Form des Verlaufs, nicht die absolute Größe.
    private func normalisedHistory(for group: AppGroup) -> [Double]? {
        let points = radar.history(for: group).suffix(Self.sparklineMinutes).map { Double($0.bytes) }
        guard points.count >= 3 else { return nil }
        guard let lowest = points.min(), let highest = points.max() else { return nil }

        let span = highest - lowest
        guard span > 0 else { return points.map { _ in 0.5 } }
        return points.map { ($0 - lowest) / span }
    }

    // MARK: Zeitreise

    /// Vorschau beim Zeigen auf das Diagramm. Ein festgehaltener Zeitpunkt hat Vorrang.
    func inspect(index: Int?) {
        // Die Zeitreise-Liste ist eine Speicheraufzeichnung; in den anderen
        // Ansichten zeigt das Überfahren nur die Werte im Kopf.
        guard metric == .ram else { return }
        guard !pinned, inspectedIndex != index else { return }
        inspectedIndex = index
        refreshTimeline()
    }

    /// Klick auf das Diagramm hält den Zeitpunkt fest, erneuter Klick löst ihn.
    func togglePin(at index: Int?) {
        guard metric == .ram else { return }
        if pinned {
            releaseTimeline()
        } else if let index {
            inspectedIndex = index
            pinned = true
            // Wer einen Zeitpunkt festhält, will die Liste sehen.
            programsExpanded = true
            refreshTimeline()
        }
    }

    func releaseTimeline() {
        pinned = false
        inspectedIndex = nil
        timeline = nil
    }

    private func refreshTimeline() {
        guard let index = inspectedIndex, history.indices.contains(index) else {
            timeline = nil
            return
        }
        timeline = recorder.state(
            at: history[index].time,
            liveIDs: Set(groups.map(\.id))
        )
    }

    /// Positionen der auffälligen Sprünge, umgerechnet auf Punkte des Diagramms.
    var eventMarkers: [(index: Int, event: TimelineEvent)] {
        guard !history.isEmpty else { return [] }
        return recorder.events.compactMap { event in
            var best = 0
            var smallest = Double.greatestFiniteMagnitude
            for (index, sample) in history.enumerated() {
                let distance = abs(sample.time.timeIntervalSince(event.time))
                if distance < smallest { smallest = distance; best = index }
            }
            // Nur markieren, wenn der Sprung wirklich im gezeigten Fenster liegt.
            return smallest <= 3 ? (best, event) : nil
        }
    }

    // MARK: Fenster

    func popoverOpened() {
        isPopoverOpen = true
        switch sectionStart {
        case .remember: break
        case .collapsed: programsExpanded = false
        case .expanded: programsExpanded = true
        }
        scheduleProcessTimer(interval: foregroundScanInterval)
        refreshProcesses()
        updateThermalTrace()
    }

    /// Übernimmt das eingestellte Fenster in alle drei Aufzeichnungen und wirft
    /// sofort weg, was jetzt zu alt ist.
    private func applyHistorySpan() {
        radar.retention = min(historySpan.seconds, LeakRadar.hardLimit)
        recorder.window = historySpan.seconds + 60
        recorder.minimumSpacing = historyPointInterval
        trimHistory()
        Self.saveHistory(history)
    }

    private func trimHistory() {
        let cutoff = Date().addingTimeInterval(-historySpan.seconds)
        history.removeAll { $0.time < cutoff }
        if history.count > Self.historyLength {
            history.removeFirst(history.count - Self.historyLength)
        }
    }

    // MARK: Verlauf des Systemspeichers auf der Platte

    /// Der Verlauf je Programm überlebte einen Neustart schon immer, der des
    /// Systemspeichers nicht — das Diagramm startete deshalb jedes Mal leer, während
    /// eine aufgeklappte Zeile bereits Stunden zeigte. Derselbe Ablageort, dieselbe
    /// Regel: rund 450 Punkte, unter 100 KB.
    private static var historyFile: URL {
        let support = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Headroom"
        return support.appendingPathComponent(name, isDirectory: true)
            .appendingPathComponent("pressure.json")
    }

    private static func loadHistory() -> [MemorySample] {
        guard let data = try? Data(contentsOf: historyFile),
              let samples = try? JSONDecoder().decode([MemorySample].self, from: data) else { return [] }
        return samples
    }

    private static func saveHistory(_ samples: [MemorySample]) {
        guard let data = try? JSONEncoder().encode(samples) else { return }
        try? data.write(to: historyFile, options: .atomic)
    }

    func popoverClosed() {
        isPopoverOpen = false
        updateThermalTrace()
        releaseTimeline()
        scheduleProcessTimer(interval: backgroundScanInterval)
        Self.saveHistory(history)
        recorder.save()
        radar.flush()
    }

    // MARK: Liste

    var visibleGroups: [AppGroup] {
        switch metric {
        case .ram:
            // Der Scanner sortiert bereits nach Größe; hier noch einmal, damit die
            // Reihenfolge nicht davon abhängt, dass jeder Weg dorthin sie beibehält.
            return (showEverything ? groups : groups.filter { !$0.isSystem })
                .sorted { $0.total > $1.total }
        case .cpu:
            // Systemprozesse gehören hier dazu — WindowServer und kernel_task sind
            // oft genau die Antwort auf „warum dreht der Lüfter“. Wer unter einem
            // halben Prozent liegt, ist Rauschen und macht die Liste nur lang.
            return groups.filter { $0.cpu >= 0.5 }.sorted { $0.cpu > $1.cpu }
        case .gpu, .energy, .battery, .thermal:
            // Weder Grafiklast noch Leistungsaufnahme gibt macOS je Prozess öffentlich
            // preis — es gäbe keine ehrliche Liste, also gibt es keine.
            return []
        }
    }

    /// Der obere Rand des Diagramms. Prozentwerte enden bei 100; Leistung hat keine
    /// solche Decke und bekommt das auf fünf Watt aufgerundete Fenstermaximum.
    var chartTop: Double {
        guard metric == .energy else { return 100 }
        let peak = history.compactMap(\.watts).max() ?? 0
        return max(5, (peak / 5).rounded(.up) * 5)
    }

    /// Wann der Akku beim jetzigen Ladestrom das Limit erreicht — in Minuten.
    ///
    /// `nil`, wenn die Frage sich nicht stellt: kein Akku, schon über dem Limit, oder es
    /// fließt gerade kein Ladestrom. Eine Vorhersage ohne Strom wäre geraten, und geraten
    /// wird hier nicht.
    ///
    /// Gerechnet wird über die **Kapazität**, nicht über Prozente je Minute: fehlende
    /// Prozent × Kapazität ergibt die fehlenden Milliamperestunden, geteilt durch den
    /// Strom ergibt das Stunden. Der Ladestrom fällt zum Ende hin ab, deshalb ist es
    /// eher zu optimistisch als zu genau — und deshalb steht „about" davor.
    func minutesToLimit(_ limit: Int) -> Int? {
        guard battery.available, battery.isCharging,
              let capacity = battery.maxCapacity, capacity > 0,
              let current = battery.amperage, current > 50
        else { return nil }
        let missing = Double(limit) - battery.charge
        guard missing > 0 else { return nil }
        let hours = (missing / 100 * Double(capacity)) / Double(current)
        return Int((hours * 60).rounded())
    }

    /// Anschlag je Cluster — die Taktkurven werden darauf bezogen.
    var clusterCeilings: (e: Double, p: Double) {
        (frequencySampler.eMaximum, frequencySampler.pMaximum)
    }

    /// Oberer Rand des Temperatur-Diagramms, aufgerundet auf zehn Grad.
    var traceTop: Double {
        let peak = thermalTrace.compactMap(\.cpu).max() ?? 0
        return max(80, (peak / 10).rounded(.up) * 10)
    }

    /// Wo die Temperaturskala **beginnt**.
    ///
    /// Ein Chip fällt nie unter Raumtemperatur. Eine Achse ab null verbraucht die
    /// unteren zwei Drittel für einen Bereich, den es nicht gibt, und drückt den
    /// interessanten Teil in einen Streifen am oberen Rand — die Kurve wurde dadurch
    /// zu einem Block. Ab 30 Grad benutzt sie die ganze Fläche.
    var traceFloor: Double { 30 }

    /// So hoch ist die Liste, wenn alles hineinpasst. Weiter zu ziehen hätte nur
    /// leere Fläche unter dem letzten Programm erzeugt.
    var naturalListHeight: Double {
        // Bewusst aus der RAM-Liste berechnet, egal welche Ansicht gerade gewählt
        // ist: die Region hat in allen drei Ansichten dieselbe Höhe, sonst springt
        // das Fenster bei jedem Wechsel — genau das Zittern, das auffiel.
        let rows = Double((showEverything ? groups : groups.filter { !$0.isSystem }).count) * 36
        let details = expanded.reduce(0.0) { total, id in
            guard let group = groups.first(where: { $0.id == id }) else { return total }
            let processes = group.processes.count > 1 ? Double(group.processes.count) * 18 : 0
            return total + 102 + processes
        }
        return max(rows + details, Self.minimumListHeight)
    }

    /// Die tatsächlich gezeigte Höhe: die gewünschte, aber nie mehr als nötig.
    var effectiveListHeight: Double { min(listHeight, naturalListHeight) }

    func isProtected(_ group: AppGroup) -> Bool { protectedGroups.contains(group.id) }

    func toggleProtection(_ group: AppGroup) {
        if protectedGroups.contains(group.id) {
            protectedGroups.remove(group.id)
        } else {
            protectedGroups.insert(group.id)
        }
    }

    func toggleExpansion(_ group: AppGroup) {
        // Die aufgeklappten Verläufe sind Speicherverläufe.
        guard metric == .ram else { return }
        if expanded.contains(group.id) {
            expanded.remove(group.id)
            detailSeries.removeValue(forKey: group.id)
        } else {
            expanded.insert(group.id)
            // Verlauf erst beim Aufklappen holen.
            detailSeries[group.id] = radar.history(for: group)
        }
    }

    func canTerminate(_ group: AppGroup) -> Bool {
        group.killable && !isProtected(group)
    }

    // MARK: Beenden

    /// Was „alle beenden“ trifft: genau die Zeilen, die in der Liste stehen.
    ///
    /// Vorher lief das über `groups`, also über den vollen Satz. Seit die
    /// Systemprozesse ins Modell kamen, sind darin auch die eigenen
    /// Hintergrunddienste — die Bestätigung sprach von 307 Programmen, während die
    /// Liste 22 zeigte. Fremde Prozesse waren nie in Gefahr (`killable` ist nur
    /// wahr für eigene), aber ein Knopf darf nichts anfassen, was niemand sieht.
    private var terminableGroups: [AppGroup] {
        visibleGroups.filter { canTerminate($0) }
    }

    var terminableCount: Int { terminableGroups.count }

    /// Beendet sie der Reihe nach — regulär, also mit der Möglichkeit für
    /// Sicherungsdialoge.
    func terminateAll() {
        for group in terminableGroups {
            scanner.terminate(group, style: .graceful)
        }
        scheduleRefresh()
    }

    /// Gruppen, für die bereits freundlich um Beenden gebeten wurde.
    ///
    /// Der nächste Druck auf denselben Knopf ist eine ausdrückliche Bestätigung für
    /// den harten Abschuss — siehe `terminate(_:forced:)`. Der verzögerte Check unten
    /// räumt den Status auf, falls das Programm inzwischen beendet wurde.
    @Published private(set) var forceArmed: Set<String> = []

    /// **Erst bitten, dann nachsehen.**
    ///
    /// Ein reguläres Beenden ist eine Bitte: die App darf noch fragen, ob gesichert
    /// werden soll, und manche fragen ewig oder hören gar nicht zu. Bisher endete es
    /// dann dort — der Knopf sah aus, als hätte er nichts getan.
    ///
    /// Der nächste Druck auf denselben Knopf zeigt den harten Weg ausdrücklich an.
    /// **Von selbst abgeschossen wird nichts** — das kostet ungesicherte Arbeit, und
    /// diese Entscheidung gehört dem Benutzer. Der spätere Check dient nur dazu, den
    /// Status aufzuräumen, wenn die normale Beendigung erfolgreich war.
    func terminate(_ group: AppGroup, forced: Bool) {
        guard canTerminate(group) else { return }
        let targets = group.processes.filter(\.killable).map(\.pid)
        scanner.terminate(group, style: forced ? .forced : .graceful)
        scheduleRefresh()

        guard !forced else { forceArmed.remove(group.id); return }
        // Sofort scharfstellen: der zweite Druck ist die bewusste Bestätigung für
        // SIGKILL. Die App bekommt trotzdem Zeit für Sicherungsdialoge; nur der Nutzer
        // entscheidet, ob er diese mit dem nächsten Druck übergeht.
        forceArmed.insert(group.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self else { return }
            // `kill(pid, 0)` tötet nichts — es fragt nur, ob es den Prozess noch gibt.
            let alive = targets.contains { kill($0, 0) == 0 }
            if alive { self.forceArmed.insert(group.id) } else { self.forceArmed.remove(group.id) }
        }
    }

    func terminate(_ entry: ProcessEntry, in group: AppGroup, forced: Bool) {
        guard !isProtected(group) else { return }
        scanner.terminate(entry, style: forced ? .forced : .graceful)
        scheduleRefresh()
        if forced {
            forceArmed.remove(group.id)
        } else {
            forceArmed.insert(group.id)
        }
    }

    /// Beendete Prozesse brauchen einen Moment, bis sie wirklich weg sind.
    private func scheduleRefresh() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            refreshProcesses()
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            refreshProcesses()
        }
    }

    // MARK: Anmeldeobjekt

    private func applyLaunchAtLogin() {
        do {
            if launchAtLogin {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            }
        } catch {
            // Die Anmeldung wurde abgelehnt. Der **Wunsch bleibt stehen** — Schalter wie
            // Ablage —, und beim nächsten Start wird es erneut versucht. Ihn hier
            // zurückzusetzen hieße doppelt verlieren: `didSet` überschriebe die Ablage,
            // und der Neuversuch beim Start entfiele gleich mit. Genau daran ist der
            // Schalter früher gescheitert — einmal abgelehnt, für immer aus.
            NSLog("Headroom: Autostart nicht anzumelden: \(error.localizedDescription)")
        }
    }

    func quit() {
        Self.saveHistory(history)
        recorder.save()
        radar.flush()
        NSApplication.shared.terminate(nil)
    }
}
