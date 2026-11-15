import SwiftUI

/// Ein Rechner-Abschnitt. Die Ansicht nimmt eine Liste davon (M-N1 hängt mbp an, Plan §4).
struct AgentHostSection: Identifiable, Equatable {
    let id: String
    let name: String
    /// Nur lokal gibt es Quit an „left running“.
    let isLocal: Bool
    /// LoadStep; nil → grauer Punkt.
    let ramStep: Int?
    let computeStep: Int?
    /// max(CPU, GPU) 0–100; nil → „—“.
    let computePercent: Double?
    let usedBytes: UInt64?
    let totalBytes: UInt64?
    /// System gesamt; nil → kein Wert.
    let watts: Int?
    let cores: Int
    /// nil → die erste Antwort steht aus.
    let report: AgentReport?
}

/// Rein, ohne Modell – für Snapshots und den Höhentest.
struct AgentsDashboard: View {
    let sections: [AgentHostSection]
    let sort: AgentSort
    let reserve: AgentsReserve
    var armedID: String? = nil
    /// nil → kein Quit-Knopf.
    var onQuit: ((AgentChat) -> Void)? = nil
    var onSettings: () -> Void = {}
    var onExplain: () -> Void = {}
    var onSort: (AgentSort) -> Void = { _ in }

    /// **Solange der Zeiger auf den Zeilen steht, steht die Reihenfolge** – wie bei `ProgramList`:
    /// Werte laufen weiter, nur die Plätze bleiben, Neues kommt ans Ende. Eigener Zustand,
    /// nicht der der Programmliste.
    @State private var frozenOrder: [String]?

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Nebula.hair).frame(height: 1)
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                if index > 0 { Rectangle().fill(Nebula.hair).frame(height: 1) }
                AgentHostSectionView(
                    section: section, sort: sort, reserve: reserve, frozen: frozenOrder,
                    armedID: armedID, onQuit: onQuit, onFreeze: { frozenOrder = $0 }
                )
            }
            footer
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 10)
        .frame(width: 384)
        .onChange(of: sort) { _, _ in frozenOrder = nil }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("AI agents")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Nebula.ink)
            Spacer(minLength: 0)
            sortColumn("Memory", .memory, width: AgentColumns.memory)
            Color.clear.frame(width: AgentColumns.gap)
            sortColumn("Compute", .compute, width: AgentColumns.compute)
        }
        // Rechter Rand wie in den Zeilen (6 pt Innenabstand), damit die Köpfe über den Zahlen stehen.
        .padding(.trailing, 6)
        .frame(height: 34)
    }

    /// Spaltenkopf über einer Zahlenspalte; die aktive Sortierung trägt „▾“.
    private func sortColumn(_ title: String, _ value: AgentSort, width: CGFloat) -> some View {
        let selected = sort == value
        return Button { onSort(value) } label: {
            Text(selected ? title + " ▾" : title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(selected ? Nebula.ink : Nebula.mute)
                .lineLimit(1)
                .frame(width: width, height: 34, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(value == .memory ? "Sort by memory" : "Sort by compute")
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Nebula.hair).frame(height: 1)
            HStack(spacing: 14) {
                // Bis M-R1 gibt es keinen Fernrechner.
                Text("Routing: not set up")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.mute)
                Spacer(minLength: 0)
                icon("gearshape", action: onSettings)
                icon("questionmark.circle", action: onExplain)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 40)
    }

    private func icon(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 12))
                .foregroundStyle(Nebula.body)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Spaltenbreiten der Zeilen, der „+ n more“-Zeile und der Spaltenköpfe.
private enum AgentColumns {
    static let tool: CGFloat = 46
    static let memory: CGFloat = 56
    static let compute: CGFloat = 58
    static let gap: CGFloat = 6
}

/// Farbe je Werkzeug (Marke des Herstellers); zentral, damit Pille und Balken dieselbe nehmen.
enum AgentToolColor {
    static let claude = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
    static let codex = Color(red: 0x10 / 255, green: 0xA3 / 255, blue: 0x7F / 255)
    static let agy = Color(red: 0x42 / 255, green: 0x85 / 255, blue: 0xF4 / 255)

    /// nil bei „left running“ (bleibt weiß).
    static func color(for kind: AgentChat.Kind) -> Color? {
        switch kind {
        case .chat(.claude): return claude
        case .chat(.codex): return codex
        case .chat(.agy): return agy
        case .leftRunning: return nil
        }
    }
}

/// Zahl mit schmalem Balken darunter (Anteil 0…1 der Spaltenbreite). `text == nil` → „—“ und leere Spur.
private struct MetricColumn: View {
    let text: String?
    let share: Double
    let width: CGFloat
    let sorted: Bool
    /// nil → weiß.
    var tint: Color? = nil

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(text ?? "—")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Nebula.body)
                .lineLimit(1)
            bar
        }
        .frame(width: width, alignment: .trailing)
    }

    private var bar: some View {
        let clamped = min(max(share, 0), 1)
        let fill = text == nil || clamped <= 0 ? 0 : max(2, clamped * width)
        return ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.07))
            Capsule()
                .fill(tint.map { $0.opacity(sorted ? 0.9 : 0.45) } ?? Color.white.opacity(sorted ? 0.6 : 0.3))
                .frame(width: fill)
        }
        .frame(width: width, height: 3)
    }
}

