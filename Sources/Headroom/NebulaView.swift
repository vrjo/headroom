import SwiftUI
import AppKit

/// The interface.
///
/// Colour follows a strict rule — **three roles, exactly one colour each**:
///
/// - **State** — the traffic-light colour. It carries the dial and the pressure curve,
///   nothing else. Wherever it appears, the subject is the state of the system.
/// - **Quantity** — neutral white at graded opacity. Every bar, every trend line,
///   every figure. Size is shown through length and brightness, never through hue.
/// - **Warning** — a single amber, used only for detected growth.
struct NebulaSurface: View {
    @ObservedObject var model: MonitorModel
    /// Im schwebenden Fenster steht oben ein eigener Schließen-Knopf statt einer
    /// Titelleiste.
    var floating = false
    let explain: () -> Void

    var body: some View {
        content
            .frame(width: 384)
            .background(Aurora(accent: Nebula.accent(model.stateLevel)))
            .background(Nebula.void)
            .environment(\.colorScheme, .dark)
    }

    /// Ein Kopf für alle vier Ansichten — jede mit einem eigenen Zweig hat das Fenster
    /// schon zweimal beim Umschalten springen lassen.
    private var sectionTitle: String {
        switch model.metric {
        case .fans: return "Fan history"
        case .gpu: return "Graphics"
        case .energy: return "Power"
        case .battery: return "Battery"
        case .thermal: return "Temperature"
        case .ram, .cpu: return "Programs"
        }
    }

