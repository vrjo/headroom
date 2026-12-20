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

/// One slot per chart tick, shared by independently observed metrics.
/// No process handles, children, icons or persistence.
final class ActivityHistory {
    struct Row: Identifiable, Equatable {
        let id: String
        let name: String
        /// CPU percent, GPU queue nanoseconds, or attributed watts.
        let value: Double
    }

    private struct Slot {
        let time: Date
        var cpu: [Row]?
        var gpu: [Row]?
        var power: [Row]?
    }

    static let capacity = 450
    static let limit = 5
    private var slots = [Slot?](repeating: nil, count: capacity)
    private var head = 0
    private(set) var count = 0

    private func index(_ offset: Int) -> Int { (head + offset) % Self.capacity }

    /// Supply only fresh observations. An observed idle list is distinct from nil.
    func record(at time: Date, cpu: [AppGroup]? = nil, gpu: GPUActivitySnapshot? = nil,
                power: ProcessPowerSnapshot? = nil) {
        guard time.timeIntervalSinceReferenceDate.isFinite else { return }
        let i = advance(to: time)
        if let cpu {
            slots[i]?.cpu = topRows(cpu.lazy.map { Row(id: $0.id, name: $0.name, value: $0.cpu) })
        }
        if let gpu, gpu.status == .ready {
            slots[i]?.gpu = topRows(gpu.groups.lazy.map {
                Row(id: $0.id, name: $0.name, value: Double($0.gpuTimeNS))
            })
        }
        if let power, power.status == .ready {
            slots[i]?.power = topRows(power.rows.lazy.map {
                Row(id: $0.groupID, name: $0.name, value: $0.watts)
            })
        }
    }

    func record(_ groups: some Sequence<Row>, for metric: Metric, at time: Date) {
        guard time.timeIntervalSinceReferenceDate.isFinite,
              metric == .cpu || metric == .gpu || metric == .energy else { return }
        let i = advance(to: time)
        let top = topRows(groups)
        switch metric {
        case .cpu: slots[i]?.cpu = top
        case .gpu: slots[i]?.gpu = top
        case .energy: slots[i]?.power = top
        default: break
        }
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

    private func advance(to time: Date) -> Int {
        // Like TimelineRecorder, discard future samples after a clock rollback.
        while count > 0, let last = slots[index(count - 1)], last.time > time {
            count -= 1
            slots[index(count)] = nil
        }
        if count == 0 || slots[index(count - 1)]?.time != time {
            if count == Self.capacity {
                head = index(1)
                count -= 1
            }
            slots[index(count)] = Slot(time: time)
            count += 1
        }
        return index(count - 1)
    }

    func inspection(for metric: Metric, at time: Date?) -> Inspection<[Row]> {
        guard let time else { return .live }
        guard let rows = rows(for: metric, at: time) else { return .unobserved(time) }
        return .historical(time, rows)
    }

    func rows(for metric: Metric, at time: Date) -> [Row]? {
        guard let offset = ChartAxis.index(at: time, range: 0..<count, date: {
            // The logical range contains only initialized slots.
            slots[index($0)]!.time
        }), let slot = slots[index(offset)] else { return nil }
        switch metric {
        case .cpu: return slot.cpu
        case .gpu: return slot.gpu
        case .energy: return slot.power
        default: return nil
        }
    }
}