/// Kopf, Zeilenblock und Apps-Zeile eines Rechners. Die Höhe kommt allein aus der Reserve.
private struct AgentHostSectionView: View {
    let section: AgentHostSection
    let sort: AgentSort
    let reserve: AgentsReserve
    let frozen: [String]?
    let armedID: String?
    let onQuit: ((AgentChat) -> Void)?
    let onFreeze: ([String]?) -> Void

    private static let rowHeight: CGFloat = 28

    private var plan: AgentRowsPlan {
        AgentsLayout.plan(section.report?.chats ?? [], by: sort, frozen: frozen)
    }

    var body: some View {
        let plan = plan
        let used = plan.rows.count + (plan.more != nil ? 1 : 0)
        // Die Reserve ist maßgeblich. `max` fängt nur den Augenblick ab, in dem die Antwort schon
        // da ist und die Reserve noch nicht nachgezogen hat – sonst würde abgeschnitten.
        let slots = max(reserve.rows, used, 1)
        VStack(spacing: 0) {
            hostHeader
            VStack(spacing: 0) {
                ForEach(Array(plan.rows.enumerated()), id: \.element.id) { _, chat in
                    AgentChatRow(chat: chat, section: section, sort: sort, armedID: armedID, onQuit: onQuit)
                }
                if let more = plan.more { moreRow(more) }
                if let report = section.report, report.chats.isEmpty {
                    Text("No agents running")
                        .font(.system(size: 12))
                        .foregroundStyle(Nebula.mute)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: Self.rowHeight, maxHeight: Self.rowHeight, alignment: .leading)
                }
                ForEach(0..<(slots - max(used, section.report?.chats.isEmpty == true ? 1 : 0)), id: \.self) { _ in
                    Color.clear.frame(height: Self.rowHeight)
                }
            }
            .onHover { inside in onFreeze(inside ? plan.rows.map(\.id) : nil) }
            if reserve.appsLine { appsLine }
        }
    }

    // MARK: Kopf

    private func dot(_ step: Int?) -> some View {
        let color: Color
        if let step {
            let rgb = LoadColor.rgb(for: LoadStep.load(of: step), dark: true)
            color = Color(red: rgb.r, green: rgb.g, blue: rgb.b)
        } else {
            color = Color.white.opacity(0.2)
        }
        return Circle().fill(color).frame(width: 7, height: 7)
    }

    private var hostHeader: some View {
        let answered = section.report != nil
        let compute = section.computePercent.map { Share.label(min(max($0, 0), 100)) }
        var memory: String?
        if answered, let used = section.usedBytes, let total = section.totalBytes {
            memory = AgentsLayout.memoryHeader(used: used, total: total)
        }
        let watts = section.watts.map { "\($0) W" }
        return HStack(spacing: 8) {
            Text(AgentText.clean(section.name))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Nebula.ink)
                .lineLimit(1)
                .frame(width: 92, alignment: .leading)
            HStack(spacing: 3) {
                dot(answered ? section.ramStep : nil)
                dot(answered ? section.computeStep : nil)
            }
            Text(answered ? (compute ?? "—") : "—")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Nebula.body)
                .frame(width: 40, alignment: .trailing)
            Text(memory ?? "—")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Nebula.body)
            Spacer(minLength: 0)
            Text(answered ? (watts ?? "—") : "—")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Nebula.body)
        }
        .frame(height: 34)
    }

    // MARK: Zeilen

    private func moreRow(_ more: AgentMore) -> some View {
        let measured = section.report?.cpuMeasured ?? false
        let percent = Share.percent(cpuPercent: more.cpuPercent, cores: section.cores)
        let memoryShare = (section.totalBytes ?? 0) > 0 ? Double(more.footprint) / Double(section.totalBytes ?? 1) : 0
        return HStack(spacing: AgentColumns.gap) {
            Color.clear.frame(width: 10)
            Color.clear.frame(width: AgentColumns.tool)
            Text("+ \(more.count) more")
                .font(.system(size: 12))
                .foregroundStyle(Nebula.body)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            MetricColumn(text: ByteFormat.compact(more.footprint), share: memoryShare,
                         width: AgentColumns.memory, sorted: sort == .memory)
            MetricColumn(text: measured ? Share.label(percent) : nil, share: percent / 100,
                         width: AgentColumns.compute, sorted: sort == .compute)
        }
        .padding(.horizontal, 6)
        .frame(height: Self.rowHeight)
    }

    private var appsLine: some View {
        let apps = (section.report?.apps ?? []).filter { $0.footprint > 0 }
        let text = apps.isEmpty ? "" : "Apps: " + apps
            .map { "\(AgentText.clean($0.name)) \(ByteFormat.compact($0.footprint))" }
            .joined(separator: " · ")
        return Text(text)
            .font(.system(size: 10))
            .foregroundStyle(Nebula.mute)
            .lineLimit(1)
            .padding(.leading, 16)
            .frame(maxWidth: .infinity, minHeight: 22, maxHeight: 22, alignment: .leading)
    }
}

