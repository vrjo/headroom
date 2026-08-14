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
            .frame(width: 480)
            .background(Aurora(accent: Nebula.accent(model.sample.level)))
            .background(Nebula.void)
            .environment(\.colorScheme, .dark)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if floating {
                // Ersetzt die Titelleiste: ein schmaler Streifen zum Verschieben mit
                // einem Schließen-Knopf in der Gestaltung des Programms.
                HStack {
                    Spacer()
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
                    .help("Close")
                }
                .padding(.bottom, 6)
            }

            Header(model: model)

            if model.showDetails {
                Metrics(sample: model.sample).padding(.top, 14)
            }

            SectionHeader(
                title: "Programs",
                subtitle: "\(model.groups.count)",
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
        .padding(18)
    }
}

// MARK: - Colours

enum Nebula {
    static let void = Color(red: 0.043, green: 0.043, blue: 0.067)

    static let ink = Color.white.opacity(0.94)
    static let body = Color.white.opacity(0.62)
    static let mute = Color.white.opacity(0.38)
    static let hair = Color.white.opacity(0.08)

    /// The only warning colour in the entire program.
    static let alert = Color(red: 1.00, green: 0.72, blue: 0.38)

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
                        Gradient(colors: [color.opacity(0.26), color.opacity(0)]),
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
    @State private var hoverIndex: Int?

    private var accent: Color { Nebula.accent(model.sample.level) }
    /// Dieselbe Farbe wie die gestrichelte Kurve — die Zahl ist damit ihre Legende.
    private var usedTone: Color { Color.white.opacity(0.55) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 28) {
                // Beide Werte gleich groß gesetzt: keiner ist eine Fußnote des
                // anderen. Die Farben binden sie an ihre Kurve im Diagramm, wodurch
                // die Legendenzeile darunter entfallen konnte.
                value(shown.pressurePercent, "PRESSURE", accent)
                value(shown.usedPercent, "USED", usedTone)

                Spacer(minLength: 12)

                VStack(alignment: .trailing, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(accent).frame(width: 6, height: 6)
                        Text(model.sample.level.label)
                            .font(.system(size: 13))
                            .foregroundStyle(Nebula.ink)
                    }
                    Text(caption)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Nebula.mute)
                    if model.sample.swapRate > 1_048_576 {
                        Text("swapping \(ByteFormat.rate(model.sample.swapRate))")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(Nebula.alert)
                    }
                }
            }

            Trace(model: model, hoverIndex: $hoverIndex)
                .frame(height: 116)
        }
    }

    private func value(_ percent: Double, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(Int(percent.rounded()))")
                    .font(.system(size: 36, weight: .ultraLight).monospacedDigit())
                    .foregroundStyle(color)
                Text("%")
                    .font(.system(size: 13, weight: .light))
                    .foregroundStyle(color.opacity(0.55))
            }
            Text(label)
                .font(.system(size: 8, weight: .semibold))
                .tracking(1.5)
                .foregroundStyle(Nebula.mute)
        }
    }

    private var shown: MemorySample {
        guard let hoverIndex, model.history.indices.contains(hoverIndex) else { return model.sample }
        return model.history[hoverIndex]
    }

    /// Doubles as the time readout — no extra row appears and nothing shifts when the
    /// pointer moves across the chart.
    private var caption: String {
        guard let hoverIndex, model.history.indices.contains(hoverIndex) else {
            return "\(ByteFormat.string(model.sample.used)) of \(ByteFormat.string(model.sample.total))"
        }
        let seconds = Int(Date().timeIntervalSince(model.history[hoverIndex].time).rounded())
        let stamp: String
        if seconds < 5 { stamp = "now" }
        else if seconds < 60 { stamp = "\(seconds) s ago" }
        else { stamp = "\(seconds / 60):\(String(format: "%02d", seconds % 60)) min ago" }
        return model.pinned ? "\(stamp) · held" : stamp
    }
}

/// Pressure over half an hour. State colour for pressure, neutral white for used —
/// the two roles stay apart here as well.
private struct Trace: View {
    @ObservedObject var model: MonitorModel
    @Binding var hoverIndex: Int?

