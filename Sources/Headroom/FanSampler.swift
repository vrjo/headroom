import Foundation

enum FanControlPolicy { case readOnlyAutoManaged }

/// A writable mode or target is never evidence of a safe automatic floor.
/// Static key metadata alone cannot verify Apple's thermal ramp.
enum FanControlSafetyGate {
    static func supportsSafeAutoFloor(minimum: SMCReader.Info?, autoMode: Bool?,
                                      verifiedAppleRamp: Bool = false) -> Bool {
        minimum?.isWritable == true && autoMode == true && verifiedAppleRamp
    }

    static let controlPolicy: FanControlPolicy = .readOnlyAutoManaged
}

/// One physical channel, captured at discovery. Missing endpoints never borrow
/// values from the other fan. The mode is a snapshot, not a control setting.
struct FanCapabilities: Equatable {
    let minRPM: Int?
    let maxRPM: Int?
    let autoMode: Bool?
    let supportsSafeAutoFloor: Bool
    private let hasModeKey: Bool
    var controlPolicy: FanControlPolicy { FanControlSafetyGate.controlPolicy }

    init(reader: SMCReader, index: Int) {
        let prefix = "F\(index)"
        let minimum = reader.rpmInfo(prefix + "Mn")
        let maximum = reader.rpmInfo(prefix + "Mx")
        let low = minimum.flatMap { reader.rpm(prefix + "Mn", info: $0) }
        let high = maximum.flatMap { reader.rpm(prefix + "Mx", info: $0) }
        if let low, let high, low < high {
            minRPM = low
            maxRPM = high
        } else {
            minRPM = nil
            maxRPM = nil
        }
        let rawMode = reader.uint8(prefix + "md")
        hasModeKey = rawMode != nil
        autoMode = Self.decodeAutoMode(rawMode)
        supportsSafeAutoFloor = FanControlSafetyGate.supportsSafeAutoFloor(
            minimum: minimum, autoMode: autoMode)
    }

    private init(minRPM: Int?, maxRPM: Int?, autoMode: Bool?, supportsSafeAutoFloor: Bool, hasModeKey: Bool) {
        self.minRPM = minRPM
        self.maxRPM = maxRPM
        self.autoMode = autoMode
        self.supportsSafeAutoFloor = supportsSafeAutoFloor
        self.hasModeKey = hasModeKey
    }

    private static func decodeAutoMode(_ raw: UInt8?) -> Bool? {
        switch raw {
        case 0: return true
        case 1: return false
        default: return nil
        }
    }

    func refreshingMode(reader: SMCReader, index: Int) -> FanCapabilities {
        guard hasModeKey else { return self }
        let updatedMode = Self.decodeAutoMode(reader.uint8("F\(index)md"))
        return FanCapabilities(
            minRPM: minRPM,
            maxRPM: maxRPM,
            autoMode: updatedMode,
            supportsSafeAutoFloor: supportsSafeAutoFloor && updatedMode == true,
            hasModeKey: hasModeKey
        )
    }
}

private extension SMCReader {
    func rpmInfo(_ key: String) -> Info? {
        guard let info = info(key) else { return nil }
        switch (info.type, info.size) {
        case ("flt ", 4), ("fpe2", 2): return info
        default: return nil
        }
    }

    func rpm(_ key: String, info: Info) -> Int? {
        let raw = info.type == "flt " ? float(key) : fpe2(key, info: info)
        guard let raw, raw.isFinite, (0...20000).contains(raw) else { return nil }
        // A spinning fan may coast below its rated minimum. Only raw zero is Off.
        return raw == 0 ? 0 : max(1, Int(raw.rounded()))
    }
}

struct FanReading: Equatable {
    let time: Date
    let first: Int?
    let second: Int?
    var expectedFanCount: Int? = nil
    var breakBefore = false
    var capabilities: [FanCapabilities] = []

    var peak: Int? {
        guard let first else { return second }
        return max(first, second ?? first)
    }

    var isPartial: Bool {
        guard expectedFanCount != 0, peak != nil else { return false }
        switch expectedFanCount {
        case 1: return first == nil
        case 2: return first == nil || second == nil
        default: return true
        }
    }

    // Pair the displayed speed with the range of that same physical channel.
    var peakChannel: Int { (second ?? -1) > (first ?? -1) ? 1 : 0 }
    private var selected: FanCapabilities? {
        capabilities.indices.contains(peakChannel) ? capabilities[peakChannel] : nil
    }
    var minRPM: Int? { selected?.minRPM }
    var maxRPM: Int? { selected?.maxRPM }
    var autoMode: Bool? { selected?.autoMode }
    var controlPolicy: FanControlPolicy { FanControlSafetyGate.controlPolicy }

    var readout: FanReadout? {
        guard expectedFanCount != 0 else { return nil }
        guard let peak else { return .unavailable }
        if peak == 0 { return isPartial ? .unavailable : .off }
        return .running(rpm: peak, partial: isPartial)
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

/// Monitor the first two physical fans. Unknown counts can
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
    private(set) var capabilities: [FanCapabilities] = []
    private var channelFailures = [0, 0]
    private var failures = 0

    init(makeReader: @escaping () -> SMCReader = { SMCReader() }) {
        self.makeReader = makeReader
        reader = makeReader()
    }

    func reset() {
        reader = makeReader()
        count = Discovery()
        channels = [Discovery(), Discovery()]
        capabilities = []
        channelFailures = [0, 0]
        failures = 0
    }

    func refresh(at time: Date, current: FanReading?, historyDue: Bool, live: Bool) -> FanReading? {
        if let current, !historyDue {
            let age = time.timeIntervalSince(current.time)
            // Allow timer jitter so every second tick can refresh the display.
            guard age < 0 || (live && age >= 1.8) else { return nil }
        }
        return sample(at: time, refreshMode: live)
    }

    func sample(at time: Date = Date(), refreshMode: Bool = false) -> FanReading {
        // Retry a failed connection on the discovery schedule, including
        // connections that opened but never returned usable metadata.
        if count.retryDue(at: time), channels.allSatisfy({ $0.value == nil }) {
            reader = makeReader()
        }
        let reader = self.reader
        let expected = count.get(at: time) { reader.uint8("FNum").map(Int.init) }
        if let expected, expected > 0 {
            if capabilities.isEmpty {
                capabilities = (0..<min(2, expected)).map { FanCapabilities(reader: reader, index: $0) }
            } else if refreshMode {
                capabilities = capabilities.enumerated().map { index, capability in
                    capability.refreshingMode(reader: reader, index: index)
                }
            }
        }
        var attempted = false
        func speed(_ index: Int) -> Int? {
            if let expected, index >= expected { return nil }
            let key = "F\(index)Ac"
            guard let info = channels[index].get(at: time, read: { reader.rpmInfo(key) }) else { return nil }
            attempted = true
            let rpm = reader.rpm(key, info: info)
            // Rediscover a failing channel even if its sibling is still healthy.
            channelFailures[index] = rpm == nil ? channelFailures[index] + 1 : 0
            if channelFailures[index] >= 3 {
                channels[index] = Discovery()
                channelFailures[index] = 0
            }
            return rpm
        }
        let reading = FanReading(time: time, first: speed(0), second: speed(1),
                                 expectedFanCount: expected, capabilities: capabilities)
        if attempted {
            failures = reading.peak == nil ? failures + 1 : 0
            if failures >= 3 { reset() }
        }
        return reading
    }
}
