import ChargeLimitCore
import SwiftUI

@MainActor
protocol ChargeLimitClient {
    func readState() async -> ChargeLimitHelperReply
    func applyLimit(percent: Int, generation: UInt64) async -> ChargeLimitHelperReply
    func disable(generation: UInt64) async -> ChargeLimitHelperReply
}

private struct LiveChargeLimitClient: ChargeLimitClient {
    func readState() async -> ChargeLimitHelperReply {
        await request { $0.readState(reply: $1) }
    }

    func applyLimit(percent: Int, generation: UInt64) async -> ChargeLimitHelperReply {
        await request { $0.applyLimit(percent: percent, generation: generation, reply: $1) }
    }

    func disable(generation: UInt64) async -> ChargeLimitHelperReply {
        await request { $0.disable(generation: generation, reply: $1) }
    }

    private func request(_ send: (ChargeLimitXPC, @escaping (Data) -> Void) -> Void) async -> ChargeLimitHelperReply {
        let connection = ChargeLimitXPCConstants.connection()
        connection.resume()
        defer { connection.invalidate() }
        return await withCheckedContinuation { continuation in
            // Serialize the reply, proxy error and timeout. Only the first can resume.
            var completed = false
            let finish: @MainActor (Data?) -> Void = { data in
                guard !completed else { return }
                completed = true
                let reply = data.flatMap { try? JSONDecoder().decode(ChargeLimitHelperReply.self, from: $0) }
                continuation.resume(returning: reply ?? .init(error: .operationFailed))
            }
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
                Task { @MainActor in finish(nil) }
            }
            guard let helper = proxy as? ChargeLimitXPC else { return finish(nil) }
            send(helper) { data in Task { @MainActor in finish(data) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { finish(nil) }
        }
    }
}

struct ChargeLimitInstallation: Sendable {
    var checkStatus: @Sendable () async -> ChargeLimitInstaller.Status = {
        await Task.detached { ChargeLimitInstaller().checkStatus() }.value
    }
    var installOrUpdate: @Sendable () async throws -> Void = {
        try await Task.detached { try ChargeLimitInstaller().installOrUpdate() }.value
    }
    var repair: (@Sendable () async throws -> Void)? = nil

    func runRepair() async throws {
        if let repair {
            try await repair()
        } else {
            try await Task.detached { try ChargeLimitInstaller().installOrUpdate(force: true) }.value
        }
    }
}

@MainActor
final class ChargeLimitController: ObservableObject {
    enum OnboardingState { case checking, available, authorizing, failed, dismissed, ready }

    @Published private(set) var onboardingState: OnboardingState
    var shouldShowOnboarding: Bool {
        onboardingState == .available || onboardingState == .failed
    }

    @Published private(set) var isEnabled = false
    @Published private(set) var previewPercent = ChargeLimitPolicy.defaultPercent
    @Published private(set) var status: ChargeLimitStatus = .off
    @Published private(set) var installing = false
    private(set) var targetPercent = ChargeLimitPolicy.defaultPercent

    private let client: any ChargeLimitClient
    private let installer: ChargeLimitInstallation
    // Persist presentation only. Authorization always comes from the signed
    // installation check, including on the first visit after a reboot.
    private static let onboardingKey = "chargeLimitHelperOnboardingCompleted"
    private let defaults: UserDefaults
    private let pollInterval: Duration
    private var battery = BatterySampler.Reading()
    private var confirmed: ChargeLimitHelperState?
    private var generation: UInt64 = 0
    private var visible = false
    private var dragging = false
    private var writing = false
    private(set) var operation: Task<Void, Never>?
    private var polling: Task<Void, Never>?

    init(client: (any ChargeLimitClient)? = nil, installer: ChargeLimitInstallation = .init(),
         pollInterval: Duration = .seconds(3), defaults: UserDefaults = .standard) {
        self.client = client ?? LiveChargeLimitClient()
        self.installer = installer
        self.pollInterval = pollInterval
        self.defaults = defaults
        onboardingState = defaults.bool(forKey: Self.onboardingKey) ? .dismissed : .checking
    }

    func dismissOnboarding() {
        guard onboardingState != .ready, !installing else { return }
        defaults.set(true, forKey: Self.onboardingKey)
        onboardingState = .dismissed
    }

    private func updateOnboarding(_ installation: ChargeLimitInstaller.Status) {
        if installation == .ready {
            if !defaults.bool(forKey: Self.onboardingKey) {
                defaults.set(true, forKey: Self.onboardingKey)
            }
            if onboardingState != .ready { onboardingState = .ready }
        } else {
            onboardingState = defaults.bool(forKey: Self.onboardingKey) ? .dismissed : .available
        }
    }

