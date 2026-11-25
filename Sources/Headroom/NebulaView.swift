import SwiftUI
import AppKit
import ChargeLimitShared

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
        case .gpu: return "Graphics"
        case .energy: return "Power"
        case .battery: return "Battery"
        case .thermal: return "Temperature"
        case .agents: return "KI-Agenten"
        case .ram, .cpu: return "Programs"
        }
    }

    /// Die Zahl neben dem Abschnittstitel.
    private var sectionCount: String? {
        return model.visibleGroups.isEmpty ? nil : "\(model.visibleGroups.count)"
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
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.bottom, 12)

            if model.metric.isLoadDetail {
                loadOverview.padding(.bottom, 12)
            }
            Header(model: model)

            if model.showDetails {
                // In allen drei Ansichten, nicht nur im RAM-Modus: die Tafel wegzu-
                // klappen, sobald man umschaltet, hieße wieder Größenwechsel.
                Metrics(sample: model.sample, cpu: model.cpu).padding(.top, 14)
            }

            // Alle drei Ansichten teilen sich Abschnittskopf und Regionshöhe —
            // deshalb behält das Fenster beim Umschalten exakt seine Größe.
            SectionHeader(
                title: sectionTitle,
                subtitle: sectionCount,
                expanded: $model.programsExpanded
            )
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

    private var loadOverview: some View {
        let load = AgentDeviceLoad(cpu: model.sample.measuredCPUPercent, gpu: model.sample.gpuPercent)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(load?.cpuLabel ?? AgentDeviceLoad.missingCPULabel)
                    .font(.system(size: 18, weight: .medium).monospacedDigit())
                    .foregroundStyle(Nebula.ink)
                Text(load?.gpuLabel ?? AgentDeviceLoad.missingGPULabel)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Nebula.body)
            }
            .help(AgentDeviceLoad.help)
            Spacer()
            Picker("Load detail", selection: $model.metric) {
                Text("CPU").tag(Metric.cpu)
                Text("GPU").tag(Metric.gpu)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 104)
        }
    }
}

/// Die Wahl zwischen den Ressourcenansichten — dieselbe Kapselform wie die Segmentwahl in
/// den Einstellungen, damit es ein Programm bleibt und nicht drei.
///
/// ## Die Reihenfolge gehört dem Benutzer
///
/// Ein Segment lässt sich vor ein anderes ziehen, wie ein Symbol auf dem Startbildschirm
/// eines iPhones. Dieselbe Reihenfolge gilt für die Punkte in der Menüleiste — deshalb
/// zeigt der Pfeil der Sprechblase auch nach dem Umsortieren auf den Punkt der Ansicht,
/// die gerade offen ist. Es gibt nur **eine** Liste, siehe `MonitorModel.metricOrder`.
///
/// ## Warum eine Geste statt zweier
///
/// Klick und Ziehen liegen auf demselben `DragGesture`. Mit einer zusätzlichen
/// Tippgeste feuerten beide, und ein Segment wechselte die Ansicht, während man es noch
/// in der Hand hielt. Unter vier Punkten Weg ist es ein Klick, darüber ein Zug —
/// aufgenommen wird also erst, wenn sich der Zeiger wirklich bewegt, und ein Klick
/// bleibt so unmittelbar wie zuvor.
private struct MetricSwitcher: View {
    @ObservedObject var model: MonitorModel

    /// Das Segment in der Hand und die Zeigerposition, beide in Leistenkoordinaten.
    @State private var dragging: Metric?
    @State private var pointerX: CGFloat = 0
    /// Gemessen wird nur die **Breite** je Segment, nicht seine Lage. Eine gemessene
    /// Lage wanderte mit dem Versatz des gezogenen Segments mit und triebe sich selbst
    /// vor sich her; Breiten sind von der Geste unberührt, und die Mitten rechnet die
    /// Ansicht daraus aus.
    @State private var widths: [Metric: CGFloat] = [:]

    private static let space = "metric-switcher"
    private static let spacing: CGFloat = 2
    private var order: [Metric] { Metric.resourceOrder(model.metricOrder) }

    var body: some View {
        HStack(spacing: Self.spacing) {
            ForEach(order) { metric in segment(metric) }
        }
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(SegmentWidths.self) { widths = $0 }
        .padding(2)
        .background(Color.white.opacity(0.06), in: Capsule())
    }

    private func segment(_ metric: Metric) -> some View {
        let active = metric.isLoadDetail ? model.metric.isLoadDetail : model.metric == metric
        let lifted = dragging == metric
        let label = metric.isLoadDetail ? "LOAD" : metric.label
        // Neutralweiß statt Zustandsfarbe: die Wahl ist Navigation, kein Zustand —
        // Farbe bleibt den Kurven und der Ampel vorbehalten.
        return Text(label)
            .font(.system(size: 10, weight: active ? .semibold : .regular))
            .tracking(0.6)
            .foregroundStyle(active || lifted ? Nebula.ink : Nebula.mute)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                active || lifted
                    ? AnyShapeStyle(Color.white.opacity(lifted ? 0.22 : 0.13))
                    : AnyShapeStyle(Color.clear),
                in: Capsule()
            )
            .contentShape(Capsule())
            .background(
                GeometryReader { geometry in
                    Color.clear.preference(key: SegmentWidths.self, value: [metric: geometry.size.width])
                }
            )
            // Anheben und Versatz sind reine Darstellung: beide ändern die Größe der
            // Leiste nicht, und das Fenster misst sich am Inhalt.
            .scaleEffect(lifted ? 1.08 : 1)
            .shadow(color: .black.opacity(lifted ? 0.45 : 0), radius: 6, y: 2)
            .offset(x: lifted ? pointerX - center(of: metric) : 0)
            .zIndex(lifted ? 1 : 0)
            // Das gezogene Segment folgt dem Zeiger **ohne** Animation. Sonst liefe es
            // der Hand hinterher: beim Umsortieren springt seine Sollposition, und die
            // laufende Animation der anderen Segmente nähme es sonst mit.
            .transaction { transaction in if lifted { transaction.animation = nil } }
            .gesture(drag(metric))
            // Die Geste allein erreicht weder VoiceOver noch die Tastatur.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { select(metric) }
    }

    private func select(_ metric: Metric) {
        model.metric = metric.isLoadDetail ? model.loadDetail : metric
    }

    private func drag(_ metric: Metric) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if dragging == nil {
                    guard abs(value.translation.width) > 4 || abs(value.translation.height) > 4
                    else { return }
                    dragging = metric
                }
                pointerX = value.location.x
                guard let target = target(for: metric, at: pointerX) else { return }
                withAnimation(.easeOut(duration: 0.18)) { model.moveResourceMetric(metric, to: target) }
            }
            .onEnded { _ in
                guard dragging != nil else {
                    // **Ohne Animation.** Der Wechsel kann die Höhe ändern, und eine
                    // animierte Höhenänderung in einem selbstmessenden Fenster ist genau
                    // das, was §3 verbietet: der Inhalt glitt, das Fenster sprang.
                    select(metric)
                    return
                }
                // Absetzen, nicht fallen lassen: das Segment federt an seinen Platz.
                withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) { dragging = nil }
            }
    }

    // MARK: Rechnen statt messen

    /// Die Mitte des Segments an dieser Stelle der laufenden Reihenfolge.
    private func center(at index: Int) -> CGFloat {
        var x: CGFloat = 0
        for metric in order.prefix(index) { x += (widths[metric] ?? 0) + Self.spacing }
        return x + (widths[order[index]] ?? 0) / 2
    }

    private func center(of metric: Metric) -> CGFloat {
        guard let index = order.firstIndex(of: metric) else { return pointerX }
        return center(at: index)
    }

    /// Wohin das gezogene Segment gehört — entschieden an der **Mitte** des Nachbarn,
    /// nicht an seiner Kante.
    ///
    /// An der Kante entschieden, zappelte die Leiste: ist der Nachbar breiter als das
    /// gezogene Segment, liegt der Zeiger nach dem Wechsel sofort wieder über dem
    /// Nachbarn, der Tausch kehrt sich um, und das im Takt der Bilder. Über die Mitte
    /// gerechnet kann das nicht eintreten — der Weg zurück ist immer länger als der
    /// gerade gegangene.
    private func target(for metric: Metric, at x: CGFloat) -> Metric? {
        guard let current = order.firstIndex(of: metric) else { return nil }
        var target = current
        if x > center(at: current) {
            var index = current + 1
            while index < order.count, x > center(at: index) {
                target = index
                index += 1
            }
        } else {
            var index = current - 1
            while index >= 0, x < center(at: index) {
                target = index
                index -= 1
            }
        }
        return order[target]
    }
}

