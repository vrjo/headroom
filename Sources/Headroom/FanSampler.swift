import Foundation

struct FanReading: Equatable {
    let time: Date
    let first: Int?
    let second: Int?
    var expectedFanCount: Int? = nil
    var breakBefore = false

    var peak: Int? { [first, second].compactMap { $0 }.max() }

    var readout: FanReadout? {
        guard expectedFanCount != 0 else { return nil }
        let complete = first != nil && (expectedFanCount == 1 || (expectedFanCount == 2 && second != nil))
        guard let peak else { return .unavailable }
        if peak == 0 { return complete ? .off : .unavailable }
        return .running(rpm: peak, partial: !complete)
    }

    static func label(_ rpm: Int?) -> String {
        guard let rpm else { return "—" }
        return rpm == 0 ? "Off" : String(rpm)
    }
}

enum FanReadout: Equatable {
    case off
    case running(rpm: Int, partial: Bool)
    case unavailable

    var text: String {
        switch self {
        case .off: return "Off"
        case .running(let rpm, _): return String(rpm)
        case .unavailable: return "—"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .off: return "Fans off"
        case .running(let rpm, let partial):
            return partial ? "Highest available fan speed · \(rpm) rpm · Partial readings"
                           : "Fastest fan · \(rpm) rpm"
        case .unavailable: return "Fan speed unavailable"
        }
    }
}

/// Only FNum and the first two physical tachometers. Unknown counts can
/// yield useful speeds, but cannot establish that every fan is stopped.
final class FanTachometers {
    private struct Discovery<Value> {
        var value: Value?
        private var retryAt: Date?
        private var delay: TimeInterval = 2

        func retryDue(at time: Date) -> Bool {
            guard let retryAt, value == nil else { return false }
            let remaining = retryAt.timeIntervalSince(time)
            return remaining <= 0 || remaining > 60
        }

        mutating func get(at time: Date, read: () -> Value?) -> Value? {
            if let value { return value }
            guard retryAt == nil || retryDue(at: time) else { return nil }
            value = read()
            if value == nil {
                retryAt = time.addingTimeInterval(delay)
                delay = min(60, delay * 2)
            }
            return value
        }
    }

    private let makeReader: () -> SMCReader
    private var reader: SMCReader
    private var count = Discovery<Int>()
    private var channels = [Discovery<SMCReader.Info>(), Discovery<SMCReader.Info>()]
    private var failures = 0

    init(makeReader: @escaping () -> SMCReader = { SMCReader() }) {
        self.makeReader = makeReader
        reader = makeReader()
    }

    func reset() {
        reader = makeReader()
        count = Discovery()
        channels = [Discovery(), Discovery()]
        failures = 0
    }

    func refresh(at time: Date, current: FanReading?, historyDue: Bool, live: Bool) -> FanReading? {
        if let current, !historyDue {
            let age = time.timeIntervalSince(current.time)
            // Allow timer jitter so every second tick can refresh the display.
            guard age < 0 || (live && age >= 1.8) else { return nil }
        }
        return sample(at: time)
    }

    func sample(at time: Date = Date()) -> FanReading {
        // Retry a failed connection on the discovery schedule, including
        // connections that opened but never returned usable metadata.
        if count.retryDue(at: time), channels.allSatisfy({ $0.value == nil }) {
            reader = makeReader()
        }
        let reader = self.reader
        let expected = count.get(at: time) { reader.uint8("FNum").map(Int.init) }
        var attempted = false
        func speed(_ index: Int) -> Int? {
            if let expected, index >= expected { return nil }
            let key = "F\(index)Ac"
            let info = channels[index].get(at: time) {
                guard let info = reader.info(key) else { return nil }
                switch (info.type, info.size) {
                case ("flt ", 4), ("fpe2", 2): return info
                default: return nil
                }
            }
            guard let info else { return nil }
            attempted = true
            let raw = info.type == "flt " ? reader.float(key) : reader.fpe2(key, info: info)
            guard let raw, raw.isFinite, (0...20000).contains(raw) else { return nil }
            return raw == 0 ? 0 : max(1, Int(raw.rounded()))
        }
        let reading = FanReading(time: time, first: speed(0), second: speed(1), expectedFanCount: expected)
        if attempted {
            failures = reading.peak == nil ? failures + 1 : 0
            if failures >= 3 { reset() }
        }
        return reading
    }
}
