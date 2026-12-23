import SwiftUI

struct FanTrace: View {
    let points: [FanReading]
    let historyPointInterval: TimeInterval
    let marker: Int?
    let inspection: Inspection<Date>
    let pinned: Bool
    let inspect: (Inspection<Date>) -> Void
    let togglePin: (Inspection<Date>) -> Void
    var sensorAvailability = SensorAvailabilityTracker()
    @State private var pointerInspection: Inspection<Date> = .live

    static let secondColor = Color(red: 0.79, green: 0.68, blue: 1)

    static func gap(for interval: TimeInterval) -> TimeInterval { max(8, 3 * interval) }

    var body: some View {
        let now = points.last?.time ?? Date()
        let samples = ChartSamples(points.indices) { points[$0].peak != nil }
        let status = samples.status(sensorAvailability, metric: .fans) { i in
            points[i].peak.map { "\($0) rpm" }
        }
        let axis = samples.axis(endingAt: now, span: historyPointInterval * Double(MonitorModel.historyLength),
                                date: { points[$0].time })
        let peak = points.compactMap(\.peak).max()
        let top = CGFloat(((peak ?? 0) / 1000 + 1) * 1000)
        let gap = Self.gap(for: historyPointInterval)
        VStack(spacing: 6) {
            GeometryReader { geometry in
                Canvas { context, size in
                    let width = max(1, size.width - 39)
                    let height = max(1, size.height - 14)
                    context.translateBy(x: 34, y: 7)
                    func y(_ rpm: Int) -> CGFloat { height * (1 - CGFloat(rpm) / top) }
                    for fraction in [0.0, 0.5, 1.0] {
                        let level = Int(fraction * top)
                        if peak != nil {
                            let label = Text(String(level)).font(.system(size: 9).monospacedDigit())
                                .foregroundColor(Nebula.body)
                            context.draw(label, at: CGPoint(x: -6, y: y(level)), anchor: .trailing)
                        }
                        var grid = Path()
                        grid.move(to: CGPoint(x: 0, y: y(level)))
                        grid.addLine(to: CGPoint(x: width, y: y(level)))
                        context.stroke(grid, with: .color(.white.opacity(0.13)), lineWidth: 0.65)
                    }
                    if let marker, points.indices.contains(marker) {
                        let x = axis.x(points[marker].time, width: width)
                        var guide = Path()
                        guide.move(to: CGPoint(x: x, y: 0))
                        guide.addLine(to: CGPoint(x: x, y: height))
                        context.stroke(guide, with: .color(.white.opacity(pinned ? 0.85 : 0.4)), lineWidth: 1)
                    } else if case .unobserved(let gapTime) = inspection,
                              gapTime >= axis.first, gapTime <= axis.last {
                        let x = axis.x(gapTime, width: width)
                        var guide = Path()
                        guide.move(to: CGPoint(x: x, y: 0))
                        guide.addLine(to: CGPoint(x: x, y: height))
                        context.stroke(guide, with: .color(.white.opacity(pinned ? 0.65 : 0.3)),
                                       style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                    for second in [false, true] {
                        let color = second ? Self.secondColor : Nebula.pClusterCurve
                        var line = Path(), fill = Path()
                        var last: CGPoint?, marked: CGPoint?
                        func finish() {
                            guard let point = last else { return }
                            fill.addLine(to: CGPoint(x: point.x, y: height))
                            fill.closeSubpath()
                            ChartAxis.dot(point, color: color, in: &context)
                            last = nil
                        }
                        for (i, reading) in points.enumerated() {
                            guard let speed = second ? reading.second : reading.first else { finish(); continue }
                            if i > 0 && ChartAxis.breaksLine(from: points[i - 1].time, to: reading.time,
                                                           gap: gap, restart: reading.breakBefore) {
                                finish()
                            }
                            let point = CGPoint(x: axis.x(reading.time, width: width), y: y(speed))
                            if last == nil {
                                line.move(to: point)
                                fill.move(to: CGPoint(x: point.x, y: height))
                            } else { line.addLine(to: point) }
                            fill.addLine(to: point)
                            last = point
                            if marker == i { marked = point }
                        }
                        finish()
                        context.fill(fill, with: .linearGradient(
                            Gradient(colors: [color.opacity(0.25), color.opacity(0.015)]),
                            startPoint: .zero, endPoint: CGPoint(x: 0, y: height)))
                        context.stroke(line, with: .color(color),
                                       style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round,
                                                          dash: second ? [5, 5] : []))
                        if let marked { ChartAxis.dot(marked, color: .white, in: &context) }
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    let next: Inspection<Date>
                    if case .active(let location) = phase {
                        let x = location.x - 34
                        let width = geometry.size.width - 39
                        let resolved = axis.inspection(x, width: width, range: points.indices, gap: gap,
                                                       date: { points[$0].time })
                        switch resolved {
                        case .live:
                            next = .live
                        case .unobserved(let target):
                            next = .unobserved(target)
                        case .historical(let time, let i):
                            let dx = x - axis.x(points[i].time, width: width)
                            let right = dx < 0 ? i : i + 1
                            if abs(dx) <= 4 || !points.indices.contains(right) || !points[right].breakBefore {
                                next = .historical(time, time)
                            } else {
                                let target = axis.first.addingTimeInterval(axis.duration * x / max(width, 1))
                                next = .unobserved(target)
                            }
                        }
                    } else {
                        next = .live
                    }
                    pointerInspection = next
                    guard !pinned else { return }
                    inspect(next)
                }
                .onTapGesture { togglePin(pointerInspection) }
                .overlay { status.overlay }
            }
            axis.labels.opacity(samples.hasScale ? 1 : 0).padding(.leading, 34).padding(.trailing, 5)
            LiveFanOrientation(model: .shared)
        }
    }
}

/// History points omit hardware metadata. Use the existing live sample even
/// while the user is inspecting an older point, without opening another reader.
private struct LiveFanOrientation: View {
    @ObservedObject var model: MonitorModel

    var body: some View {
        if let reading = model.currentFanReading, reading.expectedFanCount != 0,
           reading.minRPM != nil || reading.peak != nil {
            FanOrientationCurve(reading: reading)
        }
    }
}

/// Relative speed in thirds of the rated range. This is an orientation aid,
/// not a prediction of Apple's temperature thresholds.
struct FanOrientationCurve: View {
    enum Zone: String { case quiet = "Quiet", cool = "Cool", load = "Load" }
    let reading: FanReading

    var position: Double? {
        guard let low = reading.minRPM, let high = reading.maxRPM, low < high,
              let rpm = reading.peak, rpm > 0 else { return nil }
        return min(1, max(0, Double(rpm - low) / Double(high - low)))
    }

    var zone: Zone? {
        guard let position else { return nil }
        if position < 1.0 / 3 { return .quiet }
        return position < 2.0 / 3 ? .cool : .load
    }

    var modeLabel: String {
        switch reading.autoMode {
        case true: return "Apple Auto"
        case false: return "Auto off"
        case nil: return "Mode unknown"
        }
    }

    private var speedLabel: String {
        guard let rpm = reading.peak else { return "—" }
        return rpm == 0 && !reading.isPartial ? "Off" : "\(rpm) rpm"
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 5) {
                Text("Live · Fan \(reading.peakChannel + 1) · \(speedLabel)")
                if reading.isPartial { Text("Partial readings").foregroundStyle(Nebula.alert) }
                Spacer(minLength: 0)
                Text(modeLabel).help("Fan mode at hardware discovery")
            }
            if let low = reading.minRPM, let high = reading.maxRPM {
                Canvas { context, size in
                    func point(_ t: CGFloat) -> CGPoint {
                        CGPoint(x: 4 + t * (size.width - 8), y: size.height - 4 - t * t * (size.height - 8))
                    }
                    var line = Path()
                    line.move(to: point(0))
                    line.addQuadCurve(to: point(1), control: CGPoint(x: size.width / 2, y: point(0).y))
                    context.stroke(line, with: .linearGradient(
                        Gradient(colors: [Nebula.pClusterCurve, FanTrace.secondColor, Nebula.alert]),
                        startPoint: point(0), endPoint: point(1)), lineWidth: 2)
                    if let position {
                        ChartAxis.dot(point(position), color: .white, in: &context)
                    }
                }
                .frame(height: 19)
                HStack(spacing: 0) {
                    Text(String(low) + " rpm")
                    ForEach([Zone.quiet, .cool, .load], id: \.self) { label in
                        Text(label.rawValue).frame(maxWidth: .infinity)
                            .foregroundStyle(zone == label ? Nebula.ink : Nebula.body)
                            .fontWeight(zone == label ? .bold : .regular)
                    }
                    Text(String(high) + " rpm")
                }
            } else {
                Text("RPM range unavailable")
            }
            Text(reading.autoMode == true
                 ? "Managed automatically by macOS — read-only for thermal safety"
                 : "Read-only for thermal safety")
        }
        .font(.system(size: 10).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .foregroundStyle(Nebula.body)
        .accessibilityElement(children: .combine)
    }
}
