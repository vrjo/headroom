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

            if let status = fans.status, let bounds = status.bounds,
               status.confirmedAuto || status.confirmedManual != nil || status.confirmedSettling != nil {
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
        let settling = fans.status?.confirmedSettling
        let preset = FanSlider.preset(in: bounds)
        let target = slider.preview ?? fans.pendingRPM ?? settling ?? manual ?? preset
        HStack {
            Picker("Fan mode", selection: Binding(
                get: { manual != nil || settling != nil },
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
            FanSpeedSlider(bounds: bounds, target: target, slider: $slider) { fans.manual($0) }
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

struct FanSpeedSlider: View {
    let bounds: ClosedRange<Int>
    let target: Int
    @Binding var slider: FanSlider
    let commit: (Int) -> Void
    @Environment(\.isEnabled) private var enabled

    static func value(at x: CGFloat, width: CGFloat, in bounds: ClosedRange<Int>) -> Int {
        guard width > 0, x > 0 else { return bounds.lowerBound }
        guard x < width else { return bounds.upperBound }
        return bounds.lowerBound + Int((x / width * CGFloat(bounds.upperBound - bounds.lowerBound)).rounded())
    }

    private func finish(_ rpm: Int) {
        guard enabled else { return }
        slider.drag(Double(rpm), in: bounds)
        if let value = slider.release() { commit(value) }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let fraction = CGFloat(target - bounds.lowerBound) / CGFloat(max(1, bounds.upperBound - bounds.lowerBound))
            let x = width * min(1, max(0, fraction))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12)).frame(height: 5)
                Capsule().fill(Nebula.pClusterCurve.opacity(0.85)).frame(width: x, height: 5)
                Circle().fill(Nebula.ink).frame(width: 14, height: 14)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .offset(x: x - 7)
            }
            .frame(height: 22)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    guard enabled else { return }
                    slider.drag(Double(Self.value(at: drag.location.x, width: width, in: bounds)), in: bounds)
                }
                .onEnded { drag in
                    finish(Self.value(at: drag.location.x, width: width, in: bounds))
                })
        }
        .frame(height: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Manual fan speed")
        .accessibilityValue("\(String(target)) rpm")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: finish(target + 100)
            case .decrement: finish(target - 100)
            @unknown default: break
            }
        }
        .focusable()
        .onKeyPress(.leftArrow) { finish(target - 100); return .handled }
        .onKeyPress(.rightArrow) { finish(target + 100); return .handled }
    }
}
