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

    /// **Bedienung ist kein Zustand.** Die Schalter trugen die Ampelfarbe des
    /// Speicherdrucks — bei angespanntem Speicher stand die ganze Seite in Warngelb, als
    /// wäre jede Einstellung ein Problem. Dieselbe Regel wie beim Ansichtsschalter:
    /// Navigation und Bedienung sind neutral, Farbe gehört dem Zustand.
    private var accent: Color { Nebula.control }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Settings", back: back)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    group("FANS") { FanControls(model: model, showSpeeds: true) }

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
                        ForEach(Metric.dotMetrics) { metric in
                            SettingRow(
                                title: metric == .cpu ? "CPU + GPU dot" : "RAM dot",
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
                            note: "The charge as a plain figure, coloured by whether the battery gains or pays. Clicking it opens the battery view."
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
                        Hint("Swipe sideways to switch tabs. Command-drag menu bar icons to reorder them. Hidden items come last. The CPU + GPU dot opens CPU.")
                            .padding(.top, 14)
                    }

                    group("DISPLAY") {
                        SettingRow(
                            title: "Details panel",
                            note: "Memory breakdown at the bottom of the RAM list.",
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
                        // Ein Schalter auf „an“, hinter dem macOS jede Mitteilung verwirft,
                        // ist eine Lüge. Der Grund steht deshalb direkt darunter.
                        if model.notifyOnPressure, let problem = model.notificationProblem {
                            Hint(problem).padding(.top, 10)
                        }
                    }
                    .onAppear { model.refreshNotificationStatus() }

                    // Was installiert ist, wird hier verwaltet; was gerade gilt, steht in
                    // der Batterie-Ansicht. Die Trennung ist der halbe Grund, warum dort
                    // wieder Platz ist.
                    if chargeLimit.isRegistered {
                        group("CHARGE LIMIT") {
                            SettingRow(
                                title: "Helper",
                                note: "Runs with system rights and keeps the limit while the app is closed. Removing it restores normal charging first.",
                                divider: true
                            ) {
                                settingsAction("Remove", disabled: chargeLimit.busy) { chargeLimit.removeHelper() }
                            }

                            // **Ein Angebot, keine Sperre.** Der laufende Helfer hält das
                            // Limit korrekt; ihm fehlt nur die selbsttätige Prüfung. Wer
                            // ihn lässt, verliert nichts — und ohne diese Zeile erführe
                            // niemand, dass es etwas zu gewinnen gibt.
                            // Nicht auf Rechnern ohne Gatter: der einzige Gewinn wäre
                            // eine Prüfung, die es dort gar nicht zu machen gibt.
                            if chargeLimit.helperIsOlderThanApp, !chargeLimit.needsUpdate,
                               chargeLimit.state.supported {
                                SettingRow(
                                    title: "Newer helper available",
                                    // Der Satz hängt an dem, was der laufende Helfer kann:
                                    // Fassung 6 prüft schon selbst, ihr fehlen nur die
                                    // Zuverlässigkeitskorrekturen aus Fassung 7.
                                    note: chargeLimit.helperChecksGateItself
                                        ? "A newer helper with reliability fixes is available. Replacing it needs your password."
                                        : "The installed one keeps the limit but only checks the charge gate when you press Check. The newer one does it by itself during a charge. Replacing it needs your password.",
                                    divider: true
                                ) {
                                    settingsAction("Update", disabled: chargeLimit.busy) { chargeLimit.install() }
                                }
                            }

                            // **Eingeklappt, weil beides Nachschlag ist.** Das Gatter
                            // prüft sich seit dieser Fassung beim nächsten Ladevorgang
                            // selbst, und die Schlüsselsuche hat ihre Antwort längst
                            // gegeben. Wer nachsehen will, findet beides; im Weg steht
                            // es niemandem mehr.
                            DisclosureGroup(isExpanded: $chargeLimitDiagnosticsOpen) {
                                VStack(alignment: .leading, spacing: 0) {
                                    SettingRow(
                                        title: "Charge gate",
                                        note: gateNote,
                                        divider: true
                                    ) {
                                        settingsAction(
                                            chargeLimit.checking ? "Checking…" : "Check",
                                            disabled: chargeLimit.checking
                                        ) { chargeLimit.verifyGate() }
                                    }
                                    SettingRow(
                                        title: "Adapter key search",
                                        note: probeNote,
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
                        // Der Helfer beweist das Gatter jetzt von selbst — und tut das
                        // womöglich, während dieses Fenster geschlossen war. Ohne diesen
                        // Griff stünde hier weiter „noch nicht bewiesen", obwohl es das
                        // längst ist.
                        .onAppear { chargeLimit.refreshInstallation() }
                    }

                    group("SYSTEM") {
                        SettingRow(
                            title: "Launch at login",
                            note: "Registered with macOS once — it then appears under Login Items in System Settings. If registration is refused, Headroom retries at every start instead of silently giving up."
                        ) {
                            Switch(isOn: $model.launchAtLogin, accent: accent)
                        }
                    }

                    group("PRIVACY") {
                        Hint("Nothing leaves this Mac. The program contains no networking code. Its local history and diagnostic files live in ~/Library/Application Support/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Headroom")/ — delete the folder any time and it starts over.")
                    }
                }
                .padding(.bottom, 10)
            }
            // Wie in der Hauptansicht: keine Leiste, auch nicht auf einem System, das
            // sie dauerhaft einblendet.
            .scrollIndicators(.never)
        }
        .padding(18)
        .frame(width: 384, height: 580)
        .background(Nebula.void)
        .environment(\.colorScheme, .dark)
    }

    private func dotNote(for metric: Metric) -> String {
        switch metric {
        case .ram: return "Wired and compressed memory as a share of RAM. System warnings raise the colour to amber or red."
        case .cpu: return "The busier of CPU and GPU sets the colour, from cyan through green and yellow to red."
        case .gpu: return "Graphics load, on the same scale as the processor dot."
        case .energy, .battery, .thermal, .fans: return ""
        }
    }

    /// Was die Gatter-Prüfung zuletzt ergeben hat — zuerst der Zweck, dann der Befund.
    ///
    /// Der Knopf ist seit der selbsttätigen Prüfung ein Nachschlag, kein Auftrag; genau
    /// das muss die Zeile sagen, sonst liest sie sich wie eine offene Aufgabe.
    private var gateNote: String {
        // **Ohne Gatter gibt es nichts zu prüfen.** Diese Zeile stand einmal auch auf
        // Rechnern, deren Hardware den Schlüssel gar nicht kennt — und versprach dort
        // gleich dreimal etwas Unmögliches: eine selbsttätige Messung, einen Schalter,
        // den es nicht gibt, und einen Knopf, der im Helfer sofort wieder umkehrt.
        guard chargeLimit.state.supported else {
            return "This Mac's power controller has no charge gate, so there is nothing to measure."
        }
        if chargeLimit.checking {
            return "Measuring — charging pauses for up to about 25 seconds."
        }
        if let error = chargeLimit.checkError {
            return "The check did not complete: \(error)"
        }
        if chargeLimit.state.proven {
            return "Proven on this Mac: charging really stops at the limit."
        }

        // **Wer prüft, hängt am laufenden Helfer, nicht an dieser App.** Die
        // selbsttätige Messung kam erst mit Fassung 6; ein älterer Helfer hält das Limit
        // einwandfrei, misst aber nur auf Knopfdruck. Stünde hier trotzdem „prüft sich
        // von selbst", wartete man auf etwas, das dieser Helfer nicht kann.
        //
        // Und selbst der neue misst nur bei **eingeschaltetem** Limit — auch das gehört
        // in den Satz, sonst ist es wieder ein Versprechen mit verschwiegener Bedingung.
        let manual = "Press Check while the Mac is plugged in and charging."
        guard chargeLimit.helperChecksGateItself else {
            if chargeLimit.state.faultCode == 2 {
                return "The stop command had no effect when last measured. \(manual)"
            }
            return "Not proven yet. \(manual)"
        }
        let next = chargeLimit.state.enabled
            ? "the check runs by itself during the next charge"
            : "the check runs by itself during the next charge with the limit switched on"
        // Zwei ist der Code für „geschrieben, zurückgelesen, und der Strom floss weiter“
        // — die einzige Messung, die den Schlüssel wirklich belastet.
        if chargeLimit.state.faultCode == 2 {
            return "The stop command had no effect when last measured — \(next)."
        }
        return "Not proven yet — \(next). The button re-runs it now; it needs the Mac plugged in and charging."
    }

    /// Zweck und Befund der Schlüsselsuche, immer beides: ein Ergebnis ohne Frage sagt
    /// so wenig wie eine Frage ohne Ergebnis.
    private var probeNote: String {
        let purpose = "Looks for a way to run on battery above the limit."
        if chargeLimit.probing { return purpose + " Testing candidate keys — a few minutes." }
        return purpose + " " + (chargeLimit.probeResult ?? "Never searched on this Mac.")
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

struct FanControls: View {
    @ObservedObject var model: MonitorModel
    var showSpeeds = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showSpeeds {
                let reading = model.fanTrace.last
                HStack {
                    Image(systemName: "fanblades.fill")
                    Text("Fan 1  \(reading?.first.map(String.init) ?? "—") rpm     Fan 2  \(reading?.second.map(String.init) ?? "—") rpm")
                        .monospacedDigit()
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Nebula.ink)
                Text("Boost temporarily overrides automatic fan speed.")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.body)
            }
            FanBoostView(modes: model.fanModes, settings: showSpeeds)
            Rectangle().fill(Nebula.hair).frame(height: 1)
            if showSpeeds {
                HStack {
                    Text("Fan warning only")
                    Slider(value: Binding(get: { Double(model.fanWarningRPM) },
                                          set: { model.fanWarningRPM = Int($0) }),
                           in: 1000...7000, step: 100)
                        .tint(Nebula.pClusterCurve)
                        .accessibilityLabel("Fan warning in rpm")
                    Text("\(String(model.fanWarningRPM)) rpm")
                        .monospacedDigit()
                        .foregroundStyle(model.fanWarning ? Nebula.alert : Nebula.pClusterCurve)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Nebula.ink)
                .help("The fan icon turns amber at this speed. This warning only changes the display.")
            }
            HStack {
                Text("Show fastest fan in menu bar")
                Spacer()
                Switch(isOn: $model.showFans, accent: Nebula.control)
            }
            .font(.system(size: 13))
            .foregroundStyle(Nebula.ink)
        }
    }
}

