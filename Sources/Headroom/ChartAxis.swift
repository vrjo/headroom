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
        let a = Self.lowerBound(target, range: range, date: date)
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

extension ChartAxis {
    /// Resolve a pointer once against the plotted series. Preserve a miss as a
    /// gap, so moving through a sleep interval never switches back to live.
    func inspection(_ x: CGFloat?, width: CGFloat, range: Range<Int>, gap: TimeInterval,
                    date: (Int) -> Date) -> Inspection<Int> {
        guard let x else { return .live }
        guard width.isFinite, width > 0, x.isFinite, duration >= 0 else {
            return .unobserved(first)
        }
        let target = first.addingTimeInterval(duration * x / width)
        guard (0...width).contains(x),
              let i = nearest(x, width: width, range: range, gap: gap, date: date) else {
            return .unobserved(target)
        }
        let time = date(i)
        let distance = abs(time.timeIntervalSince(target))
        guard time >= first, time <= last,
              distance <= gap || distance * width <= duration * 4 else {
            return .unobserved(target)
        }
        return .historical(time, i)
    }

    /// Rebind held timestamps to any sorted chart series without snapping to a neighbor.
    static func index(at time: Date, range: Range<Int>, date: (Int) -> Date) -> Int? {
        let i = lowerBound(time, range: range, date: date)
        return i < range.upperBound && date(i) == time ? i : nil
    }

    static func lowerBound(_ time: Date, range: Range<Int>, date: (Int) -> Date) -> Int {
        var low = range.lowerBound, high = range.upperBound
        while low < high {
            let mid = low + (high - low) / 2
            if date(mid) < time { low = mid + 1 } else { high = mid }
        }
        return low
    }
}
