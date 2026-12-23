import SwiftUI
import AppKit

// MARK: - Verlaufskurve in der Zeile

/// Zeigt die letzten `MonitorModel.sparklineMinutes` Messpunkte — also rund 40
/// Minuten. Das große Diagramm beim Aufklappen zeigt dagegen den vollen Verlauf bis
/// vier Stunden zurück. Deshalb haben die beiden Kurven unterschiedliche Formen: sie
/// blicken verschieden weit zurück und werden jeweils auf ihr eigenes Hoch und Tief
/// gestreckt.
struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Canvas(opaque: false) { context, size in
            guard values.count >= 2 else { return }
            let step = size.width / CGFloat(values.count - 1)
            // Oben und unten je zwei Punkte Luft, sonst klebt die Kurve am Rand.
            let usable = size.height - 4

            var path = Path()
            for (index, value) in values.enumerated() {
                let point = CGPoint(x: CGFloat(index) * step, y: 2 + usable * (1 - value))
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: .color(color.opacity(0.8)), lineWidth: 1.2)
        }
    }
}

// MARK: - Ausführlicher Verlauf einer Gruppe

struct DetailTimeline {
    let points: [HistoryPoint]
    let axis: ChartAxis
    let gap: TimeInterval

    init(points: [HistoryPoint], sampleInterval: TimeInterval) {
        self.points = points
        axis = ChartAxis(first: points.first?.time ?? .distantPast, last: points.last?.time ?? .distantPast)
        let positiveSpacings = zip(points, points.dropFirst())
            .map { $1.time.timeIntervalSince($0.time) }
            .filter { $0 > 0 }
            .sorted()
        let lowerMedian = positiveSpacings.isEmpty ? 0 : positiveSpacings[(positiveSpacings.count - 1) / 2]
        // Cap derived cadence to the maximum 4-hour LeakRadar interval (240s) so a single sleep gap
        // in a short series can never inflate the gap threshold.
        let derivedInterval = min(lowerMedian, 240)
        gap = 2.5 * max(sampleInterval, derivedInterval)
    }

    func startsSegment(_ index: Int) -> Bool {
        index == 0 || ChartAxis.breaksLine(from: points[index - 1].time, to: points[index].time, gap: gap)
    }

    func nearest(_ x: CGFloat, width: CGFloat) -> Date? {
        axis.nearest(x, width: width, range: points.indices, gap: gap) { points[$0].time }
            .map { points[$0].time }
    }
}

/// Echte Speichergrößen statt Prozent, beschriftete Skala und Zeitspanne. Gespeist
/// aus der Aufzeichnung des Leak-Radars, also ein Messpunkt je Minute über bis zu
/// vier Stunden.
struct DetailChart: View {
    let timeline: DetailTimeline
    private var points: [HistoryPoint] { timeline.points }
    let color: Color
    var referenceTime: Date? = nil

    // Einmal beim Erzeugen bestimmt. Als berechnete Eigenschaften liefen sie sonst
    // bei jedem Bildaufbau — und bei jeder Mausbewegung — komplett über die Reihe.
    private let lowest: UInt64
    private let highest: UInt64

    @State private var hoverTime: Date?

    private let axisWidth: CGFloat = 52

    init(points: [HistoryPoint], sampleInterval: TimeInterval, color: Color, referenceTime: Date? = nil) {
        timeline = DetailTimeline(points: points, sampleInterval: sampleInterval)
        self.color = color
        self.referenceTime = referenceTime
        let values = points.map(\.bytes)
        lowest = values.min() ?? 0
        highest = values.max() ?? 0
    }

    private var hoverIndex: Int? {
        guard let hoverTime else { return nil }
        return ChartAxis.index(at: hoverTime, range: points.indices) { points[$0].time }
    }

