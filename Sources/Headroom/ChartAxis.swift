import SwiftUI

/// The plot, its clock and hit testing use exactly the same time range.
struct ChartAxis {
    var first: Date
    var last: Date
    var duration: TimeInterval { last.timeIntervalSince(first) }

    func x(_ date: Date, width: CGFloat) -> CGFloat {
        duration > 0 ? width * date.timeIntervalSince(first) / duration : width
    }

    func nearest(_ x: CGFloat, width: CGFloat, range: Range<Int>, gap: TimeInterval,
                 date: (Int) -> Date) -> Int? {
        guard width > 0, !range.isEmpty else { return nil }
        let target = first.addingTimeInterval(duration * x / width)
        var a = range.lowerBound, b = range.upperBound
        while a < b {
            let m = a + (b - a) / 2
            if date(m) < target { a = m + 1 } else { b = m }
        }
        if a == range.lowerBound { return a }
        if a == range.upperBound { return a - 1 }
        let left = target.timeIntervalSince(date(a - 1))
        let right = date(a).timeIntervalSince(target)
        if left + right > gap, min(left, right) * width > duration * 4 { return nil }
        return left < right ? a - 1 : a
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    private static let precise: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd MMM · HH:mm"
        return f
    }()

    static func stamp(_ date: Date) -> String { day.string(from: date) }

    var labels: some View {
        let format = duration < 300 ? Self.precise :
            (Calendar.current.isDate(first, inSameDayAs: last) ? Self.clock : Self.day)
        return HStack(spacing: 0) {
            if duration > 0 {
                Text(format.string(from: first))
                Spacer()
                Text(format.string(from: first.addingTimeInterval(duration / 2)))
            }
            Spacer()
            Text(format.string(from: last))
        }
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .foregroundStyle(Nebula.body)
        .frame(height: 13)
    }

    static func dot(_ at: CGPoint, color: Color, in context: inout GraphicsContext) {
        for (r, c): (CGFloat, Color) in [(5, color.opacity(0.20)), (3, Nebula.void), (2.2, color)] {
            context.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)),
                         with: .color(c))
        }
    }
}
