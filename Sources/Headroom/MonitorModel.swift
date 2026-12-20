import Foundation
import SwiftUI
import AppKit
import ServiceManagement

/// Die drei Seiten des Fensters.
enum Page { case main, settings, explanation }

/// Was das Fenster gerade zeigt. Alle drei teilen sich Diagramm-Zeitachse,
/// Gestaltung und — wo es sie gibt — die Programmliste.
enum Metric: String, CaseIterable, Identifiable {
    case ram, cpu, gpu, energy, battery, thermal, fans
    var id: String { rawValue }
    func showsBatteryDetails(available: Bool) -> Bool { self == .battery && available }
    var label: String {
        switch self {
        // „POWER" statt „ENERGY": angezeigt werden Watt, also eine Leistung.
        case .energy: return "POWER"
        // Kurz, weil sieben Segmente in 384 Punkte müssen.
        case .thermal: return "TEMP"
        default: return rawValue.uppercased()
        }
    }

    /// Die Metriken mit einem Punkt in der Menüleiste. Die Energie hat dort kein
    /// Ampelband — sie bekommt ein eigenes Item mit Zahlen, weil „viel Watt" für sich
    /// genommen weder gut noch schlecht ist.
    static let dotMetrics: [Metric] = [.ram, .cpu, .gpu]
}

enum TemperatureHistory {
    static func fillIfNeeded(_ fresh: inout MemorySample, historyDue: Bool,
                             showTemperature: Bool, thermalTimerActive: Bool,
                             sample: () -> ThermalSampler.Reading) {
        guard historyDue, !showTemperature, !thermalTimerActive else { return }
        let background = sample()
        fresh.cpuTemperature = background.cpuMax
        fresh.gpuTemperature = background.gpuMax
    }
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

    var pointInterval: TimeInterval {
        max(Tuning.tickInterval, seconds / Double(MonitorModel.historyLength))
    }

    func due(at time: Date, after last: Date?) -> Bool {
        guard let last else { return true }
        return time.timeIntervalSince(last) >= pointInterval
    }

    func trim(_ history: inout [MemorySample], at time: Date) {
        let cutoff = time.addingTimeInterval(-seconds)
        history.removeAll { $0.time < cutoff || $0.time > time }
        if history.count > MonitorModel.historyLength {
            history.removeFirst(history.count - MonitorModel.historyLength)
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

enum MenuBarSpacing: String {
    case item = "menuBarItemSpacing"
    case dot = "menuBarDotSpacing"

    var range: ClosedRange<Double> { self == .item ? 2...20 : 2...16 }
    var initial: Double { self == .item ? 5 : 2 }

    func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return initial }
        return min(range.upperBound, max(range.lowerBound, value.rounded()))
    }

    func load(from defaults: UserDefaults) -> Double {
        normalized(defaults.object(forKey: rawValue) as? Double ?? initial)
    }
}

/// Canonical fresh-install defaults loaded without ever overwriting existing user preferences.
struct FreshInstallDefaults: Equatable {
    static let historySpan: HistorySpan = .min60
    static let batteryHistorySpan: BatteryHistorySpan = .default
    static let visibleDots: Set<Metric> = Set(Metric.dotMetrics)
    static let showWatts = true
    static let showBattery = true
    static let showTemperature = false
    static let showFans = false
    static let dotGap: Double = MenuBarSpacing.dot.initial
    static let itemGap: Double = MenuBarSpacing.item.initial
    static let mergeByTeamID = true
    static let showDetails = true
    static let programsExpanded = true
    static let notifyOnPressure = false
    static let metricOrder: [Metric] = MetricPreferences.defaultOrder
    static let listHeight: Double = 280

    let historySpan: HistorySpan
    let batteryHistorySpan: BatteryHistorySpan
    let visibleDots: Set<Metric>
    let showWatts: Bool
    let showBattery: Bool
    let showTemperature: Bool
    let showFans: Bool
    let dotGap: Double
    let itemGap: Double
    let mergeByTeamID: Bool
    let showDetails: Bool
    let programsExpanded: Bool
    let notifyOnPressure: Bool
    let metricOrder: [Metric]
    let listHeights: [Metric: Double]

    @MainActor
    static func load(from defaults: UserDefaults) -> FreshInstallDefaults {
        let showWatts = defaults.object(forKey: "showWatts") as? Bool ?? Self.showWatts
        let showBattery = defaults.object(forKey: "showBattery") as? Bool ?? Self.showBattery
        let showTemperature = defaults.object(forKey: "showTemperature") as? Bool ?? Self.showTemperature
        let showFans = defaults.object(forKey: "showFans") as? Bool ?? Self.showFans
        let visibleDots = MonitorModel.loadVisibleDots(from: defaults)
        let metricOrder = MetricPreferences.loadOrder(from: defaults)
        let historySpan = HistorySpan(rawValue: defaults.integer(forKey: "historySpan")) ?? Self.historySpan
        let batteryHistorySpan = BatteryHistorySpan(rawValue: defaults.integer(forKey: "batteryHistorySpan"))
            ?? Self.batteryHistorySpan
        let listHeights = MonitorModel.loadListHeights(from: defaults)
        return FreshInstallDefaults(
            historySpan: historySpan,
            batteryHistorySpan: batteryHistorySpan,
            visibleDots: visibleDots,
            showWatts: showWatts,
            showBattery: showBattery,
            showTemperature: showTemperature,
            showFans: showFans,
            dotGap: MenuBarSpacing.dot.load(from: defaults),
            itemGap: MenuBarSpacing.item.load(from: defaults),
            mergeByTeamID: defaults.object(forKey: "mergeByTeamID") as? Bool ?? Self.mergeByTeamID,
            showDetails: defaults.object(forKey: "showDetails") as? Bool ?? Self.showDetails,
            programsExpanded: defaults.object(forKey: "programsExpanded") as? Bool ?? Self.programsExpanded,
            notifyOnPressure: defaults.object(forKey: "notifyOnPressure") as? Bool ?? Self.notifyOnPressure,
            metricOrder: metricOrder,
            listHeights: listHeights
        )
    }
}

enum SwapState: Equatable { case none, active }

struct SwapHold {
    private var lastActiveSwapTime: Date?
    private var lastActiveSwapFloor: Double = 0

    mutating func floor(rate: Double, at time: Date) -> Double {
        let mib: Double = 1024 * 1024
        if rate >= mib {
            lastActiveSwapTime = time
            lastActiveSwapFloor = rate >= 16 * mib ? 95 : 72
        } else if let lastActiveSwapTime,
                  !(0..<4).contains(time.timeIntervalSince(lastActiveSwapTime)) {
            self.lastActiveSwapTime = nil
            lastActiveSwapFloor = 0
        }
        return lastActiveSwapFloor
    }
}

struct DotColors: Equatable {
    var memory = 0
    var cpu = 0
    var gpu: Int? = nil
    var swap: SwapState = .none

    static func memoryAssessment(pressurePercent: Double, level: PressureLevel,
                                 activeFloor: Double) -> (memory: Int, swap: SwapState) {
        let kernelFloor: Double = level == .normal ? 0 : (level == .critical ? 95 : 72)
        let state: SwapState = activeFloor > 0 ? .active : .none
        return (intensity(max(kernelFloor, pressurePercent, activeFloor)), state)
    }

