import ControlShared
@testable import Headroom

@MainActor
final class SimulatedFanService: FanService {
    var installed = true
    var pending = false
    var calls: [FanRequest] = []
    var disconnected = false
    var timeout = false
    var hold: FanRequest?
    var delayed: CheckedContinuation<FanStatusV2?, Never>?
    var state = snapshot()

    static func snapshot(_ rpm: Int? = nil) -> FanStatusV2 {
        var result = FanStatusV2()
        result.minimumRPM = 1234
        result.maximumRPM = 7826
        result.accepted = true
        result.automatic = rpm == nil
        result.ownsLease = rpm != nil
        result.manualRPM = rpm
        result.remainingSeconds = rpm == nil ? 0 : 15
        return result
    }

    func request(_ action: FanRequest) async -> FanStatusV2? {
        calls.append(action)
        if timeout { return nil }
        if hold == action {
            return await withCheckedContinuation { delayed = $0 }
        }
        switch action {
        case .begin(let rpm), .update(let rpm): state = Self.snapshot(rpm)
        case .releaseToAuto: state = Self.snapshot()
        case .status, .heartbeat: break
        }
        return state
    }

    func disconnect() { disconnected = true }
}
