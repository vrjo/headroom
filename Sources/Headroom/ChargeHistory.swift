import Foundation

/// Independent of the selected RAM window. A steady level needs one observation
/// every five minutes. Changes are kept as they happen, without another timer.
struct ChargeHistory {
    struct Point: Codable, Equatable {
        let t: TimeInterval   // Unix seconds, also used by the one-time system import
        let p: Double
        var date: Date { Date(timeIntervalSince1970: t) }
    }

    static let maxCount = 4096
    static let retention: TimeInterval = 14 * 86400
    static let gap: TimeInterval = 25 * 60
    private(set) var points: [Point] = []
    private(set) var start = 0
    private var dirty = false

    var floor: Double {
        let minimum = points[start...].reduce(100.0) { min($0, $1.p) }
        return max(0, min(80, ((minimum - 2) / 10).rounded(.down) * 10))
    }

    mutating func restore(file: URL, history: [MemorySample], now: Date = Date()) {
        let stored = (try? Data(contentsOf: file)).flatMap {
            try? JSONDecoder().decode([Point].self, from: $0)
        } ?? []
        let until = now.timeIntervalSince1970
        let seed = history.compactMap { sample in
            sample.batteryPercent.map { Point(t: sample.time.timeIntervalSince1970, p: $0) }
        }
        let merged = (stored + seed).filter { $0.t <= until && $0.t >= until - Self.retention }
            .sorted { $0.t < $1.t }
        for point in merged { append(point) }
        trim(until)
        dirty = points != stored
    }

    mutating func record(_ percent: Double?, at date: Date) {
        guard let percent else { return }
        let point = Point(t: date.timeIntervalSince1970, p: percent)
        if let last = points.last, last.t > point.t {
            points.removeAll { $0.t > point.t }
            dirty = true
            trim(point.t)
        }
        guard append(point) else { return }
        trim(point.t)
        dirty = true
    }

    @discardableResult
    private mutating func append(_ point: Point) -> Bool {
        guard (0...100).contains(point.p), point.t.isFinite else { return false }
        if let last = points.last {
            guard point.t > last.t, point.p != last.p || point.t - last.t >= 300 else { return false }
        }
        points.append(point)
        return true
    }

    private mutating func trim(_ now: TimeInterval) {
        let expired = points.prefix { $0.t < now - Self.retention }.count
        points.removeFirst(max(expired, points.count - Self.maxCount))
        // Work backwards through up to three charge/discharge pairs. Small top-ups
        // near the charge limit shouldn't evict a complete excursion.
        start = 0
        guard let last = points.indices.last else { return }
        var high = last, low = last, direction = 0, legs = 0
        for i in points.indices.reversed() {
            if points[i].p > points[high].p { high = i }
            if points[i].p < points[low].p { low = i }
            guard points[high].p - points[low].p >= 4 else { continue }
            let next = high < low ? 1 : -1
            if direction != next {
                if legs == 6 { start = next == 1 ? low : high; return }
                legs += 1
                direction = next
            }
            if next == 1 { low = high } else { high = low }
        }
    }

    mutating func save(to file: URL) {
        guard dirty else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(points).write(to: file, options: .atomic)
            dirty = false
        } catch { /* Retry at the next ordinary persistence pass. */ }
    }
}