    /// Die Zahl neben dem Abschnittstitel — in der Zeitreise die der damaligen Liste.
    private var sectionCount: String? {
        switch model.metric {
        case .ram:
            switch model.ramTimelineInspection {
            case .live:
                return model.visibleGroups.isEmpty ? nil : "\(model.visibleGroups.count)"
            case .historical(_, let timeline):
                return "\(timeline.rows.count)"
            case .unobserved:
                return nil
            }
        case .cpu:
            switch model.activityInspectionSnapshot(for: .cpu) {
            case .live:
                return model.visibleGroups.isEmpty ? nil : "\(model.visibleGroups.count)"
            case .historical(_, let snapshot):
                return snapshot.rows.isEmpty ? nil : "\(snapshot.rows.count)"
            case .unobserved:
                return nil
            }
        default:
            return nil
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Ansichtswahl mittig; im schwebenden Fenster liegt der Schließen-Knopf
            // rechts darüber, ohne die Mitte zu verschieben.
            ZStack {
                MetricSwitcher(model: model)
                    .frame(maxWidth: .infinity, alignment: .center)

                // Verweis auf die Aktivitätsanzeige, links neben dem Schalter. Er
                // erscheint nur, wo es dort auch etwas Passendes gibt — für die Grafik
                // hat sie keinen Tab, und ein Knopf, der woandershin führt, wäre
                // schlechter als keiner.
                if ActivityMonitorLink.canOpen(model.metric) {
                    Button { ActivityMonitorLink.open(model.metric) } label: {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(Nebula.body)
                            .frame(width: 19, height: 19)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open in Activity Monitor")
                    .accessibilityLabel("Open in Activity Monitor")
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if floating {
                    Button { FloatingWindow.shared.close() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Nebula.body)
                            .frame(width: 19, height: 19)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.white.opacity(0.10))
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Close floating window")
                    .accessibilityLabel("Close floating window")
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.bottom, 12)

            Header(model: model, chargeLimit: model.chargeLimit)

            // Alle drei Ansichten teilen sich Abschnittskopf und Regionshöhe —
            // deshalb behält das Fenster beim Umschalten exakt seine Größe.
            HStack(spacing: 10) {
                SectionHeader(title: sectionTitle, subtitle: sectionCount, expanded: $model.programsExpanded)
                if model.metric != .battery {
                    InspectionControls(model: model)
                }
            }
            .padding(.top, 10)
            if model.programsExpanded {
                ProgramList(model: model).padding(.top, 6)
            }

            Footer(model: model, explain: explain).padding(.top, 16)

            if model.programsExpanded {
                ResizeGrabber(model: model, tint: .white)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        // Ist der Griff da, rückt er bis dicht an die Unterkante. Mit dem vollen
        // Rand darunter stand ein Streifen ungenutzter Fläche, durch den man den
        // Griff nicht fassen konnte und der das Fenster nur höher machte.
        .padding(.bottom, model.programsExpanded ? 6 : 18)
    }
}

/// Tabs follow the physical order of the status items.
private struct MetricSwitcher: View {
    @ObservedObject var model: MonitorModel
    var body: some View {
        HStack(spacing: 1) {
            ForEach(model.metricOrder) { metric in
                let selected = model.metric == metric
                let shortcut = model.metricOrder.firstIndex(of: metric).map { " (⌘\($0 + 1))" } ?? ""
                Button {
                    if !selected { model.metric = metric }
                } label: {
                    Text(metric.label)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(selected ? Nebula.ink : Nebula.body)
                        .padding(.horizontal, 5).padding(.vertical, 5)
                        .background(Color.white.opacity(selected ? 0.13 : 0), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help("Show \(metric.label)\(shortcut)")
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.06), in: Capsule())
    }
}

// MARK: - Colours

enum Nebula {
    static let void = Color(red: 0.043, green: 0.043, blue: 0.067)

    static let ink = Color.white.opacity(0.94)
    static let body = Color.white.opacity(0.66)
    static let mute = Color.white.opacity(0.50)
    static let hair = Color.white.opacity(0.08)
    /// Schalter, Regler, Auswahl — **Bedienung**, keine Aussage über den Zustand des
    /// Macs. Deshalb neutral statt in einer der drei Ampelfarben.
    static let control = Color.white.opacity(0.88)
    /// Unterlage für Beschriftungen, die über einer Kurve stehen.
    static let label = Color(red: 0.043, green: 0.043, blue: 0.067).opacity(0.78)

    /// The only warning colour in the entire program.
    static let alert = Color(red: 1.00, green: 0.72, blue: 0.38)

    /// **Die eine dokumentierte Ausnahme von „Mengen sind weiß".**
    ///
    /// Im Temperatur-Diagramm liegen drei Kurven übereinander: Temperatur und die
    /// beiden Cluster-Takte. Drei weiße Linien sind nicht auseinanderzuhalten, und
    /// gestrichelt wären sie es auch kaum — die Kurven zappeln zu stark. Also bekommen
    /// die beiden Takte eigene Töne, kühl gewählt, damit sie sich von der Ampelskala
    /// unterscheiden und nicht wie ein Zustand aussehen.
    static let eClusterCurve = Color(red: 0.42, green: 0.62, blue: 0.98)
    static let pClusterCurve = Color(red: 0.55, green: 0.85, blue: 0.98)

    /// State — and only state — is coloured.
    static func accent(_ level: PressureLevel) -> Color {
        switch level {
        case .normal: return Color(red: 0.36, green: 0.94, blue: 0.74)
        case .warning: return Color(red: 0.99, green: 0.80, blue: 0.36)
        case .critical: return Color(red: 1.00, green: 0.45, blue: 0.48)
        }
    }
}

// MARK: - Backdrop

/// Zwei weiche Farbwolken — **einmal gezeichnet, danach unbewegt.**
///
/// Vorher drifteten sie mit 60 Bildern je Sekunde, solange der Zeiger im Fenster war.
/// Das sah gut aus und hielt die Grafikeinheit dauerhaft beschäftigt. Für ein
/// Programm, dessen Zweck das Sparen von Betriebsmitteln ist, war das der falsche
/// Handel. Ohne `TimelineView` wird die Fläche nur neu gezeichnet, wenn sich der
/// Inhalt ohnehin ändert — also alle vier Sekunden mit dem Messwert.
private struct Aurora: View {
    let accent: Color

    var body: some View {
        Canvas(opaque: false) { context, size in
            // Kaum mehr als eine Ahnung von Farbe. Die erste Fassung stand mit
            // 26 % Deckkraft im Raum; die Fläche soll den Inhalt tragen, nicht mit
            // ihm konkurrieren.
            let blobs: [(Color, Double, Double)] = [
                (accent, 0.72, 0.30),
                (Color(red: 0.32, green: 0.28, blue: 0.92), 0.24, 0.68)
            ]
            for (color, x, y) in blobs {
                let center = CGPoint(x: size.width * x, y: size.height * y)
                let radius = min(size.width, size.height) * 0.95
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: center.x - radius, y: center.y - radius,
                        width: radius * 2, height: radius * 2
                    )),
                    with: .radialGradient(
                        Gradient(colors: [color.opacity(0.11), color.opacity(0)]),
                        center: center, startRadius: 0, endRadius: radius
                    )
                )
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Header

private struct Header: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var chargeLimit: ChargeLimitController
    @State private var batteryInspection: Inspection<Date> = .live

    private var inspection: Inspection<Date> {
        model.metric == .battery ? batteryInspection : model.chartInspection
    }

    private var index: Int? {
        guard case .historical(let time, _) = inspection else { return nil }
        if model.metric == .battery {
            let points = model.chargeHistory.points
            return ChartAxis.index(at: time, range: points.indices) { points[$0].date }
        }
        return model.inspectedSampleIndex
    }

    private var isUnobserved: Bool {
        !inspection.allowsQuit && index == nil
    }

    private var inspectedDate: Date? {
        switch inspection {
        case .live: return nil
        case .historical(let time, _), .unobserved(let time): return time
        }
    }

    private var accent: Color { Nebula.accent(model.stateLevel) }
    /// Im Rückblick trägt die Kopfzahl die Farbe ihres damaligen Zustands.
    private var shownAccent: Color {
        if isUnobserved { return Nebula.body }
        guard model.metric != .battery, index != nil else { return accent }
        return Nebula.accent(model.metric == .ram ? shown.level : shown.thermal)
    }
    /// Dieselbe Farbe wie die gestrichelte Kurve — die Zahl ist damit ihre Legende.
    private var usedTone: Color { Color.white.opacity(0.55) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 20) {
                // Beide Werte gleich groß gesetzt: keiner ist eine Fußnote des
                // anderen. Im RAM-Modus binden die Farben sie an ihre Kurve.
                switch model.metric {
                case .fans:
                    let reading: FanReading? = isUnobserved ? nil : (index == nil ? model.currentFanReading : shown.fanReading)
                    let count = model.currentFanReading?.expectedFanCount
                    if count == 0, inspection.allowsQuit {
                        value("—", "", "NO FANS", Nebula.body)
                    } else {
                        fanValue(reading?.first, "FAN 1", Nebula.pClusterCurve)
                        if count != 1 || reading?.second != nil {
                            fanValue(reading?.second, "FAN 2", FanTrace.secondColor)
                        }
                    }
                case .ram:
                    if isUnobserved || !shown.vmAvailable {
                        value("—", "", "PRESSURE", Nebula.body)
                        value("—", "", "USED", usedTone)
                    } else {
                        value("\(Int(shown.pressurePercent.rounded()))", "%", "PRESSURE", shownAccent)
                        value("\(Int(shown.usedPercent.rounded()))", "%", "USED", usedTone)
                    }
                case .cpu:
                    if isUnobserved || liveCPU == nil {
                        value("—", "", "CPU", Nebula.body)
                        value("—", "", "TOP", usedTone)
                    } else {
                        value(roundedValue(liveCPU), "%", "CPU", shownAccent)
                        if case .live = model.inspection, let top = model.visibleGroups.first {
                            value(String(format: "%.1f", model.cpuShare(top)), "%", String(top.name.prefix(12)).uppercased(), usedTone)
                        } else {
                            value("—", "", "TOP", usedTone)
                        }
                    }
                case .gpu:
                    if isUnobserved {
                        value("—", "", "GPU", Nebula.body)
                        value("—", "", "MEMORY", usedTone)
                    } else {
                        let memory = shown.gpuMemoryPercent
                        value(roundedValue(liveGPU), liveGPU == nil ? "" : "%", "GPU", shownAccent)
                        value(roundedValue(memory), memory == nil ? "" : "%", "MEMORY", usedTone)
                    }
                case .energy:
                    if isUnobserved {
                        value("—", "", "SYSTEM", Nebula.body)
                    } else {
                        value(watts(liveWatts), "W", "SYSTEM", shownAccent)
                        if let dcIn = index == nil ? model.power.dcIn : shown.dcInWatts {
                            value(watts(dcIn), "W", "DC IN", usedTone)
                        }
                    }
                case .thermal:
                    if isUnobserved {
                        value("—", "", "CPU", Nebula.body)
                        value("—", "", "GPU", usedTone)
                    } else {
                        value(roundedValue(liveCPUTemperature), "°", "CPU", shownAccent)
                        value(roundedValue(liveGPUTemperature), "°", "GPU", usedTone)
                    }
                case .battery:
                    let charge = inspection.allowsQuit ? model.battery.charge : selectedCharge?.p
                    value(
                        charge.map { "\(Int($0.rounded()))" } ?? "—",
                        charge == nil ? "" : "%",
                        "CHARGE",
                        accent
                    )
                    if !isUnobserved, let health = model.battery.health {
                        value("\(Int(health.rounded()))", "%", inspection.allowsQuit ? "HEALTH" : "LIVE HEALTH", usedTone)
                    }
                }

                Spacer(minLength: 0)

                if model.metric == .fans, !isUnobserved {
                    VStack(alignment: .trailing, spacing: 5) {
                        Image(systemName: "fanblades.fill")
                            .font(.system(size: 24))
                            .accessibilityLabel("Fans")
                        if let stamp = historyStamp {
                            Text(stamp)
                                .font(.system(size: 10).monospacedDigit())
                        }
                    }
                    .foregroundStyle(Nebula.body)
                    .padding(.top, 5)
                } else {
                VStack(alignment: .trailing, spacing: 5) {
                    HStack(spacing: 6) {
                        if isUnobserved || (model.metric == .ram && !shown.vmAvailable) {
                            Circle().fill(Nebula.mute).frame(width: 6, height: 6)
                            Text("No data")
                                .font(.system(size: 13))
                                .foregroundStyle(Nebula.body)
                        } else if model.metric == .battery, !inspection.allowsQuit {
                            Text("Charge history")
                                .font(.system(size: 13))
                                .foregroundStyle(Nebula.body)
                        } else {
                            let level: PressureLevel = {
                                guard model.metric != .battery, index != nil else { return model.stateLevel }
                                return model.metric == .ram ? shown.level : shown.thermal
                            }()
                            Circle().fill(Nebula.accent(level)).frame(width: 6, height: 6)
                            Text(level.label)
                                .font(.system(size: 13))
                                .foregroundStyle(Nebula.ink)
                        }
                    }
                    Text(caption)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Nebula.mute)
                    if !isUnobserved, model.metric == .ram, shown.vmAvailable, shown.swapRate > 1_048_576 {
                        Text("swapping \(ByteFormat.rate(shown.swapRate))")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(Nebula.alert)
                    }
                }
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(height: 58, alignment: .top)

            Group {
                if model.metric == .fans {
                    FanTrace(points: model.fanHistory, historyPointInterval: model.historyPointInterval,
                             marker: index, inspection: inspection, pinned: model.pinned,
                             inspect: { if model.metric == .fans { model.inspect($0) } },
                             togglePin: { if model.metric == .fans { model.togglePin($0) } },
                             sensorAvailability: model.sensorAvailability)
                } else if model.metric == .thermal {
                    ThermalTrace(model: model, marker: index)
                } else {
                    Trace(model: model, batteryInspection: $batteryInspection, marker: index)
                }
            }
            .frame(height: 204)
            .onChange(of: model.metric) { _, _ in batteryInspection = .live }
            .onChange(of: model.batteryHistorySpan) { _, _ in batteryInspection = .live }
            .overlay(alignment: .topLeading) {
                if model.metric == .energy, model.history.contains(where: { $0.watts != nil }) {
                    scaleLabel(String(Int(model.chartTop)) + " W")
                } else if model.metric == .ram, index != nil {
                    scaleLabel(memoryUsage)
                }
            }
        }
    }

    /// Die Skala oben links. Mit Unterlage: die Kurve läuft am oberen Rand oft genau
    /// durch die Zahl, und dann war keines von beiden zu lesen.
    private func scaleLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .medium).monospacedDigit())
            .foregroundStyle(Nebula.body)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Nebula.label, in: Capsule())
            .padding(.top, 2)
            .allowsHitTesting(false)
    }

    private func fanValue(_ rpm: Int?, _ label: String, _ color: Color) -> some View {
        value(FanReading.label(rpm), (rpm ?? 0) > 0 ? "rpm" : "", label, color)
    }

    private func value(_ number: String, _ suffix: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(number)
                    .font(.system(size: 36, weight: .ultraLight).monospacedDigit())
                    .foregroundStyle(color)
                if !suffix.isEmpty {
                    Text(suffix)
                        .font(.system(size: 13, weight: .light))
                        .foregroundStyle(Nebula.mute)
                }
            }
            Text(label)
                .font(.system(size: 8, weight: .semibold))
                .tracking(1.5)
                .foregroundStyle(Nebula.mute)
        }
    }

    private var selectedCharge: ChargeHistory.Point? {
        guard model.metric == .battery, let index,
              model.chargeHistory.points.indices.contains(index) else { return nil }
        return model.chargeHistory.points[index]
    }

    private var shown: MemorySample {
        guard let index, model.history.indices.contains(index) else { return model.sample }
        return model.history[index]
    }

    /// Prozessor- und Grafikzahl im Kopf: **live** das Zwei-Tick-Mittel, damit die
    /// Ziffern im Sekundentakt nicht zappeln; **beim Zurückblättern** der aufgezeichnete
    /// Wert dieses Moments, denn dort wäre eine Glättung eine Fälschung. Die Kurve
    /// darunter zeichnet in beiden Fällen ungeglättet.
    private var liveCPU: Double? {
        index == nil ? model.displayCPU : shown.cpuPercent
    }

    private var liveGPU: Double? {
        index == nil ? model.displayGPU : shown.chartGPUPercent
    }

    /// Temperatur: live der Messwert, beim Zurückblättern der aufgezeichnete.
    private var liveCPUTemperature: Double? {
        index == nil ? model.thermalReading.cpuMax : shown.cpuTemperature
    }

    private var liveGPUTemperature: Double? {
        index == nil ? model.thermalReading.gpuMax : shown.gpuTemperature
    }

    private func roundedValue(_ value: Double?) -> String {
        value.map { String(Int($0.rounded())) } ?? "—"
    }

    /// `nil`, wenn dieser Mac keine Leistung meldet oder der überfahrene Punkt aus der
    /// Zeit davor stammt. Eine gezeigte Null wäre ein Messwert, den es nie gab.
    private var liveWatts: Double? {
        index == nil ? model.power.systemTotal : shown.watts
    }

    /// Eine Nachkommastelle: bei zweistelligen Watt ist alles Weitere Rauschen, und
    /// ganzzahlig zu runden verschluckt genau die Bewegung, die man sehen will.
    private func watts(_ value: Double?) -> String {
        value.map { String(format: "%.1f", $0) } ?? "—"
    }

    /// Doubles as the time readout — no extra row appears and nothing shifts when the
    /// pointer moves across the chart.
    private var historyStamp: String? {
        guard let time = inspectedDate else { return nil }
        if model.metric == .battery { return ChartAxis.stamp(time) }
        let stamp = ChartAxis.time(time)
        return model.pinned ? "Held · \(stamp)" : stamp
    }

    private var memoryUsage: String {
        "\(ByteFormat.string(shown.used)) of \(ByteFormat.string(shown.total))"
    }

    private var caption: String {
        if let stamp = historyStamp { return stamp }
        switch model.metric {
        case .ram:
            return shown.vmAvailable ? memoryUsage : "—"
        case .energy:
            // Ohne Akku gibt es kein „on battery“ — ein Mac mini läuft immer am Netz.
            guard model.battery.available else { return "mains power" }
            guard model.battery.onAC else { return "on battery" }
            guard let adapter = model.battery.adapterMaxWatts else { return "on adapter" }
            return "\(Int(adapter.rounded())) W adapter"
        case .fans: return ""
        case .thermal:
            // Der Zustand steht schon darüber; hier der Takt, der zur Wärme gehört.
            if let p = model.frequency.pCluster, let e = model.frequency.eCluster {
                return String(format: "P %.2f · E %.2f GHz", p, e)
            }
            return "chip temperature"
        case .battery:
            guard model.battery.charge != nil else { return "battery level unavailable" }
            return chargeLimit.batterySubtitle(for: model.battery)
        case .cpu:
            // Kerne und Last in einer Zeile — die Last gehört hierher, klein und
            // mit Zusammenhang, nicht als große Zahl ohne Bezugsgröße.
            guard model.cpu.measured else { return "—" }
            let cores = model.cpu.efficiencyCores > 0
                ? "\(model.cpu.performanceCores)P + \(model.cpu.efficiencyCores)E"
                : "\(model.cpu.coreCount) cores"
            return String(format: "load %.1f · %@", model.cpu.load, cores)
        case .gpu:
            guard model.gpu.memoryPercent != nil else { return "—" }
            return "\(ByteFormat.string(model.gpu.memoryUsed)) of \(ByteFormat.string(model.gpu.memoryAllocated))"
        }
    }
}

