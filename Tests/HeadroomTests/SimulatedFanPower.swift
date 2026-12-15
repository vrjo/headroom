import Foundation
#if canImport(Headroom) && !HEADROOM_UI_PROBE
@testable import Headroom
#endif

/// Can also be compiled into an isolated UI probe in place of SystemFanPower.
actor SimulatedFanPower: FanPowerExecutor {
    var charger: FanPowerMode = .auto
    var battery: FanPowerMode = .quiet
    var attempts: [String] = []
    var result: Bool
    var updateReport: Bool
    var capabilities: String

    init(result: Bool = ProcessInfo.processInfo.environment["HEADROOM_SIMULATE_FAILURE"] != "1",
         updateReport: Bool = true, capabilities: String = " lowpowermode\n highpowermode") {
        self.result = result
        self.updateReport = updateReport
        self.capabilities = capabilities
    }

    func read() -> FanPowerState {
        let report = "Battery Power:\n powermode \(battery.rawValue)\nAC Power:\n powermode \(charger.rawValue)\n"
        return FanPowerState(report: report, capabilities: capabilities)
    }

    func apply(_ mode: FanPowerMode, to source: FanPowerSource) async -> Bool {
        let command = source.command(mode: mode)
        attempts.append(command)
        FileHandle.standardError.write(Data("Simulated: \(command)\n".utf8))
        try? await Task.sleep(for: .milliseconds(350))
        if result && updateReport {
            if source == .charger { charger = mode } else { battery = mode }
        }
        return result
    }
}
