import SwiftUI

struct FanControlView: View {
    @ObservedObject var model: MonitorModel
    let settings: Bool
    @ObservedObject var fans = FanController.shared
    @State private var slider = FanSlider()
    @State private var confirmRemoval = false

    private func degrees(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))°C" } ?? "—"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("CPU  \(degrees(model.thermalReading.cpuMax))")
                Spacer()
                Text("GPU  \(degrees(model.thermalReading.gpuMax))")
            }
            .monospacedDigit()
            .foregroundStyle(Nebula.body)

            if let bounds = fans.status?.bounds, fans.status?.confirmedAuto == true || fans.status?.confirmedManual != nil {
                controls(bounds)
            } else if let indicator = fans.indicator {
                HStack {
                    Text(indicator).foregroundStyle(Nebula.alert)
                    Spacer()
                    Button("Auto (macOS)") { fans.releaseToAuto() }
                }
                if fans.installed && fans.status == nil {
                    Button("Update fan helper…") { Task { await fans.configure(install: true) } }
                        .disabled(!fans.canConfigure)
                }
            } else if !fans.installed {
                Text("Install the fan helper to set a manual speed.")
                Button("Set up fan helper…") { Task { await fans.configure(install: true) } }
                    .disabled(fans.configuring)
            } else {
                Text("Checking fan controls…")
            }
            if !fans.notice.isEmpty {
                Text(fans.notice).foregroundStyle(Nebula.alert)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if settings && fans.installed {
                Button("Remove fan helper…") { confirmRemoval = true }
                    .disabled(!fans.canConfigure)
                    .confirmationDialog("Remove fan helper?", isPresented: $confirmRemoval) {
                        Button("Remove helper", role: .destructive) {
                            Task { await fans.configure(install: false) }
                        }
                    }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(Nebula.ink)
        .tint(Nebula.pClusterCurve)
        .padding(11)
        .background(Nebula.pClusterCurve.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
        .onDisappear { slider = FanSlider() }
        .onChange(of: fans.pending) { _, action in
            if action == .releaseToAuto { slider = FanSlider() }
        }
    }

    @ViewBuilder private func controls(_ bounds: ClosedRange<Int>) -> some View {
        let manual = fans.status?.confirmedManual
        let preset = FanSlider.preset(in: bounds)
        let target = slider.preview ?? fans.pendingRPM ?? manual ?? preset
        HStack {
            Picker("Fan mode", selection: Binding(
                get: { manual != nil },
                set: { enabled in
                    if enabled { fans.manual(target) }
                    else { fans.releaseToAuto() }
                }
            )) {
                Text("Auto (macOS)").tag(false)
                Text("Manual").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: .infinity)
            if fans.busy { ProgressView().controlSize(.small) }
        }
        VStack(spacing: 5) {
            HStack {
                Text("Target · \(String(bounds.lowerBound))–\(String(bounds.upperBound))")
                Spacer()
                Text("\(String(target)) rpm").monospacedDigit()
            }
            Slider(value: Binding(get: { Double(target) }, set: { slider.drag($0, in: bounds) }),
                   in: Double(bounds.lowerBound)...Double(bounds.upperBound)) { editing in
                if !editing, let rpm = slider.release() { fans.manual(rpm) }
            }
            .accessibilityLabel("Manual fan speed in rpm")
        }
        .disabled(fans.busy)
        HStack {
            Button("Auto") { fans.releaseToAuto() }
                .disabled(fans.indicator == nil)
            Spacer()
            Group {
                Button("\(String(preset)) rpm") { fans.manual(preset) }
                Button("Max") { fans.manual(bounds.upperBound) }
            }
            .disabled(fans.busy)
        }
    }
}
