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
                    group("PERFORMANCE") {
                        SettingRow(title: Lightweight.title, note: Lightweight.note) {
                            Switch(isOn: $model.lightweightMode, accent: accent)
                        }
                        if model.lightweightMode {
                            Hint(Lightweight.hint).padding(.top, 14)
                        }
                    }

                    group("HISTORY") {
                        SettingRow(
                            title: "Time span",
                            note: Lightweight.timeSpanNote(lightweight: model.lightweightMode)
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
                        SettingRow(
                            title: "Status dots",
                            note: "Two dots: memory on the left, compute — the busier of processor and graphics — on the right. Three dots: processor, graphics and memory each on their own.",
                            divider: true
                        ) {
                            Segments(
                                options: [("Two", DotStyle.two), ("Three", DotStyle.three)],
                                selection: $model.dotStyle,
                                accent: accent
                            )
                        }
                        // Einzelschalter gibt es nur bei drei Punkten; bei zwei ist die
                        // Aufteilung fest, ein Schalter dort würde nichts bewirken.
                        if model.dotStyle == .three {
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
                            note: "Two lines: the hottest processor core over the hottest spot of the graphics unit. Off unless you switch it on.",
                            divider: true
                        ) {
                            Switch(isOn: $model.showTemperature, accent: accent)
                        }
                        SettingRow(
                            title: "Battery percentage",
                            note: "The charge as a plain figure, coloured by whether the battery gains or pays. Clicking it opens the battery view.",
                            divider: true
                        ) {
                            Switch(isOn: $model.showBattery, accent: accent)
                        }
                        SettingRow(
                            title: "AI agents",
                            note: "Shows how many agent chats are working right now. Click it for the agents dashboard. Off: Headroom does not look for agents at all."
                        ) {
                            Switch(isOn: $model.showAIItem, accent: accent)
                        }
                        if model.showAIItem {
                            SettingRow(
                                title: "Show offline peer as –",
                                note: "Shows a dash (AI 1|–) in the menu bar when the other Mac is unreachable. Off: hides the other Mac's side while offline.",
                                divider: true
                            ) {
                                Switch(isOn: $model.showAIPeerUnreachable, accent: accent)
                            }
                            SettingRow(
                                title: "Show activity task on hover",
                                note: "Point at an activity bar to see its task below the chart. Headroom reads prompt text from disk while you point and never saves or sends it.",
                                divider: true
                            ) {
                                Switch(isOn: $model.agentsPromptOnHover, accent: accent)
                            }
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

                    group("REMOTE") {
                        if model.availableRemoteHosts.isEmpty {
                            Hint("No hosts in ~/.ssh/config. Add a Host entry there, then reopen Settings.")
                        }
                        ForEach(model.availableRemoteHosts, id: \.self) { alias in
                            RemoteHostSetting(model: model, alias: alias)
                        }
                        if model.remoteItemsYielded {
                            Hint("Remote Macs are hidden in the menu bar to make room for Headroom's dots. Switch a Mac off and on again to retry.")
                                .padding(.top, 10)
                        }
                        Hint("Headroom must be installed and running on that Mac.")
                            .padding(.top, 10)
                        Hint("Headroom runs ssh <host> with your ssh config. It only reads figures, it never changes anything there.")
                            .padding(.top, 10)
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
                        Hint("Headroom sends nothing to any server and contains no networking code. Remote (off unless you switch a Mac on) starts /usr/bin/ssh to read figures from that Mac, and your other Macs can read this Mac's figures the same way with headroom-query. Its local history and diagnostic files live in ~/Library/Application Support/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Headroom")/ — delete the folder any time and it starts over.")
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
        .onAppear { model.reloadAvailableRemoteHosts() }
    }

    private func dotNote(for metric: Metric) -> String {
        switch metric {
        case .ram: return "Used memory and the pressure macOS reports. It turns red only under critical pressure, not because memory is full."
        case .cpu: return "Processor load across all cores. The colour runs from green at idle through amber at 60 % to red at full load."
        case .gpu: return "Graphics load, on the same colour scale as the processor dot."
        case .energy, .battery, .thermal, .agents: return ""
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

// Entwürfe gehören zum Alias, damit Status-Updates keine ungespeicherte Eingabe ersetzen.
private struct RemoteHostSetting: View {
    @ObservedObject var model: MonitorModel
    let alias: String
    @State private var advancedOpen = false
    @State private var pathDraft: String?
    @State private var pathInvalid = false

    private var active: Bool { model.remoteHosts.contains(alias) }
    private var state: RemoteHostState? { model.remoteStates.first { $0.alias == alias } }
    private var savedPath: String { model.remoteHostPaths[alias] ?? RemoteHostList.defaultRemotePath }

    private var statusNote: String {
        let status: String
        if state?.status == .ok {
            status = "Connected"
        } else if let state = state, let failure = state.failure {
            status = RemoteMonitor.causeText(failure, alias: alias, everSucceeded: state.everSucceeded)
        } else {
            status = "Waiting for first answer…"
        }
        return status + (state?.reuseOff == true ? " — connection reuse off (home folder path too long)" : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingRow(title: AgentsLayout.deviceName(alias), note: statusNote, divider: true, connected: state?.status == .ok) {
                Switch(
                    isOn: Binding(
                        get: { active },
                        set: { model.setRemoteHost(alias, enabled: $0) }
                    ),
                    accent: Nebula.control,
                    enabled: active || model.remoteHosts.count < RemoteHostList.maxHosts
                )
            }
            if active {
                DisclosureGroup(isExpanded: $advancedOpen) {
                    SettingRow(title: "Path on that Mac", note: "Press Enter to save.") {
                        TextField("Path on that Mac", text: Binding(
                            get: { pathDraft ?? savedPath },
                            set: {
                                pathDraft = $0
                                pathInvalid = !RemoteHostList.isValidRemotePath($0)
                            }
                        ))
                        .font(.system(size: 11, design: .monospaced))
                        .textFieldStyle(.plain)
                        .padding(4)
                        .frame(width: 220)
                        .overlay {
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(pathInvalid ? Color(red: 1, green: 0.45, blue: 0.48) : Nebula.hair)
                        }
                        .onSubmit {
                            // Nur das Modell darf speichern; ein abgelehnter Entwurf bleibt sichtbar.
                            pathInvalid = !model.setRemotePath(pathDraft ?? savedPath, for: alias)
                            if !pathInvalid { pathDraft = nil }
                        }
                        .accessibilityLabel("Path on \(AgentsLayout.deviceName(alias))")
                    }
                    .padding(.top, 8)
                } label: {
                    Text("Advanced")
                        .font(.system(size: 12))
                        .foregroundStyle(Nebula.body)
                }
                .tint(Nebula.body)
                .padding(.bottom, 12)
            }
        }
    }
}

/// Titel links, Bedienelement rechts, darunter die Folge in einer Zeile.
private struct SettingRow<Control: View>: View {
    let title: String
    let note: String
    var divider = false
    var connected = false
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
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if connected {
                    let green = LoadColor.rgb(for: 0, dark: true)
                    Circle()
                        .fill(Color(red: green.r, green: green.g, blue: green.b))
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
                Text(note)
                    .font(.system(size: 12))
                    .foregroundStyle(Nebula.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(1)
            }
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