    static func intensity(_ percent: Double) -> Int {
        guard percent.isFinite else { return 0 }
        return Int(min(100, max(0, percent)).rounded())
    }
}

enum LoadScale {
    static func machine(_ percent: Double, cores: Int) -> Double {
        min(100, max(0, percent / Double(max(1, cores))))
    }
}

/// A stationary pointer must never transfer a second click to a different target.
struct QuitGuard {
    private var last: (id: String, point: CGPoint, time: TimeInterval)?
    private var moved = false

    mutating func pointerMoved(to point: CGPoint) {
        guard !moved, let last else { return }
        moved = hypot(point.x - last.point.x, point.y - last.point.y) >= 10
    }

    mutating func permits(_ id: String, at point: CGPoint, time: TimeInterval) -> Bool {
        if let last {
            let elapsed = time - last.time
            if elapsed < 0.6 { return false }
            pointerMoved(to: point)
            if last.id != id && !moved {
                return false
            }
        }
        moved = false
        last = (id, point, time)
        return true
    }
}

/// Die zwei Zahlen des Watt-Items, gerundet wie sie dort stehen.
struct WattsReadout: Equatable {
    /// Was das Netzteil liefert. Optional, weil ein einzelner ausgefallener SMC-Wert
    /// nicht als gemessene Null erscheinen darf.
    var dcIn: Int?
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
    @Published fileprivate(set) var fans: FanReadout?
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
    @Published var page: Page = .main {
        didSet {
            guard !suppressPageSideEffects else { return }
            syncChargeLimitVisibility()
            updateThermalPolling()
            updateProcessPolling()
            refreshFans()
            syncVisibilityGatedTracking(refreshIfActive: false)
            if page == .main, oldValue != .main, isPopoverOpen {
                refreshProcesses()
            }
        }
    }