    var body: some View {
        if points.count < 3 {
            HStack(spacing: 6) {
                Image(systemName: "clock").font(.system(size: 10))
                Text("Recording history — a few samples are needed for a curve.")
                    .font(.system(size: 11))
            }
            .foregroundStyle(Nebula.mute)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                header
                chart
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("History")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Nebula.body)
            Text(timespan)
                .font(.system(size: 10))
                .foregroundStyle(Nebula.mute)
            Spacer()
            if let hoverIndex, points.indices.contains(hoverIndex) {
                Text("\(ByteFormat.string(points[hoverIndex].bytes)) · \(ago(points[hoverIndex].time))")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(color)
            } else {
                Text("Low \(ByteFormat.string(lowest))  ·  High \(ByteFormat.string(highest))")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(Nebula.mute)
            }
        }
    }

    private var chart: some View {
        GeometryReader { geometry in
            let plotWidth = geometry.size.width - axisWidth
            let axis = timeline.axis
            // Etwas Luft nach oben und unten, sonst klebt die Kurve an den Rändern.
            let span = max(Double(highest) - Double(lowest), 1)
            let padding = span * 0.15
            let bottom = Double(lowest) - padding
            let top = Double(highest) + padding

            Canvas(opaque: false) { context, size in
                func y(_ bytes: UInt64) -> CGFloat {
                    size.height * (1 - CGFloat((Double(bytes) - bottom) / (top - bottom)))
                }

                for value in [lowest, lowest + (highest - lowest) / 2, highest] {
                    var grid = Path()
                    grid.move(to: CGPoint(x: axisWidth, y: y(value)))
                    grid.addLine(to: CGPoint(x: size.width, y: y(value)))
                    context.stroke(grid, with: .color(.secondary.opacity(0.15)), lineWidth: 0.5)
                    context.draw(
                        Text(ByteFormat.compact(value)).font(.system(size: 9)).foregroundStyle(Nebula.mute),
                        at: CGPoint(x: axisWidth - 6, y: y(value)),
                        anchor: .trailing
                    )
                }

                var line = Path(), area = Path()
                for (index, point) in points.enumerated() {
                    let x = axisWidth + axis.x(point.time, width: plotWidth)
                    let position = CGPoint(x: x, y: y(point.bytes))
                    let start = timeline.startsSegment(index)
                    if start {
                        line.move(to: position)
                        area.move(to: CGPoint(x: x, y: size.height))
                    } else {
                        line.addLine(to: position)
                    }
                    area.addLine(to: position)
                    if index == points.count - 1 || timeline.startsSegment(index + 1) {
                        area.addLine(to: CGPoint(x: x, y: size.height))
                        area.closeSubpath()
                        if start { ChartAxis.dot(position, color: color, in: &context) }
                    }
                }

                context.fill(area, with: .linearGradient(
                    Gradient(colors: [color.opacity(0.35), color.opacity(0.02)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: size.height)
                ))
                context.stroke(line, with: .color(color), lineWidth: 1.6)

                if let hoverIndex, points.indices.contains(hoverIndex) {
                    let marker = CGPoint(
                        x: axisWidth + axis.x(points[hoverIndex].time, width: plotWidth),
                        y: y(points[hoverIndex].bytes)
                    )
                    var guideline = Path()
                    guideline.move(to: CGPoint(x: marker.x, y: 0))
                    guideline.addLine(to: CGPoint(x: marker.x, y: size.height))
                    context.stroke(guideline, with: .color(.secondary.opacity(0.5)), lineWidth: 0.5)
                    context.fill(
                        Path(ellipseIn: CGRect(x: marker.x - 3.5, y: marker.y - 3.5, width: 7, height: 7)),
                        with: .color(color)
                    )
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    guard location.x >= axisWidth else { hoverTime = nil; return }
                    hoverTime = timeline.nearest(location.x - axisWidth, width: plotWidth)
                case .ended:
                    hoverTime = nil
                }
            }
        }
    }

    private var effectiveReference: Date { referenceTime ?? Date() }

    private var timespan: String {
        guard let first = points.first else { return "" }
        if referenceTime != nil {
            return "up to \(duration(from: first.time, to: effectiveReference))"
        }
        return "last \(duration(from: first.time, to: effectiveReference))"
    }

    private func ago(_ date: Date) -> String {
        let delta = effectiveReference.timeIntervalSince(date)
        if delta < 90 { return referenceTime == nil ? "now" : "at moment" }
        return "\(duration(from: date, to: effectiveReference)) earlier"
    }

    private func duration(from start: Date, to end: Date) -> String {
        let minutes = Int(max(0, end.timeIntervalSince(start)) / 60)
        if minutes < 60 { return "\(max(minutes, 1)) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}

// MARK: - Griff zum Verlängern

/// Wie hoch die Liste höchstens werden darf, ohne dass das Fenster den Bildschirm
/// verlässt.
///
/// **Der Grund für diese Rechnung ist ein Absturz.** Bis 720 Punkte Liste durfte der
/// Griff ziehen, ohne zu fragen, ob das Fenster so hoch überhaupt Platz hat. Passte es
/// nicht, blieb die gewünschte Größe dauerhaft unerreichbar — und weil das Fenster
/// sich nach seinem Inhalt richtet, versuchte SwiftUI es in einem fort: Layout,
/// Fenstergröße, Layout, bis der Stapel voll war. Vier Abstürze mit derselben
/// Signatur in Auto Layout, bevor die Ursache am richtigen Ende gesucht wurde.
@MainActor
enum ContentWindow {
    static var current: NSWindow? { FloatingWindow.shared.window ?? TransientPanel.shared.window }

    static func listCeiling(currentListHeight: Double) -> Double? {
        guard let window = current, let screen = window.screen else { return nil }
        // Alles außer der Liste — Kopf, Diagramm, Fußzeile, Ränder.
        let chrome = window.frame.height - currentListHeight
        // Von der Oberkante des Fensters bis zum unteren Rand des nutzbaren Bereichs.
        let available = window.frame.maxY - screen.visibleFrame.minY
        return max(MonitorModel.minimumListHeight, available - chrome - 8)
    }
}

/// Ein Menüleisten-Fenster lässt sich von macOS aus nicht am Rand anfassen. Also ein
/// eigener Griff am unteren Ende: er verstellt die Höhe der Programmliste, und da das
/// Fenster sich nach seinem Inhalt richtet, wächst es dadurch mit.
struct ResizeGrabber: View {
    @ObservedObject var model: MonitorModel
    var tint: Color = .secondary

    @State private var startHeight: Double?
    /// Die Mausposition auf dem **Bildschirm** beim Anfassen.
    @State private var startPointerY: CGFloat?

    /// Einmal beim Anfassen bestimmt. Würde sie währenddessen neu berechnet, spränge
    /// die Grenze mit jedem Scan, sobald ein Programm auftaucht oder verschwindet.
    @State private var ceiling = MonitorModel.maximumListHeight
    @State private var hovering = false

    /// Unified resize ceiling constrained only by global min/max and available screen space,
    /// independent of transient row counts on the active tab.
    static func unifiedCeiling(screenCeiling: Double?) -> Double {
        let bounded = min(MonitorModel.maximumListHeight, screenCeiling ?? MonitorModel.maximumListHeight)
        return max(MonitorModel.minimumListHeight, bounded)
    }

    var body: some View {
        Capsule()
            .fill(tint.opacity(hovering || startHeight != nil ? 0.55 : 0.25))
            .frame(width: 46, height: 4)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
            }
            .gesture(
                // Die Geste liefert nur „Taste gedrückt und bewegt". **Wie weit**
                // bewegt wurde, kommt aus `NSEvent.mouseLocation`, also aus
                // Bildschirmkoordinaten: SwiftUIs `.global` ist auf macOS der
                // **Fenster**raum, und der wandert, während das Fenster wächst.
                //
                // Die Höhe folgt der Maus unmittelbar. Das ging zwischenzeitlich
                // nicht: solange SwiftUI die Fenstergröße selbst nachzog, brachten
                // vierzig Änderungen je Sekunde den Layout-Durchgang zum Überlaufen.
                // Seit das Panel seine Größe selbst misst, gibt es diesen Mechanismus
                // nicht mehr — und damit auch keinen Grund, das Ziehen zu verzögern.
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { _ in
                        if startHeight == nil {
                            // Vom **Gezeigten** aus, nicht vom gespeicherten Wunsch: lag
                            // der über dem, was gerade hineinpasst, musste die Hand erst
                            // die Differenz zurücklegen, bevor sich etwas bewegte.
                            let activeMetric = model.metric
                            let currentHeight = model.effectiveListHeight
                            model.setListHeight(currentHeight, for: activeMetric)
                            startHeight = currentHeight
                            startPointerY = NSEvent.mouseLocation.y
                            ceiling = Self.unifiedCeiling(
                                screenCeiling: ContentWindow.listCeiling(currentListHeight: currentHeight)
                            )
                            FloatingWindow.shared.beginContentResize()
                        }
                        // Der Bildschirm zählt nach oben, die Liste wächst nach unten.
                        let travelled = (startPointerY ?? NSEvent.mouseLocation.y) - NSEvent.mouseLocation.y
                        let start = startHeight ?? model.listHeight
                        let target = min(max(start + Double(travelled), MonitorModel.minimumListHeight), ceiling)

                        // Live, wie es sein soll. Ohne Animation: eine animierte
                        // Höhenänderung ist in einem selbstmessenden Fenster genau das,
                        // was hier nie passieren darf.
                        var instant = Transaction()
                        instant.disablesAnimations = true
                        withTransaction(instant) { model.setListHeight(target, for: model.metric) }
                    }
                    .onEnded { _ in
                        startHeight = nil
                        startPointerY = nil
                        FloatingWindow.shared.endContentResize()
                        // Erst am Ende sichern statt bei jedem Bild der Bewegung.
                        model.persistListHeight()
                    }
            )
            .onChange(of: model.metric) { _, _ in
                if startHeight != nil {
                    startHeight = nil
                    startPointerY = nil
                    FloatingWindow.shared.endContentResize()
                    model.persistListHeight()
                }
            }
    }
}

// MARK: - Beenden-Knopf

struct TerminateButton: View {
    let visible: Bool
    let enabled: Bool
    let locked: Bool
    /// Wurde bereits freundlich um Beenden gebeten? Dann bestätigt derselbe zweite
    /// Druck den harten Abschuss — und sagt das auch, statt ihn zu verstecken.
    var forceArmed = false
    /// Wie viele Teile dieser Gruppe root gehören. Über null heißt: dieser Knopf kann
    /// den Rest beenden, diese Teile aber nie — und das gehört an den Knopf, nicht in
    /// eine Enttäuschung nach dem Klick.
    var rootParts = 0
    let action: (QuitIntent) -> Void

    /// Was am Knopf steht, wenn man darauf zeigt. Die unangenehme Auskunft zuerst —
    /// und die über den scharfen Zustand vor allem anderen: der nächste Klick ist dann
    /// ein Abschuss, und das darf nie hinter einer anderen Auskunft verschwinden.
    private var helpText: String {
        if forceArmed {
            return rootParts > 0
                ? "Quit was requested. Click again to force quit the processes Headroom can reach; "
                    + "the \(rootParts) that run as root stay."
                : "Quit was requested. Click again to force quit now; unsaved work will be lost."
        }
        if rootParts > 0 {
            return "\(rootParts) of its processes run as root. macOS will not let Headroom "
                + "quit those; the rest can be quit, but the program stays in the list."
        }
        return "Quit normally. Click again within half a minute to force quit if it stays open. Hold Option to force immediately."
    }

    private var symbol: String {
        if forceArmed { return "bolt.fill" }
        return rootParts > 0 ? "xmark.shield" : "xmark"
    }

    var body: some View {
        Group {
            if locked {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.quaternary)
            } else {
                Button {
                    // Nach einer normalen Bitte ist der nächste Druck der harte Weg —
                    // ohne dass man eine Sondertaste kennen muss. Die Wahltaste tut es
                    // weiterhin auch beim ersten Mal.
                    action(NSEvent.modifierFlags.contains(.option) ? .explicitForce
                           : forceArmed ? .confirmedForce : .graceful)
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: forceArmed ? 10 : 9, weight: .bold))
                        .foregroundStyle(enabled ? Color(red: 1, green: 0.45, blue: 0.48) : Color.white.opacity(0.25))
                        .frame(width: 19, height: 19)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(enabled ? (forceArmed ? 0.18 : 0.10) : 0.05))
                        )
                        // Die Trefferfläche ist größer als das Feld, sonst muss man
                        // pixelgenau zielen.
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                // Ein vorgemerktes Programm bleibt sichtbar, auch ohne Mauszeiger
                // darüber — sonst müsste man erst suchen, was den Hard Close bestätigt.
                .opacity(visible || forceArmed ? 1 : 0.2)
                .help(helpText)
                .accessibilityLabel(forceArmed ? "Force quit" : "Quit")
                .accessibilityHint(helpText)
            }
        }
        .frame(width: 26)
    }
}

