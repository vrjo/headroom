import Foundation

/// Only an explicit return to live mode can enable process actions.
enum Inspection<Value> {
    case live
    case historical(Date, Value)
    case unobserved(Date)

    var allowsQuit: Bool {
        if case .live = self { return true }
        return false
    }

    /// Keep a pin's timestamp even if its array index changes or expires.
    func resolve<T>(_ lookup: (Date) -> T?) -> Inspection<T> {
        switch self {
        case .live: return .live
        case .unobserved(let time): return .unobserved(time)
        case .historical(let time, _):
            guard let value = lookup(time) else { return .unobserved(time) }
            return .historical(time, value)
        }
    }
}

/// A break starts a new segment, including observations made at the boundary.
func crossesHistoryBreak(_ breaks: [Date], from a: Date, to b: Date) -> Bool {
    guard a != b, let boundary = breaks.last(where: { $0 <= max(a, b) }) else { return false }
    return boundary > min(a, b)
}

final class ActivityHistory {
    struct Row: Codable, Identifiable, Equatable {
        let id: String
        let name: String
        /// Whole-machine percent, GPU queue ms/s, or watts.
        let value: Double
    }

    struct Snapshot: Equatable {
        enum PowerMode: String, Codable, Equatable {
            case estimatedSystemAllocation, measuredCPUOnly
        }

        let requestedTime: Date
        let observedTime: Date
        var distance: TimeInterval { abs(observedTime.timeIntervalSince(requestedTime)) }
        let rows: [Row]
        let intervalSeconds: TimeInterval?
        let powerMode: PowerMode?
        var systemCPUOnly = false
    }

    private struct Observation: Codable {
        enum CPUCoverage: String, Codable { case systemOnly, combined }

        let rows: [Row]
        var intervalSeconds: TimeInterval?
        var powerMode: Snapshot.PowerMode?
        // Absent for regular CPU observations and existing schema-1 files.
        var cpuCoverage: CPUCoverage?
    }

    private struct Record: Codable {
        let time: Date
        var cpu: Observation?
        var gpu: Observation?
        var power: Observation?
    }

    private struct Store: Codable {
        let schemaVersion: Int
        let records: [Record]
        let breaks: [Date]

        init(records: [Record], breaks: [Date]) {
            schemaVersion = ActivityHistory.schemaVersion
            self.records = records
            self.breaks = breaks
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
            // A newer app may change even the top-level keys. Leave its file
            // in place instead of triggering HistoryFile's corruption recovery.
            guard schemaVersion == ActivityHistory.schemaVersion else {
                records = []
                breaks = []
                return
            }
            records = try values.decode([Record].self, forKey: .records)
            breaks = try values.decode([Date].self, forKey: .breaks)
        }
    }

    static let limit = 5
    private static let schemaVersion = 1
    private static let saveQueue = DispatchQueue(label: "headroom.activity.save", qos: .utility)
    private let fileURL: URL
    private var canSave = true
    private var records: [Record] = []
    private var breaks: [Date] = []
    private var lastTime: Date?
    private var lastRegularCPUTime: Date?
    // Keep unranked candidates only during the handover window. Persist just
    // the top five, even when a group spans both user and system processes.
    private var recentUserRows: [Date: [Row]] = [:]
    private var latestSystemRows: (time: Date, rows: [Row])?
    var count: Int { records.count }
    var minimumSpacing: TimeInterval = 8
    var window: TimeInterval = 3660 {
        didSet { prune(before: Date().addingTimeInterval(-window)) }
    }

    init(fileURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Headroom"
        self.fileURL = fileURL ?? support.appendingPathComponent(name, isDirectory: true)
            .appendingPathComponent("activity.json")
    }

    func load() {
        records = []
        breaks = []
        lastRegularCPUTime = nil
        recentUserRows.removeAll()
        latestSystemRows = nil
        lastTime = nil
        canSave = true
        do {
            if let store = try Self.saveQueue.sync(execute: { try HistoryFile.read(Store.self, from: fileURL) }) {
                if store.schemaVersion == Self.schemaVersion {
                    records = store.records.sorted { $0.time < $1.time }
                    breaks = store.breaks.sorted()
                } else {
                    canSave = false
                }
            }
        } catch {
            canSave = false
        }
        // The configured span is applied after loading. Preserve the longest span until then.
        let now = Date()
        records.removeAll { $0.time > now }
        breaks.removeAll { $0 > now }
        prune(before: now.addingTimeInterval(-(LeakRadar.hardLimit + 60)))
        recordBreak(at: now)
    }