/// Sammelt die Breiten der Segmente ein.
private struct SegmentWidths: PreferenceKey {
    static let defaultValue: [Metric: CGFloat] = [:]
    static func reduce(value: inout [Metric: CGFloat], nextValue: () -> [Metric: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

// MARK: - Colours

enum Nebula {
    static let void = Color(red: 0.043, green: 0.043, blue: 0.067)

    static let ink = Color.white.opacity(0.94)
    static let body = Color.white.opacity(0.62)
    static let mute = Color.white.opacity(0.38)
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
    /// Der überfahrene Punkt des Diagramms; die Kopfzahlen lesen ihre Werte dort.
    @State private var hoverIndex: Int?

    /// Welcher Punkt gerade gilt: der überfahrene.
    private var index: Int? {
        Lightweight.historyHoverIndex(hoverIndex, metric: model.metric, lightweight: model.lightweightMode)
    }

    private var accent: Color { Nebula.accent(model.stateLevel) }
    /// Im Rückblick trägt die RAM-Zahl die Farbe ihres damaligen Zustands.
    private var shownAccent: Color {
        guard index != nil, model.metric == .ram else { return accent }
        return Nebula.accent(shown.level)
    }
    /// Dieselbe Farbe wie die gestrichelte Kurve — die Zahl ist damit ihre Legende.
    private var usedTone: Color { Color.white.opacity(0.55) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 20) {
                // Beide Werte gleich groß gesetzt: keiner ist eine Fußnote des
                // anderen. Im RAM-Modus binden die Farben sie an ihre Kurve.
                switch model.metric {
                case .ram:
                    value("\(Int(shown.pressurePercent.rounded()))", "%", "PRESSURE", shownAccent)
                    value("\(Int(shown.usedPercent.rounded()))", "%", "USED", usedTone)
                case .cpu:
                    // Die zweite Zahl beantwortet die Frage, die nach der ersten
                    // sofort kommt: *wer* ist es gerade? Die Lastwarteschlange stand
                    // hier zuerst — eine Zahl ohne Bezugsgröße erklärt niemandem
                    // etwas.
                    value(liveCPU.map(Share.figure) ?? "—", liveCPU == nil ? "" : "%", "CPU", accent)
                    // Wer damals vorn lag, ist nicht aufgezeichnet — im Rückblick ein
                    // Strich statt des heutigen Spitzenreiters neben einer alten Zahl.
                    if index == nil, let top = model.visibleGroups.first {
                        value(Share.figure(Share.percent(cpuPercent: top.cpu, cores: model.cpu.coreCount)), "%",
                              String(top.name.prefix(12)).uppercased(), usedTone)
                    } else {
                        value("—", "", "TOP", usedTone)
                    }
                case .gpu, .agents:
                    // Beide Zahlen im selben Format; die absoluten Größen stehen
                    // rechts als Bildunterschrift statt als 36-Punkt-Bytezahl.
                    value(liveGPU.map(Share.figure) ?? "—", liveGPU == nil ? "" : "%", "GPU", accent)
                    value(memoryShare.map(Share.figure) ?? "—", memoryShare == nil ? "" : "%", "MEMORY", usedTone)
                case .energy:
                    // Was hereinkommt und was hinausgeht — die beiden Zahlen, wegen
                    // derer man diese Ansicht aufmacht.
                    value(watts(liveWatts), "W", "SYSTEM", accent)
                    if let dcIn = index == nil ? model.power.dcIn : shown.dcInWatts {
                        value(watts(dcIn), "W", "DC IN", usedTone)
                    }
                case .thermal:
                    // Beide Male das Maximum — der heißeste Kern ist der, der drosselt.
                    value(degrees(liveCPUTemperature), "°", "CPU", accent)
                    value(degrees(liveGPUTemperature), "°", "GPU", usedTone)
                case .battery:
                    let charge = index == nil ? model.battery.charge : shown.batteryPercent
                    value(
                        charge.map { "\(Int($0.rounded()))" } ?? "—",
                        charge == nil ? "" : "%",
                        "CHARGE",
                        accent
                    )
                    if let health = model.battery.health {
                        value("\(Int(health.rounded()))", "%", "HEALTH", usedTone)
                    }
                }

                Spacer(minLength: 12)

                VStack(alignment: .trailing, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(accent).frame(width: 6, height: 6)
                        Text(model.stateLevel.label)
                            .font(.system(size: 13))
                            .foregroundStyle(Nebula.ink)
                    }
                    Text(caption)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Nebula.mute)
                    if model.metric == .ram, model.sample.swapRate > 1_048_576 {
                        Text("swapping \(ByteFormat.rate(model.sample.swapRate))")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(Nebula.alert)
                    }
                }
            }

            // Die Temperatur hat ein eigenes Diagramm: eigene Aufzeichnung, eigener
            // Takt, eigene Skala. In den gemeinsamen `Trace` gefaltet, hätte jede
            // Zeile dort eine Ausnahme für sie tragen müssen.
            Group {
                if !Lightweight.showsHistoryChart(metric: model.metric, lightweight: model.lightweightMode) {
                    ChartPlaceholder(text: model.metric == .gpu ? Lightweight.gpuHistoryOff : Lightweight.powerHistoryOff)
                } else if model.metric == .thermal {
                    ThermalTrace(model: model, hoverIndex: $hoverIndex)
                } else {
                    Trace(model: model, hoverIndex: $hoverIndex, marker: index)
                }
            }
            .frame(height: 116)
            // Ein Wechsel der Ansicht nimmt den alten Zeiger mit. Sonst stand in der
            // neuen Ansicht ein Wert von vor Minuten als Kopfzahl, und in TEMP tauchte
            // eine Markierung auf, sobald die Aufzeichnung den alten Index erreichte.
            .onChange(of: model.metric) { _, _ in hoverIndex = nil }
            // Nur bei Leistung und Temperatur: 0 bis 100 versteht sich von selbst,
            // 0 bis 20 Watt nicht. Die Zahl steht in der oberen Ecke der Fläche, klein
            // genug, um die Kurve nicht zu stören.
            .overlay(alignment: .topLeading) {
                if model.metric == .thermal {
                    scaleLabel(String(Int(model.traceTop)) + "°")
                } else if model.metric == .energy, !model.lightweightMode {
                    scaleLabel(String(Int(model.chartTop)) + " W")
                }
            }
        }
        .onChange(of: model.lightweightMode) { _, _ in hoverIndex = nil }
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
                        .foregroundStyle(color.opacity(0.55))
                }
            }
            Text(label)
                .font(.system(size: 8, weight: .semibold))
                .tracking(1.5)
                .foregroundStyle(Nebula.mute)
        }
    }

    private var shown: MemorySample {
        guard let index, model.history.indices.contains(index) else { return model.sample }
        return model.history[index]
    }

    // Die Detailzahl verwendet dieselbe Stichprobe wie die Lastübersicht
    // beziehungsweise beim Zurückblättern die ausgewählte historische Stichprobe.
    private var liveCPU: Double? { shown.measuredCPUPercent }
    private var liveGPU: Double? { shown.gpuPercent }

    /// Der überfahrene Punkt der feinen Aufzeichnung. Nur die Temperatur-Ansicht hat
    /// sie — dort zählt der Zeiger in ihr und nicht im Sekundenverlauf.
    private var shownPoint: ThermalPoint? {
        guard let hoverIndex, model.thermalTrace.indices.contains(hoverIndex) else { return nil }
        return model.thermalTrace[hoverIndex]
    }

    /// Temperatur: live der Messwert, beim Zurückblättern der aufgezeichnete.
    private var liveCPUTemperature: Double? {
        hoverIndex == nil ? model.thermalReading.cpuMax : shownPoint?.cpu
    }

    private var liveGPUTemperature: Double? {
        hoverIndex == nil ? model.thermalReading.gpuMax : shownPoint?.gpu
    }

    private func degrees(_ value: Double?) -> String {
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

    /// Anteil des vom Grafiktreiber belegten Speichers an seiner Zuteilung.
    private var memoryShare: Double? {
        guard index == nil, model.gpu.memoryAllocated > 0 else { return nil }
        return Double(model.gpu.memoryUsed) / Double(model.gpu.memoryAllocated) * 100
    }

    /// Doubles as the time readout — no extra row appears and nothing shifts when the
    /// pointer moves across the chart.
    private var caption: String {
        // Der Zeitstempel kommt aus der Aufzeichnung, die auch gezeichnet wird — in
        // der Temperatur-Ansicht ist das die feine, sonst der Sekundenverlauf.
        let hoveredTime: Date? = {
            guard let index else { return nil }
            if model.metric == .thermal {
                return model.thermalTrace.indices.contains(index)
                    ? model.thermalTrace[index].time : nil
            }
            return model.history.indices.contains(index) ? model.history[index].time : nil
        }()
        if let hoveredTime {
            let seconds = Int(Date().timeIntervalSince(hoveredTime).rounded())
            let stamp: String
            if seconds < 5 { stamp = "now" }
            else if seconds < 60 { stamp = "\(seconds) s ago" }
            else { stamp = "\(seconds / 60):\(String(format: "%02d", seconds % 60)) min ago" }
            return stamp
        }
        switch model.metric {
        case .ram:
            return "\(ByteFormat.string(model.sample.used)) of \(ByteFormat.string(model.sample.total))"
        case .energy:
            // Ohne Akku gibt es kein „on battery“ — ein Mac mini läuft immer am Netz.
            guard model.battery.available else { return "mains power" }
            guard model.battery.onAC else { return "on battery" }
            guard let adapter = model.battery.adapterMaxWatts else { return "on adapter" }
            return "\(Int(adapter.rounded())) W adapter"
        case .thermal:
            // Der Zustand steht schon darüber; hier der Takt, der zur Wärme gehört.
            if let p = model.frequency.pCluster, let e = model.frequency.eCluster {
                return String(format: "P %.2f · E %.2f GHz", p, e)
            }
            return "chip temperature"
        case .battery:
            guard model.battery.charge != nil else { return "battery level unavailable" }
            // Beim Zuschießen am Netzteil hat die Restzeit von macOS keine Bedeutung.
            guard let minutes = model.battery.minutesRemaining,
                  model.battery.state != "Battery assisting" else { return model.battery.state }
            return "\(model.battery.state) · \(minutes / 60):\(String(format: "%02d", minutes % 60)) h"
        case .cpu:
            // Kerne und Last in einer Zeile — die Last gehört hierher, klein und
            // mit Zusammenhang, nicht als große Zahl ohne Bezugsgröße.
            let cores = model.cpu.efficiencyCores > 0
                ? "\(model.cpu.performanceCores)P + \(model.cpu.efficiencyCores)E"
                : "\(model.cpu.coreCount) cores"
            return String(format: "load avg %.1f · %@", model.cpu.load, cores)
        case .gpu, .agents:
            guard model.gpu.available else { return "no GPU statistics" }
            return "\(ByteFormat.string(model.gpu.memoryUsed)) of \(ByteFormat.string(model.gpu.memoryAllocated))"
        }
    }
}

