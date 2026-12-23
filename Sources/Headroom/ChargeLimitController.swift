import ChargeLimitCore
import SwiftUI
import notify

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
    var restoreExisting: @Sendable () async throws -> Void = {
        try await Task.detached { try ChargeLimitInstaller().restoreExisting() }.value
    }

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

    let supportsActivation: Bool
    @Published private(set) var onboardingState: OnboardingState
    var shouldShowOnboarding: Bool {
        supportsActivation && (onboardingState == .available || onboardingState == .failed)
    }

    // Ownership can outlive the user's intent, especially during a slow restore.
    @Published private(set) var isEnabled = false
    @Published private(set) var isRestoring = false
    @Published private(set) var needsUpdate = false
    @Published private(set) var previewPercent = ChargeLimitPolicy.defaultPercent
    @Published private(set) var status: ChargeLimitStatus = .off
    @Published private(set) var installing = false
    private(set) var targetPercent = ChargeLimitPolicy.defaultPercent
    private(set) var desiredEnabled = false
    private var edited = false
    var canEdit: Bool { supportsActivation && !isRestoring && !installing && !needsUpdate }
    var hasPendingEdit: Bool { edited && desiredEnabled && !dragging && !writing }
    var canRestore: Bool { isEnabled || needsUpdate }

    private let client: any ChargeLimitClient
    private let installer: ChargeLimitInstallation
    private static let onboardingKey = "chargeLimitHelperOnboardingCompleted"
    private static let targetKey = "chargeLimitConfirmedTarget"
    private static let enabledKey = "chargeLimitConfirmedEnabled"
    private let defaults: UserDefaults
    private let pollInterval: Duration
    private let revalidationInterval: Duration
    typealias ChangeObserver = (@escaping @MainActor @Sendable () -> Void) -> (() -> Void)?
    private let observeChanges: ChangeObserver
    private var battery = BatterySampler.Reading()
    private var confirmed: ChargeLimitHelperState?
    private var generation: UInt64 = 0
    private var visible = false
    private var dragging = false
    private var writing = false
    private(set) var operation: Task<Void, Never>?
    private var polling: Task<Void, Never>?
    private var cancelObservation: (() -> Void)?

    private nonisolated static func observePreferences(_ changed: @escaping @MainActor @Sendable () -> Void)
        -> (() -> Void)? {
        var token: Int32 = -1
        let result = notify_register_dispatch(ChargeLimitPreferences.notification, &token, .main) { _ in
            Task { @MainActor in changed() }
        }
        guard result == NOTIFY_STATUS_OK else { return nil }
        return { notify_cancel(token) }
    }

    init(client: (any ChargeLimitClient)? = nil, installer: ChargeLimitInstallation = .init(),
         pollInterval: Duration = .seconds(3), defaults: UserDefaults = .standard,
         supportsActivation: Bool = ChargeLimitPolicy.supportsActivation,
         revalidationInterval: Duration = .seconds(60),
         observeChanges: @escaping ChangeObserver = ChargeLimitController.observePreferences) {
        self.client = client ?? LiveChargeLimitClient()
        self.installer = installer
        self.pollInterval = pollInterval
        self.revalidationInterval = revalidationInterval
        self.observeChanges = observeChanges
        self.defaults = defaults
        self.supportsActivation = supportsActivation
        onboardingState = defaults.bool(forKey: Self.onboardingKey) ? .dismissed : .checking
        // Cached presentation never authorizes a write. Always read the journal first.
        let saved = defaults.integer(forKey: Self.targetKey)
        if ChargeLimitPolicy.allowedRange.contains(saved) {
            targetPercent = saved
            previewPercent = saved
        }
        isEnabled = defaults.bool(forKey: Self.enabledKey)
    }

    deinit {
        polling?.cancel()
        cancelObservation?()
    }

    func dismissOnboarding() {
        guard onboardingState != .ready, !installing else { return }
        defaults.set(true, forKey: Self.onboardingKey)
        onboardingState = .dismissed
    }

    private func updateOnboarding(_ installation: ChargeLimitInstaller.Status) {
        needsUpdate = installation == .needsUpdate
        if installation == .ready {
            if !defaults.bool(forKey: Self.onboardingKey) {
                defaults.set(true, forKey: Self.onboardingKey)
            }
            onboardingState = .ready
        } else {
            onboardingState = defaults.bool(forKey: Self.onboardingKey) ? .dismissed : .available
        }
    }

    /// Both onboarding and Update end with a read, never a preference write.
    func authorizeHelperInOneStep() {
        guard supportsActivation, !installing, !writing, !isRestoring, onboardingState != .ready else { return }
        operation?.cancel()
        stopObserving()
        installing = true
        onboardingState = .authorizing
        operation = Task {
            defer { installing = false }
            let installation = await installer.checkStatus()
            guard !Task.isCancelled else { return }
            if let state = await ensureHelperReady(installation, allowRepair: true) {
                receive(.init(state: state))
            }
        }
    }

    /// A signed installation and a live, reconciled journal are both required.
    private func ensureHelperReady(_ installation: ChargeLimitInstaller.Status,
                                   allowRepair: Bool = false) async -> ChargeLimitHelperState? {
        do {
            if installation != .ready {
                guard supportsActivation, installation == .missing || allowRepair else { return nil }
                onboardingState = .authorizing
                try await installer.installOrUpdate()
                guard await installer.checkStatus() == .ready else { throw CocoaError(.fileReadNoPermission) }
            }
            var reply = await client.readState()
            guard !Task.isCancelled else { return nil }
            // Matching files can still mean an unregistered daemon. Only
            // explicit authorization or initial Enable may register it.
            if reply.state == nil && installation == .ready && allowRepair && supportsActivation {
                installing = true
                try await installer.runRepair()
                guard await installer.checkStatus() == .ready else { throw CocoaError(.fileReadNoPermission) }
                reply = await client.readState()
                guard !Task.isCancelled else { return nil }
            }
            guard let state = reply.state else { throw CocoaError(.fileReadUnknown) }
            updateOnboarding(.ready)
            return state
        } catch {
            guard !Task.isCancelled else { return nil }
            needsUpdate = installation != .missing
            onboardingState = defaults.bool(forKey: Self.onboardingKey) ? .dismissed : .failed
            return nil
        }
    }

    func setVisible(_ visible: Bool) {
        guard self.visible != visible else { return }
        self.visible = visible
        if visible {
            refresh()
        } else {
            stopObserving()
            if dragging {
                dragging = false
                previewPercent = targetPercent
            }
        }
    }

    func updateBattery(_ reading: BatterySampler.Reading) {
        let powerChanged = battery.onAC != reading.onAC
        battery = reading
        if let confirmed {
            deriveStatus(from: confirmed)
            if powerChanged { preferencesChanged() }
        }
    }

    func refresh() {
        guard !writing, !installing else { return }
        operation?.cancel()
        stopObserving()
        operation = Task {
            let installation = await installer.checkStatus()
            guard !Task.isCancelled else { return }
            switch installation {
            case .missing:
                updateOnboarding(.missing)
                confirmed = nil
                isRestoring = false
                desiredEnabled = false
                isEnabled = false
                status = .off
            case .needsUpdate:
                requireUpdate()
            case .ready:
                let reply = await client.readState()
                guard !Task.isCancelled else { return }
                updateOnboarding(reply.state != nil ? .ready : .needsUpdate)
                receive(reply)
            }
        }
    }

    private func requireUpdate() {
        updateOnboarding(.needsUpdate)
        confirmed = nil
        desiredEnabled = false
        isRestoring = false
        status = .unverified(targetPercent: targetPercent, reason: "Helper update required")
    }

    func beginDrag() { if canEdit { dragging = true } }

    func updatePreview(_ percent: Int) {
        guard canEdit else { return }
        previewPercent = Self.clamp(percent)
    }

    func endDrag() {
        guard dragging else { return }
        dragging = false
        commitPreview()
    }

    func adjustTargetFromAccessibility(_ percent: Int) {
        guard canEdit else { return }
        updatePreview(percent)
        if !dragging { commitPreview() }
    }

    private static func clamp(_ percent: Int) -> Int {
        min(ChargeLimitPolicy.maxPercent, max(ChargeLimitPolicy.minPercent, percent))
    }

    private func commitPreview() {
        guard canEdit, targetPercent != previewPercent else { return }
        targetPercent = previewPercent
        edited = true
        if desiredEnabled { applyEdit() }
    }

    func applyEdit() {
        guard canEdit, edited, desiredEnabled else { return }
        submit(enable: true, changingTarget: true)
    }

    func toggle() {
        if needsUpdate && supportsActivation {
            authorizeHelperInOneStep()
        } else {
            submit(enable: !canRestore)
        }
    }

    func restore() {
        guard canRestore, !writing, !installing, !isRestoring else { return }
        submit(enable: false, changingTarget: false)
    }

    private func submit(enable: Bool, changingTarget: Bool = false) {
        guard !installing, !isRestoring, !enable || supportsActivation else { return }
        operation?.cancel()
        stopObserving()
        let wasEnabled = isEnabled
        let requested = targetPercent
        dragging = false
        writing = true
        desiredEnabled = enable
        isRestoring = !enable
        isEnabled = true
        status = .applying(targetPercent: requested)
        confirmed = nil
        operation = Task {
            defer {
                if !Task.isCancelled {
                    writing = false
                    installing = false
                }
            }
            let installation = await installer.checkStatus()
            guard !Task.isCancelled else { return }
            if !enable && (installation == .needsUpdate || needsUpdate) {
                do {
                    try await installer.restoreExisting()
                    needsUpdate = false
                    receive(.init(state: .init(generation: generation, lifecycle: .idle,
                                               targetPercent: nil, battLimit: .init())))
                } catch {
                    isRestoring = false
                    status = .restoreFailed(reason: "Helper unavailable")
                }
                return
            }
            if installation == .needsUpdate {
                isEnabled = wasEnabled
                requireUpdate()
                return
            }
            guard enable || installation != .missing else {
                updateOnboarding(installation)
                isRestoring = false
                status = .restoreFailed(reason: "Helper unavailable")
                return
            }
            installing = installation != .ready
            let state = await ensureHelperReady(installation, allowRepair: enable && !changingTarget)
            guard !Task.isCancelled else { return }
            installing = false
            guard let state else {
                isRestoring = false
                desiredEnabled = false
                isEnabled = wasEnabled
                status = !enable ? .restoreFailed(reason: "Helper unavailable")
                    : wasEnabled ? .unverified(targetPercent: requested, reason: "Installation failed") : .off
                return
            }

            // Enable may discover ownership for the first time. Only an edit
            // made against an already enabled limit can replace its target.
            guard receive(.init(state: state), observe: false) else {
                isRestoring = false
                status = .unverified(targetPercent: requested, reason: "Stale helper state")
                return
            }
            if enable {
                let canApply = changingTarget ? desiredEnabled : !isEnabled
                guard canApply else {
                    observe(state)
                    return
                }
            }
            guard generation < .max else {
                status = .unverified(targetPercent: targetPercent, reason: "Generation exhausted")
                return
            }
            let previousGeneration = generation
            generation = max(generation + 1, DispatchTime.now().uptimeNanoseconds)
            desiredEnabled = enable
            isRestoring = !enable
            isEnabled = true
            confirmed = nil
            status = .applying(targetPercent: requested)
            let reply = enable
                ? await client.applyLimit(percent: requested, generation: generation)
                : await client.disable(generation: generation)
            receive(reply, restoring: !enable)
            if reply.state == nil, reply.error == .externalDivergence, visible, !Task.isCancelled {
                generation = previousGeneration
                let refreshed = await client.readState()
                if !Task.isCancelled {
                    receive(refreshed, observe: true)
                }
            }
        }
    }

    @discardableResult
    private func receive(_ reply: ChargeLimitHelperReply, restoring: Bool = false, observe: Bool = true) -> Bool {
        guard !Task.isCancelled else { return false }
        guard let state = reply.state else {
            confirmed = nil
            if restoring || isRestoring || reply.error == .restoreFailed {
                isRestoring = false
                desiredEnabled = false
                isEnabled = true
                status = .restoreFailed(reason: reply.error?.rawValue)
            } else if reply.error == .externalDivergence {
                status = .macOSOverride(targetPercent: targetPercent, effectiveLimitPercent: nil)
            } else {
                status = .unverified(targetPercent: targetPercent, reason: reply.error?.rawValue)
            }
            return false
        }
        // A newly launched helper starts at zero and reloads the ownership journal.
        guard state.generation >= generation || state.generation == 0 else { return false }
        generation = max(generation, state.generation)
        isEnabled = state.lifecycle != .idle
        isRestoring = state.lifecycle == .restoring && state.pendingConfirmation
        desiredEnabled = state.lifecycle == .active || state.lifecycle == .applying
        if isEnabled, let target = state.targetPercent {
            if target == targetPercent { edited = false }
            if !edited {
                targetPercent = Self.clamp(target)
                if !dragging { previewPercent = targetPercent }
            }
            if state.lifecycle == .active, ChargeLimitPolicy.allowedRange.contains(target),
               defaults.integer(forKey: Self.targetKey) != target {
                defaults.set(target, forKey: Self.targetKey)
            }
        }
        if state.lifecycle == .active || state.lifecycle == .idle,
           defaults.bool(forKey: Self.enabledKey) != isEnabled {
            defaults.set(isEnabled, forKey: Self.enabledKey)
        }
        confirmed = state.lifecycle == .active ? state : nil
        deriveStatus(from: state)
        if observe { self.observe(state) }
        return true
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

    private func stopObserving() {
        polling?.cancel()
        polling = nil
        cancelObservation?()
        cancelObservation = nil
    }

    private func preferencesChanged() {
        guard visible, confirmed != nil, !writing, !installing else { return }
        // A notification never authorizes installation. Reuse the live XPC
        // read instead of rechecking the whole signed bundle once per minute.
        stopObserving()
        operation?.cancel()
        operation = Task {
            let reply = await client.readState()
            guard !Task.isCancelled else { return }
            if reply.state == nil { updateOnboarding(.needsUpdate) }
            receive(reply)
        }
    }

    private func observe(_ state: ChargeLimitHelperState) {
        guard visible else { return }
        if state.pendingConfirmation {
            poll()
        } else if state.lifecycle == .active {
            // The Darwin notification is a hint only. Re-read the authenticated
            // helper even when the OS doesn't post it for a particular change.
            cancelObservation = observeChanges { [weak self] in self?.preferencesChanged() }
            polling = Task { [weak self, revalidationInterval] in
                do { try await Task.sleep(for: revalidationInterval) } catch { return }
                self?.preferencesChanged()
            }
        }
    }

    private func poll() {
        polling = Task { [weak self, pollInterval] in
            for _ in 0..<60 {
                do { try await Task.sleep(for: pollInterval) } catch { return }
                guard let self, self.visible else { return }
                let reply = await self.client.readState()
                guard self.receive(reply, observe: false), let state = reply.state else { return }
                if !state.pendingConfirmation {
                    self.observe(state)
                    return
                }
            }
            guard let self else { return }
            if self.isRestoring {
                self.isRestoring = false
                self.status = .restoreFailed(reason: "Confirmation timed out")
            } else {
                self.status = .unverified(targetPercent: self.targetPercent, reason: "Confirmation timed out")
            }
        }
    }

    var statusText: String {
        if isRestoring { return "Restoring…" }
        if needsUpdate && supportsActivation { return "Helper update required" }
        if case .restoreFailed = status { return "Restore failed" }
        if needsUpdate { return "Restore previous settings" }
        if !supportsActivation && !isEnabled { return "Requires macOS 27" }
        if shouldShowOnboarding && !isEnabled {
            if onboardingState == .failed { return "Helper not authorized · Enable to retry" }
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