private struct ThermalTrace: View {
    @ObservedObject var model: MonitorModel
    let marker: Int?

    private static let gpu = Color(red: 0.73, green: 0.67, blue: 1)

    private func key(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Capsule().fill(color).frame(width: 12, height: 3)
            Text(title)
        }
    }

    var body: some View {
        let points = model.history
        let inspection = model.chartInspection
        let end = points.last?.time ?? model.sample.time
        let samples = ChartSamples(points.indices) { points[$0].cpuTemperature != nil || points[$0].gpuTemperature != nil }
        let status = samples.status(model.sensorAvailability, metric: .thermal) { i in
            let cpu = points[i].cpuTemperature.map { String(format: "CPU %.1f °C", $0) }
            let gpu = points[i].gpuTemperature.map { String(format: "GPU %.1f °C", $0) }
            return [cpu, gpu].compactMap { $0 }.joined(separator: " · ")
        }
        let axis = ChartAxis(endingAt: end, span: model.historySpan.seconds)
        let gap = max(8, 3 * model.historyPointInterval)
        let floor = model.traceFloor
        let top = model.traceTop
        let span = top - floor

        VStack(spacing: 6) {
            HStack(spacing: 14) {
                if samples.hasScale {
                    Text("\(Int(floor))–\(Int(top)) °C").monospacedDigit()
                }
                Spacer()
                key("CPU", .white)
                key("GPU", Self.gpu)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Nebula.body)
            .padding(.horizontal, 5)

            GeometryReader { geometry in
                Canvas(opaque: false) { context, bounds in
                    context.translateBy(x: 5, y: 5)
                    let size = CGSize(width: max(1, bounds.width - 10), height: max(1, bounds.height - 10))
                    for fraction in [0.0, 0.5, 1.0] {
                        var grid = Path()
                        let y = size.height * fraction
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(grid, with: .color(.white.opacity(fraction == 1 ? 0.10 : 0.05)), lineWidth: 0.5)
                    }
                    guard samples.hasScale || !inspection.allowsQuit else { return }

                    func x(_ index: Int) -> CGFloat {
                        axis.x(points[index].time, width: size.width)
                    }
                    func degreeY(_ value: Double) -> CGFloat {
                        size.height * (1 - (CGFloat(value) - floor) / span)
                    }
                    func breakBefore(_ i: Int) -> Bool {
                        i > 0 && ChartAxis.breaksLine(from: points[i - 1].time, to: points[i].time,
                                                      gap: gap, restart: points[i].startsChartSegment)
                    }

                    // Wo der Mac warm war oder drosselte, liegt eine zarte Ampelfläche
                    // hinter den Kurven — Menge ist weiß, Zustand ist Fläche.
                    var bandStart = 0
                    while bandStart < points.count {
                        let level = points[bandStart].thermal
                        var bandEnd = bandStart + 1
                        while bandEnd < points.count, !breakBefore(bandEnd), points[bandEnd].thermal == level { bandEnd += 1 }
                        if level != .normal {
                            let from = x(bandStart)
                            let to = x(bandEnd < points.count && !breakBefore(bandEnd) ? bandEnd : bandEnd - 1)
                            context.fill(
                                Path(CGRect(x: from, y: 0, width: max(to - from, 2), height: size.height)),
                                with: .color(Nebula.accent(level).opacity(0.10))
                            )
                        }
                        bandStart = bandEnd
                    }

                    // Jede zusammenhängende Folge bekommt eine eigene Fläche und Linie.
                    func draw(_ key: KeyPath<MemorySample, Double?>, color: Color, fill: Bool) {
                        var path = Path()
                        var first: CGPoint?
                        var last = CGPoint.zero
                        func finish() {
                            guard let start = first else { return }
                            if start == last {
                                context.fill(Path(ellipseIn: CGRect(x: start.x - 1.5, y: start.y - 1.5,
                                                                   width: 3, height: 3)), with: .color(color))
                            } else {
                                if fill {
                                    var area = path
                                    area.addLine(to: CGPoint(x: last.x, y: size.height))
                                    area.addLine(to: CGPoint(x: start.x, y: size.height))
                                    area.closeSubpath()
                                    context.fill(area, with: .linearGradient(
                                        Gradient(colors: [Nebula.pClusterCurve.opacity(0.29), Color.white.opacity(0.01)]),
                                        startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
                                    ))
                                }
                                context.stroke(path, with: .color(color),
                                               style: StrokeStyle(lineWidth: fill ? 1.55 : 1.2, lineCap: .round, lineJoin: .round))
                            }
                            first = nil
                            path = Path()
                        }
                        for (i, sample) in points.enumerated() {
                            if breakBefore(i) { finish() }
                            guard let value = sample[keyPath: key] else { finish(); continue }
                            last = CGPoint(x: x(i), y: degreeY(value))
                            if first == nil {
                                first = last
                                path.move(to: last)
                            } else {
                                path.addLine(to: last)
                            }
                        }
                        finish()
                        if let i = samples.singleIndex ?? points.indices.last, let value = points[i][keyPath: key] {
                            ChartAxis.dot(CGPoint(x: x(i), y: degreeY(value)), color: color, in: &context)
                        }
                    }
                    draw(\.cpuTemperature, color: .white, fill: true)
                    draw(\.gpuTemperature, color: Self.gpu, fill: false)

                    if let marker, points.indices.contains(marker) {
                        let hx = x(marker)
                        var guideline = Path()
                        guideline.move(to: CGPoint(x: hx, y: 0))
                        guideline.addLine(to: CGPoint(x: hx, y: size.height))
                        context.stroke(guideline, with: .color(.white.opacity(model.pinned ? 0.85 : 0.40)), lineWidth: 0.7)

                        let point = points[marker]
                        var marks: [(text: String, color: Color, y: CGFloat, label: CGFloat)] = []
                        if let value = point.cpuTemperature {
                            let y = degreeY(value)
                            marks.append((String(format: "CPU %.0f°", value), .white, y, y))
                        }
                        if let value = point.gpuTemperature {
                            let y = degreeY(value)
                            marks.append((String(format: "GPU %.0f°", value), Self.gpu, y, y))
                        }

                        // Kreuzen sich zwei Kurven, lägen ihre Zahlen aufeinander. Deshalb von
                        // oben durchgeschoben und vom unteren Rand wieder zurück: die Punkte
                        // bleiben, wo sie hingehören, nur die Beschriftung weicht aus.
                        let lineHeight: CGFloat = 16
                        marks.sort { $0.y < $1.y }
                        for index in marks.indices {
                            let lowest = index == 0 ? lineHeight / 2 : marks[index - 1].label + lineHeight
                            marks[index].label = max(marks[index].label, lowest)
                        }
                        for index in marks.indices.reversed() {
                            let highest = index == marks.count - 1
                                ? size.height - lineHeight / 2
                                : marks[index + 1].label - lineHeight
                            marks[index].label = min(marks[index].label, highest)
                        }

                        let resolved = marks.map { mark in
                            context.resolve(
                                Text(mark.text)
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundStyle(mark.color)
                            )
                        }
                        let sizes = resolved.map { $0.measure(in: CGSize(width: 120, height: 20)) }
                        let widest = sizes.map(\.width).max() ?? 0
                        let toRight = hx + 7 + widest <= size.width

                        for (index, mark) in marks.enumerated() {
                            context.fill(
                                Path(ellipseIn: CGRect(x: hx - 2.5, y: mark.y - 2.5, width: 5, height: 5)),
                                with: .color(mark.color)
                            )
                            let textSize = sizes[index]
                            let left = toRight ? hx + 7 : hx - 7 - textSize.width
                            context.fill(
                                Path(
                                    roundedRect: CGRect(
                                        x: left - 3,
                                        y: mark.label - textSize.height / 2 - 1,
                                        width: textSize.width + 6,
                                        height: textSize.height + 2
                                    ),
                                    cornerRadius: 3
                                ),
                                with: .color(Nebula.void.opacity(0.82))
                            )
                            context.draw(resolved[index], at: CGPoint(x: left, y: mark.label), anchor: .leading)
                        }
                    } else if case .unobserved(let gapTime) = inspection,
                              gapTime >= axis.first, gapTime <= axis.last {
                        let gx = axis.x(gapTime, width: size.width)
                        var guideline = Path()
                        guideline.move(to: CGPoint(x: gx, y: 0))
                        guideline.addLine(to: CGPoint(x: gx, y: size.height))
                        context.stroke(guideline, with: .color(.white.opacity(model.pinned ? 0.65 : 0.30)),
                                       style: StrokeStyle(lineWidth: 0.7, dash: [3, 3]))
                    }
                }
                .chartPointer(pinned: model.pinned, hit: { x in
                    axis.inspection(x - 5, width: geometry.size.width - 10, range: points.indices, gap: gap,
                                    restart: { points[$0].startsChartSegment }, date: { points[$0].time })
                }, hover: { if model.metric == .thermal { model.inspect($0) } },
                   tap: { if model.metric == .thermal { model.togglePin($0) } })
                .overlay { if inspection.allowsQuit { status.overlay } }
            }
            axis.labels.opacity(samples.hasScale || model.pinned ? 1 : 0).padding(.horizontal, 5)
        }
    }
}

// MARK: - Sections

/// Sits outside the scroll view and remains reachable with a collapsed list.
private struct InspectionControls: View {
    @ObservedObject var model: MonitorModel

    var body: some View {
        if model.pinned {
            heldControls
        } else {
            Button { model.togglePin(at: model.history.indices.last) } label: {
                Label("Hold latest", systemImage: "pause.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Nebula.ink)
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(Color.white.opacity(0.08), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(model.history.isEmpty || model.confirmingQuitAll)
            .accessibilityLabel("Hold latest sample")
            .accessibilityHint("Compare this reading across tabs while recording continues")
            .help("Hold the latest sample (⌘L). Recording continues.")
        }
    }

    private var heldControls: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                stepButton(-1, title: "Previous sample", key: "Left Arrow", symbol: "chevron.left")
                Rectangle().fill(Nebula.hair).frame(width: 1, height: 11)
                stepButton(1, title: "Next sample", key: "Right Arrow", symbol: "chevron.right")
            }
            .background(Color.white.opacity(0.08), in: Capsule())
            ReturnToLivePill(action: model.releaseTimeline)
                .help("Return to Live (Esc)")
                .accessibilityHint("Press Escape to return to live readings")
        }
        .fixedSize()
    }