/// Der Verlauf der gewählten Ansicht über das eingestellte Zeitfenster. Alle drei
/// Kurven leben in denselben Messpunkten, deshalb wechselt die Ansicht ohne Bruch:
/// gleiche Zeitachse, gleiche Bedienung. Die gestrichelte Zweitkurve gibt es nur im
/// RAM-Modus — Druck und Belegung sind zwei Größen, CPU und GPU je eine.
private struct Trace: View {
    @ObservedObject var model: MonitorModel
    @Binding var hoverIndex: Int?
    /// Wo die Markierung steht — der festgehaltene Moment oder der Zeiger.
    let marker: Int?

    var body: some View {
        GeometryReader { geometry in
            let history = model.history
            // While the buffer is still filling, the points are spread across the full
            // width instead of huddling at the right edge. Once full, this is the same
            // spacing as before.
            let step = geometry.size.width / CGFloat(max(min(history.count, MonitorModel.historyLength) - 1, 1))
            let accent = Nebula.accent(model.stateLevel)
            let metric = model.metric
            // Drei Ansichten messen in Prozent und haben damit eine natürliche Decke.
            // Watt haben keine — die Skala wächst mit dem Fenstermaximum, aufgerundet
            // auf fünf, damit sie nicht bei jedem Ausschlag springt.
            let top = model.chartTop
            let span = max(top, 1)

            Canvas(opaque: false) { context, size in
                for fraction in [0.0, 0.5, 1.0] {
                    var grid = Path()
                    let y = size.height * fraction
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(grid, with: .color(.white.opacity(fraction == 1 ? 0.10 : 0.05)), lineWidth: 0.5)
                }
                guard history.count >= 2 else { return }

                func x(_ index: Int) -> CGFloat {
                    size.width - CGFloat(history.count - 1 - index) * step
                }
                /// Ein `nil` **unterbricht** die Kurve, statt sie auf null zu ziehen.
                /// Punkte aus der Zeit vor der Leistungsmessung tragen keinen Wert; eine
                /// Nulllinie dort behauptete, der Rechner hätte nichts verbraucht.
                func line(_ value: (MemorySample) -> Double?) -> Path {
                    var path = Path()
                    var pendingMove = true
                    for (index, sample) in history.enumerated() {
                        guard let raw = value(sample) else { pendingMove = true; continue }
                        let point = CGPoint(x: x(index), y: size.height * (1 - CGFloat(raw) / span))
                        if pendingMove { path.move(to: point); pendingMove = false }
                        else { path.addLine(to: point) }
                    }
                    return path
                }

                if metric == .ram {
                    context.stroke(
                        line { $0.usedPercent },
                        with: .color(.white.opacity(0.30)),
                        style: StrokeStyle(lineWidth: 1, dash: [2, 3])
                    )
                }

                let mainValue: (MemorySample) -> Double?
                let levelOf: (MemorySample) -> PressureLevel
                switch metric {
                case .ram:
                    mainValue = { $0.pressurePercent }
                    levelOf = { $0.level }
                case .cpu:
                    mainValue = { $0.measuredCPUPercent }
                    levelOf = { $0.thermal }
                case .gpu, .agents:
                    mainValue = { $0.gpuPercent }
                    levelOf = { $0.thermal }
                case .energy:
                    mainValue = { $0.watts }
                    levelOf = { $0.thermal }
                case .battery:
                    mainValue = { $0.batteryPercent }
                    levelOf = { $0.thermal }
                case .thermal:
                    // Zeichnet `ThermalTrace`; diese Ansicht kommt hier nie an.
                    mainValue = { _ in nil }
                    levelOf = { $0.thermal }
                }

                let pressure = line(mainValue)

                /// Die Füllfläche wird **eigenständig** gebaut, nicht aus dem
                /// Kurvenpfad abgeleitet. Der ist bei fehlenden Werten unterbrochen,
                /// und eine Fläche daraus schloss quer über die Lücke — sichtbar als
                /// graues Rechteck im leeren Teil der Temperatur- und Energie-Kurve.
                /// Jeder zusammenhängende Lauf bekommt seine eigene, geschlossene
                /// Fläche.
                var area = Path()
                var run: [CGPoint] = []
                func closeRun() {
                    guard run.count >= 2 else { run.removeAll(); return }
                    area.move(to: CGPoint(x: run[0].x, y: size.height))
                    for point in run { area.addLine(to: point) }
                    area.addLine(to: CGPoint(x: run[run.count - 1].x, y: size.height))
                    area.closeSubpath()
                    run.removeAll()
                }
                for (index, sample) in history.enumerated() {
                    guard let raw = mainValue(sample) else { closeRun(); continue }
                    run.append(CGPoint(x: x(index), y: size.height * (1 - CGFloat(raw) / span)))
                }
                closeRun()

                if metric == .ram {
                    // Beim Speicher sind Kurvenhöhe und Zustand dieselbe Dimension —
                    // der Druck. Hier darf die Linie selbst den Zustand ihres
                    // Zeitpunkts tragen: Läufe gleichen Zustands, der Übergangspunkt
                    // gehört beiden.
                    context.fill(area, with: .linearGradient(
                        Gradient(colors: [accent.opacity(0.20), accent.opacity(0.01)]),
                        startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
                    ))
                    var runStart = 0
                    while runStart < history.count - 1 {
                        let level = levelOf(history[runStart])
                        var segment = Path()
                        segment.move(to: CGPoint(
                            x: x(runStart),
                            y: size.height * (1 - CGFloat(mainValue(history[runStart]) ?? 0) / span)
                        ))
                        var runEnd = runStart + 1
                        while runEnd < history.count {
                            segment.addLine(to: CGPoint(
                                x: x(runEnd),
                                y: size.height * (1 - CGFloat(mainValue(history[runEnd]) ?? 0) / span)
                            ))
                            if levelOf(history[runEnd]) != level { break }
                            runEnd += 1
                        }
                        context.stroke(segment, with: .color(Nebula.accent(level)), lineWidth: 1.4)
                        runStart = runEnd
                    }
                } else {
                    // Bei CPU und GPU ist die Höhe eine Menge, der Zustand aber die
                    // Wärme — zwei Dimensionen. Die erste Fassung färbte die Linie
                    // nach der Wärme, und prompt standen hohe Spitzen grün neben
                    // einem gelben Ausläufer: für das Auge Unsinn. Deshalb gilt hier
                    // die Farbregel des Programms wörtlich — Menge ist weiß, Zustand
                    // ist Fläche: die Kurve bleibt neutral, und wo der Mac warm war
                    // oder drosselte, liegt eine zarte Ampelfläche hinter ihr.
                    var bandStart = 0
                    while bandStart < history.count {
                        let level = levelOf(history[bandStart])
                        var bandEnd = bandStart + 1
                        while bandEnd < history.count, levelOf(history[bandEnd]) == level {
                            bandEnd += 1
                        }
                        if level != .normal {
                            let from = x(bandStart)
                            let to = x(min(bandEnd, history.count - 1))
                            context.fill(
                                Path(CGRect(x: from, y: 0, width: max(to - from, 2), height: size.height)),
                                with: .color(Nebula.accent(level).opacity(0.10))
                            )
                        }
                        bandStart = bandEnd
                    }

                    context.fill(area, with: .linearGradient(
                        Gradient(colors: [Color.white.opacity(0.13), Color.white.opacity(0.01)]),
                        startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
                    ))
                    context.stroke(pressure, with: .color(.white.opacity(0.85)), lineWidth: 1.4)
                }

                if let marker, history.indices.contains(marker) {
                    var guideline = Path()
                    guideline.move(to: CGPoint(x: x(marker), y: 0))
                    guideline.addLine(to: CGPoint(x: x(marker), y: size.height))
                    context.stroke(
                        guideline,
                        with: .color(.white.opacity(0.40)),
                        lineWidth: 0.7
                    )
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    let fromRight = (geometry.size.width - location.x) / step
                    let index = model.history.count - 1 - Int(fromRight.rounded())
                    hoverIndex = model.history.indices.contains(index) ? index : nil
                case .ended:
                    hoverIndex = nil
                }
            }
        }
    }
}