struct FanModeControls: View {
    @ObservedObject var modes: FanModes

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(FanPowerSource.allCases, id: \.self) { source in
                HStack {
                    Text(source.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Nebula.ink)
                    Spacer()
                    if let state = modes.state, let mode = source.mode(in: state.report) {
                        PowerModeSlider(source: source, current: mode, state: state) { selection in
                            Task { await modes.change(selection, for: source) }
                        }
                        .disabled(modes.busy)
                    } else {
                        Text(modes.state == nil ? "Reading…" : "Power mode unavailable")
                            .foregroundStyle(Nebula.body)
                    }
                }
                .frame(height: 29)
            }
            if !modes.message.isEmpty {
                Text(modes.message).foregroundStyle(Nebula.ink)
            }
            Text("Power modes stay set after quitting. Quiet can reduce performance. High allows faster fans under load.")
                .foregroundStyle(Nebula.body)
        }
        .font(.system(size: 11))
        .fixedSize(horizontal: false, vertical: true)
        .task { await modes.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await modes.refresh() }
        }
    }
}

private struct PowerModeSlider: View {
    let source: FanPowerSource
    let current: FanPowerMode
    let state: FanPowerState
    let commit: (FanPowerMode) -> Void
    @GestureState private var preview: FanPowerMode?
    @Environment(\.isEnabled) private var enabled
    private let width: CGFloat = 222

    var body: some View {
        HStack(spacing: 0) {
            ForEach(FanPowerMode.allCases, id: \.self) { mode in
                let selected = mode == (preview ?? current)
                Text(mode.title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Nebula.void : Nebula.body)
                    .frame(maxWidth: .infinity)
                    .frame(height: 25)
                    .background(selected ? Nebula.control : Color.clear, in: Capsule())
                    .opacity(state.supports(mode) || mode == current ? 1 : 0.4)
            }
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($preview) { drag, value, _ in
                    value = target(drag.location)
                }
                .onEnded { drag in
                    if let mode = target(drag.location), mode != current { commit(mode) }
                }
        )
        .padding(2)
        .background(Color.white.opacity(0.08), in: Capsule())
        .opacity(enabled ? 1 : 0.7)
        .accessibilityRepresentation {
            Picker(source.title, selection: Binding(get: { current }, set: commit)) {
                ForEach(FanPowerMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode).disabled(!state.supports(mode))
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private func target(_ location: CGPoint) -> FanPowerMode? {
        guard enabled, (-8...33).contains(location.y),
              let mode = FanPowerMode.at(x: location.x, width: width),
              state.supports(mode) else { return nil }
        return mode
    }
}