    /// Explicit authorization only. Never apply a limit as a side effect.
    func authorizeHelperInOneStep() {
        guard !installing, !writing, onboardingState != .ready else { return }
        operation?.cancel()
        polling?.cancel()
        installing = true
        onboardingState = .authorizing
        operation = Task {
            defer { installing = false }
            let installation = await installer.checkStatus()
            guard !Task.isCancelled else { return }
            guard await ensureHelperReady(installation, applyReadState: true) else { return }
        }
    }

    /// Shared by onboarding and the existing Enable/Disable actions. A
    /// successful administrator dialog or matching files alone doesn't
    /// establish readiness — the helper must answer a live handshake.
    private func ensureHelperReady(
        _ installation: ChargeLimitInstaller.Status,
        applyReadState: Bool = false
    ) async -> Bool {
        if installation != .ready {
            if onboardingState != .authorizing { onboardingState = .authorizing }
            do {
                try await installer.installOrUpdate()
                guard await installer.checkStatus() == .ready else {
                    throw CocoaError(.fileReadNoPermission)
                }
            } catch {
                onboardingState = defaults.bool(forKey: Self.onboardingKey) ? .dismissed : .failed
                return false
            }
        }
        var reply = await client.readState()
        guard !Task.isCancelled else { return false }
        if reply.state == nil && installation == .ready {
            // Matching files on disk without a reachable LaunchDaemon: run an
            // explicit forced repair to re-register the service, then re-verify.
            let startedInstalling = !installing
            if startedInstalling { installing = true }
            defer { if startedInstalling { installing = false } }
            do {
                try await installer.runRepair()
                guard await installer.checkStatus() == .ready else {
                    throw CocoaError(.fileReadNoPermission)
                }
                reply = await client.readState()
                guard !Task.isCancelled else { return false }
            } catch {
                onboardingState = defaults.bool(forKey: Self.onboardingKey) ? .dismissed : .failed
                return false
            }
        }
        guard reply.state != nil else {
            onboardingState = defaults.bool(forKey: Self.onboardingKey) ? .dismissed : .failed
            if applyReadState { receive(reply) }
            return false
        }
        updateOnboarding(.ready)
        if applyReadState { receive(reply) }
        return true
    }

    func setVisible(_ visible: Bool) {
        guard self.visible != visible else { return }
        self.visible = visible
        if visible {
            refresh()
        } else {
            polling?.cancel()
            if dragging {
                dragging = false
                previewPercent = targetPercent
            }
        }
    }

    func updateBattery(_ reading: BatterySampler.Reading) {
        let previousCharge = battery.charge
        battery = reading
        if let confirmed {
            deriveStatus(from: confirmed)
        } else if visible, !writing, case .applying = status, previousCharge != reading.charge {
            refresh()
        }
    }

    func refresh() {
        guard !writing, !installing else { return }
        operation?.cancel()
        polling?.cancel()
        operation = Task {
            let installation = await installer.checkStatus()
            guard !Task.isCancelled else { return }
            switch installation {
            case .missing:
                updateOnboarding(.missing)
                confirmed = nil
                isEnabled = false
                status = .off
            case .needsUpdate:
                updateOnboarding(.needsUpdate)
                confirmed = nil
                status = .unverified(targetPercent: targetPercent, reason: "Helper update required")
            case .ready:
                let reply = await client.readState()
                guard !Task.isCancelled else { return }
                updateOnboarding(reply.state != nil ? .ready : .needsUpdate)
                receive(reply)
            }
        }
    }

    func beginDrag() { dragging = true }

    func updatePreview(_ percent: Int) {
        previewPercent = Self.clamp(percent)
    }

    func endDrag() {
        guard dragging else { return }
        dragging = false
        commitPreview()
    }

    func adjustTargetFromAccessibility(_ percent: Int) {
        updatePreview(percent)
        if !dragging { commitPreview() }
    }

    private static func clamp(_ percent: Int) -> Int {
        min(ChargeLimitPolicy.maxPercent, max(ChargeLimitPolicy.minPercent, percent))
    }

    private func commitPreview() {
        guard targetPercent != previewPercent else { return }
        targetPercent = previewPercent
        if isEnabled { submit(enable: true) }
    }

    func toggle() {
        submit(enable: !isEnabled)
    }

