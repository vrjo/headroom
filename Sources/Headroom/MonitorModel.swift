import Foundation
import SwiftUI
import AppKit
import ServiceManagement

struct SensorAvailabilityTracker {
    private var misses: [Metric: Int] = [:]
    private var absent: Set<Metric> = []

    mutating func record(_ metric: Metric, valid: Bool, hardwareUnavailable: Bool = false) {
        if hardwareUnavailable { absent.insert(metric) } else { absent.remove(metric) }
        misses[metric] = valid || hardwareUnavailable ? 0 : missedIntervals(for: metric) + 1
    }

    func missedIntervals(for metric: Metric) -> Int { misses[metric, default: 0] }

    func state(for metric: Metric, sampleCount: Int, currentValue: String? = nil) -> ChartEmptyState {
        ChartEmptyState.resolve(sampleCount: sampleCount, currentValue: currentValue,
                                hardwareUnavailable: absent.contains(metric),
                                missedIntervals: missedIntervals(for: metric))
    }
}

extension MemorySample {
    // The stored field is nonoptional. Reserve an out-of-range value for gaps.
    var chartGPUPercent: Double? {
        get { Band.validPercent(gpuPercent) }
        set { gpuPercent = newValue ?? -1 }
    }

    // Launch, wake and clock rollback split every curve on the shared time axis.
    var startsChartSegment: Bool { fanBreakBefore == true }

    func hasChartReading(for metric: Metric) -> Bool {
        switch metric {
        case .ram: return vmAvailable
        case .cpu: return cpuPercent?.isFinite == true
        case .gpu: return chartGPUPercent != nil
        case .energy: return watts != nil
        case .thermal: return cpuTemperature != nil || gpuTemperature != nil
        case .fans: return fanReading.peak != nil
        case .battery: return false // Separate charge history.
        }
    }
}

/// MemorySample's legacy nonoptional GPU field decodes invalid readings as zero.
/// Preserve gaps when restoring the chart while keeping the existing JSON shape.
struct ChartHistoryPoint: Decodable {
    let sample: MemorySample
    private enum Keys: CodingKey { case gpuPercent }

    init(from decoder: Decoder) throws {
        var point = try MemorySample(from: decoder)
        let fields = try decoder.container(keyedBy: Keys.self)
        point.chartGPUPercent = Band.validPercent(try? fields.decode(Double.self, forKey: .gpuPercent))
        sample = point
    }
}

/// Die drei Seiten des Fensters.
enum Page { case main, settings, explanation }

/// Was das Fenster gerade zeigt. Alle drei teilen sich Diagramm-Zeitachse,
/// Gestaltung und — wo es sie gibt — die Programmliste.
enum Metric: String, CaseIterable, Identifiable {
    case ram, cpu, gpu, energy, battery, thermal, fans
    var id: String { rawValue }
    var showsProcesses: Bool { self == .ram || self == .cpu || self == .gpu || self == .energy }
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
    var initial: Double { self == .item ? 10 : 2 }

    func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return initial }
        return min(range.upperBound, max(range.lowerBound, value.rounded()))
    }

    func load(from defaults: UserDefaults) -> Double {
        normalized(defaults.object(forKey: rawValue) as? Double ?? initial)
    }
}

enum DotHoverAnimation {
    static let key = "dotHoverAnimationDuration"
    static let enabledKey = "dotHoverPreviewEnabled"
    static let range: ClosedRange<Double> = 0.00...0.50
    static let step: Double = 0.05
    static let initial: Double = 0.10

