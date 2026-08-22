import SwiftUI

/// Settings, in the program's own visual language rather than a system menu.
///
/// The system menu was quick to build and wrong for two reasons: it looked nothing
/// like the rest, and a bare list of switches gives no idea what any of them do. Every
/// row here carries one line explaining the consequence — that is the difference
/// between a settings list and settings someone can actually use.
struct SettingsView: View {
    @ObservedObject var model: MonitorModel
    let back: () -> Void
    @ObservedObject private var chargeLimit = ChargeLimitClient.shared
    @State private var chargeLimitDiagnosticsOpen = false

    private var accent: Color { Nebula.accent(model.sample.level) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(action: back) {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        Text("Back").font(.system(size: 13))
                    }
                    .foregroundStyle(Nebula.body)
                }
                .buttonStyle(.plain)
                Spacer()
                Text("Settings")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Nebula.ink)
            }
            .padding(.bottom, 18)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    group("HISTORY") {
                        SettingRow(
                            title: "Time span",
                            note: "Everything older is deleted, not just hidden. Four hours is a hard limit that no setting can exceed."
                        ) {
                            Segments(
                                options: HistorySpan.allCases.map { ($0.short, $0) },
                                selection: $model.historySpan,
                                accent: accent
                            )
                        }
                        if model.historySpan == .min15 {
                            // Ehrlich statt still: bei 15 Minuten kann der Radar nichts
                            // mehr melden, weil er 15 Minuten Spanne braucht.
                            Hint("At 15 minutes the growth radar can barely reach a verdict — it needs 15 minutes of span. From 30 minutes it works.")
                        }
                    }

                    group("MENU BAR") {
                        // In der Reihenfolge, in der die Punkte tatsächlich stehen —
                        // eine feste Liste hier hieße, dass die Schalter nach dem
                        // Umsortieren anders sortiert sind als das, was sie schalten.
                        ForEach(model.metricOrder.filter(Metric.dotMetrics.contains)) { metric in
                            SettingRow(
                                title: "\(metric.label) dot",
                                note: dotNote(for: metric),
                                divider: true
                            ) {
                                Switch(
                                    isOn: Binding(
                                        get: { model.showsDot(for: metric) },
                                        set: { model.setDot(metric, visible: $0) }
                                    ),
                                    accent: accent,
                                    // Der letzte verbliebene Punkt bleibt an: ohne Item
                                    // in der Menüleiste wäre das Programm nicht mehr
                                    // erreichbar.
                                    enabled: model.showsDot(for: metric)
                                        ? model.canHideDot(metric)
                                        : true
                                )
                            }
                        }
                        SettingRow(
                            title: "Power readout",
                            note: "Two lines of watts: what the adapter delivers, and what the system draws. Only on Macs whose controller reports it.",
                            divider: true
                        ) {
                            Switch(isOn: $model.showWatts, accent: accent)
                        }
                        SettingRow(
                            title: "Chip temperature",
                            note: "Two lines: the hottest processor core over the hottest spot of the graphics unit.",
                            divider: true
                        ) {
                            Switch(isOn: $model.showTemperature, accent: accent)
                        }
                        SettingRow(
                            title: "Battery percentage",
                            note: "A battery of its own, with the figure inside it. Clicking it opens the power view."
                        ) {
                            Switch(isOn: $model.showBattery, accent: accent)
                        }
                        if model.dotsHidden {
                            // Sagen, statt raten lassen: die Punkte sind nicht abgestürzt,
                            // sie haben keinen Platz mehr.
                            Hint("macOS is hiding the dots right now — the menu bar is full. Close another icon up there, or switch off one of Headroom's readouts to make room.")
                                .padding(.top, 14)
                        }

                        // Eine Geste ohne sichtbaren Griff findet niemand von selbst.
                        Hint("Drag the tabs at the top of the window to put them in your own order. Rearranging these icons in the menu bar — hold Command and drag — moves the tabs to match, and the arrow keeps pointing at the view you are in.")
                            .padding(.top, 14)
                    }

                    group("DISPLAY") {
                        SettingRow(
                            title: "Details panel",
                            note: "The memory breakdown — app, cache, wired, compressed, swap — above the program list.",
                            divider: true
                        ) {
                            Switch(isOn: $model.showDetails, accent: accent)
                        }
                        SettingRow(
                            title: "System and background services",
                            note: "Apple's own daemons and agents. Most run as root and cannot be quit at all; the ones that belong to your login can, and \u{201C}Quit all\u{201D} includes them on purpose. Hidden by default because the list is long.",
                            divider: true
                        ) {
                            Switch(isOn: $model.showEverything, accent: accent)
                        }
                        SettingRow(
                            title: "Group by vendor",
                            note: "Merges programs carrying the same developer signature — Claude and Claude Code become one row.",
                            divider: true
                        ) {
                            Switch(isOn: $model.mergeByTeamID, accent: accent)
                        }
                        SettingRow(
                            title: "Program list on open",
                            note: "Whether the list starts where you left it, or always the same way."
                        ) {
                            Segments(
                                options: SectionStart.allCases.map { ($0.short, $0) },
                                selection: $model.sectionStart,
                                accent: accent
                            )
                        }
                    }

                    group("ALERTS") {
                        SettingRow(
                            title: "Notify on elevated pressure",
                            note: "A notification when pressure first turns amber or red, naming the largest consumer. At most once every ten minutes."
                        ) {
                            Switch(isOn: $model.notifyOnPressure, accent: accent)
                        }
                    }

                    if chargeLimit.isRegistered {
                        group("CHARGE LIMIT") {
                            DisclosureGroup(isExpanded: $chargeLimitDiagnosticsOpen) {
                                VStack(alignment: .leading, spacing: 0) {
                                    SettingRow(
                                        title: "Charge gate",
                                        note: chargeLimit.checking
                                            ? "Measuring whether the hardware really stops charging."
                                            : "One-time hardware check. It only works while the Mac is plugged in and charging.",
                                        divider: true
                                    ) {
                                        settingsAction(
                                            chargeLimit.checking ? "Checking…" : "Check",
                                            disabled: chargeLimit.checking
                                        ) { chargeLimit.verifyGate() }
                                    }
                                    SettingRow(
                                        title: "Adapter key search",
                                        note: chargeLimit.probing
                                            ? "Testing candidate hardware keys. This may take a few minutes."
                                            : (chargeLimit.probeResult ?? "Experimental diagnostic for finding active battery operation above the limit."),
                                        divider: true
                                    ) {
                                        settingsAction(
                                            chargeLimit.probing ? "Searching…" : "Search",
                                            disabled: chargeLimit.probing
                                        ) { chargeLimit.probeAdapterKeys() }
                                    }
                                }
                                .padding(.top, 8)
                            } label: {
                                HStack {
                                    Text("Advanced diagnostics")
                                        .font(.system(size: 14))
                                        .foregroundStyle(Nebula.ink)
                                    Spacer()
                                }
                            }
                            .tint(Nebula.body)
                        }
                    }

                    group("SYSTEM") {
                        SettingRow(
                            title: "Launch at login",
                            note: "Requires the program to sit in the Applications folder."
                        ) {
                            Switch(isOn: $model.launchAtLogin, accent: accent)
                        }
                    }

                    group("PRIVACY") {
                        Hint("Nothing leaves this Mac. The program contains no networking code at all. Two files are written, both in ~/Library/Application Support/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Headroom")/ — delete the folder any time and it starts over.")
                    }
                }
                .padding(.bottom, 10)
            }
        }
        .padding(18)
        .frame(width: 384, height: 580)
        .background(Nebula.void)
        .environment(\.colorScheme, .dark)
    }

    private func dotNote(for metric: Metric) -> String {
        switch metric {
        case .ram: return "Memory pressure — the value macOS itself uses to decide whether it must reclaim memory."
        case .cpu: return "Processor load across all cores. Green below 60 %, amber to 85 %, then red."
        case .gpu: return "Graphics load, on the same scale as the processor dot."
        case .energy, .battery, .thermal: return ""
        }
    }

    private func settingsAction(
        _ title: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(disabled ? Nebula.mute : Nebula.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(disabled ? 0.04 : 0.10), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.6)
                .foregroundStyle(Nebula.mute)
            VStack(alignment: .leading, spacing: 0) { content() }
        }
    }
}