    var body: some View {
        GeometryReader { geometry in
            let history = model.history
            // While the buffer is still filling, the points are spread across the full
            // width instead of huddling at the right edge. Once full, this is the same
            // spacing as before.
            let step = geometry.size.width / CGFloat(max(min(history.count, MonitorModel.historyLength) - 1, 1))
            let accent = Nebula.accent(model.sample.level)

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
                func line(_ value: (MemorySample) -> Double) -> Path {
                    var path = Path()
                    for (index, sample) in history.enumerated() {
                        let point = CGPoint(x: x(index), y: size.height * (1 - CGFloat(value(sample)) / 100))
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    return path
                }

                context.stroke(
                    line { $0.usedPercent },
                    with: .color(.white.opacity(0.30)),
                    style: StrokeStyle(lineWidth: 1, dash: [2, 3])
                )

                let pressure = line { $0.pressurePercent }
                var area = pressure
                area.addLine(to: CGPoint(x: x(history.count - 1), y: size.height))
                area.addLine(to: CGPoint(x: x(0), y: size.height))
                area.closeSubpath()
                context.fill(area, with: .linearGradient(
                    Gradient(colors: [accent.opacity(0.24), accent.opacity(0.01)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
                ))
                context.stroke(pressure, with: .color(accent), lineWidth: 1.4)

                if let hoverIndex, history.indices.contains(hoverIndex) {
                    var guideline = Path()
                    guideline.move(to: CGPoint(x: x(hoverIndex), y: 0))
                    guideline.addLine(to: CGPoint(x: x(hoverIndex), y: size.height))
                    context.stroke(
                        guideline,
                        with: .color(.white.opacity(model.pinned ? 0.85 : 0.40)),
                        lineWidth: model.pinned ? 1.2 : 0.7
                    )
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard !model.pinned else { return }
                switch phase {
                case .active(let location):
                    let fromRight = (geometry.size.width - location.x) / step
                    let index = model.history.count - 1 - Int(fromRight.rounded())
                    hoverIndex = model.history.indices.contains(index) ? index : nil
                    model.inspect(index: hoverIndex)
                case .ended:
                    hoverIndex = nil
                    model.inspect(index: nil)
                }
            }
            .onTapGesture { model.togglePin(at: hoverIndex) }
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
        .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() } }
    }
}

private struct Metrics: View {
    let sample: MemorySample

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
}

// MARK: - List

private struct ProgramList: View {
    @ObservedObject var model: MonitorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.timeline == nil
                 ? "Trend: last \(MonitorModel.sparklineMinutes) min"
                 : "Order at the selected moment")
                .font(.system(size: 10))
                .foregroundStyle(Nebula.mute)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let timeline = model.timeline {
                        ForEach(timeline.rows) { row in
                            HistoryRow(row: row, largest: timeline.rows.first?.bytes ?? 1)
                            // Aufgeklappte Verläufe bleiben stehen, auch während oben
                            // über die Zeitleiste gefahren wird. Sie verschwinden zu
                            // lassen, sobald man das Diagramm berührt, nahm einem
                            // genau die Ansicht weg, die man gerade vergleichen will.
                            if model.expanded.contains(row.id) {
                                DetailChart(
                                    points: model.detailSeries[row.id] ?? [],
                                    color: row.isDominant ? Nebula.alert : .white
                                )
                                .frame(height: 86)
                                .padding(.leading, 26)
                                .padding(.trailing, 8)
                                .padding(.vertical, 8)
                            }
                        }
                    } else {
                        ForEach(model.visibleGroups) { group in
                            ProgramRow(model: model, group: group, largest: largest)
                            if model.expanded.contains(group.id) {
                                Detail(model: model, group: group)
                            }
                        }
                    }
                }
            }
            .frame(height: model.effectiveListHeight)
        }
    }

    private var largest: UInt64 { max(model.groups.first?.total ?? 1, 1) }
}

/// The bar behind each row.
///
/// Zwei Dinge darf er nie tun: seine Breite ändern und seine Höhe ändern.
///
/// Die Hervorhebung beim Überfahren hebt deshalb **nur das rechte Ende** des
/// Verlaufs an, nicht den Anfang. Genau daran war der erste Versuch gescheitert: wird
/// der schwache linke Teil mit angehoben, wird er überhaupt erst sichtbar und der
/// Balken wirkt länger, obwohl seine Breite gleich blieb. Das sichtbare Ende heller zu
/// machen ändert an der wahrgenommenen Länge nichts.
///
/// Bewusst ohne Animation: eine wandernde Lichtwolke sah gut aus, hielt die
/// Grafikeinheit aber dauerhaft in Betrieb.
private struct ShareBar: View {
    let share: Double
    let tone: Color
    var highlighted = false

