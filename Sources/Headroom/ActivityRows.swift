import SwiftUI
import AppKit

/// Compact 4-pill Battery timeframe selector (`12h`, `24h`, `3d`, `7d`).
struct BatterySpanPicker: View {
    @Binding var selection: BatteryHistorySpan

    var body: some View {
        HStack(spacing: 2) {
            ForEach(BatteryHistorySpan.allCases) { span in
                let active = selection == span
                Button {
                    if selection != span { selection = span }
                } label: {
                    Text(span.label)
                        .font(.system(size: 9.5, weight: active ? .semibold : .medium).monospacedDigit())
                        .foregroundStyle(active ? Nebula.ink : Nebula.mute)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(active ? Color.white.opacity(0.16) : Color.clear)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Battery history \(span.label)")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(1.5)
        .background(Capsule().fill(Color.white.opacity(0.06)))
    }
}

/// Calm one-click return to live mode whenever a chart moment is pinned.
struct ReturnToLivePill: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Circle()
                    .fill(Nebula.accent(.normal))
                    .frame(width: 5, height: 5)
                Text("Return to Live")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Nebula.ink)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(Color.white.opacity(0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Return to Live")
    }
}

/// Read-only historical process snapshot for CPU, GPU, and Power chart hover/pin.
/// Never falls through to live data and never exposes Quit controls.
struct ActivityHistoryList: View {
    let metric: Metric
    let inspection: Inspection<[ActivityHistory.Row]>

    var body: some View {
        switch inspection {
        case .live:
            EmptyView()
        case .unobserved(let time):
            VStack(alignment: .leading, spacing: 4) {
                Text("No process activity recorded at \(time.formatted(date: .omitted, time: .standard))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Nebula.body)
                Text("Historical process rows are only available for points observed while active.")
                    .font(.system(size: 10))
                    .foregroundStyle(Nebula.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .historical(let time, let rows):
            VStack(alignment: .leading, spacing: 4) {
                Text("Recorded at \(time.formatted(date: .omitted, time: .standard)) · read-only")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(Nebula.mute)
                    .padding(.bottom, 2)

                if rows.isEmpty {
                    Text("No active apps recorded at this moment.")
                        .font(.system(size: 11))
                        .foregroundStyle(Nebula.mute)
                        .padding(.vertical, 4)
                } else {
                    let peak = max(rows.first?.value ?? 1, 0.001)
                    ForEach(rows) { row in
                        ZStack(alignment: .leading) {
                            ActivityBar(share: row.value / peak)
                            HStack(spacing: 8) {
                                Text(row.name)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Nebula.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text(format(row.value))
                                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(Nebula.ink)
                            }
                            .padding(.horizontal, 8)
                        }
                        .frame(height: 28)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func format(_ value: Double) -> String {
        switch metric {
        case .cpu:
            let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
            return String(format: "%.1f %%", value / Double(cores))
        case .gpu:
            return GPUFormat.milliseconds(value)
        case .energy:
            return ProcessEnergyFormat.watts(value)
        default:
            return String(format: "%.1f", value)
        }
    }
}

/// Rootless AGX GPU process breakdown with click-to-expand subprocess details.
struct GPUProcessList: View {
    @ObservedObject var model: MonitorModel
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("ACTIVE GPU APPS")
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(Nebula.mute)
                .padding(.top, 12)

            switch model.gpuActivity.status {
            case .inactive, .measuring:
                Text("Measuring active GPU clients…")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.mute)
                    .padding(.vertical, 4)
            case .unavailable:
                Text("No per-process GPU queue telemetry available on this Mac.")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
            case .ready:
                let groups = model.gpuActivity.groups
                if groups.isEmpty {
                    Text("No active GPU processes right now.")
                        .font(.system(size: 11))
                        .foregroundStyle(Nebula.mute)
                        .padding(.vertical, 4)
                } else {
                    let peak = max(Double(groups.first?.gpuTimeNS ?? 1), 1)
                    let interval = max(model.gpuActivity.intervalSeconds ?? 1, 0.1)
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(groups) { group in
                            let isOpen = expanded.contains(group.id)
                            let rateMS = (Double(group.gpuTimeNS) / 1e6) / interval
                            VStack(alignment: .leading, spacing: 2) {
                                ZStack(alignment: .leading) {
                                    ActivityBar(share: Double(group.gpuTimeNS) / peak)
                                    HStack(spacing: 8) {
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 7, weight: .bold))
                                            .foregroundStyle(Nebula.mute)
                                            .rotationEffect(.degrees(isOpen ? 0 : -90))
                                            .frame(width: 9)

                                        if let icon = group.icon {
                                            Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                                        } else {
                                            Image(systemName: "square.stack.3d.up")
                                                .font(.system(size: 11))
                                                .foregroundStyle(Nebula.mute)
                                                .frame(width: 18)
                                        }

                                        Text(group.name)
                                            .font(.system(size: 12))
                                            .foregroundStyle(Nebula.ink)
                                            .lineLimit(1)

                                        Spacer(minLength: 6)

                                        Text(String(format: "%.0f ms/s", rateMS))
                                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                            .foregroundStyle(Nebula.ink)
                                    }
                                    .padding(.horizontal, 8)
                                }
                                .frame(height: 28)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if isOpen { expanded.remove(group.id) } else { expanded.insert(group.id) }
                                }

                                if isOpen {
                                    VStack(alignment: .leading, spacing: 3) {
                                        ForEach(group.processes) { child in
                                            let childMS = (Double(child.gpuTimeNS ?? 0) / 1e6) / interval
                                            HStack(spacing: 6) {
                                                Text(child.name)
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(Nebula.body)
                                                    .lineLimit(1)
                                                Text("PID \(child.pid)")
                                                    .font(.system(size: 9.5).monospacedDigit())
                                                    .foregroundStyle(Nebula.mute)
                                                Spacer(minLength: 6)
                                                Text(String(format: "%.0f ms/s", childMS))
                                                    .font(.system(size: 10).monospacedDigit())
                                                    .foregroundStyle(Nebula.mute)
                                            }
                                        }
                                    }
                                    .padding(.leading, 32)
                                    .padding(.trailing, 8)
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Transparent fixed-base + variable-app Power decomposition summing to actual System total,
/// with click-to-expand subprocess details showing raw measured CPU energy and GPU queue time.
struct PowerBreakdownList: View {
    let snapshot: ProcessPowerSnapshot
    @Binding var showAllProcesses: Bool
    let compactLimit: Int
    @State private var expanded: Set<String> = []

    var body: some View {
        let limit = showAllProcesses ? Int.max : compactLimit
        let breakdown = snapshot.breakdown(appLimit: limit)
        let peak = max(breakdown.map(\.watts).max() ?? 0.01, 0.01)
        let interval = max(snapshot.gpuIntervalSeconds ?? snapshot.measuredIntervalSeconds ?? 1, 0.1)

        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(breakdown.enumerated()), id: \.offset) { _, item in
                switch item {
                case .base(let watts):
                    PowerStaticRow(
                        icon: "display",
                        title: item.name,
                        watts: watts,
                        share: watts / peak
                    )
                case .other(let watts):
                    if watts >= 0.01 {
                        PowerStaticRow(
                            icon: "ellipsis.circle",
                            title: item.name,
                            watts: watts,
                            share: watts / peak
                        )
                    }
                case .app(let row):
                    let key = row.groupID.isEmpty ? "\(row.pid)" : row.groupID
                    let isOpen = expanded.contains(key)
                    VStack(alignment: .leading, spacing: 2) {
                        ZStack(alignment: .leading) {
                            ActivityBar(share: row.watts / peak)
                            HStack(spacing: 8) {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 7, weight: .bold))
                                    .foregroundStyle(Nebula.mute)
                                    .rotationEffect(.degrees(isOpen ? 0 : -90))
                                    .frame(width: 9)

                                if let icon = row.icon {
                                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                                } else {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Nebula.mute)
                                        .frame(width: 18)
                                }

                                Text(row.name)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Nebula.ink)
                                    .lineLimit(1)
                                    .truncationMode(.tail)

                                Spacer(minLength: 6)

                                Text(ProcessEnergyFormat.watts(row.watts))
                                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(Nebula.ink)
                                    .fixedSize()
                            }
                            .padding(.horizontal, 8)
                        }
                        .frame(height: 28)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if isOpen { expanded.remove(key) } else { expanded.insert(key) }
                        }

                        if isOpen {
                            VStack(alignment: .leading, spacing: 3) {
                                if row.children.isEmpty {
                                    Text("Measured CPU: \(ProcessEnergyFormat.watts(row.measuredCPUWatts))")
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(Nebula.mute)
                                } else {
                                    ForEach(row.children) { child in
                                        HStack(spacing: 6) {
                                            Text(child.process.name)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(Nebula.body)
                                                .lineLimit(1)
                                            Text("PID \(child.process.pid)")
                                                .font(.system(size: 9.5).monospacedDigit())
                                                .foregroundStyle(Nebula.mute)
                                            Spacer(minLength: 6)
                                            Text(childMetrics(child, interval: interval))
                                                .font(.system(size: 9.5).monospacedDigit())
                                                .foregroundStyle(Nebula.mute)
                                                .fixedSize()
                                        }
                                    }
                                }
                            }
                            .padding(.leading, 32)
                            .padding(.trailing, 8)
                            .padding(.vertical, 4)
                        }
                    }
                }
            }

            if snapshot.rows.count > compactLimit {
                Button {
                    showAllProcesses.toggle()
                } label: {
                    Text(showAllProcesses ? "Show top \(compactLimit)" : "Show all \(snapshot.rows.count) apps")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Nebula.body)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if let total = snapshot.systemTotalWatts {
                HStack {
                    Text("Sum matches System total")
                        .font(.system(size: 10))
                        .foregroundStyle(Nebula.mute)
                    Spacer()
                    Text(ProcessEnergyFormat.watts(total))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(Nebula.body)
                }
                .padding(.top, 4)
            }
        }
    }

    private func childMetrics(_ child: ProcessPowerChild, interval: Double) -> String {
        var parts: [String] = []
        if let cpuW = child.cpuWatts, cpuW >= 0.005 {
            parts.append("CPU \(ProcessEnergyFormat.watts(cpuW))")
        } else if let nj = child.energyNJ, nj > 0 {
            parts.append(String(format: "%.0f mJ", Double(nj) / 1e6))
        }
        if let gpuNS = child.gpuTimeNS, gpuNS > 0 {
            let msPerSec = (Double(gpuNS) / 1e6) / interval
            parts.append(String(format: "GPU %.0f ms/s", msPerSec))
        }
        return parts.isEmpty ? "idle" : parts.joined(separator: " · ")
    }
}

private struct PowerStaticRow: View {
    let icon: String
    let title: String
    let watts: Double
    let share: Double

    var body: some View {
        ZStack(alignment: .leading) {
            ActivityBar(share: share, opacity: 0.06)
            HStack(spacing: 8) {
                Spacer().frame(width: 9)
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Nebula.mute)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Nebula.body)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(ProcessEnergyFormat.watts(watts))
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(Nebula.body)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 26)
    }
}

/// Expanded subprocess breakdown for CPU rows.
struct CPUProcessDetail: View {
    @ObservedObject var model: MonitorModel
    let group: AppGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let sorted = group.processes.sorted { $0.cpuPercent > $1.cpuPercent }
            ForEach(sorted) { entry in
                HStack(spacing: 8) {
                    Text(entry.name)
                        .font(.system(size: 11))
                        .foregroundStyle(Nebula.body)
                        .lineLimit(1)
                    Text("PID \(entry.pid)")
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(Nebula.mute)
                    Spacer(minLength: 6)
                    Text(String(format: "%.1f %%", entry.cpuPercent / Double(max(1, ProcessInfo.processInfo.activeProcessorCount))))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(Nebula.mute)
                        .frame(width: 48, alignment: .trailing)
                    TerminateButton(
                        visible: true,
                        enabled: entry.killable && !model.isProtected(group),
                        locked: !entry.killable,
                        forceArmed: model.isForceArmed(entry)
                    ) { forced in
                        model.clickQuit(group, entry: entry, forced: forced)
                    }
                }
            }
        }
        .padding(.leading, 32)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }
}

/// One-step persistent helper setup banner shown before the privileged helper is authorized.
struct HelperOnboardingBanner: View {
    @ObservedObject var chargeLimit: ChargeLimitController

    var body: some View {
        if chargeLimit.shouldShowOnboarding || chargeLimit.onboardingState == .authorizing {
            VStack(alignment: .leading, spacing: 6) {
                Text(chargeLimit.onboardingState == .failed
                     ? "Helper authorization did not complete — retry once to enable persistent charge limits."
                     : "One-step setup for persistent charge limits (survives reboots, no repeat prompts).")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Nebula.body)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button(chargeLimit.onboardingState == .authorizing ? "Authorizing…" : "Authorize helper") {
                        chargeLimit.authorizeHelperInOneStep()
                    }
                    .controlSize(.small)
                    .disabled(chargeLimit.installing || chargeLimit.onboardingState == .authorizing)

                    if chargeLimit.onboardingState != .authorizing {
                        Button("Not now") {
                            chargeLimit.dismissOnboarding()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Nebula.mute)
                    }
                    Spacer()
                }
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .padding(.bottom, 8)
        }
    }
}

private struct ActivityBar: View {
    let share: Double
    var opacity: Double = 0.11

    var body: some View {
        Canvas(opaque: false) { context, size in
            let w = max(0, min(1, share)) * size.width
            guard w > 0 else { return }
            context.fill(
                Path(roundedRect: CGRect(x: 0, y: 0, width: w, height: size.height), cornerRadius: 6),
                with: .linearGradient(
                    Gradient(colors: [.white.opacity(opacity * 0.25), .white.opacity(opacity)]),
                    startPoint: .zero, endPoint: CGPoint(x: w, y: 0)
                )
            )
        }
    }
}

private enum GPUFormat {
    static func milliseconds(_ nanoseconds: Double) -> String {
        guard nanoseconds.isFinite, nanoseconds >= 0 else { return "—" }
        let ms = nanoseconds / 1e6
        if ms < 1 { return "<1 ms" }
        return String(format: "%.0f ms", ms)
    }
}
