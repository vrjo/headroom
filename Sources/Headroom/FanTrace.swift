import SwiftUI

struct FanTrace: View {
    let points: [FanReading]
    let historyPointInterval: TimeInterval
    @Binding var hoverIndex: Int?
    let marker: Int?
    let pinned: Bool
    let togglePin: (Int?) -> Void

    static let secondColor = Color(red: 0.79, green: 0.68, blue: 1)

    static func gap(for interval: TimeInterval) -> TimeInterval { max(8, 3 * interval) }

    var body: some View {
        let now = points.last?.time ?? Date()
        let axis = ChartAxis(first: points.first?.time ?? now, last: now)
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
                        let label = Text(String(level)).font(.system(size: 9).monospacedDigit())
                            .foregroundColor(Nebula.body)
                        context.draw(label, at: CGPoint(x: -6, y: y(level)), anchor: .trailing)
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
                            if reading.breakBefore || (i > 0 && reading.time.timeIntervalSince(points[i - 1].time) > gap) {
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
                    guard !pinned else { return }
                    var selection: Int?
                    if case .active(let location) = phase {
                        let x = location.x - 34
                        let width = geometry.size.width - 39
                        if let i = axis.nearest(x, width: width, range: points.indices, gap: gap,
                                                date: { points[$0].time }) {
                            let dx = x - axis.x(points[i].time, width: width)
                            let right = dx < 0 ? i : i + 1
                            if abs(dx) <= 4 || !points.indices.contains(right) || !points[right].breakBefore {
                                selection = i
                            }
                        }
                    }
                    if selection != hoverIndex { hoverIndex = selection }
                }
                .onTapGesture { togglePin(hoverIndex) }
                .overlay {
                    if peak == nil {
                        Text("No fan readings yet").font(.system(size: 12))
                            .foregroundStyle(Nebula.ink).padding(6).background(Nebula.label, in: Capsule())
                            .allowsHitTesting(false)
                    }
                }
            }
            axis.labels.opacity(points.isEmpty ? 0 : 1).padding(.leading, 34).padding(.trailing, 5)
        }
    }
}