    func save(synchronously: Bool = false) {
        guard canSave else { return }
        let store = Store(records: records, breaks: breaks)
        let url = fileURL
        let work = {
            guard let data = try? JSONEncoder().encode(store) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        if synchronously { Self.saveQueue.sync(execute: work) }
        else { Self.saveQueue.async(execute: work) }
    }

    private func prune(before cutoff: Date) {
        if let lastRegularCPUTime, lastRegularCPUTime < cutoff { self.lastRegularCPUTime = nil }
        if let first = records.first, first.time < cutoff { records.removeAll { $0.time < cutoff } }
        if let first = breaks.first, first < cutoff { breaks.removeAll { $0 < cutoff } }
    }

    func recordBreak(at time: Date = Date()) {
        guard time.timeIntervalSinceReferenceDate.isFinite else { return }
        if let lastTime, time < lastTime {
            handleClockRollback(to: time)
            return
        }
        // On launch load() has already pruned to the hard limit.
        if lastTime != nil { prune(before: time.addingTimeInterval(-window)) }
        insertBreak(at: time)
    }

    private func insertBreak(at time: Date) {
        if breaks.last != time { breaks.append(time) }
        lastRegularCPUTime = nil
        recentUserRows.removeAll()
        latestSystemRows = nil
        lastTime = time
    }

    func handleClockRollback(to time: Date) {
        guard time.timeIntervalSinceReferenceDate.isFinite else { return }
        records.removeAll { $0.time > time }
        breaks.removeAll { $0 > time }
        prune(before: time.addingTimeInterval(-window))
        insertBreak(at: time)
    }

    func recordScan(at time: Date, cpu: [Row]? = nil,
                    gpu: (rows: [Row], intervalSeconds: TimeInterval)? = nil,
                    power: (rows: [Row], intervalSeconds: TimeInterval?, mode: Snapshot.PowerMode)? = nil) {
        var record = Record(time: time)
        if let cpu { record.cpu = Observation(rows: cpu) }
        if let gpu, gpu.intervalSeconds.isFinite, gpu.intervalSeconds > 0 {
            record.gpu = Observation(rows: topRows(gpu.rows), intervalSeconds: gpu.intervalSeconds)
        }
        if let power {
            record.power = Observation(rows: topRows(power.rows),
                                       intervalSeconds: power.intervalSeconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
                                       powerMode: power.mode)
        }
        append(record)
    }

    /// A delayed worker result is never evidence that the wall clock rolled back.
    func recordSystemCPU(at observedAt: Date, rows: [Row], now: Date) -> Bool {
        let latest = max(lastTime ?? now, now)
        guard observedAt.timeIntervalSinceReferenceDate.isFinite, now.timeIntervalSinceReferenceDate.isFinite,
              observedAt <= now, latest.timeIntervalSince(observedAt) <= window,
              !crossesHistoryBreak(breaks, from: observedAt, to: latest) else { return false }

        prune(before: latest.addingTimeInterval(-window))
        let index = ChartAxis.lowerBound(observedAt, range: records.indices) { records[$0].time }
        if index == records.endIndex || records[index].time != observedAt {
            records.insert(Record(time: observedAt), at: index)
        }
        guard records[index].cpu?.cpuCoverage == nil else { return false }
        if let user = recentUserRows.removeValue(forKey: observedAt) ?? records[index].cpu?.rows {
            records[index].cpu = combinedCPU(user: user, system: rows)
        } else {
            records[index].cpu = Observation(rows: topRows(rows), cpuCoverage: .systemOnly)
        }
        if observedAt >= (lastTime ?? observedAt) {
            latestSystemRows = (observedAt, rows)
            lastTime = observedAt
        }
        return true
    }

    private func combinedCPU(user: [Row], system: [Row]) -> Observation {
        var indices: [String: Int] = [:]
        var combined: [Row] = []
        for row in user + system where row.value.isFinite && row.value >= 0 {
            if let index = indices[row.id] {
                let previous = combined[index]
                combined[index] = Row(id: row.id, name: previous.name, value: min(100, previous.value + row.value))
            } else {
                indices[row.id] = combined.count
                combined.append(row)
            }
        }
        return Observation(rows: topRows(combined), cpuCoverage: .combined)
    }

    private func append(_ scan: Record) {
        let time = scan.time
        guard time.timeIntervalSinceReferenceDate.isFinite else { return }
        if let lastTime, time < lastTime { handleClockRollback(to: time) }
        lastTime = time
        prune(before: time.addingTimeInterval(-window))
        let cutoff = time.addingTimeInterval(-min(window, SystemCPUObservation.backgroundHandover))
        recentUserRows = recentUserRows.filter { $0.key >= cutoff }
        if latestSystemRows?.time != time { latestSystemRows = nil }

        var record = records.last?.time == time ? records.removeLast() : Record(time: time)
        if let user = scan.cpu?.rows {
            // A coincident system measurement can use even a skipped user scan.
            // Only a regular CPU tick advances the spacing schedule.
            let due = lastRegularCPUTime.map { time == $0 || time.timeIntervalSince($0) >= minimumSpacing } ?? true
            if due { lastRegularCPUTime = time }
            if let latestSystemRows {
                record.cpu = combinedCPU(user: user, system: latestSystemRows.rows)
            } else {
                recentUserRows[time] = !due || user.count > Self.limit ? user : nil
                if due { record.cpu = Observation(rows: topRows(user)) }
            }
        }
        for key in [\Record.gpu, \Record.power] {
            guard let observation = scan[keyPath: key] else { continue }
            if record[keyPath: key] == nil,
               let previous = records.last(where: { $0[keyPath: key] != nil }),
               time.timeIntervalSince(previous.time) < minimumSpacing,
               !crossesHistoryBreak(breaks, from: previous.time, to: time) { continue }
            record[keyPath: key] = observation
        }
        if record.cpu != nil || record.gpu != nil || record.power != nil { records.append(record) }
    }

    /// Convert into stable units before dropping the live process identities.
    func record(at time: Date, cpu: [AppGroup]? = nil, gpu: GPUActivitySnapshot? = nil,
                power: ProcessPowerSnapshot? = nil) {
        recordScan(at: time, cpuGroups: cpu, gpu: gpu, power: power,
                   coreCount: ProcessInfo.processInfo.activeProcessorCount)
    }

    func recordScan(at time: Date, cpuGroups cpu: [AppGroup]?, gpu: GPUActivitySnapshot?,
                    power: ProcessPowerSnapshot?, coreCount: Int) {
        let cpuRows = cpu?.compactMap { group -> Row? in
            let percent = group.cpu
            guard percent.isFinite, percent >= 0 else { return nil }
            return Row(id: group.id, name: group.name, value: LoadScale.machine(percent, cores: coreCount))
        }
        var gpuRows: ([Row], TimeInterval)?
        if let gpu, gpu.status == .ready, let interval = gpu.intervalSeconds, interval.isFinite, interval > 0 {
            gpuRows = (gpu.groups.map {
                Row(id: $0.id, name: $0.name, value: Double($0.gpuTimeNS) / 1e6 / interval)
            }, interval)
        }
        var powerRows: ([Row], TimeInterval?, Snapshot.PowerMode)?
        if let power, power.status == .ready {
            powerRows = (power.rows.map { Row(id: $0.groupID, name: $0.name, value: $0.watts) },
                         power.measuredIntervalSeconds,
                         power.systemTotalWatts == nil ? .measuredCPUOnly : .estimatedSystemAllocation)
        }
        recordScan(at: time, cpu: cpuRows, gpu: gpuRows, power: powerRows)
    }

    /// Legacy input already expressed in display units.
    func record(_ groups: some Sequence<Row>, for metric: Metric, at time: Date) {
        var record = Record(time: time)
        switch metric {
        case .cpu: record.cpu = Observation(rows: Array(groups))
        case .gpu: record.gpu = Observation(rows: topRows(groups))
        case .energy: record.power = Observation(rows: topRows(groups))
        default: return
        }
        append(record)
    }

    private func topRows(_ groups: some Sequence<Row>) -> [Row] {
        var top: [Row] = []
        for row in groups where row.value.isFinite && row.value >= 0 {
            let rank = top.firstIndex { $0.value < row.value } ?? top.count
            guard rank < Self.limit else { continue }
            if top.count == Self.limit { top.removeLast() }
            top.insert(row, at: rank)
        }
        return top
    }

    func snapshot(for metric: Metric, at requestedTime: Date, maxDistance: TimeInterval = 35) -> Snapshot? {
        let key: KeyPath<Record, Observation?>
        switch metric {
        case .cpu: key = \.cpu
        case .gpu: key = \.gpu
        case .energy: key = \.power
        default: return nil
        }
        var nearest: Snapshot?
        guard maxDistance >= 0 else { return nil }
        let start = ChartAxis.lowerBound(requestedTime.addingTimeInterval(-maxDistance),
                                         range: records.indices) { records[$0].time }
        for record in records[start...] {
            let offset = record.time.timeIntervalSince(requestedTime)
            if offset > maxDistance { break }
            guard abs(offset) <= maxDistance, let observation = record[keyPath: key],
                  abs(offset) < (nearest?.distance ?? .infinity) else { continue }
            nearest = Snapshot(requestedTime: requestedTime, observedTime: record.time, rows: observation.rows,
                               intervalSeconds: observation.intervalSeconds, powerMode: observation.powerMode,
                               systemCPUOnly: observation.cpuCoverage == .systemOnly)
        }
        guard let nearest, !crossesHistoryBreak(breaks, from: requestedTime, to: nearest.observedTime) else {
            return nil
        }
        return nearest
    }

    func inspectionSnapshot(for metric: Metric, at time: Date?, maxDistance: TimeInterval = 35) -> Inspection<Snapshot> {
        guard let time else { return .live }
        guard let value = snapshot(for: metric, at: time, maxDistance: maxDistance) else { return .unobserved(time) }
        return .historical(time, value)
    }

    func inspection(for metric: Metric, at time: Date?) -> Inspection<[Row]> {
        guard let time else { return .live }
        guard let rows = rows(for: metric, at: time) else { return .unobserved(time) }
        return .historical(time, rows)
    }

    func rows(for metric: Metric, at time: Date) -> [Row]? {
        snapshot(for: metric, at: time, maxDistance: 0)?.rows
    }
}
