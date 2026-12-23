import Foundation

/// Independent of the selected RAM window. A steady level needs one observation
/// every five minutes. Changes are kept as they happen, without another timer.
struct ChargeHistory {
    struct Point: Codable, Equatable {
        let t: TimeInterval   // Unix seconds, also used by the one-time system import
        let p: Double
        var date: Date { Date(timeIntervalSince1970: t) }
    }

    private struct Store: Codable {
        let points: [Point]
        let breaks: [Date]

        init(points: [Point] = [], breaks: [Date] = []) {
            self.points = points
            self.breaks = breaks
        }

        init(from decoder: Decoder) throws {
            if (try? decoder.unkeyedContainer()) != nil {
                self.init(points: try [Point](from: decoder))
            } else {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                self.init(points: try fields.decode([Point].self, forKey: .points),
                          breaks: try fields.decode([Date].self, forKey: .breaks))
            }
        }
    }

    private(set) var breaks: [Date] = []
    static let maxCount = 4096
    static let retention: TimeInterval = 14 * 86400
    static let gap: TimeInterval = 25 * 60
    private(set) var points: [Point] = []
    private(set) var start = 0
    private var dirty = false
    private var protectedFile: URL?

    func slice(_ span: BatteryHistorySpan = .default, endingAt end: Date) -> ArraySlice<Point> {
        let axis = span.axis(endingAt: end)
        let lower = ChartAxis.lowerBound(axis.first, range: points.indices) { points[$0].date }
        let upper = ChartAxis.lowerBound(end, range: lower..<points.count) { points[$0].date }
        let includeEnd = upper < points.count && points[upper].date == end
        return points[lower..<(includeEnd ? upper + 1 : upper)]
    }

    var floor: Double { Self.floor(for: points[start...]) }

    static func floor(for slice: ArraySlice<Point>) -> Double {
        let minimum = slice.reduce(100.0) { min($0, $1.p) }
        return max(0, min(80, ((minimum - 2) / 10).rounded(.down) * 10))
    }

    mutating func restore(file: URL, history: [MemorySample], now: Date = Date()) {
        let stored: Store
        do {
            stored = try HistoryFile.read(Store.self, from: file) ?? Store()
            protectedFile = nil
        } catch {
            protectedFile = file
            stored = Store()
        }
        points.removeAll()
        let until = now.timeIntervalSince1970
        let seed = history.compactMap { sample in
            sample.batteryPercent.map { Point(t: sample.time.timeIntervalSince1970, p: $0) }
        }
        let merged = (stored.points + seed).filter { $0.t <= until && $0.t >= until - Self.retention }
            .sorted { $0.t < $1.t }
        for point in merged { append(point) }
        let imported = history.filter(\.startsChartSegment).map(\.time)
        breaks = Set(stored.breaks + imported).sorted()
        trim(until)
        dirty = points != stored.points || breaks != stored.breaks
    }

    mutating func recordBreak(at time: Date) {
        points.removeAll { $0.date > time }
        breaks.removeAll { $0 >= time }
        breaks.append(time)
        trim(time.timeIntervalSince1970)
        dirty = true
    }

    mutating func record(_ percent: Double?, at date: Date) {
        guard let percent else { return }
        let point = Point(t: date.timeIntervalSince1970, p: percent)
        if (points.last?.t ?? -.infinity) > point.t || (breaks.last ?? .distantPast) > date {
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
        let lower = points.first?.t ?? now - Self.retention
        breaks.removeAll { $0.timeIntervalSince1970 < lower || $0.timeIntervalSince1970 > now }
        if breaks.count > Self.maxCount { breaks.removeFirst(breaks.count - Self.maxCount) }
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
        guard dirty, protectedFile != file else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            let data = try breaks.isEmpty ? encoder.encode(points)
                : encoder.encode(Store(points: points, breaks: breaks))
            try data.write(to: file, options: .atomic)
            dirty = false
        } catch { /* Retry at the next ordinary persistence pass. */ }
    }
}

enum BatteryHistorySpan: Int, CaseIterable, Identifiable {
    case hours12 = 12, hours24 = 24, days3 = 72, days7 = 168

    static let `default` = Self.days3
    var id: Int { rawValue }
    var seconds: TimeInterval { Double(rawValue) * 3600 }
    var label: String { rawValue <= 24 ? "\(rawValue)h" : "\(rawValue / 24)d" }

    func axis(endingAt end: Date) -> ChartAxis {
        ChartAxis(first: end.addingTimeInterval(-seconds), last: end)
    }
}

/// A missing file is normal. Any other I/O error must inhibit replacement
/// until the original has been read or successfully moved aside.
struct HistoryFile {
    private let url: URL
    private var canReplace = false

    init(_ url: URL) { self.url = url }

    mutating func load<T: Decodable>(_ type: T.Type) -> T? {
        do {
            let value = try Self.read(type, from: url)
            canReplace = true
            return value
        } catch {
            canReplace = false
            return nil
        }
    }

    func save<T: Encodable>(_ value: T) {
        guard canReplace, let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    static func read<T: Decodable>(_ type: T.Type, from file: URL) throws -> T? {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            let manager = FileManager.default
            var backup = file.appendingPathExtension("corrupt")
            if manager.fileExists(atPath: backup.path) {
                backup = backup.appendingPathExtension(UUID().uuidString)
            }
            try manager.moveItem(at: file, to: backup)
            return nil
        }
    }
}