    private func stepButton(_ offset: Int, title: String, key: String, symbol: String) -> some View {
        let enabled = model.canStepInspection(by: offset)
        return Button { model.stepInspection(by: offset) } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(enabled ? Nebula.ink : Nebula.mute)
                .frame(width: 26, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
        .accessibilityHint("Press \(key) to move to this sample")
        .help("\(title) (\(key))")
    }
}

private struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil
    @Binding var expanded: Bool

    var body: some View {
        Button {
            // Bewusst **ohne** `withAnimation`: Das Fenster bemisst sich selbst
            // (`sizingOptions = [.preferredContentSize]`). Eine animierte Höhenänderung
            // lässt SwiftUI die Fenstergröße pro Bild nachziehen — aus dem Layout heraus,
            // was dasselbe Layout erneut auslöst. Das endet im Stack Overflow, sobald der
            // Inhalt in einem eigenen Fenster statt im Popover steckt. Siehe die Regel in
            // docs/ARCHITECTURE.md.
            expanded.toggle()
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Nebula.ink)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Nebula.mute)
                }
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Nebula.mute)
                    .rotationEffect(.degrees(expanded ? 0 : -90))
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(subtitle.map { "\(title), \($0)" } ?? title)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isHeader)
        .help(expanded ? "Collapse \(title)" : "Expand \(title)")
    }
}

private struct Metrics: View {
    let sample: MemorySample
    let cpu: CPUSampler.Reading
    var showClusters: Bool = true

    private var rows: [[(String, String, Bool)]] {
        [
            [("Physical", ByteFormat.string(sample.total), false),
             ("Used", ByteFormat.string(sample.used), false)],
            [("App", ByteFormat.string(sample.appMemory), false),
             ("Cached files", ByteFormat.string(sample.cachedFiles), false)],
            [("Wired", ByteFormat.string(sample.wired), false),
             ("Compressed", ByteFormat.string(sample.compressed), false)],
            [("Swap", ByteFormat.string(sample.swapUsed), false),
             ("Swap activity", ByteFormat.rate(sample.swapRate), sample.swapRate > 1_048_576)]
        ]
    }

    /// Nur auf Rechnern mit zwei Clustern — und nur im Live-Modus, weil die Cluster-
    /// Werte nicht im Verlauf gespeichert werden.
    private var showsClusters: Bool { showClusters && cpu.efficiencyCores > 0 && cpu.performanceCores > 0 }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, pair in
                if index > 0 { Rectangle().fill(Nebula.hair).frame(height: 1) }
                HStack(spacing: 0) {
                    ForEach(Array(pair.enumerated()), id: \.offset) { _, item in
                        cell(item.0, sample.vmAvailable ? item.1 : "—", sample.vmAvailable && item.2)
                    }
                }
                .padding(.vertical, 8)
            }

            if showsClusters {
                Rectangle().fill(Nebula.hair).frame(height: 1)
                HStack(spacing: 0) {
                    coreCell("P-cores", count: cpu.performanceCores, usage: cpu.pCoreUsagePercent)
                    coreCell("E-cores", count: cpu.efficiencyCores, usage: cpu.eCoreUsagePercent)
                }
                .padding(.vertical, 8)
            }
        }
    }

    private func cell(_ title: String, _ value: String, _ warn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10)).foregroundStyle(Nebula.mute)
            Text(value)
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(warn ? Nebula.alert : Nebula.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Wie die übrigen Zellen, nur mit einem Balken darunter. Der Balken ist eine
    /// Menge, also neutralweiß — keine Ampelfarbe. Die Kernzahl steht im Titel, damit
    /// „62 %" eine Bezugsgröße hat.
    private func coreCell(_ title: String, count: Int, usage: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(title) · \(count)").font(.system(size: 10)).foregroundStyle(Nebula.mute)
            Text("\(Int(usage.rounded())) %")
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(Nebula.ink)
            // Gezeichnet statt vermessen: ein `GeometryReader` meldet seine Größe nach
            // oben zurück, und in einem Fenster, das seine Größe aus dem Inhalt bezieht,
            // schaukelt sich das beim Ziehen zu einer Endlosschleife auf. Genau daran
            // ist die Energie-Ansicht abgestürzt.
            Bar(fraction: usage / 100, color: Color.white.opacity(0.55))
                .padding(.trailing, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct FanHistorySummary: View {
    @ObservedObject var model: MonitorModel

    var body: some View {
        let points = model.fanHistory
        let count = model.currentFanReading?.expectedFanCount
        VStack(alignment: .leading, spacing: 8) {
            if count == 0 {
                Text("No fans detected")
            } else if points.contains(where: { $0.peak != nil }) {
                row("Fan 1", points, \.first, Nebula.pClusterCurve)
                if count != 1 { row("Fan 2", points, \.second, FanTrace.secondColor) }
                if let count, count > 2 {
                    Text("Showing the first two of \(count) fans.")
                }
            } else {
                Text("No fan readings yet")
            }
            Text("Window · \(model.historySpan.label) · Sampled about every \(Int(model.historyPointInterval)) s")
                .foregroundStyle(Nebula.body)
            Text("Gaps indicate missing readings. Brief activity between samples may be missed.")
                .foregroundStyle(Nebula.mute)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(Nebula.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    private func row(_ name: String, _ points: [FanReading], _ channel: KeyPath<FanReading, Int?>,
                     _ color: Color) -> some View {
        let peak = points.compactMap { $0[keyPath: channel] }.max()
        let last = points.last { ($0[keyPath: channel] ?? 0) > 0 }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name).foregroundStyle(color)
                Spacer()
                if let peak, let last {
                    Text("Peak \(String(peak)) rpm")
                    Spacer()
                    Text("Last seen · " + last.time.formatted(date: .omitted, time: .standard))
                } else {
                    Text(peak == nil ? "No readings yet" : "Off at every reading")
                }
            }
            Rectangle().fill(Nebula.hair).frame(height: 1)
        }
    }
}

// MARK: - List

private struct ProgramList: View {
    @ObservedObject var model: MonitorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                hintView
                Spacer(minLength: 4)
            }
            .frame(height: 18)

            ScrollView {
                // Die GPU-Tafel ist Inhalt der Liste, nicht ihr Ersatz. Als eigener
                // Zweig ohne Hinweiszeile war die Region rund zwanzig Punkte kürzer —
                // exakt der Sprung, der beim Wechsel zu GPU sichtbar blieb, während
                // RAM und CPU längst denselben Aufbau teilten.
                if model.metric == .fans {
                    FanHistorySummary(model: model)
                } else if model.metric == .gpu {
                    GPUPanel(model: model)
                } else if model.metric == .thermal {
                    ThermalPanel(model: model)
                } else if model.metric == .energy || model.metric == .battery {
                    EnergyPanel(model: model)
                } else if model.metric == .cpu {
                    let inspection = model.activityInspectionSnapshot(for: .cpu)
                    if !inspection.allowsQuit {
                        ActivityHistoryList(metric: .cpu, inspection: inspection)
                            .id("cpu-history")
                    } else {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            let rows = orderedGroups
                            let largestBytes = largest
                            ForEach(rows) { group in
                                ProgramRow(model: model, group: group, largest: largestBytes)
                                if model.expanded.contains(group.id) {
                                    CPUProcessDetail(model: model, group: group)
                                }
                            }
                        }
                        .id("cpu-live")
                    }
                } else {
                    // Separate containers and identities for live, historical, and unobserved RAM
                    // modes prevent macOS SwiftUI LazyVStack from recycling live ProgramRow views
                    // when TimelineRow shares identical String IDs with AppGroup.
                    switch model.ramTimelineInspection {
                    case .live:
                        LazyVStack(alignment: .leading, spacing: 2) {
                            let rows = orderedGroups
                            let largestBytes = largest
                            ForEach(rows) { group in
                                ProgramRow(model: model, group: group, largest: largestBytes)
                                if model.expanded.contains(group.id) {
                                    Detail(model: model, group: group)
                                }
                            }
                            if model.showDetails {
                                Metrics(sample: model.sample, cpu: model.cpu).padding(.top, 14)
                            }
                        }
                        .id("ram-live")
                    case .historical(let inspectedTime, let timeline):
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(timeline.rows) { row in
                                HistoryRow(row: row, largest: timeline.rows.first?.bytes ?? 1)
                                if model.expanded.contains(row.id) {
                                    let sliced = (model.detailSeries[row.id] ?? []).filter { $0.time <= inspectedTime }
                                    if sliced.count >= 3 {
                                        DetailChart(
                                            points: sliced,
                                            sampleInterval: model.detailSampleInterval,
                                            color: row.isDominant ? Nebula.alert : .white,
                                            referenceTime: inspectedTime
                                        )
                                        .frame(height: 86)
                                        .padding(.leading, 26)
                                        .padding(.trailing, 8)
                                        .padding(.vertical, 8)
                                    }
                                }
                            }
                            if model.showDetails,
                               let idx = model.inspectedSampleIndex,
                               model.history.indices.contains(idx) {
                                Metrics(sample: model.history[idx], cpu: model.cpu, showClusters: false)
                                    .padding(.top, 14)
                            }
                        }
                        .id("ram-history")
                    case .unobserved(let time):
                        VStack(alignment: .leading, spacing: 4) {
                            Text("No program memory snapshot recorded at \(time.formatted(date: .omitted, time: .standard))")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Nebula.body)
                            Text("No RAM snapshot covers this moment (for example before recording started or during sleep).")
                                .font(.system(size: 10))
                                .foregroundStyle(Nebula.mute)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id("ram-unobserved")
                    }
                }
            }
            // **Keine Rollbalken.** Sie sagen nichts, was der Inhalt nicht schon zeigt,
            // und auf einem System, das sie dauerhaft einblendet, standen sie als graue
            // Leiste neben jeder Ansicht. `.never` statt `.hidden`, weil `.hidden` die
            // Systemeinstellung „Rollbalken: Immer" nicht überstimmt.
            .scrollIndicators(.never)
            .id("\(model.metric.rawValue)-\(modeKey)")
            .frame(height: model.effectiveListHeight)
            // **Solange der Zeiger in der Liste ist, steht die Reihenfolge.** Sie wurde
            // alle drei Sekunden neu sortiert — und nach jedem Beenden gleich zweimal.
            // Der zweite Klick, gedacht als Nachdruck, traf dann das Programm, das
            // inzwischen an dieselbe Stelle gerutscht war. Werte laufen weiter, nur die
            // Plätze bleiben; Neues kommt ans Ende.
            .onContinuousHover { phase in
                if case .active = phase { model.pointerMovedInList() }
            }
            .onHover { inside in frozenOrder = inside ? model.visibleGroups.map(\.id) : nil }
            .onChange(of: model.metric) { _, _ in frozenOrder = nil }
            .onChange(of: model.lastProcessScanFailed) { _, _ in frozenOrder = nil }
        }
    }

    private var modeKey: String {
        if model.liveProcessesUnavailable { return "unavailable" }
        switch model.metric {
        case .ram:
            switch model.ramTimelineInspection {
            case .live: return "live"
            case .historical: return "history"
            case .unobserved: return "unobserved"
            }
        case .cpu, .gpu, .energy:
            return model.inspection.allowsQuit ? "live" : "history"
        default:
            return "live"
        }
    }

    @State private var frozenOrder: [String]?

    private var orderedGroups: [AppGroup] {
        let live = model.visibleGroups
        guard let frozenOrder else { return live }
        var position: [String: Int] = [:]
        for (index, id) in frozenOrder.enumerated() { position[id] = index }
        return live.enumerated().sorted { first, second in
            let a = position[first.element.id] ?? frozenOrder.count + first.offset
            let b = position[second.element.id] ?? frozenOrder.count + second.offset
            return a < b
        }.map(\.element)
    }

    /// Maßstab der Balken: das größte **sichtbare** Programm. Der volle Satz enthält
    /// ausgeblendete Hintergrunddienste, und ein unsichtbarer Riese machte jeden Balken
    /// in der Liste halb so lang.
    private var largest: UInt64 { max(model.visibleGroups.first?.total ?? 1, 1) }

    @ViewBuilder
    private var hintView: some View {
        if model.liveProcessesUnavailable {
            Text("Process list temporarily unavailable")
                .font(.system(size: 10))
                .foregroundStyle(Nebula.body)
        } else if model.metric == .ram, case .live = model.ramTimelineInspection {
            HStack(spacing: 4) {
                Text("Trend: \(model.sparklineSpanMinutes) min ·")
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Nebula.alert)
                Text("growing memory")
            }
            .font(.system(size: 10))
            .foregroundStyle(Nebula.mute)
            .lineLimit(1)
        } else if model.metric == .cpu, case .live = model.inspection {
            HStack(spacing: 4) {
                Text("Total CPU share ·")
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Nebula.alert)
                Text("sustained load")
            }
            .font(.system(size: 10))
            .foregroundStyle(Nebula.mute)
            .lineLimit(1)
        } else {
            Text(hint)
                .font(.system(size: 10))
                .foregroundStyle(Nebula.mute)
                .lineLimit(1)
        }
    }

    private var hint: String {
        if model.metric == .ram {
            switch model.ramTimelineInspection {
            case .historical(_, let timeline):
                let gap = Int(timeline.gap.rounded())
                return gap > 5 ? "Order at the nearest record, \(gap) s away" : "Order at the selected moment"
            case .unobserved:
                return "Read-only · No RAM snapshot at this moment"
            case .live:
                return "Trend: last \(model.sparklineSpanMinutes) min"
            }
        }
        if !model.inspection.allowsQuit {
            switch model.metric {
            case .cpu: return "Read-only · Historical CPU activity"
            case .gpu: return "Read-only · Historical GPU activity"
            case .energy: return "Read-only · Historical Power activity"
            case .thermal: return "Live readings below · Chart shows the selected time"
            case .fans: return "Summary for the entire history window"
            default: break
            }
        }
        switch model.metric {
        case .cpu: return "Share of total CPU capacity · since last scan"
        case .fans: return "Read-only speeds · Hover to inspect, click to hold"
        case .gpu: return "Driver stats & active GPU apps · click to expand"
        case .ram: return "Trend: last \(model.sparklineSpanMinutes) min"
        case .energy:
            return model.processPower.systemTotalWatts == nil
                ? "Measured CPU power · click to expand"
                : "Estimated Base + apps + Other = System total"
        case .battery: return "Last \(model.batteryHistorySpan.label) · Gaps indicate missing readings"
        case .thermal: return "CPU & GPU max · Last \(model.historySpan.label)"
        }
    }
}