private struct ChartPlaceholder: View {
    let text: String

    var body: some View {
        ZStack {
            Canvas(opaque: false) { context, size in
                for fraction in [0.0, 0.5, 1.0] {
                    var grid = Path()
                    let y = size.height * fraction
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(grid, with: .color(.white.opacity(fraction == 1 ? 0.10 : 0.05)), lineWidth: 0.5)
                }
            }
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Nebula.mute)
        }
    }
}

enum ThermalTraceLayout {
    // Solange sich die Spur füllt, reicht sie über die ganze Breite.
    // Sobald nur noch ein Messintervall fehlt, bleibt der Maßstab fest.
    private static func shownDuration(first: Date, last: Date, window: TimeInterval,
                                      interval: TimeInterval) -> TimeInterval {
        let elapsed = last.timeIntervalSince(first)
        return elapsed >= window - interval ? window : elapsed
    }

    static func x(time: Date, first: Date, last: Date, width: CGFloat, window: TimeInterval,
                  interval: TimeInterval = Tuning.thermalTraceInterval) -> CGFloat {
        let shown = shownDuration(first: first, last: last, window: window, interval: interval)
        guard shown > 0 else { return width }
        return width - CGFloat(last.timeIntervalSince(time)) / CGFloat(shown) * width
    }

    static func nearestIndex(times: [Date], locationX: CGFloat, width: CGFloat, window: TimeInterval,
                             interval: TimeInterval = Tuning.thermalTraceInterval) -> Int? {
        guard let first = times.first, let last = times.last else { return nil }
        let shown = shownDuration(first: first, last: last, window: window, interval: interval)
        let target = shown > 0 && width > 0
            ? last.addingTimeInterval(-Double((width - locationX) / width) * shown)
            : last
        // Rückwärts sucht bei gleichem Abstand zuerst nach dem größeren Index.
        let visibleStart = last.addingTimeInterval(-window)
        return times.indices.reversed().lazy.filter { times[$0] >= visibleStart }.min {
            abs(times[$0].timeIntervalSince(target)) < abs(times[$1].timeIntervalSince(target))
        }
    }
}

/// Das Diagramm der Temperatur-Ansicht.
///
/// ## Warum es ein eigenes ist
///
/// Es zeichnet eine **andere Aufzeichnung**: `model.thermalTrace` läuft im halben
/// Sekundentakt, beginnt bei jedem Öffnen von vorn und endet mit dem Fenster. Dazu
/// kommen eine Skala, die nicht bei null anfängt, und zwei Kurven, die es sonst
/// nirgends gibt. In den gemeinsamen `Trace` gefaltet, trug dort am Ende jede zweite
/// Zeile eine Ausnahme für diese eine Ansicht — mitsamt einer Verschiebung zwischen
/// zwei Zählweisen, an der der Balken beim Überfahren unsichtbar wurde.
///
/// ## Warum die Takte an ihrem eigenen Anschlag hängen
///
/// Gigahertz und Grad auf **eine** Achse zu legen wäre eine Behauptung. „Wie nah am
/// Anschlag" ist dagegen eine Größe, die sich neben einer Temperatur ehrlich ansehen
/// lässt — jeder Cluster gegen sein eigenes Maximum.
private struct ThermalTrace: View {
    @ObservedObject var model: MonitorModel
    @Binding var hoverIndex: Int?

