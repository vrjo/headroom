import Foundation
import IOKit
import os

enum Fan: Int, CaseIterable {
    case first, second
    func key(_ suffix: String) -> String { "F\(rawValue)\(suffix)" }
}

struct FanReading {
    let mode: UInt8
    let target: Float
    let actual: Float
}

struct FanSnapshot {
    let range: ClosedRange<Int>
    let readings: [FanReading]  // Fan.allCases order

    var automatic: Bool { readings.allSatisfy { $0.mode == 0 } }

    func confirms(_ rpm: Int) -> Bool {
        range.contains(rpm) && readings.allSatisfy { $0.mode == 1 && $0.target == Float(rpm) }
    }
}

struct SMCInfo {
    var type: String
    var size: UInt32
    var attributes: UInt8
}

/// Internal transport only. No raw keys or operations cross XPC.
protocol SMCTransport {
    func info(_ key: String) -> SMCInfo?
    func read(_ key: String, size: UInt32) -> UInt32?
    func write(_ key: String, size: UInt32, bits: UInt32) -> Bool
    func keyNames() -> [String]?
}

final class FanSMC {
    private let smc: SMCTransport

    init(_ smc: SMCTransport) { self.smc = smc }

    private func valid(_ key: String, size: UInt32, writable: Bool) -> Bool {
        guard let info = smc.info(key) else { return false }
        return info.size == size && info.type == (size == 1 ? "ui8 " : "flt ")
            && info.attributes & 0x80 != 0 && (!writable || info.attributes & 0x40 != 0)
    }

    private func byte(_ key: String, writable: Bool = false) -> UInt8? {
        guard valid(key, size: 1, writable: writable),
              let bits = smc.read(key, size: 1) else { return nil }
        return UInt8(exactly: bits)
    }

    private func rpm(_ key: String, writable: Bool = false) -> Float? {
        guard valid(key, size: 4, writable: writable),
              let bits = smc.read(key, size: 4) else { return nil }
        let value = Float(bitPattern: bits)
        return value.isFinite && (0...20_000).contains(value) ? value : nil
    }

    var hasTwoFans: Bool { byte("FNum") == 2 }

    func mode(_ fan: Fan) -> UInt8? {
        guard let mode = byte(fan.key("md"), writable: true), mode <= 1 else { return nil }
        return mode
    }

    func target(_ fan: Fan) -> Float? { rpm(fan.key("Tg"), writable: true) }

    func snapshot() -> FanSnapshot? {
        guard hasTwoFans else { return nil }
        var lower = 0, upper = 20_000
        var readings = [FanReading]()
        for fan in Fan.allCases {
            guard let minRPM = rpm(fan.key("Mn")), minRPM > 0,
                  let maxRPM = rpm(fan.key("Mx")), minRPM <= maxRPM,
                  let actual = rpm(fan.key("Ac")), actual <= maxRPM * 1.1,
                  let target = target(fan), target <= maxRPM,
                  let mode = mode(fan) else { return nil }
            lower = max(lower, Int(ceil(minRPM)))
            upper = min(upper, Int(floor(maxRPM)))
            readings.append(FanReading(mode: mode, target: target, actual: actual))
        }
        guard lower <= upper else { return nil }
        return FanSnapshot(range: lower...upper, readings: readings)
    }

    enum WriteResult { case notAttempted, unverified, verified }

    func setTarget(_ rpm: Int, for fan: Fan, previous: Int) -> WriteResult {
        // Earlier fans have already moved to the new target.
        guard let state = snapshot(), state.range.contains(rpm),
              state.readings.enumerated().allSatisfy({ index, current in
                  current.mode == 1 && current.target == Float(index < fan.rawValue ? rpm : previous)
              }), target(fan) == Float(previous), mode(fan) == 1 else { return .notAttempted }
        guard smc.write(fan.key("Tg"), size: 4, bits: Float(rpm).bitPattern),
              target(fan) == Float(rpm), mode(fan) == 1 else { return .unverified }
        return .verified
    }

    enum Engagement {
        case failedBeforeMode(String), modeUnverified(String), failedAfterRollback(String), verified
    }

    func engageManual(_ fan: Fan, rpm: Int, willWriteMode: () -> Void = {}) -> Engagement {
        let md = fan.key("md"), tg = fan.key("Tg")
        let initial = mode(fan)
        guard initial == 0 else {
            return .failedBeforeMode("\(md) expected Auto, read \(initial.map(String.init) ?? "unavailable")")
        }
        // FVer 2 rejects target writes in Auto. Even a failed mode call may have taken effect.
        willWriteMode()
        guard smc.write(md, size: 1, bits: 1) else {
            return .failedBeforeMode("\(md)=1 write failed")
        }
        let manual = mode(fan)
        guard manual == 1 else {
            return .failedBeforeMode("\(md)=1 readback \(manual.map(String.init) ?? "unavailable")")
        }
        let written = smc.write(tg, size: 4, bits: Float(rpm).bitPattern)
        let actual = written ? target(fan) : nil
        let finalMode = actual == Float(rpm) ? mode(fan) : nil
        if finalMode == 1 { return .verified }

        let rolledBack = smc.write(md, size: 1, bits: 0)
        let restored = mode(fan)
        let reason: String
        if !written {
            reason = "\(tg)=\(rpm) write failed"
        } else if actual != Float(rpm) {
            reason = "\(tg)=\(rpm) readback \(actual.map { String($0) } ?? "unavailable")"
        } else {
            reason = "\(tg)=\(rpm) verified, \(md)=1 readback \(finalMode.map(String.init) ?? "unavailable")"
        }
        let detail = "\(reason), \(md)=0 \(rolledBack ? "" : "write failed, ")readback \(restored.map(String.init) ?? "unavailable")"
        return restored == 0 ? .failedAfterRollback(detail) : .modeUnverified(detail)
    }