    var body: some View {
        GeometryReader { geometry in
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(LinearGradient(
                    colors: [tone.opacity(0.05), tone.opacity(highlighted ? 0.36 : 0.22)],
                    startPoint: .leading, endPoint: .trailing
                ))
                .frame(width: max(geometry.size.width * min(share, 1), 3))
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
    private var tone: Color { verdict != nil ? Nebula.alert : .white }

    var body: some View {
        ZStack(alignment: .leading) {
            ShareBar(share: Double(group.total) / Double(max(largest, 1)), tone: tone, highlighted: hovering)

            HStack(spacing: 9) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Nebula.mute)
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
                    if verdict != nil {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Nebula.alert)
                    }
                    if model.isProtected(group) {
                        Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(Nebula.mute)
                    }
                }

                Spacer(minLength: 8)

                if let line = model.sparklines[group.id] {
                    Sparkline(values: line, color: tone)
                        .frame(width: 42, height: 16)
                        .opacity(verdict != nil ? 0.95 : 0.55)
                }

                Text(ByteFormat.string(group.total))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Nebula.ink)
                    .frame(width: 72, alignment: .trailing)

                TerminateButton(
                    visible: hovering,
                    enabled: model.canTerminate(group),
                    locked: !group.killable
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
        .help(helpText)
        .contextMenu {
            if group.killable {
                Button("Quit") { model.terminate(group, forced: false) }
                Button("Force Quit") { model.terminate(group, forced: true) }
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

    private var helpText: String {
        var lines: [String] = []
        if let verdict = model.verdicts[group.id] { lines.append("Growing — \(verdict.summary)") }
        lines.append("\(group.processes.count) process(es), largest \(ByteFormat.string(group.largest))")
        if group.processes.count > 1 {
            lines.append("The sum counts shared memory more than once — a little less will actually be freed.")
        }
        return lines.joined(separator: "\n")
    }
}

/// A row from the past — no quit button, since the process IDs are stale.
private struct HistoryRow: View {
    let row: TimelineRow
    let largest: UInt64

    private var tone: Color { row.isDominant ? Nebula.alert : .white }

    var body: some View {
        ZStack(alignment: .leading) {
            ShareBar(share: Double(row.bytes) / Double(max(largest, 1)), tone: tone)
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
                    .frame(width: 72, alignment: .trailing)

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
                        .frame(width: 72, alignment: .trailing)
                    TerminateButton(
                        visible: true,
                        enabled: entry.killable && !model.isProtected(group),
                        locked: !entry.killable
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

// MARK: - Footer

private struct Footer: View {
    @ObservedObject var model: MonitorModel
    let explain: () -> Void

    /// Beobachtet statt kopiert — sonst bliebe die Nadel gefüllt, wenn das Fenster
    /// über seinen eigenen Knopf oder die Menüleiste geschlossen wird.
    @ObservedObject private var floatingWindow = FloatingWindow.shared
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if confirming { confirmation }

            HStack(spacing: 14) {
                icon("gearshape", tint: Nebula.body, help: "Settings") { model.page = .settings }
                icon("questionmark.circle", tint: Nebula.body, help: "What the figures mean", action: explain)
                icon(
                    floatingWindow.isOpen ? "pin.fill" : "pin",
                    tint: floatingWindow.isOpen ? Nebula.accent(model.sample.level) : Nebula.body,
                    help: floatingWindow.isOpen ? "Release" : "Keep on top"
                ) {
                    FloatingWindow.shared.toggle(model: model)
                }

                Spacer()

                Button {
                    withAnimation(.easeOut(duration: 0.16)) { confirming = true }
                } label: {
                    Text("Quit all")
                        .font(.system(size: 11))
                        .foregroundStyle(Nebula.body)
                }
                .buttonStyle(.plain)
                .disabled(model.terminableCount == 0)
                .help("Quit every listed program")

                icon("power", tint: Nebula.mute, help: "Quit Headroom") { model.quit() }
            }
        }
    }

    /// Bestätigung im Fenster statt als Systemdialog — sie nennt die Zahl und sagt,
    /// was verschont bleibt. Ein Griff, der 24 Programme beendet, darf nicht beim
    /// ersten Klick auslösen.
    private var confirmation: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Nebula.alert)

            VStack(alignment: .leading, spacing: 1) {
                Text("Quit \(model.terminableCount) programs?")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Nebula.ink)
                Text("Each is asked to quit and may still show a save dialog. Protected programs are skipped.")
                    .font(.system(size: 10))
                    .foregroundStyle(Nebula.mute)
            }

            Spacer(minLength: 8)

            Button {
                withAnimation(.easeOut(duration: 0.16)) { confirming = false }
            } label: {
                Text("Cancel")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.body)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                model.terminateAll()
                withAnimation(.easeOut(duration: 0.16)) { confirming = false }
            } label: {
                Text("Quit all")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Nebula.void)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Nebula.alert, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(11)
        .background(Nebula.alert.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Nebula.alert.opacity(0.30), lineWidth: 1)
        )
    }

    private func icon(_ name: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