// MARK: - Bausteine

/// Titel links, Bedienelement rechts, darunter die Folge in einer Zeile.
private struct SettingRow<Control: View>: View {
    let title: String
    let note: String
    var divider = false
    @ViewBuilder let control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(Nebula.ink)
                Spacer(minLength: 8)
                control
            }
            Text(note)
                .font(.system(size: 12))
                .foregroundStyle(Nebula.mute)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(1)
                .padding(.top, 3)
                .padding(.trailing, 40)
            if divider {
                Rectangle().fill(Nebula.hair).frame(height: 1).padding(.vertical, 11)
            }
        }
        .padding(.bottom, divider ? 0 : 2)
    }
}

private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Nebula.body)
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(1)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Segmentwahl für die wenigen Einstellungen mit mehr als zwei Zuständen.
private struct Segments<Value: Hashable>: View {
    let options: [(String, Value)]
    @Binding var selection: Value
    let accent: Color

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let active = selection == option.1
                Text(option.0)
                    .font(.system(size: 12, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? Nebula.void : Nebula.body)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        active ? AnyShapeStyle(accent.opacity(0.85)) : AnyShapeStyle(Color.clear),
                        in: Capsule()
                    )
                    .contentShape(Capsule())
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.16)) { selection = option.1 }
                    }
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.06), in: Capsule())
    }
}
