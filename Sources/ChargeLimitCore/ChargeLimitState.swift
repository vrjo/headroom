import Foundation

public enum ChargeLimitValidationError: Error, Equatable, Codable, Sendable {
    case outOfRange(Int)
}

public enum ChargeLimitPolicy {
    public static var supportsActivation: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
    }

    public static let minPercent = 50
    public static let maxPercent = 80
    public static let defaultPercent = 60
    public static let allowedRange = minPercent...maxPercent

    @discardableResult
    public static func validatePercent(_ percent: Int) throws -> Int {
        guard allowedRange.contains(percent) else {
            throw ChargeLimitValidationError.outOfRange(percent)
        }
        return percent
    }
}

public enum ChargeLimitStatus: Sendable, Equatable, Codable {
    case off
    case applying(targetPercent: Int)
    case draining(targetPercent: Int)
    case charging(targetPercent: Int)
    case holding(targetPercent: Int)
    case onBattery(targetPercent: Int)
    case macOSOverride(targetPercent: Int, effectiveLimitPercent: Int?)
    case unverified(targetPercent: Int, reason: String?)
    case restoreFailed(reason: String?)
}

public struct ChargeLimitObservation: Sendable, Equatable, Codable {
    public var desiredEnabled: Bool
    public var desiredTargetPercent: Int
    public var parsedBattLimit: BattLimitSnapshot
    public var externalPowerConnected: Bool
    public var currentBatteryPercent: Int?
    public var pendingTransition: Bool
    public var externalOverrideDetected: Bool
    public var restoreFailed: Bool
    public var restoreFailureReason: String?

    public init(
        desiredEnabled: Bool,
        desiredTargetPercent: Int = ChargeLimitPolicy.defaultPercent,
        parsedBattLimit: BattLimitSnapshot = .init(),
        externalPowerConnected: Bool,
        currentBatteryPercent: Int? = nil,
        pendingTransition: Bool = false,
        externalOverrideDetected: Bool = false,
        restoreFailed: Bool = false,
        restoreFailureReason: String? = nil
    ) {
        self.desiredEnabled = desiredEnabled
        self.desiredTargetPercent = desiredTargetPercent
        self.parsedBattLimit = parsedBattLimit
        self.externalPowerConnected = externalPowerConnected
        self.currentBatteryPercent = currentBatteryPercent
        self.pendingTransition = pendingTransition
        self.externalOverrideDetected = externalOverrideDetected
        self.restoreFailed = restoreFailed
        self.restoreFailureReason = restoreFailureReason
    }
}

public enum ChargeLimitStateMachine {
    public static func deriveStatus(_ observation: ChargeLimitObservation) -> ChargeLimitStatus {
        if observation.restoreFailed {
            return .restoreFailed(reason: observation.restoreFailureReason)
        }
        guard observation.desiredEnabled else { return .off }

        let target = observation.desiredTargetPercent
        let snapshot = observation.parsedBattLimit
        let actual = snapshot.effectiveManualLimitSoc
        if observation.externalOverrideDetected {
            return .macOSOverride(targetPercent: target, effectiveLimitPercent: actual)
        }
        guard ChargeLimitPolicy.allowedRange.contains(target) else {
            return .unverified(targetPercent: target, reason: "Invalid target percentage")
        }
        if snapshot.isMalformed {
            return .unverified(targetPercent: target, reason: snapshot.parseError)
        }
        if snapshot.hasConflict {
            return .unverified(targetPercent: target, reason: "Conflicting manual limits")
        }
        if actual != target {
            if observation.pendingTransition { return .applying(targetPercent: target) }
            if let actual {
                return .macOSOverride(targetPercent: target, effectiveLimitPercent: actual)
            }
            return .unverified(targetPercent: target, reason: "No active manual limit")
        }
        guard observation.externalPowerConnected else { return .onBattery(targetPercent: target) }
        guard let soc = observation.currentBatteryPercent else {
            return .unverified(targetPercent: target, reason: "Battery percentage unavailable")
        }
        if soc > target { return .draining(targetPercent: target) }
        if soc < target { return .charging(targetPercent: target) }
        return .holding(targetPercent: target)
    }
}
