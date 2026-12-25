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
    static func time(_ date: Date) -> String { precise.string(from: date) }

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
    /// The latest row defines the window even when a sensor last reported earlier.
    init(endingAt end: Date, span: TimeInterval) {
        self.init(first: end.addingTimeInterval(-span), last: end)
    }

    /// The pointer selects a recording time. Only a recording break is a
    /// shared gap. MonitorModel.chartInspection handles individual sensors.
    func inspection(_ x: CGFloat?, width: CGFloat, range: Range<Int>, gap: TimeInterval,
                    restart: (Int) -> Bool = { _ in false },
                    date: (Int) -> Date) -> Inspection<Int> {
        guard let x else { return .live }
        guard width.isFinite, width > 0, x.isFinite, duration.isFinite, duration >= 0 else {
            return .unobserved(first)
        }
        // The drawing insets never represent time outside the labeled window.
        let position = min(width, max(0, x))
        let target = first.addingTimeInterval(duration * position / width)
        guard !range.isEmpty else { return .unobserved(target) }
        let right = Self.lowerBound(target, range: range, date: date)
        let left = right - 1
        let index: Int
        if right == range.lowerBound { index = right }
        else if right == range.upperBound { index = left }
        else {
            index = target.timeIntervalSince(date(left)) < date(right).timeIntervalSince(target) ? left : right
        }
        let time = date(index)
        guard time >= first, time <= last else { return .unobserved(target) }
        // A dot can land between pixels. Restrict its hit area inside a
        // narrow break so even a subpixel gap retains an unobserved center.
        let distance = abs(self.x(time, width: width) - position)
        if range.contains(left), range.contains(right) {
            if Self.breaksLine(from: date(left), to: date(right), gap: gap, restart: restart(right)) {
                let separation = self.x(date(right), width: width) - self.x(date(left), width: width)
                if distance > min(0.5, separation / 4) { return .unobserved(target) }
            }
        } else if distance > 0.5 {
            return .unobserved(target)
        }
        return .historical(time, index)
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

enum ChartEmptyState: Equatable {
    case hardwareUnavailable
    case sensorNotResponding
    case collectingFirst
    case buildingHistory(currentValue: String?)
    case ready

    static func resolve(sampleCount: Int, currentValue: String? = nil,
                        hardwareUnavailable: Bool = false, missedIntervals: Int = 0) -> Self {
        if hardwareUnavailable { return .hardwareUnavailable }
        if missedIntervals >= 3 { return .sensorNotResponding }
        if sampleCount == 0 { return .collectingFirst }
        if sampleCount == 1 { return .buildingHistory(currentValue: currentValue) }
        return .ready
    }

    var message: String? {
        switch self {
        case .hardwareUnavailable: return "Not available on this Mac"
        case .sensorNotResponding: return "Sensor not responding"
        case .collectingFirst: return "Live · collecting first reading"
        case .buildingHistory: return "Building history"
        case .ready: return nil
        }
    }

    @ViewBuilder var overlay: some View {
        if let message {
            VStack(spacing: 3) {
                if case .buildingHistory(let value?) = self {
                    Text(value).monospacedDigit().foregroundStyle(Nebula.ink)
                }
                Text(message)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Nebula.body)
            .padding(6)
            .background(Nebula.label, in: RoundedRectangle(cornerRadius: 8))
            .allowsHitTesting(false)
        }
    }
}

/// A history row can contain values for other metrics only. Stop looking
/// after the second usable row, regardless of the size of the time window.
struct ChartSamples {
    let singleIndex: Int?
    let hasScale: Bool

    init(_ range: Range<Int>, valid: (Int) -> Bool) {
        let first = range.first(where: valid)
        hasScale = first != nil
        if let first, !((first + 1)..<range.upperBound).contains(where: valid) {
            singleIndex = first
        } else {
            singleIndex = nil
        }
    }

    func status(_ tracker: SensorAvailabilityTracker, metric: Metric,
                format: (Int) -> String?) -> ChartEmptyState {
        tracker.state(for: metric, sampleCount: singleIndex != nil ? 1 : hasScale ? 2 : 0,
                      currentValue: singleIndex.flatMap(format))
    }
}

extension ChartAxis {
    static func breaksLine(from previous: Date, to next: Date, gap: TimeInterval,
                           restart: Bool = false) -> Bool {
        restart || next.timeIntervalSince(previous) > gap
    }
}

extension View {
    /// Resolve clicks from their own local coordinates, even without a prior
    /// hover or after an intervening sample moved the plot under the pointer.
    func chartPointer(pinned: Bool, hit: @escaping (CGFloat) -> Inspection<Int>,
                      hover: @escaping (Inspection<Date>) -> Void,
                      tap: @escaping (Inspection<Date>) -> Void) -> some View {
        contentShape(Rectangle())
            .onContinuousHover { phase in
                guard !pinned else { return }
                if case .active(let location) = phase {
                    hover(hit(location.x).resolve { $0 })
                } else {
                    hover(.live)
                }
            }
            .onTapGesture(coordinateSpace: .local) { location in
                tap(hit(location.x).resolve { $0 })
            }
    }
}