    // Recovery must still work when a tachometer, limit or temperature is lost.
    func restoreAuto(_ fan: Fan, expected: Float) -> Bool {
        guard hasTwoFans, target(fan) == expected, mode(fan) == 1 else { return false }
        _ = smc.write(fan.key("md"), size: 1, bits: 0)
        return mode(fan) == 0
    }
}

struct ThermalSample {
    let cpu: Float
    let gpu: Float
    let captured: ContinuousClock.Instant
}

protocol ThermalSensors {
    var thermalState: ProcessInfo.ThermalState { get }
    func sample() -> ThermalSample?
}

/// Discover once before activation. Never discard an unavailable member of
/// a discovered sensor group or reuse a previous temperature.
final class ChipSensors: ThermalSensors {
    private let smc: SMCTransport
    private var groups: (cpu: [String], gpu: [String])?

    init(_ smc: SMCTransport) { self.smc = smc }

    var thermalState: ProcessInfo.ThermalState { ProcessInfo.processInfo.thermalState }

    func sample() -> ThermalSample? {
        if groups == nil {
            guard let keys = smc.keyNames() else { return nil }
            let cpu = keys.contains("TCMz") ? ["TCMz"] : keys.filter {
                $0.hasPrefix("Tp") || $0.hasPrefix("Te")
            }
            let gpu = keys.filter { $0.hasPrefix("Tg") }
            guard !cpu.isEmpty, !gpu.isEmpty else { return nil }
            groups = (cpu, gpu)
        }
        let captured = ContinuousClock.now
        guard let groups, let cpu = hottest(groups.cpu), let gpu = hottest(groups.gpu) else { return nil }
        return ThermalSample(cpu: cpu, gpu: gpu, captured: captured)
    }

    private func hottest(_ keys: [String]) -> Float? {
        var peak: Float = 0
        for key in keys {
            guard let info = smc.info(key), info.type == "flt ", info.size == 4,
                  info.attributes & 0x80 != 0, let bits = smc.read(key, size: 4) else { return nil }
            let value = Float(bitPattern: bits)
            guard value.isFinite, value > 10, value < 120 else { return nil }
            peak = max(peak, value)
        }
        return peak
    }
}

final class AppleSMC: SMCTransport {
    private static let log = Logger(subsystem: "com.headroom.control", category: "smc")
    private var connection: io_connect_t = 0

    deinit { disconnect() }

    private func disconnect() {
        if connection != 0 { IOServiceClose(connection); connection = 0 }
    }

    private func connect() -> Bool {
        if connection != 0 { return true }
        var model = [CChar](repeating: 0, count: 64)
        var length = model.count
        guard sysctlbyname("hw.model", &model, &length, nil, 0) == 0,
              String(cString: model) == "Mac17,9" else { return false }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else {
            connection = 0
            return false
        }
        return true
    }

    func info(_ key: String) -> SMCInfo? {
        guard let output = call(9, key) else { return nil }
        return SMCInfo(type: fourCC(word(output, 32)), size: word(output, 28), attributes: output[36])
    }

    func read(_ key: String, size: UInt32) -> UInt32? {
        guard let output = call(5, key, size: size) else { return nil }
        return size == 1 ? UInt32(output[48]) : word(output, 48)
    }

    func write(_ key: String, size: UInt32, bits: UInt32) -> Bool {
        switch key {
        case "F0md", "F1md": guard size == 1, bits <= 1 else { return false }
        case "F0Tg", "F1Tg": guard size == 4, (1...20_000).contains(Float(bitPattern: bits)) else { return false }
        default: return false
        }
        guard let metadata = info(key), metadata.size == size,
              metadata.type == (size == 1 ? "ui8 " : "flt "),
              metadata.attributes & 0xc0 == 0xc0 else { return false }
        return call(6, key, size: size, bits: bits) != nil
    }

    func keyNames() -> [String]? {
        guard let raw = read("#KEY", size: 4) else { return nil }
        let count = UInt32(bigEndian: raw)
        guard (1...16_384).contains(count) else { return nil }
        var names = [String]()
        for index in 0..<count {
            guard let output = call(8, "", index: index) else { return nil }
            names.append(fourCC(word(output, 0)))
        }
        return names
    }

    private func fourCC(_ code: UInt32) -> String {
        withUnsafeBytes(of: code.bigEndian) { String(decoding: $0, as: UTF8.self) }
    }

    private func word(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    }

    private func call(_ selector: UInt8, _ key: String, size: UInt32 = 0,
                      index: UInt32 = 0, bits: UInt32 = 0) -> [UInt8]? {
        guard connect() else { return nil }
        var input = [UInt8](repeating: 0, count: 80)
        input.withUnsafeMutableBytes {
            $0.storeBytes(of: key.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }, as: UInt32.self)
            $0.storeBytes(of: size, toByteOffset: 28, as: UInt32.self)
            $0.storeBytes(of: index, toByteOffset: 44, as: UInt32.self)
            $0.storeBytes(of: bits, toByteOffset: 48, as: UInt32.self)
        }
        input[42] = selector
        var output = [UInt8](repeating: 0, count: 80)
        var length = 80
        let result = IOConnectCallStructMethod(connection, 2, &input, 80, &output, &length)
        guard result == kIOReturnSuccess, length == 80, output[40] == 0 else {
            if selector == 6 {
                Self.log.error("Write key=\(key, privacy: .public) IOReturn=\(result) length=\(length) output[40]=\(output[40])")
            }
            disconnect()
            return nil
        }
        return output
    }
}
