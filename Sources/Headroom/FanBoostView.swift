import SwiftUI

/// The helper owns the deadline. Closing this view only stops display updates.
@MainActor
final class FanBoostState: ObservableObject {
    static let shared = FanBoostState()
    @Published private(set) var status: ControlStatus?
    @Published private(set) var busy = false
    @Published private(set) var notice = ""
    private var revision = 0
    var monitoring: Bool { (status?.remaining ?? 0) > 0 || status?.recovering == true }

    enum Action { case setup, remove, start, stop }

    func refresh() async {
        guard !busy else { return }
        revision += 1
        let ticket = revision
        let latest = await ControlService.status()
        guard !Task.isCancelled, !busy, ticket == revision else { return }
        if status != latest {
            if monitoring || latest.ready { notice = "" }
            status = latest
        }
    }

    func run(_ action: Action) async {
        guard !busy, let current = status else { return }
        let active = current.remaining > 0 || current.recovering
        guard active == (action == .stop) else { return }
        busy = true
        revision += 1
        defer { busy = false }
        let result: ControlStatus
        switch action {
        case .setup: result = await ControlService.install()
        case .remove: result = await ControlService.remove()
        case .start: result = await ControlService.start()
        case .stop: result = await ControlService.stop()
        }
        notice = result.message
        status = result
    }
}

struct FanBoostView: View {
    @ObservedObject var modes: FanModes
    @ObservedObject private var boost = FanBoostState.shared
    let settings: Bool
    @State private var confirmRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let state = boost.status {
                let active = state.remaining > 0 || state.recovering
                let color = state.recovering ? Nebula.alert : Nebula.pClusterCurve
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        Image(systemName: "fanblades.fill").foregroundStyle(color)
                        Text(state.recovering ? "Check fans" : "Fan boost")
                            .font(.system(size: 14, weight: .semibold))
                        if state.remaining > 0 {
                            Text("\(state.remaining)s").monospacedDigit().foregroundStyle(color)
                        }
                        Spacer(minLength: 4)
                        Button {
                            let action: FanBoostState.Action = active ? .stop : (state.ready ? .start : .setup)
                            Task { await boost.run(action) }
                        } label: {
                            Text(boost.busy ? "Please wait…" : active ? "Stop & restore" : state.ready ? "Start · 60s" : state.installed ? "Repair helper" : "Set up once")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Nebula.void)
                                .padding(.horizontal, 12).frame(height: 27)
                                .background(color, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(boost.busy || (modes.busy && !active))
                    }
                    if state.remaining > 0 {
                        ProgressView(value: Double(min(60, state.remaining)), total: 60)
                            .tint(color).controlSize(.small)
                    }
                    Text(state.recovering ? "Automatic cooling is not confirmed. Retry Stop & restore." :
                         active ? "Full speed requested. Automatic control resumes when the timer ends." :
                         state.ready ? "Run both fans at full speed for one minute, then return to automatic cooling." :
                         "Approve the helper once for fan boost and power modes. Setup won’t start the fans.")
                        .foregroundStyle(Nebula.body)
                        .fixedSize(horizontal: false, vertical: true)
                    let note = boost.notice.isEmpty ? state.message : boost.notice
                    if !note.isEmpty && !state.recovering {
                        Text(note).foregroundStyle(Nebula.alert).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(Nebula.ink)
                .padding(11)
                .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
                FanModeControls(modes: modes)
                    .disabled(!state.ready || boost.busy || active)
                if settings && state.installed {
                    Button("Remove fan helper…") { confirmRemoval = true }
                        .buttonStyle(.plain).foregroundStyle(Nebula.body)
                        .disabled(active || boost.busy || modes.busy)
                        .confirmationDialog("Remove fan and power controls?", isPresented: $confirmRemoval) {
                            Button("Remove helper", role: .destructive) { Task { await boost.run(.remove) } }
                            Button("Cancel", role: .cancel) {}
                        }
                }
            } else {
                Text("Checking fan controls…").foregroundStyle(Nebula.body)
            }
        }
        .task { await boost.refresh() }
        .task(id: boost.monitoring) {
            guard boost.monitoring else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                await boost.refresh()
            }
        }
    }
}