    static func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return initial }
        let snapped = (value / step).rounded() * step
        let clamped = min(range.upperBound, max(range.lowerBound, snapped))
        return (clamped * 100).rounded() / 100
    }

    static func load(from defaults: UserDefaults) -> Double {
        normalized(defaults.object(forKey: key) as? Double ?? initial)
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
    static let dotHoverPreviewEnabled = true
    static let dotHoverAnimationDuration: Double = DotHoverAnimation.initial
    static let mergeByTeamID = true
    static let showDetails = true
    static let programsExpanded = true
    static let notifyOnPressure = false
    static let metricOrder: [Metric] = MetricPreferences.defaultOrder
    static let listHeight: Double = 360

    let historySpan: HistorySpan
    let batteryHistorySpan: BatteryHistorySpan
    let visibleDots: Set<Metric>
    let showWatts: Bool
    let showBattery: Bool
    let showTemperature: Bool
    let showFans: Bool
    let dotGap: Double
    let itemGap: Double
    let dotHoverPreviewEnabled: Bool
    let dotHoverAnimationDuration: Double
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
            dotHoverPreviewEnabled: defaults.object(forKey: DotHoverAnimation.enabledKey) as? Bool
                ?? Self.dotHoverPreviewEnabled,
            dotHoverAnimationDuration: DotHoverAnimation.load(from: defaults),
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
    var memory: Int?
    var cpu: Int?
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

struct QuitConfirmation {
    let identities: Set<ProcessIdentity>
    let armedAt: ContinuousClock.Instant

    func isFresh(at now: ContinuousClock.Instant = .now) -> Bool {
        let age = armedAt.duration(to: now)
        return age >= .zero && age < .seconds(Tuning.forceArmWindow)
    }
}

enum QuitIntent {
    case graceful, confirmedForce, explicitForce

    // nil means a graceful request. An empty set authorizes no signals.
    func forceTargets(current: Set<ProcessIdentity>, confirmation: QuitConfirmation?,
                      now: ContinuousClock.Instant = .now) -> Set<ProcessIdentity>? {
        switch self {
        case .graceful: return nil
        case .explicitForce: return current
        case .confirmedForce:
            guard let confirmation, confirmation.isFresh(at: now) else { return nil }
            return current.intersection(confirmation.identities)
        }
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
    var detailSampleInterval: TimeInterval { radar.sampleInterval }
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
            // The six system tabs share one clock. Battery uses its own history.
            if !pinned || metric == .battery || oldValue == .battery {
                releaseTimeline()
            } else if metric != .ram {
                timeline = nil
            }
            updateThermalPolling()
            refreshFans()
            if isMainSurfaceVisible {
                syncVisibilityGatedTracking(refreshIfActive: false)
                refreshProcesses()
            } else {
                updateVisibleGroups(from: groups)
                syncVisibilityGatedTracking(refreshIfActive: false)
            }
            if pinned, metric == .ram { refreshTimeline() }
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
    @Published private(set) var inspection: Inspection<Date> = .live
    var allowsProcessActions: Bool { !lastProcessScanFailed && inspection.allowsQuit && !pinned }

    var liveProcessesUnavailable: Bool {
        lastProcessScanFailed && metric.showsProcesses && inspection.allowsQuit
    }

    var pressureAlertLeader: AppGroup? {
        lastProcessScanFailed ? nil : groups.first { $0.killable }
    }

    var inspectedSampleIndex: Int? {
        guard case .historical(let time, _) = inspection else { return nil }
        return ChartAxis.index(at: time, range: history.indices) { history[$0].time }
    }

    var pinnedIndex: Int? { pinned ? inspectedSampleIndex : nil }

    /// Keep a system timestamp intact when a single sensor missed that sample.
    /// The chart and header show a gap, but switching back restores the reading.
    var chartInspection: Inspection<Date> {
        inspection.resolve { time in
            guard let index = inspectedSampleIndex, history[index].hasChartReading(for: metric) else { return nil }
            return time
        }
    }

    var ramTimelineInspection: Inspection<TimelineState> {
        inspection.resolve { _ in timeline }
    }

    private let activityLookupMaxDistance: TimeInterval = 35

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
    @Published private(set) var loginItemProblem: String?
    @Published private(set) var loginItemNeedsApproval = false
    /// Optional scroll anchor used by deterministic Settings snapshot capture.
    var settingsScrollTarget: String?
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

    @Published var dotHoverPreviewEnabled: Bool {
        didSet { defaults.set(dotHoverPreviewEnabled, forKey: DotHoverAnimation.enabledKey) }
    }

    @Published var dotHoverAnimationDuration: Double {
        didSet {
            let value = DotHoverAnimation.normalized(dotHoverAnimationDuration)
            if value != dotHoverAnimationDuration { dotHoverAnimationDuration = value }
            defaults.set(value, forKey: DotHoverAnimation.key)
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

    private(set) var sensorAvailability = SensorAvailabilityTracker()
    private let fanTachometers = FanTachometers()
    private var nextPointStartsSegment = true
    @Published private(set) var currentFanReading: FanReading?
    var fanHistory: [FanReading] { history.map(\.fanReading) }
    var fanCapabilities: [FanCapabilities] { currentFanReading?.capabilities ?? fanTachometers.capabilities }
    var fanControlPolicy: FanControlPolicy { FanControlSafetyGate.controlPolicy }

    private func refreshFans(at time: Date = Date(), historyDue: Bool = false) {
        let live = isMeasuringFansLive
        if let reading = fanTachometers.refresh(at: time, current: currentFanReading,
                                               historyDue: historyDue, live: live) {
            sensorAvailability.record(.fans, valid: reading.peak != nil,
                                      hardwareUnavailable: reading.expectedFanCount == 0)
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
            if showTemperature, thermalTimer == nil { thermalReading = sampleTemperature() }
            updateTemperatureReadout(thermalReading)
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
    /// Einheitliche Höhe der unteren Inhaltsregion über alle 7 Ansichten, damit
    /// das Fenster beim Tab-Wechsel nie in der Höhe springt.
    @Published var listHeight: Double {
        didSet {
            guard !syncingListHeight else { return }
            let clamped = Self.clampListHeight(listHeight)
            if clamped != listHeight {
                syncingListHeight = true
                listHeight = clamped
                syncingListHeight = false
            }
            for tab in Metric.allCases { metricListHeights[tab] = clamped }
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
        listHeight
    }

    func setListHeight(_ height: Double, for target: Metric) {
        let clamped = Self.clampListHeight(height)
        for tab in Metric.allCases { metricListHeights[tab] = clamped }
        if listHeight != clamped {
            syncingListHeight = true
            listHeight = clamped
            syncingListHeight = false
        }
    }

    private func syncListHeightForActiveMetric() {
        // Unified height across all 7 tabs: never resize when switching metrics.
    }

    func persistListHeight() {
        let clamped = Self.clampListHeight(listHeight)
        var encoded: [String: Double] = [:]
        for tab in Metric.allCases {
            metricListHeights[tab] = clamped
            encoded[tab.rawValue] = clamped
        }
        defaults.set(encoded, forKey: "listHeightsByMetric")
        defaults.set(clamped, forKey: "listHeight")
    }

    static let minimumListHeight: Double = 140
    static let maximumListHeight: Double = 720

    // MARK: Innereien

    private let sampler = MemorySampler()
    private let cpuSampler = CPUSampler()
    private let gpuSampler = GPUSampler()
    private let hasSMC: Bool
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
    private(set) var thermalTimer: Timer?
    private var tickCount = 0
    private var powerDirection = PowerDirection.Tracker()
    let scanner = ProcessScanner()
    private var wakeObserver: NSObjectProtocol?
    @Published private(set) var processPower = ProcessPowerSnapshot()
    @Published private(set) var gpuActivity = GPUActivitySnapshot()
    private(set) var processScanCount = 0
    @Published private(set) var lastProcessScanFailed = false
    private var ramLiveIDs: Set<String> = []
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

    private func resetProcessPowerTracking() {
        scanner.resetEnergyTracking()
        if processPower.status != .inactive || !processPower.rows.isEmpty {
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
    private var pressureFile = HistoryFile(MonitorModel.historyFile)
    private let recorder = TimelineRecorder()
    private let notifier = Notifier()
    private let defaults = UserDefaults.standard

    private(set) var pressureTimer: Timer?
    private(set) var processTimer: Timer?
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
        hasSMC = sharedSMC.available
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
        dotHoverPreviewEnabled = loaded.dotHoverPreviewEnabled
        dotHoverAnimationDuration = loaded.dotHoverAnimationDuration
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
        let sharedHeight = (defaults.object(forKey: "listHeight") as? Double).map(Self.clampListHeight)
            ?? loaded.listHeights[.ram]
            ?? FreshInstallDefaults.listHeight
        metricListHeights = Dictionary(uniqueKeysWithValues: Metric.allCases.map { ($0, sharedHeight) })
        listHeight = sharedHeight

        sample = sampler.sample()
        history = pressureFile.load([ChartHistoryPoint].self)?.map(\.sample) ?? []
        chargeHistory.restore(file: Self.chargeFile, history: history, now: sample.time)
        chargeHistory.recordBreak(at: sample.time)
        recorder.load()
        activityHistory.load()
        notifier.allowsTerminateActions = { [weak self] in self?.allowsProcessActions ?? false }
        notifier.onQuit = { [weak self] identity in
            guard let self, let entry = self.notificationTarget(for: identity) else { return }
            self.scanner.terminate(entry, style: .graceful)
        }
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
            // The observer runs on the main queue. Close both segments before
            // a pending scan or chart selection can use pre-wake observations.
            MainActor.assumeIsolated {
                let now = Date()
                self.activityHistory.recordBreak(at: now)
                self.recorder.recordBreak(at: now)
                if self.metric == .ram { self.refreshTimeline() }
                self.fanTachometers.reset()
                self.nextPointStartsSegment = true
                self.chargeHistory.recordBreak(at: now)
                self.currentFanReading = nil
                self.refreshFans()
                self.resetGPUActivityTracking()
                self.resetProcessPowerTracking()
                // Let the scanner's independent wake observer invalidate its
                // counters first, regardless of observer delivery order.
                if self.isMeasuringProcessPower {
                    Task { @MainActor in
                        if self.isMeasuringProcessPower { self.refreshProcesses() }
                    }
                }
            }
        }
        // Der Sekundentakt braucht keine Sekundengenauigkeit. Mit der Toleranz darf
        // macOS den Wakeup an einen ohnehin fälligen anhängen, was den Großteil der
        // Energiekosten des kürzeren Takts wieder einspart.
        pressureTimer = mainTimer(interval: pressureInterval, tolerance: Tuning.tickTolerance) {
            $0.tickPressure()
        }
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

    // Run synchronously on the main run loop, including while AppKit tracks
    // a drag. Queuing a Task here can defer work until tracking ends.
    private func mainTimer(interval: TimeInterval, tolerance: TimeInterval = 0,
                           action: @escaping @MainActor (MonitorModel) -> Void) -> Timer {
        let timer = Timer(fire: Date().addingTimeInterval(interval), interval: interval,
                          repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func scheduleProcessTimer(interval: TimeInterval) {
        if let processTimer, processTimer.isValid, processTimer.timeInterval == interval { return }
        processTimer?.invalidate()
        processTimer = mainTimer(interval: interval) { $0.refreshProcesses() }
    }

    private func tickPressure() {
        tickPressure(memory: sampler.sample(), cpu: cpuSampler.sample(), gpu: gpuSampler.sample())
    }

    func tickPressure(memory: MemorySample, cpu cpuReading: CPUSampler.Reading, gpu gpuReading: GPUSampler.Reading) {
        var fresh = memory
        // Prozessor und Grafik im selben Takt — alle drei Kurven teilen sich damit
        // dieselben Zeitpunkte, und der Zeiger über dem Diagramm trifft immer einen
        // Messwert, egal welche Ansicht gerade gewählt ist.
        fresh.cpuPercent = cpuReading.measured ? Band.validPercent(cpuReading.usagePercent) : nil
        sensorAvailability.record(.cpu, valid: fresh.cpuPercent != nil)
        sensorAvailability.record(.ram, valid: fresh.vmAvailable)
        sensorAvailability.record(.gpu, valid: gpuReading.devicePercent != nil)
        fresh.chartGPUPercent = gpuReading.devicePercent
        fresh.gpuMemoryPercent = gpuReading.memoryPercent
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
            thermalReading = sampleTemperature()
            updateTemperatureReadout(thermalReading)
        }

        sensorAvailability.record(.energy, valid: power.systemTotal != nil,
                                  hardwareUnavailable: !hasSMC)
        sensorAvailability.record(.battery, valid: Band.validPercent(battery.charge) != nil,
                                  hardwareUnavailable: !battery.available)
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
        if fresh.time < sample.time || fresh.time < (history.last?.time ?? .distantPast) {
            handleClockRollback(to: fresh.time)
        }
        let historyDue = historySpan.due(at: fresh.time, after: history.last?.time)
        refreshFans(at: fresh.time, historyDue: historyDue)
        if historyDue {
            TemperatureHistory.fillIfNeeded(&fresh, historyDue: historyDue,
                                            showTemperature: showTemperature,
                                            thermalTimerActive: thermalTimer != nil) {
                sampleTemperature()
            }
            fresh.fan1RPM = currentFanReading?.first
            fresh.fan2RPM = currentFanReading?.second
            fresh.fanBreakBefore = nextPointStartsSegment ? true : nil
            nextPointStartsSegment = false
            appendHistory(fresh)
        }
        sample = fresh

        updateSmoothedReadings(cpu: fresh.cpuPercent, gpu: fresh.chartGPUPercent)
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
        let top = pressureAlertLeader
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
        thermalTimer = mainTimer(interval: Tuning.thermalTraceInterval) { $0.tickThermal() }
        tickThermal()
    }

    // Count actual sensor polls, including background history reads, never cached ticks.
    private func sampleTemperature(detailed: Bool = false) -> ThermalSampler.Reading {
        let reading = thermalSampler.sample(detailed: detailed)
        sensorAvailability.record(.thermal, valid: reading.cpuMax != nil || reading.gpuMax != nil,
                                  hardwareUnavailable: !hasSMC)
        return reading
    }

    private func tickThermal() {
        guard isMeasuringThermalLive else {
            updateThermalPolling()
            return
        }
        thermalReading = sampleTemperature(detailed: true)
        frequency = frequencySampler.sample()
        updateTemperatureReadout(thermalReading)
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
    @Published private(set) var displayCPU: Double?
    @Published private(set) var displayGPU: Double?

    private func updateSmoothedReadings(cpu: Double?, gpu: Double?) {
        func push(_ value: Double?, into buffer: inout [Double]) -> Double? {
            guard let value else {
                buffer.removeAll(keepingCapacity: true)
                return nil
            }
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
    private var swapHold = SwapHold()

    private func updateMenuBar(ram: PressureLevel) {
        let floor = swapHold.floor(rate: sample.swapRate, at: sample.time)
        let assessment = DotColors.memoryAssessment(pressurePercent: sample.pressurePercent, level: ram,
                                                    activeFloor: floor)
        let next = DotColors(memory: sample.vmAvailable ? assessment.memory : nil,
                             cpu: displayCPU.map(DotColors.intensity),
                             gpu: displayGPU.map(DotColors.intensity),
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
    func updateTemperatureReadout(_ thermalReading: ThermalSampler.Reading) {
        guard showTemperature else {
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
    private var ramGroupingContext: String {
        "ram-system:\(showEverything)-team:\(mergeByTeamID)"
    }

    /// The CPU tab may add root helpers to otherwise user-owned groups.
    private func ramGroups(from scanned: [AppGroup]) -> [AppGroup] {
        guard !showEverything else { return scanned }
        return scanned.compactMap { group -> AppGroup? in
            guard !group.isSystem else { return nil }
            var row = group
            row.processes.removeAll { !$0.killable || $0.uid == 0 }
            return row.processes.isEmpty ? nil : row
        }.sorted { $0.total > $1.total }
    }

    private var radarContext: String { "team:\(mergeByTeamID)" }

    private func updateVisibleGroups(from scanned: [AppGroup]) {
        guard !lastProcessScanFailed else {
            visibleGroups = []
            return
        }
        switch metric {
        case .ram: visibleGroups = ramGroups(from: scanned)
        case .cpu: visibleGroups = scanned.filter { $0.cpu >= 0.5 }.sorted { $0.cpu > $1.cpu }
        default: visibleGroups = []
        }
    }

    private func updateProcessPolling() {
        scheduleProcessTimer(interval: isMainSurfaceVisible ? foregroundScanInterval : backgroundScanInterval)
    }

    func refreshProcesses() {
        refreshProcesses(using: scanner)
    }

    func refreshProcesses(using scanner: ProcessScanner) {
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
            recordHistory: true,
            systemTotal: power.available ? power.systemTotal : nil,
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
        let scanTime = Date()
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
        finishProcessScan(scanner.lastScanError == nil ? scanned : nil, at: scanTime, scanner: scanner)
    }

    private func recordActivity(_ scanned: [AppGroup], using scanner: ProcessScanner, at scanTime: Date) {
        // Only user counters belong to scan completion. The scanner hands
        // off top's second round separately, at its own observation time.
        let freshCPU = ProcessScanner.freshCPUGroups(
            from: scanned,
            userFresh: scanner.lastMeasuredCPUFresh,
            systemFresh: false
        )
        activityHistory.recordScan(
            at: scanTime,
            cpuGroups: freshCPU,
            gpu: scanner.lastHistoryGPUSnapshot,
            power: scanner.lastHistoryPowerSnapshot,
            coreCount: activeCoreCount
        )
        scanner.recordSystemCPU(in: activityHistory, from: scanned, at: scanTime, coreCount: activeCoreCount)
    }

    /// A failed enumeration has no observation, even when the last known list was empty.
    func finishProcessScan(_ scanned: [AppGroup]?, at scanTime: Date) {
        finishProcessScan(scanned, at: scanTime, scanner: nil)
    }

    private func finishProcessScan(_ scanned: [AppGroup]?, at scanTime: Date, scanner: ProcessScanner?) {
        // Bound both sides of an outage so recovery cannot fill the gap backwards.
        let failed = scanned == nil
        if failed != lastProcessScanFailed {
            activityHistory.recordBreak(at: scanTime)
            recorder.recordBreak(at: scanTime)
            lastProcessScanFailed = failed
            if failed {
                visibleGroups = []
                confirmingQuitAll = false
                disarmAll()
                quitGuard = QuitGuard()
            }
        }
        guard let scanned else {
            if metric == .ram { refreshTimeline() }
            persistIfDue()
            return
        }
        if let scanner { recordActivity(scanned, using: scanner, at: scanTime) }
        let ram = ramGroups(from: scanned)
        ramLiveIDs = Set(ram.map(\.id))
        groups = scanned
        if metric == .ram { visibleGroups = ram }
        else { updateVisibleGroups(from: scanned) }

        // Wer nicht mehr in der Liste steht, ist beendet — und damit nicht mehr für
        // einen Hard Close vorgemerkt.
        let liveIdentities = Set(scanned.flatMap(\.processes).map(\.identity))
        let now = ContinuousClock.now
        if !forceArmed.isEmpty {
            forceArmed = forceArmed.filter {
                $0.value.isFresh(at: now) && !$0.value.identities.isDisjoint(with: liveIdentities)
            }
        }
        if !forceArmedProcesses.isEmpty {
            forceArmedProcesses = forceArmedProcesses.filter {
                liveIdentities.contains($0.key) && $0.value.isFresh(at: now)
            }
        }
        // Der Radar-Kontext kennt nur die Zusammenfassung nach Hersteller. Die eigenen
        // Programme werden mit und ohne Systemprozesse gleich gruppiert; trennte man
        // auch danach, verlöre jede aufgeklappte Zeile in der CPU-Ansicht ihren Verlauf.
        radar.record(scanned, context: radarContext)
        // Aufgezeichnet wird, was die RAM-Liste zeigen kann — nicht die rund 300
        // Hintergrunddienste, die sie standardmäßig ausblendet. Das machte jeden
        // Schnappschuss zehnmal größer und die Zeitreise-Liste unlesbar.
        recorder.record(
            ram.filter { $0.total >= Tuning.timelineMinimumBytes },
            context: ramGroupingContext, at: scanTime
        )
        // Ein festgehaltener Zeitpunkt bleibt stehen; nur die Kennzeichnung „beendet“
        // kann sich ändern, wenn inzwischen ein Programm verschwunden ist.
        if metric == .ram && !inspection.allowsQuit { refreshTimeline() }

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
        pressureFile.save(history)
        chargeHistory.save(to: Self.chargeFile)
        recorder.save()
        activityHistory.save()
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
    func inspect(_ state: Inspection<Date>) {
        guard metric != .battery, !pinned else { return }
        let enteringHistory = inspection.allowsQuit && !state.allowsQuit
        inspection = state
        if enteringHistory {
            confirmingQuitAll = false
            disarmAll()
        }
        if metric == .ram { refreshTimeline() }
    }

    func togglePin(_ state: Inspection<Date>) {
        guard metric != .battery else { return }
        if pinned {
            releaseTimeline()
        } else if !state.allowsQuit {
            inspect(state)
            pinned = true
        }
    }

    /// Use strict neighbors, including from an arbitrary gap or an expired pin.
    /// Never extrapolate the sampling interval or wrap at either end.
    private func inspectionNeighbor(by offset: Int) -> Int? {
        guard pinned, metric != .battery, offset == -1 || offset == 1 else { return nil }
        let time: Date
        switch inspection {
        case .live: return nil
        case .historical(let stamp, _), .unobserved(let stamp): time = stamp
        }
        var index = ChartAxis.lowerBound(time, range: history.indices) { history[$0].time }
        if offset < 0 {
            index -= 1
        } else {
            while index < history.count && history[index].time == time { index += 1 }
        }
        return history.indices.contains(index) ? index : nil
    }

    func canStepInspection(by offset: Int) -> Bool {
        inspectionNeighbor(by: offset) != nil
    }

    func stepInspection(by offset: Int) {
        guard let index = inspectionNeighbor(by: offset) else { return }
        inspection = selection(at: index)
        if metric == .ram { refreshTimeline() }
    }

    private func selection(at index: Int?) -> Inspection<Date> {
        guard let index, history.indices.contains(index) else { return .live }
        let time = history[index].time
        return .historical(time, time)
    }

    func inspect(index: Int?) {
        guard metric != .battery else { return }
        inspect(selection(at: index))
    }

    func togglePin(at index: Int?) {
        guard metric != .battery else { return }
        togglePin(selection(at: index))
    }

    func activityInspectionSnapshot(for target: Metric) -> Inspection<ActivityHistory.Snapshot> {
        inspection.resolve { activityHistory.snapshot(for: target, at: $0, maxDistance: activityLookupMaxDistance) }
    }

    func activityInspection(for target: Metric, at index: Int?) -> Inspection<[ActivityHistory.Row]> {
        let state = inspection.allowsQuit ? selection(at: index) : inspection
        return state.resolve { activityHistory.snapshot(for: target, at: $0, maxDistance: activityLookupMaxDistance)?.rows }
    }

    /// Battery charge history sliced to the user's selected `batteryHistorySpan`.
    func batteryHistorySlice(endingAt end: Date = Date()) -> ArraySlice<ChargeHistory.Point> {
        chargeHistory.slice(batteryHistorySpan, endingAt: end)
    }

    func releaseTimeline() {
        pinned = false
        inspection = .live
        timeline = nil
    }

    private func refreshTimeline() {
        guard case .historical(let time, _) = inspection else {
            timeline = nil
            return
        }
        timeline = recorder.state(at: time, liveIDs: ramLiveIDs, liveContext: ramGroupingContext,
                                  compareLive: !lastProcessScanFailed)
    }

    private func reconcileInspection() {
        guard case .historical(let time, _) = inspection, inspectedSampleIndex == nil else { return }
        inspection = .unobserved(time)
        timeline = nil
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
        activityHistory.window = historySpan.seconds + 60
        // Knapp unter dem Scan-Abstand gedeckelt: bei vier Stunden wäre der Punktabstand
        // 32 s, gescannt wird alle 30 s — jeder zweite Scan fiel weg.
        recorder.minimumSpacing = min(historyPointInterval, backgroundScanInterval - 1)
        activityHistory.minimumSpacing = min(historyPointInterval, backgroundScanInterval - 1)
        trimHistory()
        pressureFile.save(history)
    }

    func handleClockRollback(to time: Date) {
        history.removeAll { $0.time > time }
        nextPointStartsSegment = true
        chargeHistory.recordBreak(at: time)
        lastPersist = .distantPast
        activityHistory.handleClockRollback(to: time)
        recorder.recordBreak(at: time)
        scanner.invalidateSamples()
        reconcileInspection()
        if metric == .ram { refreshTimeline() }
    }

    func appendHistory(_ point: MemorySample) {
        history.append(point)
        trimHistory(at: point.time)
    }

    private func trimHistory(at time: Date = Date()) {
        historySpan.trim(&history, at: time)
        reconcileInspection()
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
        pressureFile.save(history)
        chargeHistory.save(to: Self.chargeFile)
        recorder.save()
        activityHistory.save()
        radar.flush()
    }

    // MARK: Liste

    private(set) var visibleGroups: [AppGroup] = []
    private var activeCoreCount: Int {
        cpu.coreCount > 0 ? cpu.coreCount : ProcessInfo.processInfo.activeProcessorCount
    }

    func cpuShare(_ group: AppGroup) -> Double {
        LoadScale.machine(group.cpu, cores: activeCoreCount)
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
        guard page == .main, programsExpanded,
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
        guard allowsProcessActions else { return }
        let ids = [group.id] + group.memberIDs
        if isProtected(group) {
            protectedGroups.subtract(ids)
        } else {
            protectedGroups.formUnion(ids)
        }
    }

    func toggleExpansion(_ group: AppGroup) {
        guard metric == .ram || metric == .cpu, allowsProcessActions else { return }
        if expanded.contains(group.id) {
            expanded.remove(group.id)
            detailSeries.removeValue(forKey: group.id)
        } else {
            expanded.insert(group.id)
            // Verlauf erst beim Aufklappen holen.
            if metric == .ram { detailSeries[group.id] = radar.history(for: group) }
        }
    }

    func canTerminate(_ group: AppGroup) -> Bool {
        allowsProcessActions && group.killable && !isProtected(group)
    }

    // A notification can outlive a grouping, visibility or protection change.
    // The scanner rechecks kernel identity and UID immediately before signaling.
    func notificationTarget(for identity: ProcessIdentity) -> ProcessEntry? {
        guard let group = groups.first(where: { $0.processes.contains { $0.identity == identity } }),
              showEverything || !group.isSystem, canTerminate(group),
              let entry = group.processes.first(where: { $0.identity == identity }),
              entry.killable, entry.uid == getuid() else { return nil }
        return entry
    }

    // MARK: Beenden

    /// Ob die Bestätigung für „Quit all“ offen steht. Im Modell, weil sie die
    /// Fensterhöhe ändert — siehe `Footer`.
    private(set) var quitAllSnapshot: CloseEverything.Snapshot?
    @Published var confirmingQuitAll = false {
        didSet {
            if !confirmingQuitAll || !allowsProcessActions {
                quitAllSnapshot = nil
                if confirmingQuitAll { confirmingQuitAll = false }
            } else if !oldValue {
                quitAllSnapshot = CloseEverything.snapshot()
            }
        }
    }

    func confirmQuitAll(_ reviewed: CloseEverything.Snapshot) {
        guard allowsProcessActions, confirmingQuitAll, quitAllSnapshot == reviewed else { return }
        confirmingQuitAll = false
        CloseEverything.run(reviewed)
    }

    @Published private(set) var forceArmed: [String: QuitConfirmation] = [:]
    @Published private(set) var forceArmedProcesses: [ProcessIdentity: QuitConfirmation] = [:]

    func isForceArmed(_ group: AppGroup) -> Bool {
        guard let confirmation = forceArmed[group.id], confirmation.isFresh() else { return false }
        return group.processes.contains { confirmation.identities.contains($0.identity) }
    }

    func isForceArmed(_ entry: ProcessEntry) -> Bool {
        forceArmedProcesses[entry.identity]?.isFresh() == true
    }

    private func disarmAll() {
        forceArmed.removeAll()
        forceArmedProcesses.removeAll()
    }

    private var quitGuard = QuitGuard()
    func pointerMovedInList() {
        quitGuard.pointerMoved(to: NSEvent.mouseLocation)
    }

    func clickQuit(_ group: AppGroup, entry: ProcessEntry? = nil, forced intent: QuitIntent) {
        guard allowsProcessActions else { return }
        let id = entry.map { "pid:\($0.identity)" } ?? "app:\(group.id)"
        guard quitGuard.permits(id, at: NSEvent.mouseLocation, time: ProcessInfo.processInfo.systemUptime) else {
            NSSound.beep()
            return
        }
        if let entry { terminate(entry, in: group, intent: intent) }
        else { terminate(group, intent: intent) }
    }

    // Keep older callers safe. Only an explicit UI intent bypasses confirmation.
    func terminate(_ group: AppGroup, forced: Bool) {
        terminate(group, intent: forced ? .confirmedForce : .graceful)
    }

    func terminate(_ entry: ProcessEntry, in group: AppGroup, forced: Bool) {
        terminate(entry, in: group, intent: forced ? .confirmedForce : .graceful)
    }

    private func currentGroup(_ displayed: AppGroup) -> AppGroup? {
        guard canTerminate(displayed), var current = groups.first(where: { $0.id == displayed.id }),
              canTerminate(current) else { return nil }
        let reviewed = Set(displayed.processes.filter(\.killable).map(\.identity))
        current.processes.removeAll { !reviewed.contains($0.identity) || !$0.killable }
        return current.processes.isEmpty ? nil : current
    }

    func terminate(_ displayed: AppGroup, intent: QuitIntent) {
        guard var group = currentGroup(displayed) else { return }
        let targets = Set(group.processes.map(\.identity))
        let confirmation = forceArmed.removeValue(forKey: group.id)
        if let forced = intent.forceTargets(current: targets, confirmation: confirmation) {
            group.processes.removeAll { !forced.contains($0.identity) }
            guard !group.processes.isEmpty else { return }
            scanner.terminate(group, style: .forced)
        } else if scanner.terminate(group, style: .graceful) > 0 {
            forceArmed[group.id] = QuitConfirmation(identities: targets, armedAt: .now)
        }
        scheduleRefresh()
    }

    func terminate(_ entry: ProcessEntry, in displayed: AppGroup, intent: QuitIntent) {
        guard let group = currentGroup(displayed),
              let current = group.processes.first(where: { $0.identity == entry.identity }) else { return }
        let confirmation = forceArmedProcesses.removeValue(forKey: current.identity)
        let targets: Set = [current.identity]
        if let forced = intent.forceTargets(current: targets, confirmation: confirmation) {
            guard forced.contains(current.identity) else { return }
            scanner.terminate(current, style: .forced)
        } else if scanner.terminate(current, style: .graceful) {
            forceArmedProcesses[current.identity] = QuitConfirmation(identities: targets, armedAt: .now)
        }
        scheduleRefresh()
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

    func refreshLoginItemStatus() {
        updateLoginItemProblem(status: SMAppService.mainApp.status, registrationError: nil)
    }

    func updateLoginItemProblem(status: SMAppService.Status, registrationError: String?) {
        guard launchAtLogin else {
            if let registrationError {
                loginItemNeedsApproval = true
                loginItemProblem = "Headroom could not remove the login item (\(registrationError)). Check Login Items in System Settings."
            } else if status == .enabled || status == .requiresApproval {
                loginItemNeedsApproval = true
                loginItemProblem = "Headroom is still registered in macOS Login Items. Disable it in System Settings \u{2192} Login Items."
            } else {
                loginItemProblem = nil
                loginItemNeedsApproval = false
            }
            return
        }
        switch status {
        case .enabled:
            loginItemProblem = nil
            loginItemNeedsApproval = false
        case .requiresApproval:
            loginItemNeedsApproval = true
            loginItemProblem = "macOS requires your approval in System Settings \u{2192} Login Items before Headroom can launch at login."
        case .notRegistered, .notFound:
            loginItemNeedsApproval = true
            if let registrationError {
                loginItemProblem = "Headroom could not register as a login item (\(registrationError)). Check Login Items in System Settings."
            } else {
                loginItemProblem = "Headroom is not currently enabled in macOS Login Items."
            }
        @unknown default:
            loginItemNeedsApproval = true
            loginItemProblem = registrationError
        }
    }

    private func applyLaunchAtLogin() {
        var registrationError: String?
        do {
            if launchAtLogin {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                let status = SMAppService.mainApp.status
                if status == .enabled || status == .requiresApproval { try SMAppService.mainApp.unregister() }
            }
        } catch {
            // Die Anmeldung wurde abgelehnt. Der **Wunsch bleibt stehen** — Schalter wie
            // Ablage —, und beim nächsten Start wird es erneut versucht. Ihn hier
            // zurückzusetzen hieße doppelt verlieren: `didSet` überschriebe die Ablage,
            // und der Neuversuch beim Start entfiele gleich mit. Genau daran ist der
            // Schalter früher gescheitert — einmal abgelehnt, für immer aus.
            registrationError = error.localizedDescription
            NSLog("Headroom: Autostart nicht anzumelden: \(error.localizedDescription)")
        }
        updateLoginItemProblem(status: SMAppService.mainApp.status, registrationError: registrationError)
    }

    func flushPersistence() {
        pressureFile.save(history)
        chargeHistory.save(to: Self.chargeFile)
        recorder.save(synchronously: true)
        activityHistory.save(synchronously: true)
        radar.flush()
    }

    /// Gesichert wird in `applicationWillTerminate` — einmal, nicht zweimal.
    func quit() {
        NSApplication.shared.terminate(nil)
    }
}