/// The bar behind each row.
///
/// Zwei Dinge darf er nie tun: seine Breite ändern und seine Höhe ändern.
///
/// Die Hervorhebung beim Überfahren hebt deshalb **nur das rechte Ende** des Verlaufs
/// an, nicht den Anfang. Genau daran war der erste Versuch gescheitert: wird der
/// schwache linke Teil mit angehoben, wird er überhaupt erst sichtbar und der Balken
/// wirkt länger, obwohl seine Breite gleich blieb.
///
/// Bei erkanntem Wachstum trägt der Balken denselben Bernsteinton wie der Pfeil — aber
/// kräftiger. Bei 5 bis 22 Prozent Deckkraft las sich die Farbe schlicht nicht als
/// Warnung, sondern wie ein etwas anderes Grau.
private struct ShareBar: View {
    let share: Double
    let tone: Color
    var flagged = false
    var highlighted = false

    private var startOpacity: Double { flagged ? 0.12 : 0.05 }
    private var endOpacity: Double {
        let base = flagged ? 0.38 : 0.22
        return highlighted ? base + 0.14 : base
    }

    /// **Füllstand in einer Spur.** Jede Zeile trägt die volle, kaum sichtbare Spur; der
    /// Anteil füllt sie von links und wird an ihrer Form abgeschnitten. Vorher war jeder
    /// Balken eine eigene abgerundete Fläche — kurze Anteile standen dann als kleine
    /// Pillen hinter dem Pfeil und sahen aus wie ein Darstellungsfehler. Breite und Höhe
    /// ändern sich weiterhin nie, auch nicht beim Überfahren.
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                shape.fill(tone.opacity(flagged ? 0.06 : 0.035))
                Rectangle()
                    .fill(LinearGradient(
                        colors: [tone.opacity(startOpacity), tone.opacity(endOpacity)],
                        startPoint: .leading, endPoint: .trailing
                    ))
                    .frame(width: max(geometry.size.width * min(share, 1), 2))
            }
            .clipShape(shape)
        }
    }
}

private struct ProgramRow: View {
    @ObservedObject var model: MonitorModel
    let group: AppGroup
    let largest: UInt64
    @State private var hovering = false

    /// Beide Zeilenarten teilen sie sich, damit der Balken beim Wechsel zwischen
    /// Gegenwart und Vergangenheit exakt gleich hoch bleibt.
    static let rowHeight: CGFloat = 34

    private var verdict: LeakVerdict? { model.verdicts[group.id] }
    /// Markiert je nach Ansicht das Speicherleck oder den Dauerläufer.
    private var flagged: Bool {
        model.metric == .cpu ? model.runaways[group.id] != nil : verdict != nil
    }
    private var tone: Color { flagged ? Nebula.alert : .white }

    /// Anteil am größten Programm der Liste, in der Größe der gewählten Ansicht.
    private var share: Double {
        switch model.metric {
        case .cpu:
            let top = model.visibleGroups.first?.cpu ?? 1
            return group.cpu / max(top, 1)
        default:
            return Double(group.total) / Double(max(largest, 1))
        }
    }

    private var valueText: String {
        model.metric == .cpu
            ? String(format: "%.1f %%", model.cpuShare(group))
            : ByteFormat.string(group.total)
    }

