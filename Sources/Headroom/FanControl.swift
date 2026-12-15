import Combine
import Foundation

struct FanReading {
    let time: Date
    let first: Int?
    let second: Int?

    static let warningRange = 1000...7000
    static let defaultWarning = 3000

    var peak: Int? { [first, second].compactMap { $0 }.max() }

    func readout(threshold: Int) -> FanReadout? {
        peak.map { FanReadout(rpm: $0, warning: $0 >= threshold) }
    }
}

struct FanReadout: Equatable {
    let rpm: Int
    let warning: Bool
}

/// Read tachometers only. Never renumber a fan when another reading is absent.
final class FanTachometers {
    private let reader = SMCReader()
    private lazy var keys = Set(["F0Ac", "F1Ac"].filter {
        guard let info = reader.info($0) else { return false }
        return info.type == "flt " && info.size == 4
    })

    private func speed(_ key: String) -> Int? {
        guard keys.contains(key), let rpm = reader.float(key),
              (0...20000).contains(rpm) else { return nil }
        return Int(rpm.rounded())
    }

    func sample() -> FanReading {
        FanReading(time: Date(), first: speed("F0Ac"), second: speed("F1Ac"))
    }
}

enum FanPowerMode: Int, CaseIterable {
    // Slider order is deliberately different from the values used by pmset.
    case quiet = 1, auto = 0, high = 2

    var title: String {
        switch self {
        case .quiet: return "Quiet"
        case .auto: return "Auto"
        case .high: return "High"
        }
    }

    static func at(x: CGFloat, width: CGFloat) -> Self? {
        guard width > 0, (0...width).contains(x) else { return nil }
        return allCases[min(Int(x / width * CGFloat(allCases.count)), allCases.count - 1)]
    }
}

enum FanPowerSource: String, CaseIterable {
    case charger = "AC Power", battery = "Battery Power"

    var title: String { self == .charger ? "Power adapter" : "Battery" }

    func mode(in report: String) -> FanPowerMode? {
        var selected = false
        for line in report.split(separator: "\n") {
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasSuffix(":") {
                selected = text.dropLast() == rawValue
                continue
            }
            let fields = text.split(whereSeparator: { $0.isWhitespace })
            if selected, fields.count == 2, fields[0] == "powermode" {
                return Int(fields[1]).flatMap(FanPowerMode.init)
            }
        }
        return nil
    }

    func command(mode: FanPowerMode) -> String {
        "/usr/bin/pmset \(self == .charger ? "-c" : "-b") powermode \(mode.rawValue)"
    }
}

struct FanPowerState: Equatable {
    let report: String
    let capabilities: String

    func supports(_ mode: FanPowerMode) -> Bool {
        let flags = capabilities.split(whereSeparator: { $0.isWhitespace })
        switch mode {
        case .quiet: return flags.contains("lowpowermode")
        case .auto: return true
        case .high: return flags.contains("highpowermode")
        }
    }
}

protocol FanPowerExecutor: Sendable {
    func read() async -> FanPowerState
    func apply(_ mode: FanPowerMode, to source: FanPowerSource) async -> Bool
}

private actor SystemFanPower: FanPowerExecutor {
    func read() -> FanPowerState {
        FanPowerState(report: report("custom"), capabilities: report("cap"))
    }

    private func report(_ name: String) -> String {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        task.arguments = ["-g", name]
        task.standardOutput = pipe
        do { try task.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return task.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : ""
    }

    func apply(_ mode: FanPowerMode, to source: FanPowerSource) async -> Bool {
        await ControlService.apply(mode, to: source)
    }
}

/// Shared across both views. The macOS approval dialog can dismiss the popover.
@MainActor
final class FanModes: ObservableObject {
    @Published private(set) var state: FanPowerState?
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    private let executor: any FanPowerExecutor
    private var generation = 0

    init(executor: any FanPowerExecutor = SystemFanPower()) {
        self.executor = executor
    }

    func refresh() async {
        guard !busy else { return }
        generation += 1
        let request = generation
        let latest = await executor.read()
        guard request == generation else { return }
        if state != latest {
            state = latest
            message = ""
        }
    }

    func change(_ mode: FanPowerMode, for source: FanPowerSource) async {
        guard !busy, let state, state.supports(mode),
              let current = source.mode(in: state.report), current != mode else { return }
        generation += 1
        busy = true
        defer { busy = false }
        message = "Checking \(source.title.lowercased())…"

        // Recheck before prompting in case System Settings changed while open.
        let latest = await executor.read()
        self.state = latest
        guard let actual = source.mode(in: latest.report), latest.supports(mode) else {
            message = "Power mode unavailable. Check System Settings."
            return
        }
        guard actual != mode else {
            message = ""
            return
        }
        message = "Applying · \(source.title) · \(mode.title)"
        let applied = await executor.apply(mode, to: source)
        let result = await executor.read()
        self.state = result
        if !applied {
            message = "\(source.title) · Change cancelled or failed. Check the fan helper."
        } else if source.mode(in: result.report) != mode {
            message = "\(source.title) · Change unconfirmed. Check System Settings."
        } else {
            message = "\(source.title) · \(mode.title) confirmed by macOS."
        }
    }
}
