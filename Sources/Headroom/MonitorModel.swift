import Foundation
import Combine
import SwiftUI
import AppKit
import ServiceManagement

/// Die drei Seiten des Fensters.
enum Page { case main, settings, explanation }

/// Was das Fenster gerade zeigt. Alle drei teilen sich Diagramm-Zeitachse,
/// Gestaltung und — wo es sie gibt — die Programmliste.
enum Metric: String, CaseIterable, Identifiable {
    case ram, cpu, gpu, energy, battery, thermal, agents
    var id: String { rawValue }
    var label: String {
        switch self {
        case .agents: return "AI"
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

    /// Alle Ansichten mit Segment im Fenster. Das Dashboard „AI agents“ ist kein
    /// Segment: sieben passen nicht in 384 Punkte, und `metricOrder` steuert auch die
    /// Punkte in der Menüleiste. Es wird über sein eigenes Item geöffnet.
    static let windowMetrics: [Metric] = [.ram, .cpu, .gpu, .energy, .battery, .thermal]

    /// Prüft eine gespeicherte Reihenfolge: Unbekanntes, Doppeltes und „agents“ fallen
    /// weg, fehlende Ansichten kommen hinten an.
    static func sanitizedOrder(_ stored: [String]) -> [Metric] {
        var order: [Metric] = []
        for metric in stored.compactMap(Metric.init(rawValue:))
        where windowMetrics.contains(metric) && !order.contains(metric) {
            order.append(metric)
        }
        return order + windowMetrics.filter { !order.contains($0) }
    }

    var isLoadDetail: Bool { self == .cpu || self == .gpu }

    /// Das erste CPU/GPU-Segment bestimmt die Position von Load.
    static func resourceOrder(_ order: [Metric]) -> [Metric] {
        let load = order.first(where: \.isLoadDetail)
        return order.filter { !$0.isLoadDetail || $0 == load }
    }

    static func loadDetail(savedMetric: Metric, preference: String?) -> Metric {
        if savedMetric.isLoadDetail { return savedMetric }
        return Metric(rawValue: preference ?? "") == .gpu ? .gpu : .cpu
    }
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

/// Die Farbstufen (0…31) der Menüleisten-Punkte, alle vier Anzeigen in einem Wert.
///
/// `nil` heißt grau: kein Wert da (etwa keine Grafikeinheit). `Equatable`, damit die
/// Zuweisung im Tick vergleichen kann: gemessen wird jede Sekunde, zugewiesen nur bei
/// echter Änderung — sonst zeichnete die Menüleiste rund um die Uhr im Sekundentakt neu.
struct DotSteps: Equatable {
    var ram: Int? = 0
    var cpu: Int? = 0
    var gpu: Int? = 0
    /// Der Engpass aus Prozessor und Grafik — der Punkt im Stil „zwei Punkte".
    var compute: Int? = 0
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
    /// Die Verlaufsfarben der Punkte als Stufen.
    @Published fileprivate(set) var steps = DotSteps()
    /// Hover-Text und Bedienungshilfe der Punkte: die Einzelwerte, die ein Punkt allein nicht nennt.
    @Published fileprivate(set) var dotsTooltip = ""
    /// `nil`, wenn die Anzeige abgeschaltet ist oder der Mac keine Leistung meldet.
    @Published fileprivate(set) var watts: WattsReadout?
    /// `nil` ohne Akku oder bei abgeschalteter Anzeige.
    @Published fileprivate(set) var battery: BatteryReadout?
    /// `nil`, wenn die Anzeige aus ist oder der Mac keine Sensoren meldet.
    @Published fileprivate(set) var temperature: TemperatureReadout?
    /// Arbeitende Chats und Subagenten fürs AI-Item; `nil` = keine Messung.
    @Published fileprivate(set) var aiWorking: AIWorking?
}

@MainActor
final class MonitorModel: ObservableObject {
    static let shared = MonitorModel()

    // MARK: Messwerte

    let menuBar = MenuBarState()
    let agentsFeed = AgentsFeed()
    private var agentsHead = AgentsHeadValues()
    /// While > 0, `refreshAgentsFeed` only records that a publish is due; the last batch end flushes it once.
    private var feedBatchDepth = 0
    private var feedRefreshPending = false
    private var latestPower = PowerSampler.Reading()
    private var latestBattery = BatterySampler.Reading()
    private var smoothedCPU = 0.0
    private var smoothedGPU: Double?
    private var temperatureDue = false
    private var testPowerOverride: PowerSampler.Reading? = nil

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
            if oldValue != .main, showingEnergy { resumePowerMeasurement() }
            syncAgentsDashboard()
        }
    }

    /// Gewählter Messwert, über Sitzungen hinweg gemerkt.
    @Published var metric: Metric {
        didSet {
            defaults.set(metric.rawValue, forKey: "metric")
            if metric.isLoadDetail {
                loadDetail = metric
                defaults.set(metric.rawValue, forKey: "loadDetail")
            }
            refreshDemandedProcesses()
            updateThermalTrace()
            if oldValue != .energy, oldValue != .battery, showingEnergy { resumePowerMeasurement() }
            syncAgentsDashboard()
        }
    }
    private(set) var loadDetail: Metric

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
    /// Zahl busy und Summen der Agenten; bleibt bei geschlossenem Dashboard erhalten.
    @Published private(set) var agentSummary: AgentSummary?
    /// Voller Bericht, nur bei offenem Dashboard gefüllt.
    @Published private(set) var agentReport: AgentReport? {
        didSet {
            refreshAgentVisibleRows()
            refreshAgentsFeed()
        }
    }
    @Published private(set) var agentReserve = AgentsReserve() {
        didSet { refreshAgentsFeed() }
    }
    /// Gruppe je Chat (mit Hysterese), nur bei offenem Dashboard.
    @Published private(set) var agentGroups: [String: AgentGroup] = [:] {
        didSet { refreshAgentsFeed() }
    }
    @Published private(set) var agentSinceMinutes: [String: Int] = [:] {
        didSet { refreshAgentsFeed() }
    }
    private(set) var agentHistoryNow: TimeInterval?
    private var agentGroupMemory = AgentGroupMemory()
    private var agentReportHeld = false
    private var collapsedAgentChats: [String: AgentGroup] = [:]
    private var openedAgentChats: Set<String> = []
    private var agentCollapsePending: [String: Date] = [:]
    private var agentLastWorkByChat: [String: TimeInterval] = [:]
    private var reserveLowSince: Date?
    private var reserveUserActionPending = false
    private var agentActionSurface: AgentsSurface = .board
    // Auch der nachgelagerte Board-Callback darf eine Blasenaktion nicht zum Schrumpfen nutzen.
    // Ein regulärer Agentenlauf oder die nächste Boardaktion gibt das Schrumpfen wieder frei.
    private var reserveActionFromBubble = false
    /// Aufgeklappte Hauptchats (ids). Nur im Speicher, nie auf der Platte; leer beim Schließen (R12).
    @Published private(set) var expandedAgentChats: Set<String> = [] {
        didSet { refreshAgentsFeed() }
    }
    private var agentHistorySelections: [AgentsSurface: String] = [:]
    /// Bildschirmdeckel für die Chat-Liste im angepinnten Board.
    @Published private(set) var agentListCeiling: Double = .greatestFiniteMagnitude {
        didSet { refreshAgentsFeed() }
    }
    private var agentPopoverHeightCeiling: CGFloat = .greatestFiniteMagnitude
    let agentPopoverSizeChanged = PassthroughSubject<Void, Never>()
    /// AgentChat.id der „left running“-Zeile, die auf den zweiten Klick wartet (Quit).
    @Published private(set) var armedLeftRunning: String? {
        didSet { refreshAgentsFeed() }
    }
    private var leftRunningArming = LeftRunningQuit.Arming()
    private var highSince: [String: Date] = [:]

    @Published var expanded: Set<String> = []

    /// Ampelfarbe der gerade gezeigten Ansicht: Speicherdruck im RAM-Modus,
    /// Wärmezustand bei Prozessor und Grafik.
    var stateLevel: PressureLevel { metric == .ram ? sample.level : thermal }

    // MARK: Einstellungen

    @Published var notifyOnPressure: Bool {
        didSet {
            defaults.set(notifyOnPressure, forKey: "notifyOnPressure")
            let startingScans = processTimer == nil
            applyProcessScanCadence()
            if startingScans, processTimer != nil { refreshProcesses() }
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
        didSet { defaults.set(metricOrder.map(\.rawValue), forKey: "metricOrder") }
    }

    /// Verschiebt eine Ansicht an eine Stelle. Herausnehmen und neu einsetzen, nicht
    /// tauschen: beim Tausch überspränge das Segment dazwischenliegende, sobald man
    /// über mehrere zieht.
    func moveResourceMetric(_ metric: Metric, to target: Metric) {
        guard metric != target, let from = metricOrder.firstIndex(of: metric),
              let to = metricOrder.firstIndex(of: target) else { return }
        var order = metricOrder
        let moved = metric.isLoadDetail ? order.filter(\.isLoadDetail) : [metric]
        order.removeAll { moved.contains($0) }
        guard let index = order.firstIndex(of: target) else { return }
        order.insert(contentsOf: moved, at: index + (from < to ? 1 : 0))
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

    /// Zwei oder drei Punkte in der Menüleiste. Die Einzelschalter in `visibleDots`
    /// gelten nur im Stil `.three`.
    @Published var dotStyle: DotStyle {
        didSet { defaults.set(dotStyle.rawValue, forKey: "dotStyle") }
    }

    /// Die Watt-Anzeige in der Menüleiste.
    @Published var showWatts: Bool {
        didSet {
            defaults.set(showWatts, forKey: "showWatts")
            if showWatts, !measuresPower(showWatts: oldValue) { resumePowerMeasurement() }
        }
    }
    /// Die Temperatur in der Menüleiste. **Nutzerentscheid: standardmäßig aus.** Wer sie
    /// schon an hatte, wird einmalig auf aus gesetzt (`MenuBarDefaults.migrate`); wer sie
    /// danach wieder einschaltet, behält sie.
    @Published var showTemperature: Bool {
        didSet {
            defaults.set(showTemperature, forKey: "showTemperature")
            // Gleich einmal messen, sonst erschiene das Item erst mit dem nächsten
            // Temperatur-Tick.
            if samplingActive, showTemperature, thermalTimer == nil { thermalReading = thermalSampler.sample() }
            updateTemperatureReadout()
        }
    }
    /// Der Ladestand in der Menüleiste.
    @Published var showBattery: Bool {
        didSet {
            defaults.set(showBattery, forKey: "showBattery")
            if showBattery, latestBattery.available, !measuresPower(showBattery: oldValue) {
                resumePowerMeasurement()
            } else {
                updateBatteryReadout()
            }
        }
    }
    /// Das AI-Item in der Menüleiste. Aus: keine Agentenmessung.
    @Published var showAIItem: Bool {
        didSet {
            defaults.set(showAIItem, forKey: "showAIItem")
            if !showAIItem { FloatingWindow.unpinAgentsBoard() }
            updateAgentCadence()
        }
    }
    @Published var showAIPeerUnreachable: Bool {
        didSet {
            defaults.set(showAIPeerUnreachable, forKey: "showAIPeerUnreachable")
            updateDeviceCount()
        }
    }
    /// Gespeicherter Lightweight-Modus (Konzept §3.1), voreingestellt aus.
    /// Die Menüleiste bleibt beim Takt von 1 s.
    @Published var lightweightMode: Bool {
        didSet {
            Lightweight.save(lightweightMode, defaults: defaults)
            applyLightweight()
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
    private let powerSampler: PowerSampler
    private var powerSampleCount = 0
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
    private var thermalTimerInterval: TimeInterval = 0
    private var tickCount = 0
    private var powerDirection = PowerDirection.Tracker()
    private let scanner = ProcessScanner()
    private let radar = LeakRadar()
    private let notifier = Notifier()
    private let defaults = UserDefaults.standard
    /// M-C1: Zustand für den Abfrage-Socket. Der Server-Faden sieht nur ihn (hinter eigenem Lock), nie das Modell.
    let queryState = QueryState()
    let remote: RemoteMonitor
    @Published private(set) var remoteStates: [RemoteHostState] = [] {
        didSet {
            refreshAgentVisibleRows()
            updateDeviceCount()
            refreshAgentsFeed()
        }
    }
    @Published private(set) var remoteHosts: [String] {
        didSet {
            if remoteHosts != oldValue { refreshAgentVisibleRows() }
            refreshAgentsFeed()
        }
    }
    @Published private(set) var remoteHostPaths: [String: String]
    @Published private(set) var availableRemoteHosts: [String] = []
    @Published var agentsTab: String {
        didSet {
            defaults.set(agentsTab, forKey: "agentsTab")
            if agentActionSurface == .board { reserveUserActionPending = true }
            reserveActionFromBubble = agentActionSurface == .bubble
            refreshAgentVisibleRows()
            refreshAgentsFeed()
        }
    }
    @Published var agentsKeepExpanded: Bool {
        didSet {
            Self.saveKeepExpanded(agentsKeepExpanded, defaults: defaults)
            if agentActionSurface == .board { reserveUserActionPending = true }
            reserveActionFromBubble = agentActionSurface == .bubble
            updateAgentExpansion(actionSurface: agentActionSurface)
            refreshAgentsFeed()
        }
    }

    @Published var agentsPromptOnHover: Bool {
        didSet {
            Self.savePromptOnHover(agentsPromptOnHover, defaults: defaults)
            refreshAgentsFeed()
        }
    }

    static func promptOnHoverSetting(defaults: UserDefaults) -> Bool {
        defaults.object(forKey: "agentsPromptOnHover") as? Bool ?? true
    }

    static func savePromptOnHover(_ value: Bool, defaults: UserDefaults) {
        defaults.set(value, forKey: "agentsPromptOnHover")
    }

    static func keepExpandedSetting(defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: "agentsKeepExpanded")
    }

    static func saveKeepExpanded(_ value: Bool, defaults: UserDefaults) {
        defaults.set(value, forKey: "agentsKeepExpanded")
    }

    @Published var remoteItemsYielded = false {
        didSet {
            if remoteItemsYielded != oldValue { updateRemoteDemand() }
        }
    }
    private var agentBoardVisibleRows = 0

    private var pressureTimer: Timer?
    private var processTimer: Timer?
    private var activityObservers: [(NotificationCenter, NSObjectProtocol)] = []
    private var displayVisibility = BoardVisibility()
    private var monitoringStopped = false
    private var samplingActive: Bool { !monitoringStopped && displayVisibility.isVisible }

    private let agentWorker = AgentSamplingWorker()
    private var agentTimer: Timer?
    private var agentScanInFlight = false
    private var agentScanPending = false
    private var pendingAgentQuit: AgentChat?
    private var agentPromptSources: AgentSampler.PromptSources?
    /// Systemprozesse aus dem letzten `top`-Scan mit Systemwerten (K4c); das Dashboard braucht sie nur für „Other“.
    private var systemLoads: [SystemLoad] = []
    private var systemLoadsAt: TimeInterval?
    private var agentCadence = AgentCadence.off
    private var agentCadenceLightweight = false
    private var agentsDashboardOpen = false
    private var isPopoverOpen = false
    /// Menü-Popup und schwebendes Fenster können beim Übergeben kurz gleichzeitig
    /// existieren. Ein Zähler hält ihren Lebenszyklus ausgeglichen.
    private var openSurfaceCount = 0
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
    /// Bei Hintergrundbedarf seltener messen als in der offenen Programmliste.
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
        let sshDirectory = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh")
        let available = RemoteHostList.sshDirectoryIsSafe(sshDirectory)
            ? RemoteHostList.aliases(sshDirectory: sshDirectory) : []
        availableRemoteHosts = available
        remote = RemoteMonitor(transport: SSHRunner(), sshDirectorySafe: {
            RemoteHostList.sshDirectoryIsSafe(sshDirectory)
        }, observesDisplayState: false)
        remoteHosts = RemoteHostList.enabled(stored: UserDefaults.standard.object(forKey: "remoteHosts"), available: available)
        remoteHostPaths = RemoteHostList.paths(stored: UserDefaults.standard.object(forKey: "remoteHostPaths"))
        agentsTab = UserDefaults.standard.string(forKey: "agentsTab") ?? "all"
        agentsKeepExpanded = Self.keepExpandedSetting(defaults: UserDefaults.standard)
        agentsPromptOnHover = Self.promptOnHoverSetting(defaults: UserDefaults.standard)

        // Leistung und Temperatur sprechen mit demselben SMC-Kanal. Zwei nahezu
        // identische Verbindungen samt doppeltem Parser brachten keinen Parallelitäts-
        // gewinn — alle Messungen laufen ohnehin geordnet auf dem Haupt-Actor.
        let sharedSMC = SMCReader()
        powerSampler = PowerSampler(smc: sharedSMC)
        thermalSampler = ThermalSampler(smc: sharedSMC)

        Self.adoptLegacySettings()
        MenuBarDefaults.migrate(defaults)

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
        metricOrder = Metric.sanitizedOrder(defaults.array(forKey: "metricOrder") as? [String] ?? [])
        menuBarArrangement = defaults.stringArray(forKey: "menuBarArrangement") ?? []
        showWatts = defaults.object(forKey: "showWatts") as? Bool ?? true
        showBattery = defaults.object(forKey: "showBattery") as? Bool ?? true
        showAIItem = defaults.object(forKey: "showAIItem") as? Bool ?? true
        showAIPeerUnreachable = defaults.object(forKey: "showAIPeerUnreachable") as? Bool ?? true
        showTemperature = defaults.object(forKey: "showTemperature") as? Bool ?? false
        lightweightMode = Lightweight.setting(defaults: defaults)
        dotStyle = DotStyle(rawValue: defaults.string(forKey: "dotStyle") ?? "") ?? .two
        historySpan = HistorySpan(rawValue: defaults.integer(forKey: "historySpan")) ?? .min30
        // Beim allerersten Start: Programme offen, Details zu. Sobald jemand selbst
        // auf- oder zuklappt, wird der Wert geschrieben und gewinnt ab dann.
        showDetails = defaults.bool(forKey: "showDetails")
        programsExpanded = defaults.object(forKey: "programsExpanded") as? Bool ?? true
        listHeight = defaults.object(forKey: "listHeight") as? Double ?? 280
        let savedMetric = Metric(rawValue: defaults.string(forKey: "metric") ?? "") ?? .ram
        loadDetail = Metric.loadDetail(savedMetric: savedMetric, preference: defaults.string(forKey: "loadDetail"))
        metric = savedMetric

        sample = sampler.sample()
        history = Self.loadHistory()
        notifier.onProblem = { [weak self] problem in self?.notificationProblem = problem }
        notifier.activate()
        if notifyOnPressure { notifier.requestAuthorization() }
        scanner.onTeamIDsResolved = { [weak self] in self?.refreshDemandedProcesses() }
        applyHistorySpan()
        // Den gespeicherten Autostart-Wunsch durchsetzen. Ein Programm, das nach einem
        // gescheiterten Versuch nie wieder fragt, wirkt wie eines, das nicht kann.
        if launchAtLogin { applyLaunchAtLogin() }
        remote.onUpdate = { [weak self] states in self?.remoteStates = states }
        remote.configure(hosts: remoteHosts, paths: remoteHostPaths)
        updateRemoteDemand()
        start()
    }

    // MARK: Takt

    private func start() {
        // Erst binden, dann übergeben (Grund wie beim `pressureTimer`): Der Handler läuft auf dem Server-Faden
        // und springt auf den Hauptfaden.
        queryState.setDemandHandler { [weak self] in
            guard let self else { return }
            Task { @MainActor in self.remoteAgentsDemanded() }
        }
        observeDisplayActivity(NSWorkspace.shared.notificationCenter,
                               NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                               reason: "screen")
        observeDisplayActivity(DistributedNotificationCenter.default(),
                               Notification.Name("com.apple.screenIsLocked"),
                               Notification.Name("com.apple.screenIsUnlocked"), reason: "lock")
        // Der Akku meldet sich von selbst; abgefragt wird er nur bei offener Ansicht.
        batterySampler.start { [weak self] in
            guard let self else { return }
            self.latestBattery = self.batterySampler.reading
            self.battery = self.latestBattery
            // Der Ladestand kommt allein aus diesen Meldungen — im Sekundentakt
            // abgefragt würde er nichts Neues sagen und nur Registry-Zugriffe kosten.
            self.updateBatteryReadout()
        }
        // Einmal von Hand: `start` füllt den Sampler, meldet sich aber erst wieder,
        // wenn sich etwas ändert — und bis der Ladestand um ein Prozent springt, kann
        // eine Viertelstunde vergehen. Ohne diese Zeile fehlte das Symbol so lange.
        latestBattery = batterySampler.reading
        battery = latestBattery
        updateBatteryReadout()
        resumeSampling()
    }

    private func observeDisplayActivity(_ center: NotificationCenter, _ pause: Notification.Name,
                                        _ resume: Notification.Name, reason: String) {
        for (name, hidden) in [(pause, true), (resume, false)] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.setDisplayInactive(hidden, reason: reason)
                }
            }
            activityObservers.append((center, token))
        }
    }