/// Kapselschalter statt Systemschalter — dieselbe Bedienung, passende Farben.
private struct CapsuleToggleStyle: ToggleStyle {
    let accent: Color
    let enabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        Button {
            guard enabled else { return }
            withAnimation(.easeOut(duration: 0.16)) { configuration.isOn.toggle() }
        } label: {
            Capsule()
                .fill(configuration.isOn ? accent.opacity(0.85) : Color.white.opacity(0.12))
                .frame(width: 38, height: 22)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(configuration.isOn ? Nebula.void : Color.white.opacity(0.75))
                        .frame(width: 16, height: 16)
                        .padding(.horizontal, 3)
                }
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .disabled(!enabled)
        }
    }
}

struct Switch: View {
    @Binding var isOn: Bool
    let accent: Color
    /// Gesperrte Schalter werden blass gezeichnet und reagieren nicht. Bislang gab es
    /// keinen — der letzte Menüleisten-Punkt ist der erste Schalter, den man nicht
    /// umlegen darf.
    var enabled = true
    var label: String = ""

    var body: some View {
        Toggle(label, isOn: $isOn)
            .labelsHidden()
            .toggleStyle(CapsuleToggleStyle(accent: accent, enabled: enabled))
            .accessibilityLabel(label)
            .help(label.isEmpty ? "Toggle setting" : label)
    }
}

// MARK: - Kopf der Unterseiten

/// Zurück links, Titel rechts — für Einstellungen und Erklärungen gleich. Vorher hatte
/// jede Seite ihren eigenen Kopf in eigener Schriftgröße und Farbe.
struct PageHeader: View {
    let title: String
    let back: () -> Void

    var body: some View {
        HStack {
            Button(action: back) {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                    Text("Back").font(.system(size: 13))
                }
                .foregroundStyle(Nebula.body)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            Spacer()
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Nebula.ink)
        }
        .padding(.bottom, 18)
    }
}