    var body: some View {
        GeometryReader { geometry in
            let points = model.thermalTrace
            let floor = model.traceFloor
            let span = max(model.traceTop - floor, 1)
            let ceilings = model.clusterCeilings
            let interval = Lightweight.thermalTraceInterval(lightweight: model.lightweightMode)

            Canvas(opaque: false) { context, size in
                for fraction in [0.0, 0.5, 1.0] {
                    var grid = Path()
                    let y = size.height * fraction
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(grid, with: .color(.white.opacity(fraction == 1 ? 0.10 : 0.05)), lineWidth: 0.5)
                }
                guard points.count >= 2 else { return }
                context.clip(to: Path(CGRect(origin: .zero, size: size)))

                func x(_ index: Int) -> CGFloat {
                    ThermalTraceLayout.x(time: points[index].time, first: points.first!.time,
                                         last: points.last!.time, width: size.width,
                                         window: Tuning.thermalTraceWindow, interval: interval)
                }
                func degreeY(_ value: Double) -> CGFloat {
                    size.height * (1 - (CGFloat(value) - floor) / span)
                }
                func clockY(_ value: Double, _ ceiling: Double) -> CGFloat {
                    size.height * (1 - CGFloat(min(value / ceiling, 1)))
                }

                // Wo der Mac warm war oder drosselte, liegt eine zarte Ampelfläche
                // hinter den Kurven — Menge ist weiß, Zustand ist Fläche.
                var bandStart = 0
                while bandStart < points.count {
                    let level = points[bandStart].thermal
                    var bandEnd = bandStart + 1
                    while bandEnd < points.count, points[bandEnd].thermal == level { bandEnd += 1 }
                    if level != .normal {
                        let from = x(bandStart)
                        let to = x(min(bandEnd, points.count - 1))
                        context.fill(
                            Path(CGRect(x: from, y: 0, width: max(to - from, 2), height: size.height)),
                            with: .color(Nebula.accent(level).opacity(0.10))
                        )
                    }
                    bandStart = bandEnd
                }

                /// Ein `nil` **unterbricht** die Kurve, statt sie auf den Boden zu
                /// ziehen: der erste Takt einer Sitzung fehlt, weil er aus einer
                /// Differenz entsteht, und eine Linie dorthin behauptete Stillstand.
                func line(_ pick: (ThermalPoint) -> Double?, _ y: (Double) -> CGFloat) -> Path {
                    var path = Path()
                    var pending = true
                    for (index, point) in points.enumerated() {
                        guard let value = pick(point) else { pending = true; continue }
                        let spot = CGPoint(x: x(index), y: y(value))
                        if pending { path.move(to: spot); pending = false } else { path.addLine(to: spot) }
                    }
                    return path
                }

                // Die Fläche je zusammenhängendem Lauf, nicht aus dem Kurvenpfad
                // abgeleitet — der ist bei Lücken unterbrochen, und eine Fläche daraus
                // schlösse quer darüber hinweg.
                var area = Path()
                var run: [CGPoint] = []
                func closeRun() {
                    guard run.count >= 2 else { run.removeAll(); return }
                    area.move(to: CGPoint(x: run[0].x, y: size.height))
                    for spot in run { area.addLine(to: spot) }
                    area.addLine(to: CGPoint(x: run[run.count - 1].x, y: size.height))
                    area.closeSubpath()
                    run.removeAll()
                }
                for (index, point) in points.enumerated() {
                    guard let value = point.cpu else { closeRun(); continue }
                    run.append(CGPoint(x: x(index), y: degreeY(value)))
                }
                closeRun()
                context.fill(area, with: .linearGradient(
                    Gradient(colors: [Color.white.opacity(0.13), Color.white.opacity(0.01)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
                ))

                if ceilings.e > 0 {
                    context.stroke(
                        line({ $0.eGHz }, { clockY($0, ceilings.e) }),
                        with: .color(Nebula.eClusterCurve.opacity(0.85)), lineWidth: 1
                    )
                }
                if ceilings.p > 0 {
                    context.stroke(
                        line({ $0.pGHz }, { clockY($0, ceilings.p) }),
                        with: .color(Nebula.pClusterCurve.opacity(0.85)), lineWidth: 1
                    )
                }
                context.stroke(line({ $0.cpu }, degreeY), with: .color(.white.opacity(0.85)), lineWidth: 1.4)

                guard let hoverIndex, points.indices.contains(hoverIndex) else { return }
                let hx = x(hoverIndex)
                guard hx >= 0 else { return }
                var guideline = Path()
                guideline.move(to: CGPoint(x: hx, y: 0))
                guideline.addLine(to: CGPoint(x: hx, y: size.height))
                context.stroke(guideline, with: .color(.white.opacity(0.40)), lineWidth: 0.7)

                // Drei Kurven übereinander: ein Balken allein sagt nicht, welcher Wert
                // wo lag, und der Kopf hat nur für zwei Zahlen Platz. Also an jedem
                // Schnittpunkt ein Punkt und die Zahl daneben, in der Farbe ihrer Kurve.
                let point = points[hoverIndex]
                var marks: [(text: String, color: Color, y: CGFloat, label: CGFloat)] = []
                if let value = point.cpu {
                    marks.append((String(format: "%.0f°", value), .white, degreeY(value), degreeY(value)))
                }
                if ceilings.e > 0, let value = point.eGHz {
                    let y = clockY(value, ceilings.e)
                    marks.append((String(format: "%.2f GHz", value), Nebula.eClusterCurve, y, y))
                }
                if ceilings.p > 0, let value = point.pGHz {
                    let y = clockY(value, ceilings.p)
                    marks.append((String(format: "%.2f GHz", value), Nebula.pClusterCurve, y, y))
                }

                // Kreuzen sich zwei Kurven, lägen ihre Zahlen aufeinander. Deshalb von
                // oben durchgeschoben und vom unteren Rand wieder zurück: die Punkte
                // bleiben, wo sie hingehören, nur die Beschriftung weicht aus.
                let lineHeight: CGFloat = 13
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
                // Am rechten Rand steht „jetzt" — dort würde die Zahl abgeschnitten,
                // also klappt sie auf die andere Seite. Die Seite gilt für **alle**
                // Zahlen zugleich: nach Breite einzeln entschieden, stand die kurze
                // rechts und die lange links vom selben Balken, und das las sich wie
                // zwei Zeitpunkte.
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
                        // Ohne Unterlage verschwimmt eine Zahl über der eigenen Kurve.
                        with: .color(Nebula.void.opacity(0.82))
                    )
                    context.draw(resolved[index], at: CGPoint(x: left, y: mark.label), anchor: .leading)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    hoverIndex = ThermalTraceLayout.nearestIndex(times: points.map(\.time), locationX: location.x,
                                                                 width: geometry.size.width,
                                                                 window: Tuning.thermalTraceWindow, interval: interval)
                case .ended:
                    hoverIndex = nil
                }
            }
        }
    }
}

// MARK: - Sections

private struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil
    @Binding var expanded: Bool

    var body: some View {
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
        // Bewusst **ohne** `withAnimation`: Das Fenster bemisst sich selbst
        // (`sizingOptions = [.preferredContentSize]`). Eine animierte Höhenänderung
        // lässt SwiftUI die Fenstergröße pro Bild nachziehen — aus dem Layout heraus,
        // was dasselbe Layout erneut auslöst. Das endet im Stack Overflow, sobald der
        // Inhalt in einem eigenen Fenster statt im Popover steckt. Siehe die Regel in
        // docs/ARCHITECTURE.md.
        .onTapGesture { expanded.toggle() }
    }
}

private struct Metrics: View {
    let sample: MemorySample
    let cpu: CPUSampler.Reading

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