private struct AgentChatRow: View {
    let chat: AgentChat
    let section: AgentHostSection
    let sort: AgentSort
    let armedID: String?
    let onQuit: ((AgentChat) -> Void)?

    private var memoryShare: Double {
        guard let total = section.totalBytes, total > 0 else { return 0 }
        return Double(chat.footprint) / Double(total)
    }

    private var marker: (text: String, color: Color)? {
        if chat.kind == .leftRunning { return ("◦", Nebula.body) }
        switch chat.status {
        case .busy: return ("●", Nebula.ink)
        case .idle: return ("○", Nebula.body)
        case nil: return nil
        }
    }

    private var toolColor: Color? { AgentToolColor.color(for: chat.kind) }

    /// Werkzeug als Pille in der Werkzeugfarbe; bei „left running“ nur der leere Platz.
    @ViewBuilder
    private var toolPill: some View {
        HStack(spacing: 0) {
            if let name = AgentsLayout.label(chat).tool, let color = toolColor {
                Text(name)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(color.opacity(0.18)))
            }
            Spacer(minLength: 0)
        }
        .frame(width: AgentColumns.tool)
    }

    private var title: Text {
        Text(AgentsLayout.label(chat).main).foregroundStyle(Nebula.ink)
    }

    private var armed: Bool { armedID == chat.id }

    /// Name des übrig gebliebenen Prozesses: der Teil nach „left running: “ (Titel stammt vom Klassifizierer).
    private var processName: String {
        let prefix = "left running: "
        return chat.title.hasPrefix(prefix) ? String(chat.title.dropFirst(prefix.count)) : chat.title
    }

    /// Quit gibt es nur lokal und nur an „left running“ – Chats beendet Headroom nie.
    private var showsQuit: Bool {
        section.isLocal && chat.kind == .leftRunning && onQuit != nil
    }

    private var quitButton: some View {
        Button { onQuit?(chat) } label: {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Color(red: 1, green: 0.45, blue: 0.48))
                .frame(width: 19, height: 19)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(armed ? 0.22 : 0.10))
                )
                // Die Trefferfläche ist größer als das Feld, wie beim Beenden-Knopf der Programmliste.
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Quit this leftover process (SIGTERM). Its child processes keep running.")
        .accessibilityLabel("Quit")
    }

    var body: some View {
        let measured = section.report?.cpuMeasured ?? false
        let row = HStack(spacing: AgentColumns.gap) {
            Text(marker?.text ?? "")
                .font(.system(size: 10))
                .foregroundStyle(marker?.color ?? Nebula.body)
                .frame(width: 10)
            // „left running“ hat kein Werkzeug: der Platz geht an den Titel (dort steht der Quit-Hinweis).
            if toolColor != nil { toolPill }
            Group {
                if showsQuit && armed {
                    Text("Click again to quit \(AgentText.clean(processName))")
                        .foregroundStyle(Nebula.ink)
                } else {
                    title
                }
            }
            .font(.system(size: 12))
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsQuit { quitButton }
            MetricColumn(text: ByteFormat.compact(chat.footprint), share: memoryShare,
                         width: AgentColumns.memory, sorted: sort == .memory, tint: toolColor)
            MetricColumn(text: measured ? Share.label(chat.compute(cores: section.cores)) : nil,
                         share: chat.compute(cores: section.cores) / 100,
                         width: AgentColumns.compute, sorted: sort == .compute, tint: toolColor)
        }
        .padding(.horizontal, 6)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.04)))
        if let path = chat.project?.path {
            row.help(AgentText.clean(path))
        } else {
            row
        }
    }
}

/// Hängt `AgentsDashboard` ans Modell.
struct AgentsView: View {
    @ObservedObject var model: MonitorModel
    let explain: () -> Void

    var body: some View {
        AgentsDashboard(
            sections: [localSection],
            sort: model.agentSort,
            reserve: model.agentReserve,
            armedID: model.armedLeftRunning,
            onQuit: { model.quitLeftRunning($0) },
            onSettings: { model.page = .settings },
            onExplain: explain,
            onSort: { model.agentSort = $0 }
        )
    }

    private var localSection: AgentHostSection {
        // `displayMeasured` ist privat: „noch nicht gemessen“ zeigt sich daran, dass der
        // Menüleisten-Punkt grau (nil) ist.
        let measured = model.menuBar.steps.compute != nil
        let gpu = model.gpu.available ? model.displayGPU : 0
        return AgentHostSection(
            id: "local", name: "This Mac", isLocal: true,
            ramStep: model.menuBar.steps.ram,
            computeStep: model.menuBar.steps.compute,
            computePercent: measured ? max(model.displayCPU, gpu) : nil,
            usedBytes: model.sample.used,
            totalBytes: model.sample.total,
            watts: model.menuBar.watts?.systemTotal,
            cores: model.cpu.coreCount,
            report: model.agentReport
        )
    }
}