    private func submit(enable: Bool) {
        guard !installing else { return }
        operation?.cancel()
        polling?.cancel()
        let wasEnabled = isEnabled
        writing = true
        isEnabled = true // Keep Disable available until restoration is confirmed.
        status = .applying(targetPercent: targetPercent)
        confirmed = nil
        operation = Task {
            defer { if !Task.isCancelled { writing = false } }
            let installation = await installer.checkStatus()
            guard !Task.isCancelled else { return }
            guard enable || installation != .missing else {
                updateOnboarding(installation)
                status = .restoreFailed(reason: "Helper unavailable")
                return
            }
            let startedInstall = installation != .ready
            if startedInstall { installing = true }
            let ready = await ensureHelperReady(installation)
            if startedInstall && !Task.isCancelled { installing = false }
            guard !Task.isCancelled else { return }
            guard ready else {
                if !enable {
                    isEnabled = true
                    status = .restoreFailed(reason: "Helper update failed")
                } else {
                    isEnabled = wasEnabled
                    status = wasEnabled ? .unverified(targetPercent: targetPercent, reason: "Installation failed") : .off
                }
                return
            }

            // The helper keeps its generation across app launches, until it exits.
            guard generation < .max else {
                status = .unverified(targetPercent: targetPercent, reason: "Generation exhausted")
                return
            }
            generation = max(generation + 1, DispatchTime.now().uptimeNanoseconds)
            let reply = enable
                ? await client.applyLimit(percent: targetPercent, generation: generation)
                : await client.disable(generation: generation)
            receive(reply, restoring: !enable)
        }
    }

    private func receive(_ reply: ChargeLimitHelperReply, restoring: Bool = false, startPolling: Bool = true) {
        guard !Task.isCancelled else { return }
        guard let state = reply.state else {
            confirmed = nil
            if restoring || reply.error == .restoreFailed {
                isEnabled = true
                status = .restoreFailed(reason: reply.error?.rawValue)
            } else if reply.error == .externalDivergence {
                status = .macOSOverride(targetPercent: targetPercent, effectiveLimitPercent: nil)
            } else {
                status = .unverified(targetPercent: targetPercent, reason: reply.error?.rawValue)
            }
            return
        }
        // A newly launched helper starts at zero and reloads the ownership journal.
        guard state.generation >= generation || (state.generation == 0 && !writing) else { return }
        generation = max(generation, state.generation)
        isEnabled = state.lifecycle != .idle
        if isEnabled, let target = state.targetPercent {
            targetPercent = Self.clamp(target)
            if !dragging { previewPercent = targetPercent }
        }
        confirmed = state.lifecycle == .active ? state : nil
        deriveStatus(from: state)
        if startPolling && state.pendingConfirmation && visible { poll() }
    }

    private func deriveStatus(from state: ChargeLimitHelperState) {
        let target = state.targetPercent ?? targetPercent
        // A matching old set point during a pending write or restore doesn't
        // confirm ownership. Only the active journal may replace the caption.
        let snapshot: BattLimitSnapshot = state.pendingConfirmation || state.targetPercent == nil
            ? .init() : state.battLimit
        let observation = ChargeLimitObservation(
            desiredEnabled: state.lifecycle != .idle, desiredTargetPercent: target,
            parsedBattLimit: snapshot,
            externalPowerConnected: battery.onAC,
            currentBatteryPercent: battery.charge.flatMap { Int(exactly: $0.rounded()) },
            pendingTransition: state.pendingConfirmation,
            externalOverrideDetected: state.externalOverrideDetected,
            restoreFailed: state.lifecycle == .restoreFailed
        )
        let next = ChargeLimitStateMachine.deriveStatus(observation)
        if next != status { status = next }
    }

    private func poll() {
        polling?.cancel()
        polling = Task { [weak self, pollInterval] in
            for _ in 0..<60 {
                do { try await Task.sleep(for: pollInterval) } catch { return }
                guard let self, self.visible else { return }
                let reply = await self.client.readState()
                self.receive(reply, startPolling: false)
                guard !Task.isCancelled, reply.state?.pendingConfirmation == true else { return }
            }
            guard let self else { return }
            self.status = .unverified(targetPercent: self.targetPercent, reason: "Confirmation timed out")
        }
    }

    var statusText: String {
        if shouldShowOnboarding && !isEnabled {
            if onboardingState == .failed { return "Helper not authorized · Enable to retry" }
            if case .unverified = status { return "Unverified · Enable to update the helper" }
            return "Enable to authorize the charge limit helper once"
        }
        switch status {
        case .off: return "Off"
        case .applying(let target): return "Applying \(target) % (macOS ~1 min)…"
        case .draining(let target): return "Draining to \(target) %"
        case .charging(let target): return "Charging to \(target) %"
        case .holding(let target): return "Holding at \(target) %"
        case .onBattery: return "On battery"
        case .macOSOverride: return "macOS override"
        case .unverified: return "Unverified"
        case .restoreFailed: return "Restore failed"
        }
    }

    var statusTint: Color {
        switch status {
        case .off: return Nebula.mute
        case .applying, .draining, .charging, .holding, .onBattery: return Nebula.body
        case .macOSOverride, .unverified, .restoreFailed: return Nebula.alert
        }
    }

    func batterySubtitle(for battery: BatterySampler.Reading) -> String {
        switch status {
        case .draining, .charging, .holding: return statusText
        default:
            guard let minutes = battery.minutesRemaining,
                  battery.state != "Battery assisting" else { return battery.state }
            return "\(battery.state) · \(minutes / 60):\(String(format: "%02d", minutes % 60)) h"
        }
    }
}