    /// Nur auf Rechnern mit zwei Clustern. Intel hat einen — dort fehlt die Zeile
    /// ganz, statt zwei gleiche Zahlen nebeneinanderzustellen.
    private var showsClusters: Bool { cpu.efficiencyCores > 0 && cpu.performanceCores > 0 }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, pair in
                if index > 0 { Rectangle().fill(Nebula.hair).frame(height: 1) }
                HStack(spacing: 0) {
                    ForEach(Array(pair.enumerated()), id: \.offset) { _, item in
                        cell(item.0, item.1, item.2)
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

// MARK: - List

private struct ProgramList: View {
    @ObservedObject var model: MonitorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Die Zeile bricht um, statt zu kürzen. Alle bisherigen Hinweise passten
            // in eine Zeile; die Temperaturlegende nicht — und sie endete mit
            // „cyan t…", also genau dort, wo sie die Farbe erklären sollte.
            Text(hint)
                .font(.system(size: 10))
                .foregroundStyle(Nebula.mute)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(1)

            ScrollView {
                // Die GPU-Tafel ist Inhalt der Liste, nicht ihr Ersatz. Als eigener
                // Zweig ohne Hinweiszeile war die Region rund zwanzig Punkte kürzer —
                // exakt der Sprung, der beim Wechsel zu GPU sichtbar blieb, während
                // RAM und CPU längst denselben Aufbau teilten.
                if model.metric == .gpu {
                    GPUPanel(model: model)
                } else if model.metric == .thermal {
                    ThermalPanel(model: model)
                } else if model.metric == .energy || model.metric == .battery {
                    EnergyPanel(model: model)
                } else {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(orderedGroups) { group in
                            ProgramRow(model: model, group: group, largest: largest)
                            // Speicherverläufe gehören in die RAM-Ansicht. In der CPU-Liste
                            // standen sie unter einer Zeile, die sich dort nicht zuklappen
                            // lässt.
                            if model.metric == .ram, model.expanded.contains(group.id) {
                                Detail(model: model, group: group)
                            }
                        }
                    }
                }
            }
            // **Keine Rollbalken.** Sie sagen nichts, was der Inhalt nicht schon zeigt,
            // und auf einem System, das sie dauerhaft einblendet, standen sie als graue
            // Leiste neben jeder Ansicht. `.never` statt `.hidden`, weil `.hidden` die
            // Systemeinstellung „Rollbalken: Immer" nicht überstimmt.
            .scrollIndicators(.never)
            .frame(height: model.effectiveListHeight)
            // **Solange der Zeiger in der Liste ist, steht die Reihenfolge.** Sie wurde
            // alle drei Sekunden neu sortiert — und nach jedem Beenden gleich zweimal.
            // Der zweite Klick, gedacht als Nachdruck, traf dann das Programm, das
            // inzwischen an dieselbe Stelle gerutscht war. Werte laufen weiter, nur die
            // Plätze bleiben; Neues kommt ans Ende.
            .onHover { inside in frozenOrder = inside ? model.visibleGroups.map(\.id) : nil }
            .onChange(of: model.metric) { _, _ in frozenOrder = nil }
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

    private var hint: String {
        switch model.metric {
        case .cpu: return "Sorted by current CPU. Here 100% uses all cores. In Activity Monitor, 100% uses one core."
        case .gpu, .agents: return "As reported by the graphics driver"
        case .ram: return "Trend: last \(model.sparklineSpanMinutes) min"
        case .energy: return "As reported by the system management controller"
        case .battery: return "As reported by the battery itself"
        // **Eine Zeile wie alle anderen.** Die Legende brach hier auf drei Zeilen um,
        // und das Fenster sprang bei jedem Wechsel nach TEMP um 28 Punkte. Sie steht
        // jetzt in der Tafel darunter, im festen Rahmen der Liste.
        case .thermal: return Lightweight.thermalCaption(lightweight: model.lightweightMode)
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
struct ShareBar: View {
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

    /// Feste Zeilenhöhe: der Balken bleibt bei jedem Listenwechsel exakt gleich hoch.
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
            ? Share.label(Share.percent(cpuPercent: group.cpu, cores: model.cpu.coreCount))
            : ByteFormat.string(group.total)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            ShareBar(share: share, tone: tone, flagged: flagged, highlighted: hovering)

            HStack(spacing: 9) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(model.metric == .ram ? Nebula.mute : .clear)
                    .rotationEffect(.degrees(model.expanded.contains(group.id) ? 0 : -90))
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

                TerminateButton(
                    visible: hovering,
                    enabled: model.canTerminate(group),
                    locked: !group.killable,
                    forceArmed: model.isForceArmed(group),
                    rootParts: group.rootProcessCount
                ) { forced in
                    model.terminate(group, forced: forced)
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.toggleExpansion(group) }
        .contextMenu {
            if group.killable {
                Button("Quit") { model.terminate(group, forced: false) }
                    .disabled(!model.canTerminate(group))
                Button("Force Quit") { model.terminate(group, forced: true) }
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

private struct Detail: View {
    @ObservedObject var model: MonitorModel
    let group: AppGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DetailChart(
                points: model.detailSeries[group.id] ?? [],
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
                        model.terminate(entry, in: group, forced: forced)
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

private struct GPUPanel: View {
    @ObservedObject var model: MonitorModel
    @State private var activity = GPUProcessActivity.warmingUp

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.gpu.available {
                row("Device", model.gpu.utilizationMeasured ? percent(model.gpu.utilization) : "—", first: true)
                if model.gpu.rendererUtilization > 0 || model.gpu.tilerUtilization > 0 {
                    row("Renderer", percent(model.gpu.rendererUtilization))
                    row("Tiler", percent(model.gpu.tilerUtilization))
                }
                row("Memory in use", ByteFormat.string(model.gpu.memoryUsed))
                row("Memory allocated", ByteFormat.string(model.gpu.memoryAllocated))
            } else {
                Text("This Mac's graphics driver does not publish statistics.")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.mute)
            }

            VStack(alignment: .leading, spacing: 0) {
                Text("GPU time by process")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Nebula.body)
                    .padding(.bottom, 4)

                switch activity {
                case .warmingUp:
                    note("Waiting for two comparable samples…")
                case .unavailable:
                    note("This Mac’s driver did not provide readable per-process GPU counters.")
                case .idle:
                    note("No GPU activity in the measured processes.")
                case .ranked(let processes):
                    ForEach(processes) { process in
                        HStack(spacing: 5) {
                            Text(process.name)
                                .foregroundStyle(Nebula.body)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Text("PID \(process.id)")
                                .foregroundStyle(Nebula.mute)
                                .fixedSize()
                            Spacer()
                            Text(Share.label(process.percent))
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                                .foregroundStyle(Nebula.ink)
                                .fixedSize()
                        }
                        .font(.system(size: 11))
                        .padding(.vertical, 5)
                        .accessibilityElement(children: .combine)
                    }
                    note("Rates use each PID’s GPU time over the sample interval. Overlapping work can put their sum above Device %.")
                }
            }
            .padding(.top, 12)
        }
        .task(priority: .utility) {
            activity = .warmingUp
            let sampler = GPUProcessSampler()
            while !Task.isCancelled {
                let next = await sampler.sample()
                guard !Task.isCancelled else { return }
                if next != activity { activity = next }
                do {
                    try await Task.sleep(for: .seconds(3))
                } catch {
                    return
                }
            }
        }
    }

    private func note(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 10))
            .foregroundStyle(Nebula.mute)
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(1)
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
            if model.confirmingQuitAll { everythingConfirmation }

            HStack(spacing: 14) {
                icon("gearshape", tint: Nebula.body) { model.page = .settings }
                icon("questionmark.circle", tint: Nebula.body, action: explain)
                icon(
                    floatingWindow.isOpen ? "pin.fill" : "pin",
                    tint: floatingWindow.isOpen ? Nebula.accent(model.sample.level) : Nebula.body
                ) {
                    FloatingWindow.shared.toggle(model: model)
                }

                Spacer()

                Button {
                    // „Quit all" heißt jetzt, was der Name sagt: **alles**. Vorher
                    // traf es nur die Programmliste und war dadurch in Ansichten ohne
                    // Liste — Grafik, Energie, Batterie, Temperatur — abgeschaltet und
                    // tot. Der Rundumschlag hing daneben an einem eigenen Symbol; zwei
                    // Griffe für eine Absicht, von denen einer meist nicht ging.
                    model.confirmingQuitAll = true   // ohne Animation: ändert die Fensterhöhe
                } label: {
                    Text("Quit all")
                        .font(.system(size: 11))
                        .foregroundStyle(Nebula.body)
                        // Die Schrift selbst ist die Klickfläche, mit etwas Luft
                        // darum — ein 11-Punkt-Wort ohne Rand trifft man nur mit Glück.
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                icon("power", tint: Nebula.mute) { model.quit() }
            }
        }
    }

    /// Der Rundumschlag, in eigenen Worten. Er sagt beides: was er schließt und was
    /// er kostet — Erzwingen heißt Datenverlust, und das steht hier, nicht im Kleingedruckten.
    private var everythingConfirmation: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Nebula.alert)

            VStack(alignment: .leading, spacing: 1) {
                Text("Close all \(CloseEverything.targetCount) programs?")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Nebula.ink)
                // Ohne dies bricht SwiftUI den Satz nach einer Zeile ab — und
                // abgeschnitten wurde ausgerechnet der Teil über den Datenverlust.
                // Eine Warnung, die man nicht zu Ende lesen kann, ist keine.
                Text("Apple's apps too; protected programs are kept. Anything still open after six seconds is forced, which loses unsaved work. \(reopenSentence)")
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
                model.confirmingQuitAll = false
                CloseEverything.run()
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
    private var reopenSentence: String {
        let names = CloseEverything.relaunchNames
        return names.count == 1
            ? "\(names[0]) reopens afterwards."
            : "\(names.dropLast().joined(separator: ", ")) and \(names.last!) reopen afterwards."
    }

    private func icon(_ name: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Energie

/// Leistung, Spannung, Strom, Akku und Netzteil.
///
/// Kein Programm steht hier: Leistung je Prozess gibt macOS nicht öffentlich preis —
/// dieselbe Lage wie bei der Grafiklast, und dieselbe Antwort darauf.
///
/// **Ein fehlender Wert bekommt keine Zeile.** Nicht Null, nicht Strich: was dieser Mac
/// nicht meldet, behauptet das Programm auch nicht. Auf einem Rechner ohne Akku
/// entfallen die letzten beiden Abschnitte vollständig.
private struct EnergyPanel: View {
    @ObservedObject var model: MonitorModel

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
        VStack(alignment: .leading, spacing: 0) {
            if showsPower, model.power.available {
                section("POWER", first: true) {
                    watts("Battery", model.power.battery)
                    watts("DC In", model.power.dcIn)
                    watts("System total", model.power.systemTotal)
                    if !model.lightweightMode {
                        watts("Average system total", averageWatts)
                    }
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
            } else if showsPower {
                Text("This Mac's management controller does not publish power readings.")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.mute)
            }

            if !showsPower {
                if model.battery.available {
                    batterySection
                    ChargeLimitSection(model: model)
                } else {
                    Text("This Mac has no battery.")
                        .font(.system(size: 11))
                        .foregroundStyle(Nebula.mute)
                }
            }

            if showsPower {
                Text("macOS does not expose power draw per process through public interfaces, so there is no program list here — a guessed one would be worse than none.")
                    .font(.system(size: 10))
                    .foregroundStyle(Nebula.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(1)
                    .padding(.top, 12)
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


// MARK: - Ladelimit

/// Der Installationsfluss des Ladelimits.
///
/// **Stand Schritt 1: nur der Weg zum Helfer, kein Regler.** Ein Schieberegler, der
/// nichts bewirkt, wäre genau die Sorte Behauptung, die dieses Programm meidet — er
/// kommt, wenn die SMC-Schicht dahinter steht.
private struct ChargeLimitSection: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject private var client = ChargeLimitClient.shared


    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("CHARGE LIMIT")
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.6)
                .foregroundStyle(Nebula.mute)
                .padding(.top, 14)

            VStack(spacing: 0) {
                switch client.installation {
                case .notInstalled:
                    action(
                        title: "Limit charging",
                        note: "Needs a small helper that runs with system rights — charging cannot be limited without one. macOS asks for your administrator password once.",
                        button: "Set up",
                        first: true
                    ) { client.install() }

                case .active:
                    // **Die Verwaltung des Helfers steht in den Einstellungen, nicht
                    // hier.** Diese Ansicht beantwortet eine einzige Frage — was gilt
                    // gerade fürs Laden. Eine Zeile „Helper … Remove" darüber beantwortet
                    // eine andere und stand trotzdem bei jedem Blick im Weg; sie war der
                    // Hauptgrund, warum hier vier Bedienzeilen übereinander lagen.

                    // **Kein Schalter ohne Antwort.** Solange der Helfer nicht spricht,
                    // zeigt die Ansicht seinen letzten bekannten Stand — und der kann
                    // beliebig alt sein. Genau so stand hier einmal ein grüner Schalter,
                    // der nichts anhielt und sich nicht umlegen ließ, weil in Wahrheit
                    // niemand mehr zuhörte. Lieber ehrlich stumm als falsch bunt.
                    if !client.connected {
                        action(
                            title: "Not responding",
                            note: "The helper is installed but not answering, so nothing here can be switched. Setting it up again reinstalls and restarts it.",
                            button: "Set up again",
                            first: true
                        ) { client.install() }
                    }

                    // Fehlt der Schlüssel in der Hardware, gibt es keinen Regler — und
                    // dann muss dastehen, warum. Ohne diese Zeile wäre der Abschnitt bei
                    // antwortendem Helfer schlicht leer, seit die Helfer-Zeile weg ist.
                    if client.connected, !client.state.supported, !client.needsUpdate {
                        note("This Mac's power controller has no charge gate, so charging cannot be limited here.")
                    }

                    // **Die Regel.** Ein Schalter, ein Regler, eine Zeile Vorhersage.
                    if client.connected, client.state.supported, !client.needsUpdate {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Stop charging at")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Nebula.mute)
                                Spacer()
                                Text("\(client.draggedLimit ?? client.state.limit) %")
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundStyle(client.state.enabled ? Nebula.ink : Nebula.mute)
                                Switch(
                                    isOn: Binding(
                                        get: { client.state.enabled },
                                        set: { client.setEnabled($0) }
                                    ),
                                    accent: Nebula.control
                                )
                            }
                            .padding(.top, 7)

                            LimitSlider(
                                value: client.draggedLimit ?? client.state.limit,
                                enabled: client.state.enabled,
                                onDrag: { client.draggedLimit = $0 },
                                onCommit: { client.setLimit($0) }
                            )
                            .padding(.vertical, 2)

                            Text(limitNote)
                                .font(.system(size: 10))
                                .foregroundStyle(Nebula.mute)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.bottom, 7)
                        }
                        // **Der Helfer meldet sich nicht von selbst.** Sein Zustand wurde
                        // nur beim Erscheinen gelesen; blieb das Fenster offen, mischte
                        // die Zeile den sekündlichen Akkustand mit einem alten „hält
                        // nicht“ — und sagte am Limit „the limit is not what is stopping
                        // it“, während genau das Limit es tat. Bei jedem Ereignis der
                        // Batterie einmal nachfragen, kein Takt. Nur hier, wo der Helfer
                        // antwortet: ohne Installation würde die Nachfrage einen Fehler
                        // erzeugen.
                        .onChange(of: batteryKey) { _, _ in client.refreshState() }

                        // Der Hinweis, den der Owner wollte: abgesteckt, bevor es voll
                        // war — beim nächsten Mal gilt wieder die Grenze. Nur, solange
                        // die Grenze auch gilt: neben „Off“ widersprach er der Zeile
                        // darüber.
                        if client.state.fullChargeInterrupted, client.state.enabled,
                           !client.state.fullChargeOverride {
                            Text("Unplugged before full — the next charge stops at "
                                + "\(client.state.limit) % again.")
                                .font(.system(size: 10))
                                .foregroundStyle(Nebula.alert)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 7)
                        }

                        // Die Ausnahme: einmal voll, danach wieder wie eingestellt.
                        if client.state.enabled {
                            action(
                                title: client.state.fullChargeOverride
                                    ? "Charging to full once" : "Charge to full once",
                                note: client.state.fullChargeOverride
                                    ? "The limit returns when the battery is full or you unplug."
                                    : "Ignores the limit for this one charge — it ends at 100 % or when you unplug.",
                                button: client.state.fullChargeOverride ? "Cancel" : "Charge full",
                                first: false
                            ) { client.setFullChargeOverride(!client.state.fullChargeOverride) }
                        }
                    }

                    if client.needsUpdate {
                        action(
                            title: "Helper is older than this app",
                            note: "It does not know the newer commands yet, so they stay hidden until it is replaced. The helper lives outside the app and can only be replaced with your password.",
                            button: "Update",
                            // Ohne die Helfer-Zeile darüber ist diese hier die erste —
                            // außer die stumme Verbindung hat schon eine gesetzt.
                            first: client.connected
                        ) { client.install() }
                    }

                case .failed(let message):
                    // **Ein Fehlerzustand ohne Ausweg ist eine Sackgasse.** Die erste
                    // Fassung zeigte hier nur die rote Zeile und den Text — kein Knopf,
                    // weder zum Entfernen noch zum Neuversuch. Wer hier landete, kam
                    // nicht mehr heraus; genau das ist dem Owner passiert. Der Weg
                    // zurück gehört zum Fehler dazu, und zwar in denselben Zustand,
                    // aus dem man ihn erreicht hat.
                    PanelRow(title: "Helper", value: "Error", first: true, tint: Nebula.alert)
                    if client.needsUpdate {
                        // Der wahrscheinlichste Grund zuerst, und der billigste: ein
                        // Passwort statt zweier.
                        action(
                            title: "Helper is older than this app",
                            note: message,
                            button: "Update",
                            first: true
                        ) { client.install() }
                    }
                    action(
                        title: client.isRegistered ? "Remove and start over" : "Set up again",
                        note: client.needsUpdate ? "If updating does not help." : message,
                        button: client.isRegistered ? "Remove" : "Set up",
                        first: !client.needsUpdate
                    ) {
                        if client.isRegistered { client.removeHelper() } else { client.install() }
                    }
                }
            }
        }
        .onAppear { client.refreshInstallation() }
    }

    /// Was unter dem Regler steht: **ein** Satz, der sagt, was die Regel gerade tut.
    ///
    /// Vorher standen hier drei Sätze auf einmal — die Regel, ihre Folge oberhalb des
    /// Limits und die Vorhersage —, und zwar in jedem Zustand dieselben. Wer nachsah,
    /// las jedes Mal alles und erfuhr nirgends, was gerade gilt. Jetzt trägt jede Lage
    /// ihren eigenen Satz; das Bleibende ist auf die Erklärseite gewandert, wo man es
    /// einmal liest statt bei jedem Blick.
    /// Was sich an der Batterie ändern muss, damit der Helfer neu gefragt wird.
    private var batteryKey: BatteryKey {
        BatteryKey(
            charge: model.battery.charge.map { Int($0.rounded()) },
            charging: model.battery.isCharging,
            onAC: model.battery.onAC
        )
    }

    private struct BatteryKey: Equatable {
        let charge: Int?
        let charging: Bool
        let onAC: Bool
    }

    private var limitNote: String {
        // **Solange die Hand am Regler ist, gilt der neue Wert noch nirgends.**
        // Die Zeile sagt sonst in der Gegenwart etwas, das der Helfer noch gar nicht
        // weiß: zieht man bei 75 % von 80 auf 60, stünde da „Above 60 % — the Mac does
        // not charge", während der Mac fröhlich weiterlädt. Beim Loslassen geht der Wert
        // hinaus und die Zeile spricht wieder vom Jetzt. Bis dahin im Futur — das gibt
        // dieselbe sofortige Rückmeldung, ohne etwas zu behaupten.
        if let dragged = client.draggedLimit {
            guard client.state.enabled else {
                return "Off — switch it on to stop charging at \(dragged) %."
            }
            return "Will stop charging at \(dragged) %."
        }
        if let error = client.commandError {
            return "The helper did not confirm the last change: \(error)"
        }
        let limit = client.state.limit
        guard client.state.enabled else {
            return "Off — the Mac charges to 100 % as usual."
        }
        if client.state.fullChargeOverride {
            return "Set aside for one full charge — then \(limit) % again."
        }
        // Ein misslungener Schreibvorgang: der Helfer hat den Werkszustand hergestellt.
        if client.state.faultCode == 1 {
            return "The charge gate could not be set — charging is back to normal."
        }
        // **Ab Fassung 7 hält der Helfer erst, wenn das Gatter am Ladestrom bewiesen
        // ist.** Bis dahin lädt der Mac wie gewohnt, und die Zeile darf nichts anderes
        // behaupten. Ältere Helfer halten auch ohne Beweis; für sie gilt das Folgende.
        if client.state.version >= 7, !client.state.proven {
            return client.state.faultCode == 2
                ? "Not limiting — when measured, the stop command did not stop charging."
                : "Not limiting yet — the helper first checks during a charge that charging really stops."
        }
        // Gerundet wie die Anzeige daneben: eine Zeile, die „above 80 %" sagt, während
        // groß 80 % dasteht, wäre ein Widerspruch aus reiner Nachkommastelle.
        guard let charge = model.battery.charge else {
            return "The battery level is temporarily unavailable."
        }
        if Int(charge.rounded()) > limit {
            return "Above \(limit) % — the Mac does not charge; the level falls only through use."
        }
        if client.state.paused {
            return "Holding at \(limit) %."
        }
        if model.battery.onAC, let amperage = model.battery.amperage, amperage < -50 {
            return "Plugged in, but the system draws more than the adapter supplies — the battery helps out."
        }
        if model.battery.reallyCharging {
            guard let minutes = model.minutesToLimit(limit), minutes > 0 else {
                return "Charging to \(limit) %."
            }
            return minutes < 60
                ? "Charging to \(limit) % — about \(minutes) min."
                : "Charging to \(limit) % — about \(minutes / 60):\(String(format: "%02d", minutes % 60)) h."
        }
        // **Am Kabel und trotzdem kein Strom ist nicht dasselbe wie Akkubetrieb.**
        // macOS hält das Laden auch von sich aus an — bei warmer Batterie etwa, oder
        // durch das eigene optimierte Laden. „On battery" wäre dann schlicht falsch.
        // Oberhalb steht schon fest, dass das Gatter offen ist: die Grenze ist es also
        // nicht, und genau das ist hier die Auskunft, die weiterhilft.
        guard model.battery.onAC else {
            return "On battery — charges to \(limit) % when plugged in."
        }
        return "Plugged in but not charging — the limit is not what is stopping it."
    }

    /// Eine Aussage ohne Bedienelement — für den Fall, dass es nichts zu bedienen gibt.
    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(Nebula.mute)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 7)
    }

    private func action(
        title: String, note: String, button: String, first: Bool, perform: @escaping () -> Void
    ) -> some View {
        // Während ein Passwortdialog offen ist, gibt es nichts weiter zu drücken.
        let disabled = client.busy
        return VStack(alignment: .leading, spacing: 4) {
            if !first { Rectangle().fill(Nebula.hair).frame(height: 1) }
            HStack {
                Text(title).font(.system(size: 11)).foregroundStyle(Nebula.mute)
                Spacer()
                Button(action: perform) {
                    Text(button)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Nebula.ink)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color.white.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .opacity(disabled ? 0.4 : 1)
            }
            .padding(.top, 7)
            Text(note)
                .font(.system(size: 10))
                .foregroundStyle(Nebula.mute)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 7)
        }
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
                Text("This Mac does not publish chip temperatures.")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.mute)
            }

            // Die Legende des Diagramms, hier statt in der Hinweiszeile — dort brach sie
            // um und ließ das Fenster springen.
            HStack(spacing: 12) {
                legend("Temperature", .white)
                legend("E-cluster clock", Nebula.eClusterCurve)
                legend("P-cluster clock", Nebula.pClusterCurve)
            }
            .padding(.top, 12)

            Text("Each clock curve is drawn against its own cluster's ceiling. Temperatures come from the management controller, clock speeds from IOReport — the same undocumented source powermetrics uses. Package power is in neither. While this view is open both are read twice a second and the chart above records them. Closed, only the menu bar's temperature item is read, once a second — and nothing at all when that item is off.")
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