    /// Gewählter Messwert, über Sitzungen hinweg gemerkt.
    @Published var metric: Metric {
        didSet {
            defaults.set(metric.rawValue, forKey: "metric")
            syncListHeightForActiveMetric()
            syncChargeLimitVisibility()
            releaseTimeline()
            updateThermalPolling()
            refreshFans()
            if isMainSurfaceVisible {
                syncVisibilityGatedTracking(refreshIfActive: false)
                refreshProcesses()
            } else {
                updateVisibleGroups(from: groups)
                syncVisibilityGatedTracking(refreshIfActive: false)
            }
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
    private(set) var chargeHistory = ChargeHistory()
    /// In-memory 450-slot activity ring for CPU, GPU, and Power hover/pin inspection.
    private(set) var activityHistory = ActivityHistory()
    /// Selected Battery chart timeframe (default 24h), persisted across launches.
    @Published var batteryHistorySpan: BatteryHistorySpan {
        didSet { defaults.set(batteryHistorySpan.rawValue, forKey: "batteryHistorySpan") }
    }
    private static var chargeFile: URL {
        historyFile.deletingLastPathComponent().appendingPathComponent("battery.json")
    }

    let chargeLimit = ChargeLimitController()
    @Published private(set) var battery = BatterySampler.Reading() {
        didSet {
            chargeLimit.updateBattery(battery)
            if oldValue.available != battery.available { syncChargeLimitVisibility() }
        }
    }

    private func syncChargeLimitVisibility() {
        chargeLimit.setVisible(isShowingBatteryDetails)
    }

    /// Chiptemperatur. Bei geschlossener Ansicht knapp und im Sekundentakt, bei
    /// offener ausführlich und doppelt so oft — siehe `updateThermalPolling`.
    @Published private(set) var thermalReading = ThermalSampler.Reading()
    /// Mittlerer Takt beider Cluster. Aus IOReport, siehe `FrequencySampler`. Wird
    /// **nur** bei offener Temperatur-Ansicht gemessen und ist sonst leer: er steht
    /// nirgends sonst, und eine stehengebliebene Zahl wäre schlechter als keine.
    @Published private(set) var frequency = FrequencySampler.Reading()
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
    /// Der betrachtete Moment als **Zeitpunkt**, nicht als Position im Verlauf. Ein
    /// Index wanderte mit jedem neuen Messpunkt um eine Stelle weiter, sobald der
    /// Verlauf voll war — ein festgehaltener Moment lief langsam in die Gegenwart.
    private var inspectedTime: Date?

    /// Wo der festgehaltene Moment gerade im Verlauf steht. Das Diagramm zeichnet
    /// seine Markierung daran, der Kopf liest seine Zahlen dort.
    var pinnedIndex: Int? {
        guard pinned, let time = inspectedTime else { return nil }
        return history.lastIndex { $0.time <= time }
    }

    // MARK: Einstellungen

    @Published var notifyOnPressure: Bool {
        didSet {
            defaults.set(notifyOnPressure, forKey: "notifyOnPressure")
            // Erst fragen, wenn jemand die Mitteilungen will — vorher kam die
            // Systemabfrage bei jedem Start, für eine Funktion, die aus war.
            if notifyOnPressure { notifier.requestAuthorization() } else { notificationProblem = nil }
        }
    }
    /// Warum trotz eingeschaltetem Schalter nichts ankommen wird — `nil`, wenn nichts
    /// dagegen spricht. Vorher stand der Schalter auf „an“, während macOS jede
    /// Mitteilung verwarf, und niemand erfuhr es.
    @Published private(set) var notificationProblem: String?

    /// Fragt den Systemzustand neu ab — beim Öffnen der Einstellungen, nicht im Takt.
    func refreshNotificationStatus() {
        guard notifyOnPressure else { return }
        notifier.refreshStatus()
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
        didSet {
            let normalized = MetricPreferences.normalizedOrder(metricOrder)
            if normalized != metricOrder { metricOrder = normalized; return }
            MetricPreferences.saveOrder(normalized, to: defaults)
        }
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

    static func loadVisibleDots(from defaults: UserDefaults) -> Set<Metric> {
        let rawStored = defaults.stringArray(forKey: "visibleDots")
        let stored = rawStored ?? []
        var dots = Set(stored.compactMap(Metric.init(rawValue:))).intersection(Metric.dotMetrics)
        let migrating = defaults.integer(forKey: "dotSchemaVersion") < 2
        let hasOtherEnabledReadout: Bool = {
            let watts = defaults.object(forKey: "showWatts") as? Bool ?? FreshInstallDefaults.showWatts
            let battery = defaults.object(forKey: "showBattery") as? Bool ?? FreshInstallDefaults.showBattery
            let temp = defaults.object(forKey: "showTemperature") as? Bool ?? FreshInstallDefaults.showTemperature
            let fans = defaults.object(forKey: "showFans") as? Bool ?? FreshInstallDefaults.showFans
            return watts || battery || temp || fans
        }()
        let explicitlyEmpty = !migrating && rawStored != nil && stored.isEmpty && hasOtherEnabledReadout
        if !explicitlyEmpty && (dots.isEmpty || (migrating && dots == [.ram, .cpu])) {
            dots = Set(Metric.dotMetrics)
        }
        if migrating {
            defaults.set(Metric.dotMetrics.filter(dots.contains).map(\.rawValue), forKey: "visibleDots")
            defaults.set(2, forKey: "dotSchemaVersion")
        }
        return dots
    }

    @Published var menuBarItemSpacing: Double {
        didSet {
            let value = MenuBarSpacing.item.normalized(menuBarItemSpacing)
            if value != menuBarItemSpacing { menuBarItemSpacing = value }
            defaults.set(value, forKey: MenuBarSpacing.item.rawValue)
        }
    }

    @Published var menuBarDotSpacing: Double {
        didSet {
            let value = MenuBarSpacing.dot.normalized(menuBarDotSpacing)
            if value != menuBarDotSpacing { menuBarDotSpacing = value }
            defaults.set(value, forKey: MenuBarSpacing.dot.rawValue)
        }
    }

    /// Die Watt-Anzeige in der Menüleiste.
    @Published var showWatts: Bool {
        didSet { defaults.set(showWatts, forKey: "showWatts") }
    }
    @Published var showFans: Bool {
        didSet {
            defaults.set(showFans, forKey: "showFans")
            refreshFans()
        }
    }

    private let fanTachometers = FanTachometers()
    private var nextFanPointStartsSegment = true
    @Published private(set) var currentFanReading: FanReading?
    var fanHistory: [FanReading] { history.map(\.fanReading) }
    var fanCapabilities: [FanCapabilities] { currentFanReading?.capabilities ?? fanTachometers.capabilities }
    var fanControlPolicy: FanControlPolicy { FanControlSafetyGate.controlPolicy }

    private func refreshFans(at time: Date = Date(), historyDue: Bool = false) {
        let live = isMeasuringFansLive
        if let reading = fanTachometers.refresh(at: time, current: currentFanReading,
                                               historyDue: historyDue, live: live) {
            currentFanReading = reading
        }
        let next = showFans ? currentFanReading?.readout : nil
        if menuBar.fans != next { menuBar.fans = next }
    }

    /// Die Temperatur in der Menüleiste.
    @Published var showTemperature: Bool {
        didSet {
            defaults.set(showTemperature, forKey: "showTemperature")
            // Gleich einmal messen, sonst erschiene das Item erst mit dem nächsten
            // Temperatur-Tick.
            if showTemperature, thermalTimer == nil { thermalReading = thermalSampler.sample() }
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
    /// Höhe der Programmliste für die aktuell aktive Ansicht, per Griff am unteren Rand
    /// zu ziehen. Bewusst ohne persistierendes `didSet`: während des Ziehens ändert sie
    /// sich mit jedem Bild, und gesichert wird erst am Ende über `persistListHeight()`.
    @Published var listHeight: Double {
        didSet {
            guard !syncingListHeight else { return }
            let clamped = Self.clampListHeight(listHeight)
            if clamped != listHeight {
                syncingListHeight = true
                listHeight = clamped
                syncingListHeight = false
            }
            metricListHeights[metric] = clamped
        }
    }

    @Published private(set) var metricListHeights: [Metric: Double]
    private var syncingListHeight = false

    static func clampListHeight(_ value: Double) -> Double {
        guard value.isFinite else { return FreshInstallDefaults.listHeight }
        return min(maximumListHeight, max(minimumListHeight, value))
    }

    static func loadListHeights(from defaults: UserDefaults) -> [Metric: Double] {
        var heights: [Metric: Double] = [:]
        if let stored = defaults.dictionary(forKey: "listHeightsByMetric") as? [String: Double] {
            for (raw, value) in stored {
                if let metric = Metric(rawValue: raw) {
                    heights[metric] = clampListHeight(value)
                }
            }
        }
        if heights[.ram] == nil, let legacy = defaults.object(forKey: "listHeight") as? Double {
            heights[.ram] = clampListHeight(legacy)
        }
        return heights
    }

    func listHeight(for target: Metric) -> Double {
        metricListHeights[target] ?? FreshInstallDefaults.listHeight
    }

    func setListHeight(_ height: Double, for target: Metric) {
        let clamped = Self.clampListHeight(height)
        metricListHeights[target] = clamped
        if target == metric && listHeight != clamped {
            syncingListHeight = true
            listHeight = clamped
            syncingListHeight = false
        }
    }

    private func syncListHeightForActiveMetric() {
        let target = listHeight(for: metric)
        guard listHeight != target else { return }
        syncingListHeight = true
        listHeight = target
        syncingListHeight = false
    }

    func persistListHeight() {
        metricListHeights[metric] = Self.clampListHeight(listHeight)
        var encoded: [String: Double] = [:]
        for (key, value) in metricListHeights {
            encoded[key.rawValue] = value
        }
        defaults.set(encoded, forKey: "listHeightsByMetric")
        defaults.set(listHeight(for: .ram), forKey: "listHeight")
    }

    static let minimumListHeight: Double = 140
    static let maximumListHeight: Double = 720

    // MARK: Innereien

    private let sampler = MemorySampler()
    private let cpuSampler = CPUSampler()
    private let gpuSampler = GPUSampler()
    private let powerSampler: PowerSampler
    private let batterySampler = BatterySampler()
    /// Je Zeile eine eigene Erinnerung — siehe `SensorHold`.
    private var cpuTemperatureHold = SensorHold()
    private var gpuTemperatureHold = SensorHold()
    private var systemWattsHold = SensorHold()
    private var dcInWattsHold = SensorHold()
    private var batteryChargeHold = SensorHold()

    private let thermalSampler: ThermalSampler
    private let frequencySampler = FrequencySampler()
    private var thermalTimer: Timer?
    private var tickCount = 0
    private var powerDirection = PowerDirection.Tracker()
    private let scanner = ProcessScanner()
    private var wakeObserver: NSObjectProtocol?
    @Published private(set) var processPower = ProcessPowerSnapshot()
    @Published private(set) var gpuActivity = GPUActivitySnapshot()
    private(set) var processScanCount = 0
    private var lastProcessScanGeneration: UInt64 = 0
    private var lastRecordedCPUGeneration: UInt64 = 0
    private var lastSuccessfulProcessScanAt: Date?
    private var suppressPageSideEffects = false

    // MARK: Centralized Demand Visibility

    var isMainSurfaceVisible: Bool { isPopoverOpen && page == .main }

    func isShowingMetric(_ target: Metric) -> Bool {
        isMainSurfaceVisible && metric == target
    }

    var isMeasuringProcessPower: Bool { isShowingMetric(.energy) }
    var isMeasuringGPUActivity: Bool { isShowingMetric(.gpu) || isShowingMetric(.energy) }
    var isMeasuringThermalLive: Bool { isShowingMetric(.thermal) }
    var isThermalTimerActive: Bool { thermalTimer != nil }
    var isShowingBatteryDetails: Bool { isMainSurfaceVisible && metric.showsBatteryDetails(available: battery.available) }
    var isShowingEnergyOrBattery: Bool { isMainSurfaceVisible && (metric == .energy || metric == .battery) }
    var isMeasuringFansLive: Bool { showFans || isShowingMetric(.fans) }
    var needsSystemProcesses: Bool { showEverything || isShowingMetric(.cpu) }

    func overrideProcessPowerForSnapshots(_ snapshot: ProcessPowerSnapshot) {
        processPower = snapshot
    }

    func overrideGPUActivityForSnapshots(_ snapshot: GPUActivitySnapshot) {
        gpuActivity = snapshot
    }

    private func resetProcessPowerTracking(rescanIfVisible: Bool = false) {
        scanner.resetEnergyTracking()
        if rescanIfVisible && isMeasuringProcessPower {
            refreshProcesses()
        } else if processPower.status != .inactive || !processPower.rows.isEmpty {
            processPower = ProcessPowerSnapshot()
        }
    }

    private func resetGPUActivityTracking() {
        if gpuActivity.status != .inactive || !gpuActivity.groups.isEmpty || !gpuActivity.nanoseconds.isEmpty {
            gpuActivity = GPUActivitySnapshot()
        }
    }

    private func syncVisibilityGatedTracking(refreshIfActive: Bool = false) {
        if !isMeasuringProcessPower {
            resetProcessPowerTracking()
        }
        if !isMeasuringGPUActivity {
            resetGPUActivityTracking()
        }
        if refreshIfActive && (isMeasuringProcessPower || isMeasuringGPUActivity) {
            refreshProcesses()
        }
    }

    private let radar = LeakRadar()
    private let recorder = TimelineRecorder()
    private let notifier = Notifier()
    private let defaults = UserDefaults.standard

    private var pressureTimer: Timer?
    private var processTimer: Timer?
    private var isPopoverOpen = false
    /// Menü-Popup und schwebendes Fenster können beim Übergeben kurz gleichzeitig
    /// existieren. Ein Zähler hält ihren Lebenszyklus ausgeglichen.
    private var openSurfaceCount = 0
    private var lastPersist = Date.distantPast

    /// So viele Punkte hat das Diagramm, unabhängig vom eingestellten Rückblick.
    nonisolated static let historyLength = 450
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
    var historyPointInterval: TimeInterval {
        historySpan.pointInterval
    }
    private let foregroundScanInterval: TimeInterval = 3
    /// Bei geschlossenem Fenster seltener, aber nicht zu selten: die Zeitreise kann nur
    /// zeigen, was auch aufgezeichnet wurde. Ein Scan kostet 4 ms, alle 30 Sekunden ist
    /// das nicht messbar.
    private let backgroundScanInterval: TimeInterval = 30
    /// So viele Punkte hat die Verlaufskurve in der Liste. Ein Punkt je Minute —
    /// die kleine Kurve zeigt also die letzten 40 Minuten, das große Diagramm beim
    /// Aufklappen dagegen den vollen Verlauf bis vier Stunden. Deshalb sehen die
    /// beiden Kurven unterschiedlich aus.
    static let sparklineMinutes = 40

    /// Wie weit die kleine Kurve tatsächlich zurückreicht: 40 Minuten, oder weniger,
    /// wenn das eingestellte Fenster kürzer ist.
    var sparklineSpanMinutes: Int { min(Self.sparklineMinutes, historySpan.rawValue) }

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
        // Leistung und Temperatur sprechen mit demselben SMC-Kanal. Zwei nahezu
        // identische Verbindungen samt doppeltem Parser brachten keinen Parallelitäts-
        // gewinn — alle Messungen laufen ohnehin geordnet auf dem Haupt-Actor.
        let sharedSMC = SMCReader()
        powerSampler = PowerSampler(smc: sharedSMC)
        thermalSampler = ThermalSampler(smc: sharedSMC)

        Self.adoptLegacySettings()

        let loaded = FreshInstallDefaults.load(from: defaults)
        notifyOnPressure = loaded.notifyOnPressure
        showEverything = defaults.bool(forKey: "showEverything")
        mergeByTeamID = loaded.mergeByTeamID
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
        visibleDots = loaded.visibleDots
        menuBarItemSpacing = loaded.itemGap
        menuBarDotSpacing = loaded.dotGap
        metricOrder = loaded.metricOrder
        showWatts = loaded.showWatts
        showBattery = loaded.showBattery
        showFans = loaded.showFans
        showTemperature = loaded.showTemperature
        historySpan = loaded.historySpan
        batteryHistorySpan = loaded.batteryHistorySpan
        showDetails = loaded.showDetails
        programsExpanded = loaded.programsExpanded
        let initialMetric = Metric(rawValue: defaults.string(forKey: "metric") ?? "") ?? .ram
        metric = initialMetric
        metricListHeights = loaded.listHeights
        listHeight = loaded.listHeights[initialMetric] ?? FreshInstallDefaults.listHeight

        sample = sampler.sample()
        history = Self.loadHistory()
        chargeHistory.restore(file: Self.chargeFile, history: history)
        recorder.load()
        notifier.onProblem = { [weak self] problem in self?.notificationProblem = problem }
        notifier.activate()
        if notifyOnPressure { notifier.requestAuthorization() }
        scanner.onTeamIDsResolved = { [weak self] in self?.refreshProcesses() }
        applyHistorySpan()
        // Den gespeicherten Autostart-Wunsch durchsetzen. Ein Programm, das nach einem
        // gescheiterten Versuch nie wieder fragt, wirkt wie eines, das nicht kann.
        if launchAtLogin { applyLaunchAtLogin() }
        start()
    }

    // MARK: Takt

    private func start() {
        // Die Systemlaufzeit zählt Schlaf nicht mit. Kein Messfenster über
        // den Ruhezustand hinweg auswerten, selbst bei kurzem Zeitabstand.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.fanTachometers.reset()
                self.nextFanPointStartsSegment = true
                self.currentFanReading = nil
                self.refreshFans()
                self.resetGPUActivityTracking()
                self.resetProcessPowerTracking(rescanIfVisible: true)
            }
        }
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
        chargeLimit.updateBattery(battery)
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
        // Preserve previous valid GPU reading in chart history instead of fabricating 0% on a failed read.
        fresh.gpuPercent = gpuReading.devicePercent ?? (gpu.available ? gpu.utilization : 0)
        cpu = cpuReading
        gpu = gpuReading
        thermal = .fromThermal(ProcessInfo.processInfo.thermalState)

        // Spannung, Strom und die Registry des Akkus nur, solange jemand hinsieht:
        // sie stehen ausschließlich in der Energie-Ansicht. Die drei Leistungswerte
        // laufen immer mit, weil sie in die Menüleiste gehören.
        let showingEnergy = isShowingEnergyOrBattery
        power = powerSampler.sample(detailed: showingEnergy)
        if showingEnergy {
            batterySampler.refresh()
            battery = batterySampler.reading
        }

        // Die Temperatur gehört in denselben Schnappschuss. Früher wurde sie erst
        // nach dem Anhängen an `history` gelesen; die Temperaturkurve hinkte dadurch
        // bei geschlossenem Fenster immer genau einen Tick hinterher.
        tickCount += 1
        // Ohne Live-Ansicht und Menüleistenwert erst am nächsten Verlaufspunkt messen.
        let measuresTemperature = thermalTimer != nil || showTemperature
        if thermalTimer == nil, showTemperature,
           tickCount % Tuning.temperatureEveryNTicks == 0 || !thermalReading.available {
            thermalReading = thermalSampler.sample()
            updateTemperatureReadout()
        }

        fresh.watts = power.systemTotal
        fresh.dcInWatts = power.dcIn
        // Der Ladestand kommt aus den Meldungen des Systems und steht deshalb auch bei
        // geschlossenem Fenster bereit — die Kurve hat damit keine Löcher.
        fresh.batteryPercent = battery.charge
        chargeHistory.record(battery.charge, at: fresh.time)
        // Nur Gemessenes aufzeichnen; ein stehengebliebener Wert wäre eine erfundene Kurve.
        fresh.cpuTemperature = measuresTemperature ? thermalReading.cpuMax : nil
        fresh.gpuTemperature = measuresTemperature ? thermalReading.gpuMax : nil
        fresh.thermal = thermal

        // **Uhr zurückgestellt:** was jetzt in der Zukunft läge, fällt weg. Sonst stünde
        // das Diagramm still, bis die Uhr den alten Stand wieder eingeholt hat.
        if let last = history.last, fresh.time < last.time {
            history.removeAll { $0.time > fresh.time }
            nextFanPointStartsSegment = true
            lastPersist = .distantPast
            if let inspectedTime, inspectedTime > fresh.time { releaseTimeline() }
        }
        // Gemessen wird immer, aufgezeichnet nur im Punktabstand des Fensters — und nie
        // die erste Prozessormessung, die mangels Vorwert eine erfundene Null ist.
        let historyDue = cpuReading.measured && historySpan.due(at: fresh.time, after: history.last?.time)
        refreshFans(at: fresh.time, historyDue: historyDue)
        if historyDue {
            TemperatureHistory.fillIfNeeded(&fresh, historyDue: historyDue,
                                            showTemperature: showTemperature,
                                            thermalTimerActive: thermalTimer != nil) {
                thermalSampler.sample()
            }
            fresh.fan1RPM = currentFanReading?.first
            fresh.fan2RPM = currentFanReading?.second
            fresh.fanBreakBefore = nextFanPointStartsSegment ? true : nil
            nextFanPointStartsSegment = false
            history.append(fresh)
            let hasFreshCPUObservation: Bool = {
                guard scanner.lastScanError == nil,
                      lastProcessScanGeneration > lastRecordedCPUGeneration,
                      let scanAt = lastSuccessfulProcessScanAt,
                      abs(fresh.time.timeIntervalSince(scanAt)) <= max(historyPointInterval, foregroundScanInterval)
                else { return false }
                return true
            }()
            if hasFreshCPUObservation {
                lastRecordedCPUGeneration = lastProcessScanGeneration
            }
            activityHistory.record(
                at: fresh.time,
                cpu: hasFreshCPUObservation ? groups.filter { $0.cpu >= 0.5 } : nil,
                gpu: isMeasuringGPUActivity ? gpuActivity : nil,
                power: isMeasuringProcessPower ? processPower : nil
            )
            trimHistory(at: fresh.time)
        }
        sample = fresh

        // Bei geschlossener Temperatur-Ansicht bleibt von den teuren Messungen nur die
        // Temperatur selbst übrig — für Verlauf und Menüleiste. Die Aufschlüsselung
        // und der Takt stehen ausschließlich in jener Ansicht und werden deshalb auch
        // nur dort gemessen. Ist sie offen, misst ihr eigener, feinerer Takt beides,
        // und hier wäre es doppelt.
        if cpuReading.measured {
            updateSmoothedReadings(cpu: cpuReading.usagePercent, gpu: gpuReading.devicePercent)
        }
        updateMenuBar(ram: fresh.level)
        updateWatts()
        // Auch im Takt, nicht nur bei Systemmeldungen: der Ladestand selbst ändert
        // sich langsam, die Flussrichtung aber sofort — bleibt sie stehen, zeigt die
        // Batterie grün, während die Wattzeile daneben schon gelb meldet, dass der
        // Akku zuzahlt. Kostet nichts: beide Werte liegen längst vor.
        updateBatteryReadout()
        // Die Mitteilung nennt ehrlich den größten Verbraucher, bietet „Quit“ aber nur
        // an, wenn dieselbe Zeile im Fenster einen aktiven Knopf hätte — also nicht für
        // Geschütztes und nicht für ausgeblendete Hintergrunddienste.
        let top = groups.first { $0.killable }
        notifier.evaluate(
            level: fresh.level,
            topGroup: top,
            quittable: top.map { canTerminate($0) && (showEverything || !$0.isSystem) } ?? false,
            enabled: notifyOnPressure
        )
    }

    // MARK: Live-Messung der Temperatur-Ansicht

    /// Der schnelle Takt versorgt ausschließlich die sichtbare Temperatur-Ansicht
    /// auf der Hauptseite und stoppt sofort auf versteckten Seiten (Settings/Help)
    /// oder beim Schließen des Fensters.
    private func updateThermalPolling() {
        let wanted = isMeasuringThermalLive
        guard wanted != (thermalTimer != nil) else { return }

        guard wanted else {
            thermalTimer?.invalidate()
            thermalTimer = nil
            // Der Takt wird jetzt nicht mehr gemessen. Ihn stehenzulassen hieße, eine
            // Minuten alte Zahl weiter als aktuell auszugeben.
            frequency = FrequencySampler.Reading()
            return
        }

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
        guard isMeasuringThermalLive else {
            updateThermalPolling()
            return
        }
        thermalReading = thermalSampler.sample(detailed: true)
        frequency = frequencySampler.sample()
        updateTemperatureReadout()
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
    var gpuPercentAvailable: Bool { gpu.devicePercent != nil }

    private func updateSmoothedReadings(cpu: Double, gpu: Double?) {
        func push(_ value: Double, into buffer: inout [Double]) -> Double {
            buffer.append(value)
            if buffer.count > Tuning.smoothingTicks { buffer.removeFirst() }
            return buffer.reduce(0, +) / Double(buffer.count)
        }
        displayCPU = push(cpu, into: &recentCPU)
        if let gpu {
            displayGPU = push(gpu, into: &recentGPU)
        }
    }

    /// Der Wärmezustand fließt bewusst **nicht** mehr in die Menüleiste ein. Bis v1.1
    /// zeigte der eine Punkt `max(Druck, Wärme)`; jetzt sagen die Punkte „wie
    /// ausgelastet", und wie es dem Mac dabei geht, sagen die Thermal-Bänder hinter
    /// den Kurven im Fenster.
    private var swapHold = SwapHold()

    private func updateMenuBar(ram: PressureLevel) {
        let floor = swapHold.floor(rate: sample.swapRate, at: sample.time)
        let pressurePercent = sample.vmAvailable ? sample.pressurePercent : 0
        let assessment = DotColors.memoryAssessment(pressurePercent: pressurePercent, level: ram,
                                                    activeFloor: floor)
        let next = DotColors(memory: assessment.memory,
                             cpu: DotColors.intensity(displayCPU),
                             gpu: gpu.devicePercent != nil ? DotColors.intensity(displayGPU) : nil,
                             swap: assessment.swap)
        if menuBar.dots != next {
            menuBar.dots = next
        }
    }

    private func updateBatteryReadout() {
        guard showBattery, battery.available,
              let charge = batteryChargeHold.update(battery.charge) else {
            if menuBar.battery != nil { menuBar.battery = nil }
            return
        }
        let next = BatteryReadout(
            charge: Int(charge.rounded()),
            flow: powerDirection.flow(
                charging: battery.isCharging,
                onAC: battery.onAC,
                dcIn: power.dcIn,
                systemTotal: power.systemTotal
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
        // `power.available` fällt bei einem einzigen misslungenen PSTR-Read bereits
        // auf false. Der Hold soll genau diesen Aussetzer überbrücken, deshalb darf
        // die Verfügbarkeitsmarke ihn hier nicht vorzeitig umgehen.
        guard showWatts, let system = systemWattsHold.update(power.systemTotal) else {
            if menuBar.watts != nil { menuBar.watts = nil }
            return
        }
        let dcIn = dcInWattsHold.update(power.dcIn)
        let current = menuBar.watts
        let next = WattsReadout(
            dcIn: dcIn.map { Watts.settle($0, shown: current?.dcIn) },
            systemTotal: Watts.settle(system, shown: current?.systemTotal)
        )
        if current != next { menuBar.watts = next }
    }

    /// Unter welchen Bedingungen gruppiert wurde. Schnappschüsse aus verschiedenen
    /// Kontexten sind nicht vergleichbar.
    private var groupingContext: String {
        "system:\(needsSystemProcesses)-team:\(mergeByTeamID)"
    }

    private var radarContext: String { "team:\(mergeByTeamID)" }

    private func updateVisibleGroups(from scanned: [AppGroup]) {
        switch metric {
        case .ram: visibleGroups = showEverything ? scanned : scanned.filter { !$0.isSystem }
        case .cpu: visibleGroups = scanned.filter { $0.cpu >= 0.5 }.sorted { $0.cpu > $1.cpu }
        default: visibleGroups = []
        }
    }

    private func updateProcessPolling() {
        scheduleProcessTimer(interval: isMainSurfaceVisible ? foregroundScanInterval : backgroundScanInterval)
    }

    func refreshProcesses() {
        processScanCount += 1
        // Systemprozesse kosten einen top-Aufruf im Hintergrund — nur erheben, wenn
        // eine Ansicht sie auch zeigt: die RAM-Liste per Einstellung, die CPU-Liste
        // immer, sobald das Fenster offen ist.
        let includeSystem = needsSystemProcesses
        let foreground = isMainSurfaceVisible
        let context = ProcessScanner.ScanContext(
            foreground: foreground,
            showPower: isMeasuringProcessPower,
            showGPU: isMeasuringGPUActivity,
            systemTotal: power.systemTotal,
            refresh: { [weak self] in
                guard let self, self.isMeasuringProcessPower else { return }
                self.refreshProcesses()
            }
        )
        let scanned = scanner.scan(
            includeSystem: includeSystem,
            mergeByTeamID: mergeByTeamID,
            systemStatsMaxAge: foreground ? Tuning.systemStatsMaxAgeOpen : Tuning.systemStatsMaxAgeClosed,
            context: context
        )
        if scanner.lastScanError == nil {
            lastProcessScanGeneration &+= 1
            lastSuccessfulProcessScanAt = Date()
        }
        if isMeasuringProcessPower {
            processPower = scanner.lastPowerSnapshot
        } else {
            resetProcessPowerTracking()
        }
        if isMeasuringGPUActivity {
            gpuActivity = scanner.lastGPUSnapshot
        } else {
            resetGPUActivityTracking()
        }
        groups = scanned
        updateVisibleGroups(from: scanned)
        // Wer nicht mehr in der Liste steht, ist beendet — und damit nicht mehr für
        // einen Hard Close vorgemerkt.
        let liveIdentities = Set(scanned.flatMap(\.processes).map(\.identity))
        if !forceArmed.isEmpty {
            forceArmed = forceArmed.filter { groupID in
                guard let targets = forceArmedTargets[groupID],
                      !targets.isDisjoint(with: liveIdentities),
                      armIsFresh(armedAt[groupID]) else {
                    forceArmedTargets.removeValue(forKey: groupID)
                    armedAt.removeValue(forKey: groupID)
                    return false
                }
                return true
            }
        }
        if !forceArmedProcesses.isEmpty {
            forceArmedProcesses = forceArmedProcesses.filter {
                liveIdentities.contains($0) && armIsFresh(processArmedAt[$0])
            }
            processArmedAt = processArmedAt.filter { forceArmedProcesses.contains($0.key) }
        }
        // Der Radar-Kontext kennt nur die Zusammenfassung nach Hersteller. Die eigenen
        // Programme werden mit und ohne Systemprozesse gleich gruppiert; trennte man
        // auch danach, verlöre jede aufgeklappte Zeile in der CPU-Ansicht ihren Verlauf.
        radar.record(scanned, context: radarContext)
        // Aufgezeichnet wird, was die RAM-Liste zeigen kann — nicht die rund 300
        // Hintergrunddienste, die sie standardmäßig ausblendet. Das machte jeden
        // Schnappschuss zehnmal größer und die Zeitreise-Liste unlesbar.
        recorder.record(
            scanned.filter { (showEverything || !$0.isSystem) && $0.total >= Tuning.timelineMinimumBytes },
            context: groupingContext
        )
        // Ein festgehaltener Zeitpunkt bleibt stehen; nur die Kennzeichnung „beendet“
        // kann sich ändern, wenn inzwischen ein Programm verschwunden ist.
        if pinned && metric == .ram { refreshTimeline() }

        var freshVerdicts: [String: LeakVerdict] = [:]
        var freshLines: [String: [Double]] = [:]
        var freshDetails: [String: [HistoryPoint]] = [:]
        for group in scanned {
            if let verdict = radar.verdict(for: group) { freshVerdicts[group.id] = verdict }
            if isPopoverOpen, metric == .ram, !group.isSystem || showEverything, let line = normalisedHistory(for: group) { freshLines[group.id] = line }
            if isPopoverOpen, metric == .ram, expanded.contains(group.id) {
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
        // Jedes Mal neu aufgebaut: eine Gruppe, die verschwindet, verliert ihre Uhr.
        // Vorher behielt eine abgeschossene, hängende App ihren Startzeitpunkt, und beim
        // nächsten Start galt sie nach Sekunden schon als Dauerläufer.
        var still: [String: Date] = [:]
        for group in scanned where group.killable && group.cpu >= 95 {
            let since = highSince[group.id] ?? now
            still[group.id] = since
            let duration = now.timeIntervalSince(since)
            if duration >= 180 { fresh[group.id] = duration }
        }
        highSince = still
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
        chargeHistory.save(to: Self.chargeFile)
        recorder.save()
    }

    /// Der jüngste Abschnitt des Verlaufs, auf 0…1 gestaucht. Der Maßstab ist die
    /// Gruppe selbst — die Kurve zeigt die Form des Verlaufs, nicht die absolute Größe.
    private func normalisedHistory(for group: AppGroup) -> [Double]? {
        // Nach Zeit, nicht nach Anzahl: der Radar misst je nach Fenster alle 15 s bis
        // 4 min. Die letzten 40 Punkte waren deshalb mal 10, mal 160 Minuten — während
        // darüber stets „last 40 min" stand.
        let cutoff = Date().addingTimeInterval(-Double(sparklineSpanMinutes) * 60)
        let points = radar.history(for: group).filter { $0.time >= cutoff }.map { Double($0.bytes) }
        guard points.count >= 3 else { return nil }
        guard let lowest = points.min(), let highest = points.max() else { return nil }

        let span = highest - lowest
        guard span > 0 else { return points.map { _ in 0.5 } }
        return points.map { ($0 - lowest) / span }
    }

    // MARK: Zeitreise

    /// Vorschau beim Zeigen auf das Diagramm. Ein festgehaltener Zeitpunkt hat Vorrang.
    func inspect(index: Int?) {
        guard metric != .battery else { return }
        let time = index.flatMap { history.indices.contains($0) ? history[$0].time : nil }
        guard !pinned, inspectedTime != time else { return }
        inspectedTime = time
        if metric == .ram { refreshTimeline() }
    }

    /// Klick auf das Diagramm hält den Zeitpunkt fest, erneuter Klick löst ihn.
    func togglePin(at index: Int?) {
        guard metric != .battery else { return }
        if pinned {
            releaseTimeline()
        } else if let index, history.indices.contains(index) {
            inspectedTime = history[index].time
            pinned = true
            guard metric == .ram else { return }
            // Wer einen Zeitpunkt festhält, will die Liste sehen.
            programsExpanded = true
            refreshTimeline()
        }
    }

    /// Multi-metric hover/pin lookup for CPU, GPU, and Power rows without falling back to live.
    func activityInspection(for target: Metric, at index: Int?) -> Inspection<[ActivityHistory.Row]> {
        guard let index else { return .live }
        guard history.indices.contains(index) else { return .live }
        return activityHistory.inspection(for: target, at: history[index].time)
    }

    /// Battery charge history sliced to the user's selected `batteryHistorySpan`.
    func batteryHistorySlice(endingAt end: Date = Date()) -> ArraySlice<ChargeHistory.Point> {
        chargeHistory.slice(batteryHistorySpan, endingAt: end)
    }

    func releaseTimeline() {
        pinned = false
        inspectedTime = nil
        timeline = nil
    }

    private func refreshTimeline() {
        guard let time = inspectedTime else {
            timeline = nil
            return
        }
        // Ist der Moment aus dem Fenster gefallen, gibt es ihn nicht mehr zu zeigen.
        if let first = history.first, time < first.time {
            releaseTimeline()
            return
        }
        timeline = recorder.state(
            at: time,
            liveIDs: Set(groups.map(\.id)),
            liveContext: groupingContext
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
        openSurfaceCount += 1
        guard openSurfaceCount == 1 else { return }
        isPopoverOpen = true
        syncListHeightForActiveMetric()
        syncChargeLimitVisibility()
        switch sectionStart {
        case .remember: break
        case .collapsed: programsExpanded = false
        case .expanded: programsExpanded = true
        }
        updateProcessPolling()
        if isMainSurfaceVisible {
            refreshProcesses()
        }
        updateThermalPolling()
        refreshFans()
    }

    /// Übernimmt das eingestellte Fenster in alle drei Aufzeichnungen und wirft
    /// sofort weg, was jetzt zu alt ist.
    private func applyHistorySpan() {
        radar.retention = min(historySpan.seconds, LeakRadar.hardLimit)
        recorder.window = historySpan.seconds + 60
        // Knapp unter dem Scan-Abstand gedeckelt: bei vier Stunden wäre der Punktabstand
        // 32 s, gescannt wird alle 30 s — jeder zweite Scan fiel weg.
        recorder.minimumSpacing = min(historyPointInterval, backgroundScanInterval - 1)
        trimHistory()
        Self.saveHistory(history)
    }

    private func trimHistory(at time: Date = Date()) {
        historySpan.trim(&history, at: time)
        if pinned, pinnedIndex == nil { releaseTimeline() }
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
        let file = historyFile
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    func popoverClosed() {
        guard openSurfaceCount > 0 else { return }
        openSurfaceCount -= 1
        guard openSurfaceCount == 0 else { return }
        isPopoverOpen = false
        suppressPageSideEffects = true
        page = .main
        suppressPageSideEffects = false
        syncChargeLimitVisibility()
        syncVisibilityGatedTracking()
        quitGuard = QuitGuard()
        sparklines = [:]
        detailSeries = [:]
        confirmingQuitAll = false
        // Ein Scharfschalten gilt nur, solange man hinsieht. Stunden später war der
        // nächste Klick sonst ein SIGKILL, obwohl er wie ein normales Beenden aussah.
        disarmAll()
        updateThermalPolling()
        releaseTimeline()
        scheduleProcessTimer(interval: backgroundScanInterval)
        Self.saveHistory(history)
        chargeHistory.save(to: Self.chargeFile)
        recorder.save()
        radar.flush()
    }

    // MARK: Liste

    private(set) var visibleGroups: [AppGroup] = []
    func cpuShare(_ group: AppGroup) -> Double {
        LoadScale.machine(group.cpu, cores: cpu.coreCount > 0 ? cpu.coreCount : ProcessInfo.processInfo.activeProcessorCount)
    }

    /// Der obere Rand des Diagramms. Prozentwerte enden bei 100; Leistung hat keine
    /// solche Decke und bekommt das auf fünf Watt aufgerundete Fenstermaximum.
    var chartTop: Double {
        guard metric == .energy else { return 100 }
        let peak = history.reduce(0.0) { max($0, $1.watts ?? 0) }
        // Etwas Luft über der Spitze, sonst klebt die Kurve am oberen Rand.
        return max(5, (peak * 1.08 / 5).rounded(.up) * 5)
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
        guard battery.available, battery.reallyCharging, let charge = battery.charge,
              let capacity = battery.maxCapacity, capacity > 0,
              let current = battery.amperage, current > 50
        else { return nil }
        let missing = Double(limit) - charge
        guard missing > 0 else { return nil }
        let hours = (missing / 100 * Double(capacity)) / Double(current)
        return Int((hours * 60).rounded())
    }

    /// Anschlag je Cluster — die Taktkurven werden darauf bezogen.
    var clusterCeilings: (e: Double, p: Double) {
        (frequencySampler.eMaximum, frequencySampler.pMaximum)
    }

    static func thermalScale(for history: [MemorySample]) -> ClosedRange<Double> {
        var low = 30.0
        var peak = 0.0
        func include(_ value: Double?) {
            guard let value, value.isFinite else { return }
            low = min(low, value)
            peak = max(peak, value)
        }
        for sample in history {
            include(sample.cpuTemperature)
            include(sample.gpuTemperature)
        }
        let floor = (low / 10).rounded(.down) * 10
        let top = max(80, ((peak + 6) / 10).rounded(.up) * 10)
        return floor...top
    }

    var traceFloor: Double { Self.thermalScale(for: history).lowerBound }
    var traceTop: Double { Self.thermalScale(for: history).upperBound }

    /// So hoch ist die Region der jeweiligen Ansicht, wenn alles hineinpasst.
    /// Nicht mehr an die RAM-Liste gekoppelt: jede Ansicht behält ihre eigene Höhe.
    var naturalListHeight: Double { naturalListHeight(for: metric) }

    func naturalListHeight(for target: Metric) -> Double {
        switch target {
        case .ram:
            let rows = Double((showEverything ? groups : groups.filter { !$0.isSystem }).count) * 36
            let details = expanded.reduce(0.0) { total, id in
                guard let group = groups.first(where: { $0.id == id }) else { return total }
                let processes = group.processes.count > 1
                    ? Double(group.processes.count) * Self.detailProcessRowHeight : 0
                return total + Self.detailChartBlockHeight + processes
            }
            let metricsBlock: Double = showDetails ? 160 : 0
            return max(rows + details + metricsBlock, Self.minimumListHeight)
        case .cpu:
            let rows = Double(groups.filter { $0.cpu >= 0.5 }.count) * 36
            return max(rows, Self.minimumListHeight)
        case .gpu, .energy, .battery, .thermal, .fans:
            return Self.maximumListHeight
        }
    }

    /// Höhe des Verlaufs in einer aufgeklappten Zeile, samt Rändern.
    static let detailChartBlockHeight: Double = 102
    /// Höhe einer Prozesszeile darunter.
    static let detailProcessRowHeight: Double = 34

    /// Wie hoch die Liste auf dem Bildschirm des Fensters höchstens sein darf. Ohne
    /// diese Grenze wuchs das Fenster über den unteren Rand — etwa nach dem Wechsel auf
    /// einen kleineren Bildschirm oder beim Einblenden der Tafel —, und Fußzeile und
    /// Griff lagen unerreichbar außerhalb.
    @Published private(set) var screenListCeiling: Double = .greatestFiniteMagnitude

    /// Von beiden Fenstern nach jedem Anpassen gerufen. Ändert nur etwas, wenn der
    /// Platz wirklich ein anderer ist — sonst stieße jede Anpassung die nächste an.
    func fitListToScreen() {
        guard programsExpanded,
              let ceiling = ContentWindow.listCeiling(currentListHeight: effectiveListHeight)
        else { return }
        if abs(ceiling - screenListCeiling) > 1 { screenListCeiling = ceiling }
    }

    /// Die tatsächlich gezeigte Höhe: die gewünschte, aber nie mehr als nötig und nie
    /// mehr, als der Bildschirm hergibt.
    // Do not resize a visible window when a scan returns fewer rows (or a different tab).
    var effectiveListHeight: Double { min(listHeight, screenListCeiling) }

    /// Geschützt ist eine Zeile, wenn ihre Kennung **oder** die eines Mitglieds
    /// geschützt ist. Herstellergruppen wechseln ihre Kennung, wenn man die
    /// Zusammenfassung umschaltet; der Schutz darf dabei nicht still verfallen.
    func isProtected(_ group: AppGroup) -> Bool {
        protectedGroups.contains(group.id) || group.memberIDs.contains { protectedGroups.contains($0) }
    }

    func toggleProtection(_ group: AppGroup) {
        let ids = [group.id] + group.memberIDs
        if isProtected(group) {
            protectedGroups.subtract(ids)
        } else {
            protectedGroups.formUnion(ids)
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

    /// Ob die Bestätigung für „Quit all“ offen steht. Im Modell, weil sie die
    /// Fensterhöhe ändert — siehe `Footer`.
    @Published var confirmingQuitAll = false

    /// Gruppen, für die bereits freundlich um Beenden gebeten wurde.
    ///
    /// Der nächste Druck auf denselben Knopf ist eine ausdrückliche Bestätigung für
    /// den harten Abschuss — siehe `terminate(_:forced:)`. Der verzögerte Check unten
    /// räumt den Status auf, falls das Programm inzwischen beendet wurde.
    @Published private(set) var forceArmed: Set<String> = []
    @Published private(set) var forceArmedProcesses: Set<ProcessIdentity> = []
    private var forceArmedTargets: [String: Set<ProcessIdentity>] = [:]
    /// Wann scharfgeschaltet wurde. **Eine Bestätigung verfällt** — nach
    /// `Tuning.forceArmWindow` ist der nächste Klick wieder eine freundliche Bitte.
    private var armedAt: [String: Date] = [:]
    private var processArmedAt: [ProcessIdentity: Date] = [:]

    private func armIsFresh(_ date: Date?) -> Bool {
        date.map { Date().timeIntervalSince($0) < Tuning.forceArmWindow } ?? false
    }

    func isForceArmed(_ group: AppGroup) -> Bool {
        forceArmed.contains(group.id) && armIsFresh(armedAt[group.id])
    }

    func isForceArmed(_ entry: ProcessEntry) -> Bool {
        forceArmedProcesses.contains(entry.identity) && armIsFresh(processArmedAt[entry.identity])
    }

    private func disarmAll() {
        forceArmed.removeAll()
        forceArmedTargets.removeAll()
        armedAt.removeAll()
        forceArmedProcesses.removeAll()
        processArmedAt.removeAll()
    }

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
    private var quitGuard = QuitGuard()
    func pointerMovedInList() {
        quitGuard.pointerMoved(to: NSEvent.mouseLocation)
    }

    func clickQuit(_ group: AppGroup, entry: ProcessEntry? = nil, forced: Bool) {
        let id = entry.map { "pid:\($0.identity)" } ?? "app:\(group.id)"
        guard quitGuard.permits(id, at: NSEvent.mouseLocation, time: ProcessInfo.processInfo.systemUptime) else {
            NSSound.beep()
            return
        }
        if let entry { terminate(entry, in: group, forced: forced) }
        else { terminate(group, forced: forced) }
    }

    func terminate(_ group: AppGroup, forced: Bool) {
        guard canTerminate(group) else { return }
        let targets = Set(group.processes.filter(\.killable).map(\.identity))
        let requested: Int
        if forced, isForceArmed(group), let armed = forceArmedTargets[group.id] {
            // Nach einer freundlichen Bitte nur die damals vorgemerkten Prozesse
            // abschießen. Ein inzwischen neu gestarteter Helfer derselben App ist ein
            // anderer Prozess und gehört nicht zu dieser Bestätigung.
            requested = group.processes
                .filter { armed.contains($0.identity) }
                .reduce(0) { count, entry in
                    count + (scanner.terminate(entry, style: .forced) ? 1 : 0)
                }
        } else {
            requested = scanner.terminate(group, style: forced ? .forced : .graceful)
        }
        scheduleRefresh()

        guard !forced else {
            forceArmed.remove(group.id)
            forceArmedTargets.removeValue(forKey: group.id)
            armedAt.removeValue(forKey: group.id)
            return
        }
        guard requested > 0 else { return }
        // Sofort scharfstellen: der zweite Druck ist die bewusste Bestätigung für
        // SIGKILL. Die App bekommt trotzdem Zeit für Sicherungsdialoge; nur der Nutzer
        // entscheidet, ob er diese mit dem nächsten Druck übergeht.
        forceArmed.insert(group.id)
        forceArmedTargets[group.id] = targets
        armedAt[group.id] = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self else { return }
            // Nur der exakt vorgemerkte Prozess zählt; eine wiedervergebene PID nicht.
            guard self.forceArmedTargets[group.id] == targets else { return }
            let alive = targets.contains { $0.isCurrent(expectedUID: getuid()) }
            if !alive {
                self.forceArmed.remove(group.id)
                self.forceArmedTargets.removeValue(forKey: group.id)
                self.armedAt.removeValue(forKey: group.id)
            }
        }
    }

    func terminate(_ entry: ProcessEntry, in group: AppGroup, forced: Bool) {
        guard !isProtected(group) else { return }
        let requested = scanner.terminate(entry, style: forced ? .forced : .graceful)
        scheduleRefresh()
        if forced {
            forceArmedProcesses.remove(entry.identity)
            processArmedAt.removeValue(forKey: entry.identity)
        } else if requested {
            forceArmedProcesses.insert(entry.identity)
            processArmedAt[entry.identity] = Date()
            let identity = entry.identity
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                guard let self else { return }
                if !identity.isCurrent(expectedUID: getuid()) {
                    self.forceArmedProcesses.remove(identity)
                    self.processArmedAt.removeValue(forKey: identity)
                }
            }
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

    func flushPersistence() {
        Self.saveHistory(history)
        chargeHistory.save(to: Self.chargeFile)
        recorder.save(synchronously: true)
        radar.flush()
    }

    /// Gesichert wird in `applicationWillTerminate` — einmal, nicht zweimal.
    func quit() {
        NSApplication.shared.terminate(nil)
    }
}