    var body: some View {
        let isOpen = model.expanded.contains(group.id)
        ZStack(alignment: .leading) {
            ShareBar(share: share, tone: tone, flagged: flagged, highlighted: hovering)

            HStack(spacing: 9) {
                Button {
                    model.toggleExpansion(group)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle((model.metric == .ram || model.metric == .cpu) ? Nebula.mute : .clear)
                            .rotationEffect(.degrees(isOpen ? 0 : -90))
                            .frame(width: 9)

                        if let icon = group.icon {
                            Image(nsImage: icon).resizable().frame(width: 19, height: 19)
                        } else {
                            Image(systemName: "terminal")
                                .font(.system(size: 12))
                                .foregroundStyle(Nebula.mute)
                                .frame(width: 19)
                        }

                        // Eine Zeile, nie zwei. Der Wachstums-Befund steckt im Pfeil, in der
                        // Farbe des Balkens und im Tooltip — dafür braucht es keine
                        // Unterzeile, die die Zeilenhöhe von Zeile zu Zeile ändert.
                        HStack(spacing: 5) {
                            Text(group.name)
                                .font(.system(size: 13))
                                .foregroundStyle(Nebula.ink)
                                .lineLimit(1)
                            if flagged {
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(Nebula.alert)
                            }
                            if model.isProtected(group) {
                                Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(Nebula.mute)
                            }
                        }

                        Spacer(minLength: 8)

                        if model.metric == .ram, let line = model.sparklines[group.id] {
                            Sparkline(values: line, color: tone)
                                .frame(width: 36, height: 16)
                                .opacity(flagged ? 0.95 : 0.55)
                        }

                        Text(valueText)
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(Nebula.ink)
                            .frame(width: 66, alignment: .trailing)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(group.name), \(valueText)")
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
                .help(isOpen ? "Collapse \(group.name)" : "Expand \(group.name)")

                TerminateButton(
                    visible: hovering,
                    enabled: model.canTerminate(group),
                    locked: !group.killable,
                    forceArmed: model.isForceArmed(group),
                    rootParts: group.rootProcessCount
                ) { forced in
                    model.clickQuit(group, forced: forced)
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: Self.rowHeight)
        .onHover { hovering = $0 }
        .contextMenu {
            if group.killable {
                Button("Quit") { model.terminate(group, intent: .graceful) }
                    .disabled(!model.canTerminate(group))
                Button("Force Quit") { model.terminate(group, intent: .explicitForce) }
                    .disabled(!model.canTerminate(group))
                Divider()
                Button(model.isProtected(group) ? "Remove Protection" : "Protect from Quitting") {
                    model.toggleProtection(group)
                }
            }
            if let url = group.bundleURL {
                Divider()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }

}

/// A row from the past — no quit button, since the process IDs are stale.
private struct HistoryRow: View {
    let row: TimelineRow
    let largest: UInt64

    private var tone: Color { row.isDominant ? Nebula.alert : .white }

    var body: some View {
        ZStack(alignment: .leading) {
            ShareBar(
                share: Double(row.bytes) / Double(max(largest, 1)),
                tone: tone,
                flagged: row.isDominant
            )
                .opacity(row.isGone ? 0.5 : 1)

            HStack(spacing: 9) {
                Spacer().frame(width: 9)
                if let icon = row.icon {
                    Image(nsImage: icon).resizable().frame(width: 19, height: 19)
                        .opacity(row.isGone ? 0.45 : 1)
                } else {
                    Image(systemName: "terminal").font(.system(size: 12))
                        .foregroundStyle(Nebula.mute).frame(width: 19)
                }

                Text(row.name)
                    .font(.system(size: 13))
                    .foregroundStyle(row.isGone ? Nebula.body : Nebula.ink)
                    .lineLimit(1)

                if row.isGone {
                    Text("quit")
                        .font(.system(size: 9))
                        .foregroundStyle(Nebula.body)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Color.white.opacity(0.09), in: Capsule())
                }

                // Die Veränderung steht direkt hinter dem Namen, nicht am rechten
                // Rand: dort klebte sie an der Gesamtgröße und die beiden Zahlen
                // ließen sich kaum auseinanderhalten.
                if abs(row.delta) >= 8 * 1024 * 1024 {
                    Text((row.delta > 0 ? "+" : "−") + ByteFormat.string(UInt64(abs(row.delta))))
                        .font(.system(size: 10, weight: row.isDominant ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(row.isDominant ? Nebula.alert : Nebula.body)
                        .padding(.leading, 2)
                }

                Spacer(minLength: 8)

                Text(ByteFormat.string(row.bytes))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(row.isGone ? Nebula.body : Nebula.ink)
                    .frame(width: 66, alignment: .trailing)

                Spacer().frame(width: 26)
            }
            .padding(.horizontal, 8)
        }
        .frame(height: ProgramRow.rowHeight)
    }
}

private struct Detail: View {
    @ObservedObject var model: MonitorModel
    let group: AppGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let verdict = model.verdicts[group.id] {
                let rate = ByteFormat.string(UInt64(max(0, verdict.slopePerHour.rounded())))
                HStack(spacing: 6) {
                    Text(verdict.summary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text("≈ +\(rate)/h")
                        .monospacedDigit()
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Nebula.alert)
            }

            DetailChart(
                points: model.detailSeries[group.id] ?? [],
                sampleInterval: model.detailSampleInterval,
                color: model.verdicts[group.id] != nil ? Nebula.alert : .white
            )
            .frame(height: 86)

            // Bei einem einzelnen Prozess bliebe die Liste eine Wiederholung der
            // Zeile darüber — der Verlauf ist trotzdem da, und genau darum ging es.
            ForEach(group.processes.count > 1 ? group.processes : []) { entry in
                HStack(spacing: 8) {
                    Text(entry.name)
                        .font(.system(size: 11))
                        .foregroundStyle(Nebula.body)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(ByteFormat.string(entry.footprint))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(Nebula.mute)
                        .frame(width: 66, alignment: .trailing)
                    TerminateButton(
                        visible: true,
                        enabled: entry.killable && !model.isProtected(group),
                        locked: !entry.killable,
                        forceArmed: model.isForceArmed(entry)
                    ) { forced in
                        model.clickQuit(group, entry: entry, forced: forced)
                    }
                }
                .padding(.vertical, 1)
            }
        }
        .padding(.leading, 26)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
    }
}

// MARK: - GPU

/// Grafikauslastung des Treibers sowie auf Apple Silicon die gemessene
/// GPU-Queue-Zeit je App und Teilprozess (ohne Admin-Rechte).
private struct GPUPanel: View {
    @ObservedObject var model: MonitorModel

    var body: some View {
        let inspection = model.activityInspectionSnapshot(for: .gpu)
        VStack(alignment: .leading, spacing: 0) {
            if !inspection.allowsQuit {
                ActivityHistoryList(metric: .gpu, inspection: inspection)
            } else {
                let gpu = model.gpu
                if gpu.available || gpu.memoryPercent != nil {
                    row("Device", gpu.devicePercent.map(percent) ?? "—", first: true)
                    if gpu.hasRenderer || gpu.hasTiler {
                        row("Renderer", gpu.rendererPercent.map(percent) ?? "—")
                        row("Tiler", gpu.tilerPercent.map(percent) ?? "—")
                    }
                    row("Memory in use", gpu.memoryPercent == nil ? "—" : ByteFormat.string(gpu.memoryUsed))
                    row("Memory allocated", gpu.memoryPercent == nil ? "—" : ByteFormat.string(gpu.memoryAllocated))
                } else {
                    Text("This Mac's graphics driver does not publish statistics.")
                        .font(.system(size: 11))
                        .foregroundStyle(Nebula.mute)
                }

                if !model.liveProcessesUnavailable { GPUProcessList(model: model) }
            }
        }
    }

    private func percent(_ value: Double) -> String { "\(Int(value.rounded())) %" }

    private func row(_ title: String, _ value: String, first: Bool = false) -> some View {
        PanelRow(title: title, value: value, first: first)
    }
}

/// Ein schmaler Anteilsbalken, in einem Zug gezeichnet.
///
/// Bewusst ein `Canvas` und kein `GeometryReader`: der nimmt die angebotene Größe und
/// zeichnet, statt sie zu melden. Ein meldender Reader in einem Fenster, dessen Größe
/// aus dem Inhalt kommt, hat die Energie-Ansicht beim Ziehen in eine Layout-Rekursion
/// getrieben — dieselbe Sorte Absturz wie beim Aufklappen der Programmliste.
private struct Bar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        Canvas(opaque: false) { context, size in
            let radius = size.height / 2
            context.fill(
                Path(roundedRect: CGRect(origin: .zero, size: size),
                     cornerRadius: radius),
                with: .color(.white.opacity(0.08))
            )
            let width = max(0, min(1, fraction)) * size.width
            guard width > 0 else { return }
            context.fill(
                Path(roundedRect: CGRect(x: 0, y: 0, width: max(width, size.height), height: size.height),
                     cornerRadius: radius),
                with: .color(color)
            )
        }
        .frame(height: 3)
    }
}

/// Eine Beschriftung links, ein Wert rechts. Von der Grafik- und der Energie-Tafel
/// geteilt — zwei Kopien derselben zwölf Zeilen wären zwei Gelegenheiten, sie
/// auseinanderlaufen zu lassen.
private struct PanelRow: View {
    let title: String
    let value: String
    var first = false
    var tint: Color = Nebula.ink

    var body: some View {
        VStack(spacing: 0) {
            if !first { Rectangle().fill(Nebula.hair).frame(height: 1) }
            HStack {
                Text(title).font(.system(size: 11)).foregroundStyle(Nebula.mute)
                Spacer()
                Text(value)
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(tint)
            }
            .padding(.vertical, 7)
        }
    }
}

// MARK: - Footer

private struct Footer: View {
    @ObservedObject var model: MonitorModel
    let explain: () -> Void

    /// Beobachtet statt kopiert — sonst bliebe die Nadel gefüllt, wenn das Fenster
    /// über seinen eigenen Knopf oder die Menüleiste geschlossen wird.
    @ObservedObject private var floatingWindow = FloatingWindow.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Im Modell, nicht als `@State`: die Bestätigung ändert die Fensterhöhe, und
            // beide Fenster passen sich nur an Modellzuständen an. Als lokaler Zustand
            // stand die Zeile bis zum nächsten Scan abgeschnitten im alten Rahmen.
            if model.allowsProcessActions, let reviewed = model.quitAllSnapshot {
                everythingConfirmation(reviewed)
            }

            HStack(spacing: 14) {
                icon("gearshape", label: "Settings", tint: Nebula.body) { model.page = .settings }
                icon("questionmark.circle", label: "About Headroom", tint: Nebula.body, action: explain)
                icon(
                    floatingWindow.isOpen ? "pin.fill" : "pin",
                    label: floatingWindow.isOpen ? "Unpin window" : "Pin window",
                    tint: floatingWindow.isOpen ? Nebula.accent(model.sample.level) : Nebula.body
                ) {
                    FloatingWindow.shared.toggle(model: model)
                }

                Spacer()

                if model.allowsProcessActions {
                    Button {
                        model.confirmingQuitAll = true   // ohne Animation: ändert die Fensterhöhe
                    } label: {
                        Text("Quit all")
                            .font(.system(size: 11))
                            .foregroundStyle(Nebula.body)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                icon("power", label: "Quit Headroom", tint: Nebula.mute) { model.quit() }
            }
            .frame(height: 22)
        }
    }

    /// Der Rundumschlag, in eigenen Worten. Er sagt beides: was er schließt und was
    /// er kostet — Erzwingen heißt Datenverlust, und das steht hier, nicht im Kleingedruckten.
    private func everythingConfirmation(_ reviewed: CloseEverything.Snapshot) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Nebula.alert)

            VStack(alignment: .leading, spacing: 1) {
                Text("Close all \(reviewed.count) programs?")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Nebula.ink)
                // Ohne dies bricht SwiftUI den Satz nach einer Zeile ab — und
                // abgeschnitten wurde ausgerechnet der Teil über den Datenverlust.
                // Eine Warnung, die man nicht zu Ende lesen kann, ist keine.
                Text("Apple's apps too; protected programs are kept. Anything still open after six seconds is forced, which loses unsaved work. \(reopenSentence(reviewed))")
                    .font(.system(size: 10))
                    .foregroundStyle(Nebula.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button { model.confirmingQuitAll = false } label: {
                Text("Cancel")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.body)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                model.confirmQuitAll(reviewed)
            } label: {
                Text("Close all")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Nebula.void)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Nebula.alert, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Nebula.alert.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Nebula.alert.opacity(0.35), lineWidth: 1)
                )
        )
    }

    /// Was danach wieder aufgeht — aus derselben Prüfung, die das Wiederöffnen trifft.
    private func reopenSentence(_ reviewed: CloseEverything.Snapshot) -> String {
        let names = CloseEverything.relaunchNames(for: reviewed)
        return names.count == 1
            ? "\(names[0]) reopens afterwards."
            : "\(names.dropLast().joined(separator: ", ")) and \(names.last!) reopen afterwards."
    }

    private func icon(_ name: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - Energie

/// Leistung, Spannung, Strom, Akku, Netzteil — und die geschätzte Prozessorleistung
/// eigener laufender Prozesse aus den Kernel-Energiezählern (`ri_energy_nj`).
///
/// **Ehrliche Trennung:** Systemleistung (`PSTR`) kommt vom SMC und umfasst den ganzen
/// Mac (Bildschirm, Grafik, SSD, Lüfter, Wandlung, Systemdienste). Die Prozessliste
/// zeigt ausschließlich die geschätzte Prozessorleistung eigener Prozesse — sie wird
/// weder künstlich auf `System total` hochskaliert noch als Prozentanteil davon gezeigt.
///
/// **Ein fehlender Wert bekommt keine Zeile.** Nicht Null, nicht Strich: was dieser Mac
/// nicht meldet, behauptet das Programm auch nicht. Auf einem Rechner ohne Akku
/// entfallen die letzten beiden Abschnitte vollständig.
struct EnergyPanel: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject private var chargeLimit: ChargeLimitController
    @State private var showAllProcesses = false

    init(model: MonitorModel) {
        self.model = model
        chargeLimit = model.chargeLimit
    }

    /// Begrenzt die Standardansicht, damit die bestehenden SMC-Werte (`POWER`)
    /// selbst bei Standard-Listenhöhe (280 pt) ohne blindes Scrollen sichtbar bleiben.
    static let compactProcessLimit = 4

    /// Mittel über das dargestellte Fenster — die Zahl, die man eigentlich meint, wenn
    /// man fragt „wie viel zieht der Rechner gerade".
    private var averageWatts: Double? {
        let values = model.history.compactMap(\.watts)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    /// Dieselbe Tafel trägt zwei Ansichten. Die Trennung ist eine Bitte des Owners und
    /// die richtige: wer auf die Watt klickt, will Leistung sehen, und wer auf den
    /// Ladestand klickt, den Akku — nicht jeweils beides und dann scrollen.
    private var showsPower: Bool { model.metric == .energy }

    var body: some View {
        let powerInspection = model.activityInspectionSnapshot(for: .energy)
        VStack(alignment: .leading, spacing: 0) {
            if showsPower {
                if !powerInspection.allowsQuit {
                    section("POWER HISTORY", first: true) {
                        ActivityHistoryList(metric: .energy, inspection: powerInspection)
                    }
                } else {
                    if !model.liveProcessesUnavailable { processPowerSection }

                    if model.power.available {
                        section("POWER") {
                            watts("Battery", model.power.battery)
                            watts("DC In", model.power.dcIn)
                            watts("System total", model.power.systemTotal)
                            watts("Average system total", averageWatts)
                        }

                        if model.power.dcInVolts != nil || model.power.railVolts != nil {
                            section("VOLTAGE") {
                                unit("DC In", model.power.dcInVolts, "V")
                                unit("12V rail", model.power.railVolts, "V")
                            }
                        }

                        if let amps = model.power.dcInAmps {
                            section("CURRENT") {
                                PanelRow(title: "DC In", value: String(format: "%.2f A", amps), first: true)
                            }
                        }
                    } else {
                        Text("This Mac's management controller does not publish power readings.")
                            .font(.system(size: 11))
                            .foregroundStyle(Nebula.mute)
                            .padding(.top, 12)
                    }

                    Text("After estimated Base, apps get measured CPU watts capped at the remaining total, then up to 1 W for GPU activity across all apps. Other covers the rest. Without a system total, only CPU watts are shown.")
                        .font(.system(size: 10))
                        .foregroundStyle(Nebula.mute)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineSpacing(1)
                        .padding(.top, 12)
                }
            }

            if model.metric.showsBatteryDetails(available: model.battery.available) {
                batterySection
            } else if model.metric == .battery {
                Text("This Mac has no battery.")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.mute)
            }
        }
    }

    private var processPowerSection: some View {
        section("POWER BREAKDOWN", first: true) {
            switch model.processPower.status {
            case .inactive, .measuring:
                Text("Measuring active apps…")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.mute)
                    .padding(.vertical, 6)
            case .unavailable:
                Text("Per-process CPU energy is not reported on this Mac.")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
            case .ready:
                PowerBreakdownList(
                    snapshot: model.processPower,
                    showAllProcesses: $showAllProcesses,
                    compactLimit: Self.compactProcessLimit
                )
                .padding(.top, 2)
                .onChange(of: model.metric) { _, _ in
                    showAllProcesses = false
                }
            }
        }
    }

    // MARK: Akku

    private var batterySection: some View {
        let battery = model.battery
        return VStack(alignment: .leading, spacing: 0) {
            section(nil, first: true) {
                if let maximum = battery.maxCapacity, let design = battery.designCapacity {
                    capacityBar(maximum: maximum, design: design, health: battery.health, first: true)
                }
                if let health = battery.health {
                    // Eine der genau zwei Ausnahmen von „Mengen sind weiß": unter 80 %
                    // ist der Akku ein Fall für die Werkstatt, und das darf man sehen.
                    PanelRow(
                        title: "Health", value: "\(Int(health.rounded())) %",
                        tint: health < 80 ? Nebula.alert : Nebula.ink
                    )
                }
                if let cycles = battery.cycleCount {
                    PanelRow(title: "Cycles", value: "\(cycles)")
                }
                if let temperature = battery.temperature {
                    PanelRow(
                        title: "Temperature",
                        value: String(format: "%.1f °C", temperature),
                        tint: temperature > 40 ? Nebula.alert : Nebula.ink
                    )
                }
                if let voltage = battery.voltage {
                    PanelRow(title: "Voltage", value: String(format: "%.2f V", voltage))
                }
                if let amperage = battery.amperage, amperage != 0 {
                    // **Mit Vorzeichen.** Gemessen am 10.10.2026: die Registry meldet
                    // −173 mA genau dann, wenn der Akku am Netzteil zuschießt. Ein Betrag
                    // allein las sich in diesem Fall wie Laden.
                    PanelRow(
                        title: amperage > 0 ? "Charging current" : "Discharge current",
                        value: (amperage > 0 ? "+" : "−") + "\(abs(amperage)) mA"
                    )
                }
            }

            section("CHARGE LIMIT") {
                if !chargeLimit.supportsActivation || chargeLimit.needsUpdate {
                    HStack {
                        Self.chargeLimitStatusLine(for: chargeLimit)
                        if chargeLimit.supportsActivation {
                            Button("Update") { chargeLimit.authorizeHelperInOneStep() }
                                .controlSize(.small)
                        }
                        if chargeLimit.canRestore {
                            Button("Disable") { chargeLimit.restore() }
                                .controlSize(.small)
                        }
                    }
                    .disabled(chargeLimit.installing || chargeLimit.isRestoring)
                } else {
                    HelperOnboardingBanner(chargeLimit: chargeLimit)
                    HStack(spacing: 10) {
                        Slider(value: Binding(
                            get: { Double(chargeLimit.previewPercent) },
                            set: { chargeLimit.adjustTargetFromAccessibility(Int($0.rounded())) }
                        ), in: 50...80, step: 1) { editing in
                            if editing { chargeLimit.beginDrag() } else { chargeLimit.endDrag() }
                        }
                        .tint(Nebula.control)
                        .accessibilityLabel("Charge limit")
                        .accessibilityValue("\(chargeLimit.previewPercent) percent")
                        Text("\(chargeLimit.previewPercent) %")
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundStyle(Nebula.ink)
                            .frame(width: 42, alignment: .trailing)
                        if chargeLimit.hasPendingEdit {
                            Button("Apply") { chargeLimit.applyEdit() }.controlSize(.small)
                        }
                        Button(chargeLimit.isEnabled ? "Disable" : "Enable") { chargeLimit.toggle() }
                            .controlSize(.small)
                            .frame(width: 68)
                    }
                    .disabled(!chargeLimit.canEdit)
                    Self.chargeLimitStatusLine(for: chargeLimit)
                    ChargeHealthCurve(
                        currentCharge: battery.charge,
                        targetPercent: chargeLimit.previewPercent,
                        limitEnabled: chargeLimit.isEnabled
                    )
                    .padding(.top, 8)
                }
            }

            if battery.adapterMaxWatts != nil {
                section("ADAPTER") {
                    PanelRow(
                        title: battery.adapterName?.trimmingCharacters(in: .whitespaces) ?? "Connected",
                        value: adapterPower, first: true
                    )
                    if let voltage = battery.adapterVoltage {
                        PanelRow(title: "Voltage", value: String(format: "%.1f V", voltage))
                    }
                    if let amperage = battery.adapterAmperage {
                        PanelRow(title: "Current", value: String(format: "%.2f A", amperage))
                    }
                }
            }
        }
    }

    static func chargeLimitStatusLine(for limit: ChargeLimitController) -> some View {
        Text(limit.statusText)
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(limit.statusTint)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 16)
    }

    /// Kompakte Orientierungskurve (umgekehrte U-Form) für die Lebensdauer von
    /// Lithium-Ionen-Zellen: minimaler Alterungsstress um 40–60 % Ladestand, stark
    /// zunehmender Spannungs- und Tiefentladestress über 80 % und unter 20 %.
    struct ChargeHealthCurve: View {
        let currentCharge: Double?
        let targetPercent: Int
        let limitEnabled: Bool

        static func healthScore(at percent: Double) -> Double {
            let clamped = min(100, max(0, percent))
            let x = clamped / 100.0
            if x <= 0.50 {
                let d = (0.50 - x) / 0.50
                return 0.14 + 0.86 * exp(-2.2 * pow(d, 2.4))
            } else {
                let d = (x - 0.50) / 0.50
                return 0.12 + 0.88 * exp(-2.5 * pow(d, 2.3))
            }
        }

        private var currentClamped: Double? {
            currentCharge.map { min(100, max(0, $0)) }
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Battery longevity by charge")
                        .font(.system(size: 10))
                        .foregroundStyle(Nebula.mute)
                    Spacer()
                    if let current = currentClamped {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Nebula.ink)
                                .frame(width: 5, height: 5)
                            Text("Now \(Int(current.rounded())) %")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(Nebula.body)
                        }
                    }
                    HStack(spacing: 4) {
                        Circle()
                            .strokeBorder(limitEnabled ? Nebula.accent(.normal) : Nebula.control, lineWidth: 1.3)
                            .frame(width: 6, height: 6)
                        Text("Limit \(targetPercent) %")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(limitEnabled ? Nebula.accent(.normal) : Nebula.mute)
                    }
                }
                .frame(height: 13)

                Canvas { context, size in
                    let padX: CGFloat = 4
                    let padTop: CGFloat = 6
                    let padBottom: CGFloat = 4
                    let width = max(1, size.width - padX * 2)
                    let height = max(1, size.height - padTop - padBottom)
                    let baselineY = padTop + height

                    func point(for soc: Double) -> CGPoint {
                        let x = padX + width * CGFloat(soc / 100.0)
                        let y = padTop + height * CGFloat(1.0 - Self.healthScore(at: soc))
                        return CGPoint(x: x, y: y)
                    }

                    // Sweet-spot shading (40–60 % SoC).
                    var sweetFill = Path()
                    let firstSweet = point(for: 40)
                    sweetFill.move(to: CGPoint(x: firstSweet.x, y: baselineY))
                    for step in 40...60 {
                        sweetFill.addLine(to: point(for: Double(step)))
                    }
                    let lastSweet = point(for: 60)
                    sweetFill.addLine(to: CGPoint(x: lastSweet.x, y: baselineY))
                    sweetFill.closeSubpath()
                    context.fill(
                        sweetFill,
                        with: .linearGradient(
                            Gradient(colors: [
                                Nebula.accent(.normal).opacity(0.20),
                                Nebula.accent(.normal).opacity(0.02)
                            ]),
                            startPoint: CGPoint(x: 0, y: padTop),
                            endPoint: CGPoint(x: 0, y: baselineY)
                        )
                    )

                    // Subtle baseline.
                    var base = Path()
                    base.move(to: CGPoint(x: padX, y: baselineY))
                    base.addLine(to: CGPoint(x: padX + width, y: baselineY))
                    context.stroke(base, with: .color(Nebula.hair), lineWidth: 1)

                    // Inverted-U curve stroke.
                    var curve = Path()
                    for step in 0...100 {
                        let p = point(for: Double(step))
                        if step == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
                    }
                    context.stroke(
                        curve,
                        with: .linearGradient(
                            Gradient(stops: [
                                .init(color: Nebula.alert.opacity(0.75), location: 0.00),
                                .init(color: Nebula.accent(.warning).opacity(0.85), location: 0.20),
                                .init(color: Nebula.accent(.normal).opacity(0.95), location: 0.42),
                                .init(color: Nebula.accent(.normal).opacity(0.95), location: 0.58),
                                .init(color: Nebula.accent(.warning).opacity(0.85), location: 0.80),
                                .init(color: Nebula.alert.opacity(0.80), location: 1.00)
                            ]),
                            startPoint: CGPoint(x: padX, y: 0),
                            endPoint: CGPoint(x: padX + width, y: 0)
                        ),
                        style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
                    )

                    // Target limit vertical guide & ring marker.
                    let targetPoint = point(for: Double(targetPercent))
                    var guide = Path()
                    guide.move(to: CGPoint(x: targetPoint.x, y: targetPoint.y + 3.5))
                    guide.addLine(to: CGPoint(x: targetPoint.x, y: baselineY))
                    let targetColor = limitEnabled ? Nebula.accent(.normal) : Nebula.control
                    context.stroke(
                        guide,
                        with: .color(targetColor.opacity(0.55)),
                        style: StrokeStyle(lineWidth: 1, dash: [2, 2])
                    )
                    let targetRing = CGRect(x: targetPoint.x - 3.5, y: targetPoint.y - 3.5, width: 7, height: 7)
                    context.fill(Path(ellipseIn: targetRing), with: .color(Nebula.void))
                    context.stroke(Path(ellipseIn: targetRing), with: .color(targetColor), lineWidth: 1.5)

                    // Current battery level dot.
                    if let current = currentClamped {
                        let nowPoint = point(for: current)
                        let halo = CGRect(x: nowPoint.x - 5.5, y: nowPoint.y - 5.5, width: 11, height: 11)
                        context.fill(Path(ellipseIn: halo), with: .color(Nebula.ink.opacity(0.22)))
                        let dot = CGRect(x: nowPoint.x - 3, y: nowPoint.y - 3, width: 6, height: 6)
                        context.fill(Path(ellipseIn: dot), with: .color(Nebula.ink))
                    }
                }
                .frame(height: 44)

                HStack {
                    Text("0 %")
                    Spacer()
                    Text("40–60 % optimal")
                        .foregroundStyle(Nebula.accent(.normal).opacity(0.85))
                    Spacer()
                    Text("100 %")
                }
                .font(.system(size: 9).monospacedDigit())
                .foregroundStyle(Nebula.mute)
                .frame(height: 11)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Battery longevity curve, optimal between 40 and 60 percent")
        }
    }

    /// Was jetzt fließt gegen das, was das Netzteil könnte. Die linke Zahl kommt aus
    /// dem SMC, die rechte aus dem Typenschild des Netzteils — die Registry kennt nur
    /// den ausgehandelten Vertrag, nicht den Fluss.
    private var adapterPower: String {
        let maximum = model.battery.adapterMaxWatts.map { "\(Int($0.rounded())) W" } ?? "—"
        guard let now = model.power.dcIn else { return maximum }
        return String(format: "%.1f W / %@", now, maximum)
    }

    private func capacityBar(maximum: Int, design: Int, health: Double?, first: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !first { Rectangle().fill(Nebula.hair).frame(height: 1) }
            HStack {
                Text("Capacity").font(.system(size: 11)).foregroundStyle(Nebula.mute)
                Spacer()
                // `Text("\(int)")` formatiert nach Systemsprache — auf einem deutschen
                // Mac stand hier „5.765 of 5.760 mAh", also ein deutscher Tausenderpunkt
                // mitten in einer englischen Oberfläche. Die Zahl wird deshalb vorher zu
                // Text gemacht.
                Text(String(maximum) + " of " + String(design) + " mAh")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(Nebula.ink)
            }
            .padding(.top, 7)
            // Die zweite erlaubte Ausnahme von „Mengen sind weiß": ein gesunder Akku
            // darf grün sein.
            Bar(
                fraction: Double(maximum) / Double(max(design, 1)),
                color: Nebula.accent(health.map { $0 < 80 ? .warning : .normal } ?? .normal)
            )
            .padding(.bottom, 7)
        }
    }

    // MARK: Bausteine

    /// Ohne Titel, wenn der Abschnittskopf des Fensters schon dasselbe sagt.
    private func section<Content: View>(
        _ title: String?, first: Bool = false, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.6)
                    .foregroundStyle(Nebula.mute)
                    .padding(.top, first ? 0 : 14)
            }
            VStack(spacing: 0) { content() }
        }
    }

    @ViewBuilder
    private func watts(_ title: String, _ value: Double?) -> some View {
        if let value {
            PanelRow(title: title, value: String(format: "%.1f W", value))
        }
    }

    @ViewBuilder
    private func unit(_ title: String, _ value: Double?, _ suffix: String) -> some View {
        if let value {
            PanelRow(title: title, value: String(format: "%.2f %@", value, suffix))
        }
    }
}