    private func setDisplayInactive(_ inactive: Bool, reason: String) {
        let wasActive = samplingActive
        displayVisibility.set(reason, hidden: inactive)
        guard wasActive != samplingActive else { return }

        if samplingActive {
            agentsFeed.setVisible(agentsDashboardIsVisible)
            resumeSampling()
            remote.setDisplayPaused(false)
        } else {
            remote.setDisplayPaused(true)
            pauseSampling()
            agentsFeed.setVisible(false)
        }
    }

    private func pauseSampling() {
        pressureTimer?.invalidate()
        pressureTimer = nil
        processTimer?.invalidate()
        processTimer = nil
        thermalTimer?.invalidate()
        thermalTimer = nil
        agentTimer?.invalidate()
        agentTimer = nil
        highSince.removeAll()
        invalidateAgentMeasurement()
        agentWorker.discardTranscripts()
    }

    private func resumeSampling() {
        pressureTimer = Timer.scheduledTimer(withTimeInterval: pressureInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickPressure() }
        }
        pressureTimer?.tolerance = Tuning.tickTolerance
        refreshDemandedProcesses()
        updateThermalTrace()
        tickPressure(forcePublish: true)
        tickAgents()
    }

    func stop() {
        guard !monitoringStopped else { return }
        monitoringStopped = true
        pauseSampling()
        agentWorker.reset()
        for (center, token) in activityObservers { center.removeObserver(token) }
        activityObservers.removeAll()
        queryState.setDemandHandler(nil)
        remote.shutdown()
    }

    deinit {
        for (center, token) in activityObservers { center.removeObserver(token) }
        for timer in [pressureTimer, processTimer, thermalTimer, agentTimer] { timer?.invalidate() }
    }

    private func applyLightweight() {
        // K3a und K3b machen den Agententakt und die TEMP-Spur modusabhängig.
        // Das Höchstalter der Werte aus `top` und der Verlauf prüfen das Flag beim nächsten Scan bzw. Tick.
        updateThermalTrace()
        updateAgentCadence()
    }

    /// M-Ü0: Der schnelle Scan lohnt nur, wo die Programmliste zu sehen ist (RAM, CPU). Das Agenten-Dashboard
    /// misst selbst (`AgentSampler`); dort kostete der Scan ~66 ms je 10 s (sample 2026-11-16) ohne Gegenwert.
    static func wantsFastProcessScan(popoverOpen: Bool, metric: Metric) -> Bool {
        popoverOpen && (metric == .ram || metric == .cpu)
    }

    private func applyProcessScanCadence() {
        let foreground = Self.wantsFastProcessScan(popoverOpen: isPopoverOpen, metric: metric)
        // The RAM and CPU lists are the consumers of the leak radar and runaway history.
        let background = notifyOnPressure || queryState.agentsDemanded(now: Date())
        guard samplingActive, foreground || background else {
            processTimer?.invalidate()
            processTimer = nil
            highSince.removeAll()
            return
        }
        let interval = foreground ? foregroundScanInterval : backgroundScanInterval
        guard processTimer?.timeInterval != interval else { return }
        processTimer?.invalidate()
        processTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDemandedProcesses() }
        }
    }

    private func refreshDemandedProcesses() {
        applyProcessScanCadence()
        if processTimer != nil { refreshProcesses() }
    }

    // Nur der sichtbare Energiereiter zählt für die Detailwerte.
    private var showingEnergy: Bool {
        isPopoverOpen && page == .main && (metric == .energy || metric == .battery)
    }

    private func measuresPower(showWatts: Bool? = nil, showBattery: Bool? = nil) -> Bool {
        Lightweight.measuresPower(lightweight: lightweightMode, showWatts: showWatts ?? self.showWatts,
                                  showBattery: showBattery ?? self.showBattery, batteryPresent: latestBattery.available,
                                  showingEnergy: showingEnergy)
    }

    private func measurePower(detailed: Bool) {
        powerSampleCount += 1
        latestPower = testPowerOverride ?? powerSampler.sample(detailed: detailed)
    }

    /// Beim Öffnen der Energieansicht oder Einschalten des ersten Items gleich messen.
    private func resumePowerMeasurement() {
        guard samplingActive, lightweightMode else { return }
        measurePower(detailed: showingEnergy)
        power = latestPower
        updateWatts()
        updateBatteryReadout()
    }

    private func tickPressure(computeOverride: (cpu: CPUSampler.Reading, gpu: GPUSampler.Reading)? = nil,
                              temperatureOverride: ThermalSampler.Reading? = nil, forcePublish: Bool = false) {
        guard samplingActive else { return }
        tickCount += 1
        // Die Menüleiste bleibt im 1-s-Takt (Owner-Entscheidung). Nur die offene Blase
        // wird im Lightweight-Modus alle 2 s neu berechnet. Die TEMP-Spur hat als
        // ausgewiesene Ausnahme ihren eigenen Takt.
        let publish = forcePublish || Lightweight.publishesBubble(tick: tickCount, lightweight: lightweightMode,
                                                  popoverOpen: isPopoverOpen)
        let lightweightOpen = lightweightMode && isPopoverOpen
        var fresh = sampler.sample()

        // Prozessor und Grafik im selben Takt — alle drei Kurven teilen sich damit
        // dieselben Zeitpunkte, und der Zeiger über dem Diagramm trifft immer einen
        // Messwert, egal welche Ansicht gerade gewählt ist.
        let cpuReading = computeOverride?.cpu ?? cpuSampler.sample()
        let gpuReading = computeOverride?.gpu ?? gpuSampler.sample()
        fresh.measuredCPUPercent = cpuReading.measured ? cpuReading.usagePercent : nil
        fresh.gpuPercent = gpuReading.utilizationMeasured ? gpuReading.utilization : nil
        let thermalNow = PressureLevel.fromThermal(ProcessInfo.processInfo.thermalState)

        let showingEnergy = self.showingEnergy
        if measuresPower() {
            measurePower(detailed: showingEnergy)
        } else {
            // L2b: Kein SMC-Zugriff ohne Abnehmer.
            latestPower = PowerSampler.Reading()
        }
        if showingEnergy {
            batterySampler.refresh()
            latestBattery = batterySampler.reading
        }

        // Die Temperatur gehört in denselben Schnappschuss. Früher wurde sie erst
        // nach dem Anhängen an `history` gelesen; die Temperaturkurve hinkte dadurch
        // bei geschlossenem Fenster immer genau einen Tick hinterher.
        if tickCount % Lightweight.temperatureEveryNTicks(lightweight: lightweightMode) == 0 {
            temperatureDue = true
        }
        // Die knappe Messung hat bei geschlossener Ansicht genau einen Abnehmer: das
        // Temperatur-Item der Menüleiste. Ist es aus, wird auch nicht gemessen — die
        // 19 SMC-Zugriffe waren 80 % der Kosten des Sekundentakts.
        var temperatureMeasuredNow = false
        if thermalTimer == nil, showTemperature, publish, temperatureDue || !thermalReading.available {
            temperatureDue = false
            thermalReading = temperatureOverride ?? thermalSampler.sample()
            temperatureMeasuredNow = true
            updateTemperatureReadout()
        }
        let recordTemperature = Lightweight.recordsTemperature(measuredNow: temperatureMeasuredNow,
                                                               traceRunning: thermalTimer != nil)

        fresh.watts = latestPower.systemTotal
        fresh.dcInWatts = latestPower.dcIn
        // Der Ladestand kommt aus den Meldungen des Systems und steht deshalb auch bei
        // geschlossenem Fenster bereit — die Kurve hat damit keine Löcher.
        fresh.batteryPercent = latestBattery.charge
        // Nur Gemessenes aufzeichnen; ein stehengebliebener Wert wäre eine erfundene Kurve.
        fresh.cpuTemperature = recordTemperature ? thermalReading.cpuMax : nil
        fresh.gpuTemperature = recordTemperature ? thermalReading.gpuMax : nil
        fresh.thermal = thermalNow

        if publish {
            sample = fresh
            cpu = cpuReading
            gpu = gpuReading
            thermal = thermalNow
            power = latestPower
            if showingEnergy { battery = latestBattery }
        }
        // Das optionale GPU-Feld bleibt leer, wenn der Treiber keine Auslastung meldet.
        let queryGPU = gpuReading.utilizationMeasured ? gpuReading : GPUSampler.Reading()
        queryState.update(system: QueryState.system(sample: fresh, cpu: cpuReading, gpu: queryGPU,
                                                    cores: ProcessInfo.processInfo.processorCount))

        // **Uhr zurückgestellt:** was jetzt in der Zukunft läge, fällt weg. Sonst stünde
        // das Diagramm still, bis die Uhr den alten Stand wieder eingeholt hat.
        if publish, let last = history.last, fresh.time < last.time {
            history.removeAll { $0.time > fresh.time }
        }
        // Gemessen wird immer, aufgezeichnet nur im Punktabstand des Fensters — und nie
        // die erste Prozessormessung, die mangels Vorwert eine erfundene Null ist.
        if cpuReading.measured,
           Lightweight.appendsHistory(sinceLast: history.last.map { fresh.time.timeIntervalSince($0.time) },
                                     pointInterval: historyPointInterval, publish: publish,
                                     lightweightOpen: lightweightOpen) {
            history.append(Lightweight.recorded(fresh, lightweight: lightweightMode))
            trimHistory()
        }

        // Bei geschlossener Temperatur-Ansicht bleibt von den teuren Messungen nur die
        // Temperatur selbst übrig — zwei Zahlen für die Menüleiste. Die Aufschlüsselung
        // und der Takt stehen ausschließlich in jener Ansicht und werden deshalb auch
        // nur dort gemessen. Ist sie offen, misst ihr eigener, feinerer Takt beides,
        // und hier wäre es doppelt.
        updateSmoothedReadings(cpu: cpuReading.measured ? cpuReading.usagePercent : nil,
                               gpu: fresh.gpuPercent, publish: publish)
        updateMenuBar(sample: fresh)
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
        persistIfDue()
    }

    // MARK: Die feine Aufzeichnung der Temperatur-Ansicht

    /// Startet oder beendet den zweiten Takt.
    ///
    /// Er läuft ausschließlich, solange die Temperatur-Ansicht offen ist, und beginnt
    /// bei jedem Öffnen mit leerem Diagramm — Owner-Vorgabe. Das ist auch das ehrlichere
    /// Bild: was zwischen zwei Sitzungen geschah, hat niemand gemessen, und eine Kurve,
    /// die über die Lücke hinwegzeichnet, behauptete es trotzdem.
    private func updateThermalTrace() {
        let wanted = samplingActive && isPopoverOpen && metric == .thermal
        let interval = Lightweight.thermalTraceInterval(lightweight: lightweightMode)
        let previousTimer = thermalTimer
        guard wanted != (previousTimer != nil) || (wanted && interval != thermalTimerInterval) else { return }

        guard wanted else {
            thermalTimer?.invalidate()
            thermalTimer = nil
            // Der Takt wird jetzt nicht mehr gemessen. Ihn stehenzulassen hieße, eine
            // Minuten alte Zahl weiter als aktuell auszugeben.
            frequency = FrequencySampler.Reading()
            return
        }

        // Konzept §3.1: Beim Umschalten bleiben die Punkte mit ihrer Zeit erhalten.
        // Die Zeichnung legt sie nach ThermalPoint.time.
        let nextFire = previousTimer?.fireDate ?? Date().addingTimeInterval(interval)
        previousTimer?.invalidate()
        if previousTimer == nil {
            thermalTrace.removeAll()
            frequencySampler.reset()
        }
        let timer = Timer(fire: nextFire, interval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickThermal() }
        }
        // Ohne `.common` steht die Aufzeichnung still, solange jemand die Liste scrollt.
        RunLoop.main.add(timer, forMode: .common)
        thermalTimer = timer
        thermalTimerInterval = interval
        if previousTimer == nil { tickThermal() }
    }

    private func tickThermal() {
        guard samplingActive else { return }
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

    /// Je Punkt eine Hysterese gegen Flackern bei konstanter Last (siehe `LoadStepTracker`).
    private var ramStep = LoadStepTracker()
    private var cpuStep = LoadStepTracker()
    private var gpuStep = LoadStepTracker()
    private var computeStep = LoadStepTracker()

    /// Was Kopfzahlen und Punktfarben zeigen: das Mittel der letzten beiden Ticks.
    /// Das **Diagramm** greift weiter auf `sample` zu und zeichnet die ungeglätteten
    /// Sekundenwerte — die Kurve soll die Wahrheit zeigen; nur die Anzeigen, die man
    /// abliest, sollen nicht zittern.
    @Published private(set) var displayCPU: Double = 0
    @Published private(set) var displayGPU: Double = 0
    /// Erst nach der ersten echten Prozessormessung gibt es Werte; davor zeigt die
    /// Menüleiste „—“ und einen grauen Punkt statt einer erfundenen Null.
    private var displayMeasured = false

    var displayGPUPercent: Double? {
        guard displayMeasured, gpu.utilizationMeasured else { return nil }
        return displayGPU
    }

    /// Geglättete Lasten für die Klickauswahl des Compute-Punkts, als Anteil von 0 bis 1.
    var menuBarComputeLoad: (cpu: Double, gpu: Double?) {
        (smoothedCPU / 100, smoothedGPU.map { $0 / 100 })
    }

    private func updateSmoothedReadings(cpu: Double?, gpu: Double?, publish: Bool) {
        func push(_ value: Double, into buffer: inout [Double]) -> Double {
            buffer.append(value)
            if buffer.count > Tuning.smoothingTicks { buffer.removeFirst() }
            return buffer.reduce(0, +) / Double(buffer.count)
        }
        if let cpu {
            displayMeasured = true
            smoothedCPU = push(cpu, into: &recentCPU)
            if publish { displayCPU = smoothedCPU }
        }
        if let gpu {
            let smoothed = push(gpu, into: &recentGPU)
            smoothedGPU = smoothed
            if publish { displayGPU = smoothed }
        } else {
            recentGPU.removeAll(keepingCapacity: true)
            smoothedGPU = nil
        }
    }

    /// Der Wärmezustand fließt bewusst **nicht** mehr in die Menüleiste ein. Bis v1.1
    /// zeigte der eine Punkt `max(Druck, Wärme)`; jetzt sagen die Punkte „wie
    /// ausgelastet", und wie es dem Mac dabei geht, sagen die Thermal-Bänder hinter
    /// den Kurven im Fenster.
    private func updateMenuBar(sample: MemorySample) {
        // Nur bei echter Änderung zuweisen: im Leerlauf zeichnet die Menüleiste damit
        // gar nichts, obwohl jede Sekunde gemessen wird. CPU und GPU sind schon über
        // `Tuning.smoothingTicks` gemittelt; RAM wird nicht zusätzlich geglättet — er ändert
        // sich langsam, und die Hysterese der Stufen genügt.
        let cpu = displayMeasured ? Load.cpu(percent: smoothedCPU) : nil
        let gpuPercent = displayMeasured ? smoothedGPU : nil
        let gpu = gpuPercent.flatMap { Load.gpu(percent: $0, available: true) }
        let ram = Load.ram(usedFraction: sample.usedPercent / 100, pressure: sample.level)
        let compute = Load.compute(cpu: cpu, gpu: gpu)
        let nextSteps = DotSteps(
            ram: ramStep.update(ram),
            cpu: cpuStep.update(cpu),
            gpu: gpuStep.update(gpu),
            compute: computeStep.update(compute)
        )
        if menuBar.steps != nextSteps { menuBar.steps = nextSteps }
        let nextTip = DotTooltip.text(
            cpuPercent: displayMeasured ? smoothedCPU : nil,
            gpuPercent: gpuPercent,
            memoryPercent: sample.usedPercent,
            pressure: sample.level
        )
        if menuBar.dotsTooltip != nextTip { menuBar.dotsTooltip = nextTip }
    }

    private func updateBatteryReadout() {
        guard showBattery, latestBattery.available,
              let charge = batteryChargeHold.update(latestBattery.charge) else {
            if menuBar.battery != nil { menuBar.battery = nil }
            return
        }
        let next = BatteryReadout(
            charge: Int(charge.rounded()),
            flow: powerDirection.flow(
                charging: latestBattery.isCharging,
                onAC: latestBattery.onAC,
                dcIn: latestPower.dcIn,
                systemTotal: latestPower.systemTotal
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
        // `latestPower.available` fällt bei einem einzigen misslungenen PSTR-Read bereits
        // auf false. Der Hold soll genau diesen Aussetzer überbrücken, deshalb darf
        // die Verfügbarkeitsmarke ihn hier nicht vorzeitig umgehen.
        guard showWatts, let system = systemWattsHold.update(latestPower.systemTotal) else {
            if menuBar.watts != nil { menuBar.watts = nil }
            return
        }
        let dcIn = dcInWattsHold.update(latestPower.dcIn)
        let current = menuBar.watts
        let next = WattsReadout(
            dcIn: dcIn.map { Watts.settle($0, shown: current?.dcIn) },
            systemTotal: Watts.settle(system, shown: current?.systemTotal)
        )
        if current != next {
            menuBar.watts = next
            if agentsDashboardOpen {
                let head = currentAgentsHead()
                if agentsHead != head {
                    agentsHead = head
                    refreshAgentsFeed()
                }
            }
        }
    }

    private var radarContext: String { "team:\(mergeByTeamID)" }

    #if DEBUG
    // nur für Tests
    private var lastScanSystemStatsMaxAge: TimeInterval?
    #endif

    private func scanSystemStatsMaxAge() -> TimeInterval {
        let maxAge = Lightweight.systemStatsMaxAge(popoverOpen: isPopoverOpen, lightweight: lightweightMode)
        #if DEBUG
        lastScanSystemStatsMaxAge = maxAge
        #endif
        return maxAge
    }

    func refreshProcesses() {
        guard samplingActive else { return }
        // Systemprozesse kosten einen top-Aufruf im Hintergrund — nur erheben, wenn
        // eine Ansicht sie auch zeigt: die RAM-Liste per Einstellung, die CPU-Liste
        // immer, sobald das Fenster offen ist.
        let includeSystem = showEverything || (isPopoverOpen && metric == .cpu)
        let scanned = scanner.scan(
            includeSystem: includeSystem,
            mergeByTeamID: mergeByTeamID,
            systemStatsMaxAge: scanSystemStatsMaxAge()
        )
        groups = scanned
        // K4c: Wer die Systemprozesse mitgemessen hat, gibt sie dem Dashboard weiter – ohne eigenen Scan.
        if includeSystem {
            systemLoads = scanned.flatMap(\.processes).filter { !$0.killable }
                .map { SystemLoad(pid: $0.pid, name: $0.name, cpuPercent: $0.cpuPercent) }
            systemLoadsAt = ProcessInfo.processInfo.systemUptime
        }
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

    /// Den Verlauf einmal je Minute sichern. Nur beim regulären Beenden zu speichern
    /// reicht nicht: ein Abschuss, ein Absturz oder eine Abmeldung ließe das
    /// Hauptdiagramm mit einer Lücke zurück.
    private func persistIfDue() {
        guard Date().timeIntervalSince(lastPersist) > 60 else { return }
        lastPersist = Date()
        Self.saveHistory(history)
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

    // MARK: Agenten

    private(set) var agentsBoardOpen = false
    private var boardVisibility = BoardVisibility()
    private var boardTouchedAt: Date?

    func agentsBoardOpened(visible: Bool) {
        guard !agentsBoardOpen else { return }
        boardVisibility.set("occluded", hidden: !visible)
        agentsBoardOpen = true
        syncAgentsDashboard()
        agentsBoardVisibilityChanged()
    }

    func agentsBoardClosed() {
        guard agentsBoardOpen else { return }
        boardVisibility = BoardVisibility()
        boardTouchedAt = nil
        agentsBoardOpen = false
        syncAgentsDashboard()
        agentsBoardVisibilityChanged()
    }

    func agentsBoardOcclusionChanged(visible: Bool, refreshImmediately: Bool = true) {
        guard agentsBoardOpen else { return }
        boardVisibility.set("occluded", hidden: !visible)
        agentsBoardVisibilityChanged(refreshImmediately: refreshImmediately)
    }

    func agentsBoardTouched() {
        guard agentsBoardOpen, showAIItem, agentCadence != .off else { return }
        let now = Date()
        if let boardTouchedAt, now.timeIntervalSince(boardTouchedAt) < 1 { return }
        boardTouchedAt = now
        if agentCadence == .pinned { updateAgentCadence() }
    }

    private func agentsBoardVisibilityChanged(refreshImmediately: Bool = true) {
        agentsFeed.setVisible(agentsDashboardIsVisible)
        let before = agentCadence
        updateAgentCadence()
        if refreshImmediately && before == .background && agentCadence.readsTranscripts { tickAgents() }
    }

    static func heldReport(readsTranscripts: Bool, dashboardOpen: Bool,
                           fresh: AgentReport?, held: AgentReport?) -> AgentReport? {
        if readsTranscripts { return fresh }
        return dashboardOpen ? held : nil
    }

    static func agentsShown(bubble: Bool, boardOpen: Bool) -> Bool {
        bubble || boardOpen
    }

    func agentsDashboardOpened() {
        beginFeedBatch()
        defer { endFeedBatch() }
        agentsDashboardOpen = true
        agentsFeed.setVisible(agentsDashboardIsVisible)
        agentsHead = currentAgentsHead()
        refreshAgentVisibleRows()
        agentReserve = AgentsReserve()
        reserveLowSince = nil
        reserveUserActionPending = false
        reserveActionFromBubble = false
        // Aus → an misst `updateAgentCadence` schon sofort; ein zweiter Lauf direkt danach wäre sinnlos.
        let measuredByUpdate = agentCadence == .off && showAIItem
        updateAgentCadence()
        if !measuredByUpdate { tickAgents() }
        refreshAgentsFeed()
    }

    func fitAgentPopoverToScreen(top: CGFloat, screen: NSScreen?, arrowHeight: CGFloat = 0) {
        guard let screen else { return }
        let ceiling = ContentWindow.agentPopoverCeiling(top: top, visible: screen.visibleFrame, arrowHeight: arrowHeight)
        guard abs(ceiling - agentPopoverHeightCeiling) > 0.5 else { return }
        agentPopoverHeightCeiling = ceiling
        refreshAgentsFeed()
    }

    func agentsDashboardClosed() {
        agentBoardVisibleRows = 0
        agentsDashboardOpen = false
        agentsFeed.setVisible(false)
        invalidateAgentMeasurement()
        agentWorker.discardTranscripts()  // E15: Transkript-Cache nur bei offenem Dashboard
        applyAgents(summary: agentSummary, report: nil)
        agentReserve = AgentsReserve()
        reserveLowSince = nil
        reserveUserActionPending = false
        collapsedAgentChats.removeAll()
        openedAgentChats.removeAll()
        agentCollapsePending.removeAll()
        if !expandedAgentChats.isEmpty { expandedAgentChats = [] }
        agentHistorySelections.removeAll()
        // Eine Scharfschaltung überlebt das Schließen nicht: Beim nächsten Öffnen kann die Zeile eine andere sein.
        leftRunningArming.reset()
        armedLeftRunning = nil
        updateAgentCadence()
    }

    private func invalidateAgentMeasurement() {
        agentWorker.invalidate()
        agentScanPending = false
        pendingAgentQuit = nil
        agentPromptSources = nil
    }

    private func updateAgentCadence(refreshOnStart: Bool = true) {
        updateRemoteDemand()
        guard samplingActive else { return }
        let now = Date()
        let board = BoardDemand.of(open: agentsBoardOpen, visible: boardVisibility.isVisible,
                                   touchedAt: boardTouchedAt, now: now)
        let bubble = Self.agentsDashboardVisible(surfaceOpen: isPopoverOpen, metric: metric, page: page)
        let mode = AgentCadence.mode(itemShown: showAIItem, bubbleShowsAgents: bubble, board: board,
                                     remoteDemand: queryState.agentsDemanded(now: now))
        guard mode != agentCadence || lightweightMode != agentCadenceLightweight
                || (agentTimer == nil && mode != .off) else { return }
        let previous = agentCadence
        agentCadence = mode
        agentCadenceLightweight = lightweightMode
        agentTimer?.invalidate()

        guard let interval = mode.interval(lightweight: lightweightMode) else {
            agentTimer = nil
            invalidateAgentMeasurement()
            agentWorker.reset()
            applyAgents(summary: nil, report: nil)
            queryState.update(agents: nil, apps: nil)
            return
        }
        if previous.readsTranscripts != mode.readsTranscripts {
            invalidateAgentMeasurement()
            if !mode.readsTranscripts { agentWorker.discardTranscripts() }
        }

        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickAgents() }
        }
        timer.tolerance = mode.tolerance
        // Ohne `.common` steht der Takt still, solange jemand die Liste scrollt.
        RunLoop.main.add(timer, forMode: .common)
        agentTimer = timer
        if refreshOnStart && previous == .off { tickAgents() }
    }

    private func tickAgents() {
        guard samplingActive else { return }
        updateAgentCadence(refreshOnStart: false)
        guard agentCadence != .off else { return }
        guard !agentScanInFlight else {
            agentScanPending = true
            return
        }

        if armedLeftRunning != nil,
           let armedAt = leftRunningArming.at,
           Date().timeIntervalSince(armedAt) >= Tuning.forceArmWindow {
            leftRunningArming.reset()
            armedLeftRunning = nil
        }
        let system: [SystemLoad]
        if let at = systemLoadsAt, ProcessInfo.processInfo.systemUptime - at <= 30 {
            system = systemLoads
        } else {
            system = []
        }

        let readsTranscripts = agentCadence.readsTranscripts && showAIItem
        let quitChat = readsTranscripts ? pendingAgentQuit : nil
        pendingAgentQuit = nil
        agentScanPending = false
        agentScanInFlight = true
        let generation = agentWorker.generation
        agentWorker.sample(generation: generation, keepReport: readsTranscripts,
                           remote: queryState.agentsDemanded(now: Date()), expanded: expandedAgentChats.union(agentHistorySelections.values),
                           system: system, quitChat: quitChat) { [weak self] result in
            guard let self else { return }
            // Keep the slot occupied through publication, which can trigger UI callbacks.
            if let result, self.samplingActive, self.agentWorker.generation == generation {
                self.publishAgentMeasurement(result, readsTranscripts: readsTranscripts)
            }
            self.agentScanInFlight = false
            if self.agentScanPending { self.tickAgents() }
        }
    }

    private func publishAgentMeasurement(_ result: AgentSamplingWorker.Result, readsTranscripts: Bool) {
        agentPromptSources = result.promptSources
        applyAgents(summary: result.summary,
                    report: Self.heldReport(readsTranscripts: readsTranscripts,
                                            dashboardOpen: agentsDashboardOpen,
                                            fresh: result.report, held: agentReport),
                    held: !readsTranscripts && agentsDashboardOpen)
        if let verdict = result.quitVerdict {
            finishAgentQuit(verdict)
        } else if let fresh = result.remote, queryState.agentsDemanded(now: Date()) {
            let mapped = QueryState.agents(report: fresh)
            queryState.update(agents: mapped.agents, apps: mapped.apps)
        } else {
            queryState.update(agents: nil, apps: nil)
        }
    }

    /// An incoming agent request keeps the local sampling cadence active for its demand window.
    func remoteAgentsDemanded() {
        guard samplingActive else { return }
        if processTimer == nil { refreshDemandedProcesses() }
        if !queryState.hasAgents { tickAgents() }
    }

    /// Der Ursprung einer Aktion entscheidet, ob das Board sofort schrumpfen darf.
    func selectAgentsTab(_ tab: String, surface: AgentsSurface) {
        agentActionSurface = surface
        agentsTab = tab
        agentActionSurface = .board
    }

    func setAgentsKeepExpanded(_ keep: Bool, surface: AgentsSurface) {
        agentActionSurface = surface
        agentsKeepExpanded = keep
        agentActionSurface = .board
    }

    /// Merkt manuelles Zuklappen für die aktuelle Aktivitätsphase.
    /// Danach misst ein Lauf die Modelle der Agenten (R4: nur für aufgeklappte Chats).
    func toggleAgentChat(_ id: String, surface: AgentsSurface = .board) {
        guard agentsDashboardOpen else { return }
        agentActionSurface = surface
        defer { agentActionSurface = .board }
        if surface == .board { reserveUserActionPending = true }
        reserveActionFromBubble = surface == .bubble
        var expanded = expandedAgentChats
        if expanded.contains(id) {
            expanded.remove(id)
            openedAgentChats.remove(id)
            collapsedAgentChats[id] = agentGroups[id] ?? .idle
        } else {
            expanded.insert(id)
            openedAgentChats.insert(id)
            collapsedAgentChats.removeValue(forKey: id)
        }
        updateAgentExpansion(current: expanded, actionSurface: surface)
        tickAgents()
    }

    func selectAgentHistory(_ id: String?, surface: AgentsSurface) {
        guard agentsDashboardOpen, agentHistorySelections[surface] != id else { return }
        agentHistorySelections[surface] = id
        if id != nil { tickAgents() }
    }

    static func promptPreviewAllowed(setting: Bool, dashboardOpen: Bool, readsTranscripts: Bool, showAIItem: Bool) -> Bool {
        setting && dashboardOpen && readsTranscripts && showAIItem
    }

    func agentPromptPreview(chatID: String, offset: Int64) -> String? {
        guard Self.promptPreviewAllowed(setting: agentsPromptOnHover, dashboardOpen: agentsDashboardOpen,
            readsTranscripts: agentCadence.readsTranscripts, showAIItem: showAIItem) else { return nil }
        guard let location = agentPromptSources?.transcriptLocation(chatID: chatID, offset: offset) else { return nil }
        return PromptPeek.read(path: location.path, offset: offset, identity: location.identity)
    }

    func agentRolloutPromptPreview(chatID: String, prompt: RolloutPrompt) -> String? {
        guard Self.promptPreviewAllowed(setting: agentsPromptOnHover, dashboardOpen: agentsDashboardOpen,
            readsTranscripts: agentCadence.readsTranscripts, showAIItem: showAIItem) else { return nil }
        return agentPromptSources?.rolloutPreview(chatID: chatID, prompt: prompt)
    }

    /// Quit an einer „left running“-Zeile (DASH §2.2): zwei Klicks, dann frisch messen, prüfen, SIGTERM
    /// nur an die Waisen-PID. Kinder und Chats sind nie Ziel; im Zweifel passiert nichts.
    func quitLeftRunning(_ chat: AgentChat) {
        guard samplingActive, agentCadence.readsTranscripts, chat.kind == .leftRunning else { return }
        guard leftRunningArming.press(id: chat.id, now: Date()) else {
            armedLeftRunning = chat.id
            return
        }
        armedLeftRunning = nil
        pendingAgentQuit = chat
        tickAgents()
    }

    private func finishAgentQuit(_ verdict: LeftRunningQuit.Verdict) {
        guard case .quit(let entry) = verdict else { return }
        _ = scanner.terminate(entry, style: .graceful)
        // Nachschau: die Zeile verschwindet, sobald die Waise weg ist.
        Task { @MainActor [weak self] in
            for delay in [0.4, 1.2] {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                self?.tickAgents()
            }
        }
    }

    /// Das Dashboard gilt als offen, wenn die Blase steht, „AI“ gewählt ist und die
    /// Hauptseite zeigt — daran hängt der 3-s-Takt.
    static func agentsDashboardVisible(surfaceOpen: Bool, metric: Metric, page: Page) -> Bool {
        surfaceOpen && metric == .agents && page == .main
    }

    private func syncAgentsDashboard() {
        let bubble = Self.agentsDashboardVisible(surfaceOpen: isPopoverOpen, metric: metric, page: page)
        let visible = Self.agentsShown(bubble: bubble, boardOpen: agentsBoardOpen)
        guard visible != agentsDashboardOpen else {
            agentsBoardVisibilityChanged()
            return
        }
        if visible { agentsDashboardOpened() } else { agentsDashboardClosed() }
    }

    /// Einzige Stelle, die Summe, Bericht und die Zahl im Item setzt — und nur bei
    /// Änderung, damit gleiche Messungen keine Ansicht neu zeichnen.
    private func applyAgents(summary: AgentSummary?, report: AgentReport?, held: Bool = false, now: Date = Date()) {
        beginFeedBatch()
        defer { endFeedBatch() }
        agentsHead = currentAgentsHead()
        if agentActionSurface == .board { reserveActionFromBubble = false }
        if agentSummary != summary { agentSummary = summary }
        if agentReport != report { agentReport = report }
        // Gruppen zuerst: automatisches Aufklappen verwendet schon diese Messung.
        if held {
            agentReportHeld = true
        } else {
            agentLastWorkByChat = report?.lastWorkByChat ?? [:]
            let groups = report.map {
                agentGroupMemory.groups(for: $0.chats, now: now, resumed: agentReportHeld)
            } ?? [:]
            agentReportHeld = false
            if report == nil { agentGroupMemory = AgentGroupMemory() }
            if agentGroups != groups { agentGroups = groups }
        }
        let historyNow = AgentsLayout.historyNow(now, chats: report?.chats ?? [])
        if agentHistoryNow != historyNow { agentHistoryNow = historyNow }
        let minutes = AgentsLayout.sinceMinutes(since: agentGroupMemory.since, groups: agentGroups, now: now)
        if agentSinceMinutes != minutes { agentSinceMinutes = minutes }
        updateAgentExpansion(now: now)
        updateDeviceCount()
        refreshAgentsFeed()
    }

    private func updateDeviceCount() {
        guard let summary = agentSummary else { menuBar.aiWorking = nil; return }
        let peerState = remoteStates.first { $0.alias == AgentsLayout.peerAlias() }
        let remoteCount: Int?
        let peerUnreachable: Bool
        switch peerState?.status {
        case .ok:
            let native = peerState?.snapshot?.agents?.reduce(0) { count, row in
                count + (row.status == "busy" || row.status == nil ? 1 : 0) + (row.subagents ?? 0)
            }
            remoteCount = (native ?? 0) + summary.peerWork
            peerUnreachable = false
        case .offline:
            remoteCount = nil
            peerUnreachable = true
        default:
            remoteCount = summary.peerWork > 0 ? summary.peerWork : nil
            peerUnreachable = peerState != nil
        }
        let working = AIWorking(chats: summary.localWork, subagents: 0, remote: remoteCount,
                                localIsPro: LocalDeviceIdentity.label == "Pro",
                                showPeerWhenUnavailable: showAIPeerUnreachable, peerUnreachable: peerUnreachable)
        if menuBar.aiWorking != working { menuBar.aiWorking = working }
    }

    private func currentAgentsHead() -> AgentsHeadValues {
        AgentsHeadValues(ramStep: menuBar.steps.ram, cpuStep: menuBar.steps.cpu,
            cpuPercent: sample.measuredCPUPercent, gpuPercent: sample.gpuPercent,
            usedBytes: sample.used, totalBytes: sample.total,
            watts: menuBar.watts?.systemTotal, cores: cpu.coreCount)
    }

    private var agentsDashboardIsVisible: Bool {
        guard samplingActive, agentsDashboardOpen else { return false }
        let bubble = Self.agentsDashboardVisible(surfaceOpen: isPopoverOpen, metric: metric, page: page)
        return bubble || !agentsBoardOpen || boardVisibility.isVisible
    }

    private func beginFeedBatch() { feedBatchDepth += 1 }

    private func endFeedBatch() {
        feedBatchDepth -= 1
        if feedBatchDepth == 0, feedRefreshPending {
            feedRefreshPending = false
            refreshAgentsFeed()
        }
    }

    /// Publishes the board's display state. Called explicitly wherever agent or board state mutates
    /// (there is no blanket `objectWillChange` observer any more); `AgentsFeed.publish` drops equal states.
    func refreshAgentsFeed() {
        guard feedBatchDepth == 0 else {
            feedRefreshPending = true
            return
        }
        agentsFeed.setVisible(agentsDashboardIsVisible)
        guard agentsDashboardOpen else { return }
        agentsFeed.publish(AgentsFeedState(head: agentsHead, report: agentReport, reserve: agentReserve,
            groups: agentGroups, expanded: expandedAgentChats, armedID: armedLeftRunning,
            listCeiling: agentListCeiling, popoverHeightCeiling: agentPopoverHeightCeiling,
            agentsTab: agentsTab, remoteHosts: remoteHosts,
            remoteStates: remoteStates, keepExpanded: agentsKeepExpanded, sinceMinutes: agentSinceMinutes,
            historyNow: agentHistoryNow, promptOnHover: agentsPromptOnHover))
    }

    private func updateAgentExpansion(current: Set<String>? = nil, actionSurface: AgentsSurface? = nil,
                                      now: Date = Date()) {
        guard agentsDashboardOpen else { return }
        let next = AgentsLayout.expansionState(current: current ?? expandedAgentChats,
            chats: agentReport?.chats ?? [], groups: agentGroups, collapsed: collapsedAgentChats,
            keepExpanded: agentsKeepExpanded,
            tab: AgentsLayout.selectedTab(stored: agentsTab, enabledHosts: agentDashboardHosts),
            report: agentReport, remoteStates: remoteStates, reserve: agentReserve,
            limit: AgentsLayout.maxAllRowsBoard, openedByUser: openedAgentChats, since: agentGroupMemory.since,
            pending: agentCollapsePending, now: now, lastWorkByChat: agentLastWorkByChat)
        collapsedAgentChats = next.collapsed
        if agentReport != nil {
            openedAgentChats = next.openedByUser
            agentCollapsePending = next.pending
        }
        // Die Board-Reserve steht vor der Veröffentlichung des Aufklappzustands fest.
        if agentsBoardOpen {
            // Blasenaktionen dürfen die ausstehende Boardaktion nicht verbrauchen.
            let appsLine = agentReport?.apps.contains { $0.footprint > 0 } == true
            updateAgentBoardReserve(visibleRows: next.visibleRows, appsLine: appsLine,
                                    consumeUserAction: actionSurface != .bubble)
        }
        if next.expanded != expandedAgentChats { expandedAgentChats = next.expanded }
    }

    // MARK: Fenster

    func popoverOpened() {
        openSurfaceCount += 1
        guard openSurfaceCount == 1 else { return }
        isPopoverOpen = true
        switch sectionStart {
        case .remember: break
        case .collapsed: programsExpanded = false
        case .expanded: programsExpanded = true
        }
        refreshDemandedProcesses()
        updateThermalTrace()
        if showingEnergy { resumePowerMeasurement() }
        syncAgentsDashboard()
    }

    /// Übernimmt das eingestellte Fenster in beide Aufzeichnungen und wirft
    /// sofort weg, was jetzt zu alt ist.
    private func applyHistorySpan() {
        radar.retention = min(historySpan.seconds, LeakRadar.hardLimit)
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
        guard openSurfaceCount > 0 else { return }
        openSurfaceCount -= 1
        guard openSurfaceCount == 0 else { return }
        isPopoverOpen = false
        page = .main
        confirmingQuitAll = false
        // Ein Scharfschalten gilt nur, solange man hinsieht. Stunden später war der
        // nächste Klick sonst ein SIGKILL, obwohl er wie ein normales Beenden aussah.
        disarmAll()
        updateThermalTrace()
        applyProcessScanCadence()
        Self.saveHistory(history)
        radar.flush()
        syncAgentsDashboard()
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
            // Zehntelprozent des ganzen Rechners liegt, ist Rauschen und macht die
            // Liste nur lang.
            let cores = cpu.coreCount
            return groups.filter { Share.percent(cpuPercent: $0.cpu, cores: cores) >= 0.1 }
                .sorted { $0.cpu > $1.cpu }
        case .gpu, .energy, .battery, .thermal, .agents:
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

    /// Oberer Rand des Temperatur-Diagramms, aufgerundet auf zehn Grad.
    var traceTop: Double {
        let peak = thermalTrace.compactMap(\.cpu).max() ?? 0
        return max(80, ((peak + 6) / 10).rounded(.up) * 10)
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
            // Gemessen, nicht geschätzt: eine Prozesszeile trägt den Beenden-Knopf mit
            // 26 Punkten Trefferfläche und ist damit 34 hoch, nicht 18. Mit dem alten
            // Wert ließ sich ein aufgeklappter Browser nie ganz aufziehen.
            let processes = group.processes.count > 1
                ? Double(group.processes.count) * Self.detailProcessRowHeight : 0
            return total + Self.detailChartBlockHeight + processes
        }
        return max(rows + details, Self.minimumListHeight)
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
    var effectiveListHeight: Double { min(listHeight, naturalListHeight, screenListCeiling) }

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
        radar.flush()
    }

    /// Gesichert wird in `applicationWillTerminate` — einmal, nicht zweimal.
    func quit() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: Fernrechner (M-N1)

    private var agentDashboardHosts: [String] {
        AgentsLayout.dashboardHosts(remoteHosts, workers: agentReport?.soloWorkers ?? [],
                                    knownHosts: agentReport?.soloHosts ?? [])
    }

    private func refreshAgentVisibleRows() {
        let tab = AgentsLayout.selectedTab(stored: agentsTab, enabledHosts: agentDashboardHosts)
        agentBoardVisibleRows = agentsDashboardOpen ? AgentsLayout.visibleRows(
            tab: tab, report: agentReport, remoteStates: remoteStates, groups: agentGroups,
            expanded: expandedAgentChats, limit: AgentsLayout.maxAllRowsBoard, includeSoloWorkers: false) : 0
    }

    static func boardRemoteActive(board: BoardDemand, itemShown: Bool, cadence: AgentCadence) -> Bool {
        board == .touched && itemShown && cadence != .off
    }

    private func updateRemoteDemand() {
        let board = BoardDemand.of(open: agentsBoardOpen, visible: boardVisibility.isVisible,
                                   touchedAt: boardTouchedAt, now: Date())
        let bubble = Self.agentsDashboardVisible(surfaceOpen: isPopoverOpen, metric: metric, page: page)
        remote.countRequested = showAIItem && remoteHosts.contains(AgentsLayout.peerAlias())
        remote.setDemand(itemsShown: !remoteHosts.isEmpty && !remoteItemsYielded,
                         dashboardOpen: bubble || Self.boardRemoteActive(board: board, itemShown: showAIItem, cadence: agentCadence),
                         pinned: board == .shown)
    }

    func reloadAvailableRemoteHosts() {
        let directory = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh")
        availableRemoteHosts = RemoteHostList.sshDirectoryIsSafe(directory)
            ? RemoteHostList.aliases(sshDirectory: directory) : []
        remoteHosts = RemoteHostList.enabled(stored: defaults.object(forKey: "remoteHosts"), available: availableRemoteHosts)
        remote.configure(hosts: remoteHosts, paths: remoteHostPaths)
        updateRemoteDemand()
    }

    func setRemoteHost(_ alias: String, enabled: Bool) {
        guard let stored = RemoteHostList.updatedStored(defaults.stringArray(forKey: "remoteHosts") ?? [],
            toggling: alias, enabled: enabled, available: availableRemoteHosts) else { return }
        defaults.set(stored, forKey: "remoteHosts")
        remoteHosts = RemoteHostList.enabled(stored: stored, available: availableRemoteHosts)
        remoteItemsYielded = false
        remote.configure(hosts: remoteHosts, paths: remoteHostPaths)
        updateRemoteDemand()
    }

    func setRemotePath(_ path: String, for alias: String) -> Bool {
        guard RemoteHostList.isValidAlias(alias), RemoteHostList.isValidRemotePath(path) else { return false }
        var stored = defaults.dictionary(forKey: "remoteHostPaths") ?? [:]
        stored[alias] = path
        defaults.set(stored, forKey: "remoteHostPaths")
        remoteHostPaths = RemoteHostList.paths(stored: stored)
        remote.configure(hosts: remoteHosts, paths: remoteHostPaths)
        return true
    }

    func growAgentBoardReserve(visibleRows: Int, appsLine: Bool) {
        updateAgentBoardReserve(visibleRows: visibleRows, appsLine: appsLine, consumeUserAction: true)
    }

    private func updateAgentBoardReserve(visibleRows: Int, appsLine: Bool,
                                         consumeUserAction: Bool) {
        agentBoardVisibleRows = visibleRows
        let needed = AgentsLayout.needed(visibleRows: visibleRows, appsLine: appsLine)
        let next: AgentsReserve
        if reserveActionFromBubble || !consumeUserAction {
            next = agentReserve.grown(to: needed)
        } else {
            let boardWindow = FloatingWindow.agentsBoard.window
            let pointerInside = boardWindow?.isVisible == true
                && boardWindow?.frame.contains(NSEvent.mouseLocation) == true
            let settled = AgentsReserve.settled(current: agentReserve, needed: needed,
                lowSince: reserveLowSince, now: Date(), userAction: reserveUserActionPending,
                pointerInside: pointerInside)
            next = settled.reserve
            reserveLowSince = settled.lowSince
            reserveUserActionPending = false
        }
        if next != agentReserve { agentReserve = next }
    }

}

#if DEBUG
extension MonitorModel {
    // nur für Tests
    func testTick() { tickPressure() }

    // nur für Tests
    func testTick(power: PowerSampler.Reading) {
        testPowerOverride = power
        tickPressure()
        testPowerOverride = nil
    }

    // nur für Tests
    func testTick(cpu: CPUSampler.Reading, gpu: GPUSampler.Reading) {
        tickPressure(computeOverride: (cpu: cpu, gpu: gpu))
    }

    // nur für Tests
    func testTick(temperature: ThermalSampler.Reading) {
        tickPressure(computeOverride: (cpu: CPUSampler.Reading(), gpu: gpuSampler.sample()),
                     temperatureOverride: temperature)
    }

    // nur für Tests
    func testPressureTickCount() -> Int { tickCount }

    func testPressureTimerInterval() -> TimeInterval? { pressureTimer?.timeInterval }

    func testProcessTimerInterval() -> TimeInterval? { processTimer?.timeInterval }

    func testSetScreenLocked(_ locked: Bool) { setDisplayInactive(locked, reason: "lock") }

    // nur für Tests
    func testSystemStatsMaxAge() -> TimeInterval? {
        defer { lastScanSystemStatsMaxAge = nil }
        return lastScanSystemStatsMaxAge
    }

    // nur für Tests
    func testPowerSampleCount() -> Int { powerSampleCount }

    // nur für Tests
    func testAgentTimerInterval() -> TimeInterval? { agentTimer?.timeInterval }

    // nur für Tests
    func testThermalTimerInterval() -> TimeInterval? { thermalTimer?.timeInterval }

    // nur für Tests
    func testSetHeadSources(cpu: Double, gpu: Double, sample: MemorySample, steps: DotSteps) {
        displayCPU = cpu
        displayGPU = gpu
        self.sample = sample
        self.sample.measuredCPUPercent = steps.cpu == nil ? nil : cpu
        menuBar.steps = steps
    }

    // nur für Tests
    func testApplyAgents(summary: AgentSummary?, report: AgentReport?, now: Date = Date()) {
        applyAgents(summary: summary, report: report, now: now)
    }

    // nur für Tests
    func testSetExpanded(_ expanded: Set<String>) {
        expandedAgentChats = expanded
    }

    // nur für Tests
    func testSetDashboardOpen(_ open: Bool, board: Bool) {
        agentsDashboardOpen = open
        agentsBoardOpen = board
    }

    // nur für Tests
    func testSetReserveUserActionPending(_ pending: Bool) {
        reserveUserActionPending = pending
        reserveActionFromBubble = false
    }

    // nur für Tests
    func testSetDisplayState(armedID: String?, listCeiling: Double, remoteHosts: [String],
                             remoteStates: [RemoteHostState], sinceMinutes: [String: Int], historyNow: TimeInterval? = nil) {
        armedLeftRunning = armedID
        agentListCeiling = listCeiling
        self.remoteHosts = remoteHosts
        self.remoteStates = remoteStates
        agentSinceMinutes = sinceMinutes
        agentHistoryNow = historyNow
    }

    // nur für Tests
    func testCollapsedChats() -> [String: AgentGroup] {
        collapsedAgentChats
    }
}
#endif
