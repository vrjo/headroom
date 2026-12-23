import SwiftUI

/// A single pass draws the measured samples. Rounded joins preserve each
/// recorded extremum, including peaks narrower than one display point.
struct Trace: View {
    @ObservedObject var model: MonitorModel
    @Binding var batteryHoverIndex: Int?
    let marker: Int?
    @State private var pointerInspection: Inspection<Date> = .live

    private static let charge = Color(red: 0.32, green: 0.94, blue: 0.72)
    private static let discharge = Color(red: 1, green: 0.65, blue: 0.36)
    private static let steady = Color(red: 0.64, green: 0.73, blue: 0.88)

    var body: some View {
        let metric = model.metric
        let battery = metric == .battery
        let history = model.history
        let charges = model.chargeHistory
        let batteryEnd = charges.points.last?.date ?? model.sample.time
        let batterySlice = charges.slice(model.batteryHistorySpan, endingAt: batteryEnd)
        let range = battery ? batterySlice.startIndex..<batterySlice.endIndex : history.indices
        let date: (Int) -> Date = { battery ? charges.points[$0].date : history[$0].time }
        let value: (Int) -> Double? = { i in
            switch metric {
            case .ram: return history[i].vmAvailable ? history[i].pressurePercent : nil
            case .cpu: return history[i].cpuPercent
            case .gpu: return history[i].chartGPUPercent
            case .energy: return history[i].watts
            case .battery: return charges.points[i].p
            case .thermal, .fans: return nil
            }
        }
        let inset: CGFloat = battery ? 34 : 5
        let top = model.chartTop
        let bottom = battery ? ChargeHistory.floor(for: batterySlice) : 0
        let gap = battery ? ChargeHistory.gap : max(8, 3 * model.historyPointInterval)
        let tint = metric == .ram ? Nebula.accent(model.stateLevel) :
            (metric == .gpu ? Color(red: 0.73, green: 0.67, blue: 1) : Nebula.pClusterCurve)
        let pinned = model.pinned
        let samples = ChartSamples(range) { value($0)?.isFinite == true }
        let status = samples.status(model.sensorAvailability, metric: metric) { i in
            value(i).map { String(format: metric == .energy ? "%.1f W" : "%.0f%%", $0) }
        }
        let axis = samples.axis(endingAt: range.last.map(date) ?? model.sample.time,
                                span: battery ? model.batteryHistorySpan.seconds : model.historySpan.seconds,
                                date: date)
        let breaks = battery ? charges.breaks : []
        VStack(spacing: 6) {
            if battery {
                HStack(spacing: 6) {
                    HStack(spacing: 8) {
                        key("Charging", Self.charge)
                        key("Discharging", Self.discharge)
                        key("Steady", Self.steady)
                    }
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Nebula.body)
                    Spacer(minLength: 4)
                    BatterySpanPicker(selection: $model.batteryHistorySpan)
                }
            }
            GeometryReader { geometry in
                Canvas { context, size in
                    context.translateBy(x: inset, y: 6)
                    let h = max(1, size.height - 12)
                    let w = max(1, size.width - inset - 5)
                    func x(_ i: Int) -> CGFloat { axis.x(date(i), width: w) }
                    func y(_ p: Double) -> CGFloat { h * (1 - (p - bottom) / (top - bottom)) }
                    for fraction in [0.0, 0.5, 1.0] {
                        var grid = Path()
                        grid.move(to: CGPoint(x: 0, y: h * fraction))
                        grid.addLine(to: CGPoint(x: w, y: h * fraction))
                        context.stroke(grid, with: .color(.white.opacity(0.12)),
                                       style: StrokeStyle(lineWidth: 0.65, dash: fraction == 1 ? [] : [2, 3]))
                        if battery && samples.hasScale {
                            let label = Text("\(Int(top - fraction * (top - bottom)))%")
                                .font(.system(size: 9).monospacedDigit()).foregroundColor(Nebula.body)
                            context.draw(label, at: CGPoint(x: -6, y: h * fraction), anchor: .trailing)
                        }
                    }

                    var line = Path(), fill = Path(), used = Path()
                    var up = Path(), down = Path(), flat = Path(), warm = Path(), hot = Path()
                    var previous: CGPoint?, end: CGPoint?, marked: CGPoint?
                    var singleton = false
                    var endColor = tint
                    func finish() {
                        guard let prev = previous else { return }
                        if singleton {
                            context.fill(Path(ellipseIn: CGRect(x: prev.x - 1.5, y: prev.y - 1.5,
                                                               width: 3, height: 3)),
                                         with: .color(battery ? Self.steady : tint))
                        }
                        fill.addLine(to: CGPoint(x: prev.x, y: h))
                        fill.closeSubpath()
                        previous = nil
                    }
                    for i in range {
                        guard let raw = value(i), raw.isFinite else { finish(); continue }
                        if previous != nil {
                            let before = date(i - 1), after = date(i)
                            let restart = battery ? breaks.contains { before < $0 && $0 <= after }
                                : history[i].startsChartSegment
                            if ChartAxis.breaksLine(from: before, to: after, gap: gap, restart: restart) { finish() }
                        }
                        let point = CGPoint(x: x(i), y: y(raw))
                        if metric == .ram {
                            let occupied = CGPoint(x: point.x, y: y(history[i].usedPercent))
                            if previous == nil { used.move(to: occupied) } else { used.addLine(to: occupied) }
                        }
                        if let prev = previous {
                            singleton = false
                            if battery {
                                if point.y < prev.y {
                                    up.move(to: prev); up.addLine(to: point)
                                    endColor = Self.charge
                                } else if point.y > prev.y {
                                    down.move(to: prev); down.addLine(to: point)
                                    endColor = Self.discharge
                                } else {
                                    flat.move(to: prev); flat.addLine(to: point)
                                    endColor = Self.steady
                                }
                            } else {
                                line.addLine(to: point)
                                let state = metric == .ram ? history[i].level : history[i].thermal
                                if state != .normal {
                                    if metric == .ram {
                                        if state == .critical { hot.move(to: prev); hot.addLine(to: point) }
                                        else { warm.move(to: prev); warm.addLine(to: point) }
                                    } else {
                                        let band = CGRect(x: prev.x, y: 0, width: point.x - prev.x, height: h)
                                        if state == .critical { hot.addRect(band) } else { warm.addRect(band) }
                                    }
                                }
                            }
                        } else {
                            line.move(to: point)
                            fill.move(to: CGPoint(x: point.x, y: h))
                            singleton = true
                            endColor = battery ? Self.steady : tint
                        }
                        fill.addLine(to: point)
                        previous = point
                        end = point
                        if marker == i { marked = point }
                    }
                    finish()
                    let stroke = StrokeStyle(lineWidth: battery ? 2 : 1.55, lineCap: .round, lineJoin: .round)
                    let base = battery ? Self.steady : tint
                    context.fill(fill, with: .linearGradient(
                        Gradient(colors: [base.opacity(0.30), base.opacity(0.12), base.opacity(0.015)]),
                        startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
                    if battery {
                        context.stroke(flat, with: .color(Self.steady), style: stroke)
                        context.stroke(up, with: .color(Self.charge), style: stroke)
                        context.stroke(down, with: .color(Self.discharge), style: stroke)
                    } else {
                        context.stroke(used, with: .color(.white.opacity(0.45)),
                                       style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        context.stroke(line, with: .linearGradient(
                            Gradient(colors: [tint.opacity(0.62), tint]),
                            startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), style: stroke)
                        for (path, level) in [(warm, PressureLevel.warning), (hot, .critical)] {
                            let color = Nebula.accent(level)
                            if metric == .ram { context.stroke(path, with: .color(color), style: stroke) }
                            else { context.fill(path, with: .color(color.opacity(0.1))) }
                        }
                    }
                    if let end { ChartAxis.dot(end, color: endColor, in: &context) }
                    if let marked {
                        var guide = Path()
                        guide.move(to: CGPoint(x: marked.x, y: 0))
                        guide.addLine(to: CGPoint(x: marked.x, y: h))
                        context.stroke(guide, with: .color(.white.opacity(pinned ? 0.85 : 0.40)), lineWidth: 1)
                        ChartAxis.dot(marked, color: .white, in: &context)
                    } else if !battery, case .unobserved(let gapTime) = model.inspection,
                              gapTime >= axis.first, gapTime <= axis.last {
                        let gx = axis.x(gapTime, width: w)
                        var guide = Path()
                        guide.move(to: CGPoint(x: gx, y: 0))
                        guide.addLine(to: CGPoint(x: gx, y: h))
                        context.stroke(guide, with: .color(.white.opacity(pinned ? 0.65 : 0.30)),
                                       style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if battery {
                        var selection: Int?
                        if case .active(let location) = phase {
                            let hit = axis.inspection(location.x - inset, width: geometry.size.width - inset - 5,
                                                      range: range, gap: gap, date: date)
                            if case .historical(_, let i) = hit { selection = i }
                        }
                        if selection != batteryHoverIndex { batteryHoverIndex = selection }
                        return
                    }
                    let next: Inspection<Date>
                    if case .active(let location) = phase {
                        let resolved = axis.inspection(location.x - inset, width: geometry.size.width - inset - 5,
                                                       range: range, gap: gap, date: date)
                        switch resolved {
                        case .live: next = .live
                        case .unobserved(let target): next = .unobserved(target)
                        case .historical(let time, _): next = .historical(time, time)
                        }
                    } else {
                        next = .live
                    }
                    pointerInspection = next
                    guard !pinned else { return }
                    model.inspect(next)
                }
                .onTapGesture {
                    guard !battery else { return }
                    model.togglePin(pointerInspection)
                }
                .overlay { status.overlay }
            }
            axis.labels.opacity(samples.hasScale ? 1 : 0)
                .padding(.leading, inset)
                .padding(.trailing, 5)
        }
    }

    private func key(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Capsule().fill(color).frame(width: 12, height: 3)
            Text(title)
        }
    }
}
