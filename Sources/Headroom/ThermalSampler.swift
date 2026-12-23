import Foundation

/// Die Chiptemperatur — Kerne und Grafik, jeweils das **Maximum**.
///
/// ## Warum das Maximum und nicht das Mittel
///
/// Über 55 Kernsensoren gemittelt wirkt ein Chip immer ruhig: ein einzelner Kern kann
/// bei 95 °C drosseln, während der Durchschnitt bei 60 steht. Das Maximum ist die
/// Zahl, die erklärt, warum der Rechner langsamer wird — Owner-Entscheidung, und die
/// richtige.
///
/// ## Was gemessen wurde, bevor hier etwas stand (16. August 2026, M4)
///
/// - **`TCMz` ist exakt das Kernmaximum.** Über drei Proben auf die Stelle genau
///   deckungsgleich mit dem Maximum aller 39 `Tp*`- und 16 `Te*`-Sensoren:
///   85,48/85,48 · 83,39/83,39 · 86,42/86,42. Ein Schlüssel statt 55.
/// - **Für die Grafik gibt es kein Gegenstück.** `TCMz`/`TCMb` sind das einzige
///   Sammelpaar im ganzen Schlüsselsatz; die 18 `Tg*`-Sensoren müssen einzeln gelesen
///   werden.
///
/// ## Was wann gelesen wird (gemessen am 16. August 2026)
///
/// - **Knapp** — `TCMz` und die 18 Grafiksensoren: **3,67 ms**. Das sind die zwei
///   Zahlen für Menüleiste und Verlauf.
/// - **Ausführlich** — zusätzlich 39 `Tp*`, 16 `Te*` und das Mittel: **16,44 ms**.
///   Diese Aufschlüsselung steht ausschließlich im Fenster und wird deshalb nur
///   erhoben, solange dort jemand hinsieht — dann allerdings zweimal je Sekunde.
///
/// Der Unterschied ist der Grund für die Trennung: alle 55 Kernsensoren einzeln zu
/// lesen kostet das Vierfache und beantwortet eine Frage, die bei geschlossenem
/// Fenster niemand stellt.
final class ThermalSampler {
    struct Reading {
        var available = false
        /// Heißester Kern, aus `TCMz` oder den Einzelsensoren.
        var cpuMax: Double?
        /// Heißester Grafiksensor.
        var gpuMax: Double?
        /// Kerngruppen für die Detailansicht und als Ersatz für `TCMz`.
        var pCoreMax: Double?
        var eCoreMax: Double?
        var gpuMean: Double?
    }

    private let smc: SMCReader
    private let now: () -> Double
    /// Einmal beim Start ermittelt (oder nach transientem Fehler mit begrenztem Backoff):
    /// die Namen sind auf einem Gerät fest, und ein vollständiger Durchlauf über
    /// 2158 Schlüssel gehört in keinen Messtakt.
    private var gpuSensors: [String] = []
    private var pCoreSensors: [String] = []
    private var eCoreSensors: [String] = []

    private var hasTCMz = false
    private var queuedTCMz = false
    private var pendingInfo: [String] = []
    private var enumerated = false
    private var nextDiscoveryUptime: Double = 0
    private var discoveryBackoff: Double = 1
    private static let maxDiscoveryBackoff: Double = 60

    init(smc: SMCReader = SMCReader(),
         now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.smc = smc
        self.now = now
        guard smc.available else { return }
        discover(at: now())
    }

    private func discoverIfNeeded() {
        guard smc.available, !enumerated || !pendingInfo.isEmpty else { return }
        let current = now()
        guard current >= nextDiscoveryUptime else { return }
        discover(at: current)
    }

    private func discover(at current: Double) {
        if !enumerated {
            let names = smc.allKeyNames()
            enumerated = !names.isEmpty
            // Auch bei später erfolgreicher Aufzählung TCMz nur einmal vormerken.
            if !queuedTCMz && (names.isEmpty || names.contains("TCMz")) {
                pendingInfo.append("TCMz")
                queuedTCMz = true
            }
            pendingInfo += names.filter {
                $0.hasPrefix("Tg") || $0.hasPrefix("Tp") || $0.hasPrefix("Te")
            }
        }

        // Nur fehlende Metadaten erneut anfragen. Größe und Typ sind gerätefest.
        var retry: [String] = []
        for key in pendingInfo {
            guard let info = smc.info(key) else {
                retry.append(key)
                continue
            }
            guard info.isFloat4 else { continue }
            if key == "TCMz" { hasTCMz = true }
            else if key.hasPrefix("Tg") { gpuSensors.append(key) }
            else if key.hasPrefix("Tp") { pCoreSensors.append(key) }
            else if key.hasPrefix("Te") { eCoreSensors.append(key) }
        }
        pendingInfo = retry
        if !enumerated || !pendingInfo.isEmpty {
            nextDiscoveryUptime = current + discoveryBackoff
            discoveryBackoff = min(discoveryBackoff * 2, Self.maxDiscoveryBackoff)
        }
    }

    /// **Je Wert entschieden, nicht am Grafik-Präfix.** Die Zuordnung der Präfixe ist
    /// nur auf M4 gemessen; ein Chip ohne `Tg`-Schlüssel verlor sonst auch seine
    /// Prozessortemperatur, und die Ansicht behauptete, es gäbe gar keine.
    var available: Bool {
        hasTCMz || !pCoreSensors.isEmpty || !eCoreSensors.isEmpty || !gpuSensors.isEmpty
    }

    /// `detailed` liest zusätzlich die Kerngruppen einzeln auf — nur für die
    /// Aufschlüsselung im Fenster, und nur solange sie offen ist.
    func sample(detailed: Bool = false) -> Reading {
        var reading = Reading()
        discoverIfNeeded()
        guard available else { return reading }

        // Die 18 Grafiksensoren einmal lesen — Maximum und Mittel stammen dann auch aus
        // demselben Augenblick. Vorher las die ausführliche Messung sie zweimal.
        let gpu = values(of: gpuSensors)
        reading.gpuMax = gpu.max()

        let hottestCore = hasTCMz ? Self.plausible(smc.float("TCMz")) : nil
        reading.cpuMax = hottestCore
        let hasClusters = ClusterTopology.current != nil
        if (detailed && hasClusters) || hottestCore == nil {
            let p = maximum(of: pCoreSensors)
            let e = maximum(of: eCoreSensors)
            // Das Maximum benötigt keine Zuordnung zu einem Cluster.
            reading.cpuMax = hottestCore ?? [p, e].compactMap { $0 }.max()
            if hasClusters {
                reading.pCoreMax = p
                reading.eCoreMax = e
            }
        }

        if detailed {
            reading.gpuMean = gpu.isEmpty ? nil : gpu.reduce(0, +) / Double(gpu.count)
        }
        reading.available = reading.cpuMax != nil || reading.gpuMax != nil
        return reading
    }

    // MARK: Hilfsmittel

    /// Ein Sensor, der 0 oder 200 meldet, misst nichts — er ist abgeschaltet oder
    /// gehört zu einem Teil, den es auf diesem Gerät nicht gibt. Solche Werte fließen
    /// nicht in ein Maximum ein, sonst führte ein einziger Ausreißer die Anzeige.
    static func plausible(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 10, value < 120 else { return nil }
        return value
    }

    private func values(of keys: [String]) -> [Double] {
        keys.compactMap { Self.plausible(smc.float($0)) }
    }

    private func maximum(of keys: [String]) -> Double? {
        values(of: keys).max()
    }

}
