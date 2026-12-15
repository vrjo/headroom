import SwiftUI

struct FanTrace: View {
    let points: [FanReading]
    let threshold: Int
    static let secondColor = Color(red: 0.79, green: 0.68, blue: 1)

    var body: some View {
        let now = points.last?.time ?? Date()
        let axis = ChartAxis(first: points.first?.time ?? now, last: now)
        let peak = max(threshold, points.compactMap(\.peak).max() ?? 0)
        let top = CGFloat((peak / 1000 + 1) * 1000)
        VStack(spacing: 6) {
            Canvas { context, size in
                let width = size.width - 39
                let height = size.height - 14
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
                let warningY = y(threshold)
                context.fill(Path(CGRect(x: 0, y: 0, width: width, height: warningY)),
                             with: .color(Nebula.alert.opacity(0.05)))
                var warning = Path()
                warning.move(to: CGPoint(x: 0, y: warningY))
                warning.addLine(to: CGPoint(x: width, y: warningY))
                context.stroke(warning, with: .color(Nebula.alert.opacity(0.8)),
                               style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                for second in [false, true] {
                    let color = second ? Self.secondColor : Nebula.pClusterCurve
                    var line = Path(), fill = Path()
                    var previous: Date?, last: CGPoint?
                    func finish() {
                        guard let point = last else { return }
                        fill.addLine(to: CGPoint(x: point.x, y: height))
                        fill.closeSubpath()
                        ChartAxis.dot(point, color: color, in: &context)
                        last = nil
                    }
                    for reading in points {
                        guard let speed = second ? reading.second : reading.first else { finish(); continue }
                        if let previous, reading.time.timeIntervalSince(previous) > 5 { finish() }
                        let point = CGPoint(x: axis.x(reading.time, width: width), y: y(speed))
                        if last == nil {
                            line.move(to: point)
                            fill.move(to: CGPoint(x: point.x, y: height))
                        } else { line.addLine(to: point) }
                        fill.addLine(to: point)
                        previous = reading.time
                        last = point
                    }
                    finish()
                    context.fill(fill, with: .linearGradient(
                        Gradient(colors: [color.opacity(0.25), color.opacity(0.015)]),
                        startPoint: .zero, endPoint: CGPoint(x: 0, y: height)))
                    context.stroke(line, with: .color(color),
                                   style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round,
                                                      dash: second ? [5, 5] : []))
                }
            }
            .overlay {
                if points.last?.peak == nil {
                    Text("Fan speeds unavailable").font(.system(size: 12))
                        .foregroundStyle(Nebula.ink).padding(6).background(Nebula.label, in: Capsule())
                }
            }
            axis.labels.padding(.leading, 34).padding(.trailing, 5)
        }
    }
}