/// Eine Zeile der Prozess-Leistungsliste — rein lesend, einzeilig, feste Höhe.
private struct ProcessPowerRowView: View {
    let row: ProcessPowerRow
    let share: Double
    @State private var hovering = false

    private static let rowHeight: CGFloat = 28

    private var label: String {
        if let appName = row.appName, !appName.isEmpty {
            return "\(row.name) · \(appName)"
        }
        return row.name
    }

    var body: some View {
        ZStack(alignment: .leading) {
            ShareBar(share: share, tone: .white, highlighted: hovering)

            HStack(spacing: 8) {
                if let icon = row.icon {
                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                } else {
                    Image(systemName: "terminal")
                        .font(.system(size: 11))
                        .foregroundStyle(Nebula.mute)
                        .frame(width: 18)
                }

                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(Nebula.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(String(row.pid))
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(Nebula.mute)
                    .fixedSize()

                Spacer(minLength: 6)

                Text(ProcessEnergyFormat.watts(row.watts))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Nebula.ink)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
        }
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}




// MARK: - Temperatur

/// Die Aufschlüsselung hinter den beiden Kopfzahlen.
///
/// Nur Maxima, keine Mittel: über 55 Kernsensoren gemittelt wirkt ein Chip immer ruhig,
/// während ein einzelner Kern längst drosselt. Für die Grafik steht das Mittel daneben,
/// weil dort 18 Sensoren dieselbe Fläche beschreiben und der Abstand zwischen Mittel
/// und Maximum etwas aussagt.
private struct ThermalPanel: View {
    @ObservedObject var model: MonitorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.thermalReading.available {
                row("Hottest core", model.thermalReading.cpuMax, first: true)
                row("P-cores", model.thermalReading.pCoreMax)
                row("E-cores", model.thermalReading.eCoreMax)
                row("Graphics, hottest", model.thermalReading.gpuMax)
                row("Graphics, average", model.thermalReading.gpuMean)
                if let e = model.frequency.eCluster {
                    PanelRow(title: "E-cluster clock", value: String(format: "%.2f GHz", e))
                }
                if let p = model.frequency.pCluster {
                    PanelRow(title: "P-cluster clock", value: String(format: "%.2f GHz", p))
                }
                PanelRow(title: "System state", value: model.thermal.label)
            } else {
                Text("Chip temperature readings are currently unavailable on this Mac.")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.mute)
            }

            // Die Legende des Diagramms, hier statt in der Hinweiszeile — dort brach sie
            // um und ließ das Fenster springen.
            HStack(spacing: 12) {
                legend("CPU max", .white)
                legend("GPU max", Color(red: 0.73, green: 0.67, blue: 1))
            }
            .padding(.top, 12)

            Text("Temperatures come from the management controller. Readings update live while this view is open. History continues in the background at the chart’s point interval even when the menu bar item is hidden.")
                .font(.system(size: 10))
                .foregroundStyle(Nebula.mute)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(1)
                .padding(.top, 12)
        }
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color.opacity(0.85)).frame(width: 12, height: 2)
            Text(title).font(.system(size: 10)).foregroundStyle(Nebula.mute)
        }
    }

    @ViewBuilder
    private func row(_ title: String, _ value: Double?, first: Bool = false) -> some View {
        if let value {
            PanelRow(
                title: title,
                value: String(format: "%.1f °C", value),
                first: first,
                // Die eine Warnfarbe des Programms, und nur hier: ab 95 Grad drosselt
                // ein Apple-Chip. Darunter ist warm kein Zustand, sondern Betrieb.
                tint: value >= 95 ? Nebula.alert : Nebula.ink
            )
        }
    }
}
