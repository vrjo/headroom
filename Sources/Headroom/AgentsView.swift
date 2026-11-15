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
            Text("Sort")
                .font(.system(size: 10))
                .foregroundStyle(Nebula.mute)
                .padding(.trailing, 6)
            HStack(spacing: 0) {
                segment("Memory", .memory)
                segment("Compute", .compute)
            }
            .padding(2)
            .background(Capsule().fill(Color.white.opacity(0.06)))
        }
        .frame(height: 34)
    }

    private func segment(_ title: String, _ value: AgentSort) -> some View {
        let selected = sort == value
        return Button { onSort(value) } label: {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(selected ? Nebula.ink : Nebula.body)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(selected ? Color.white.opacity(0.14) : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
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
        return HStack(spacing: 6) {
            Color.clear.frame(width: 10)
            Text("+ \(more.count) more")
                .font(.system(size: 12))
                .foregroundStyle(Nebula.body)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(ByteFormat.compact(more.footprint))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Nebula.body)
                .frame(width: 64, alignment: .trailing)
            Text(measured ? Share.label(Share.percent(cpuPercent: more.cpuPercent, cores: section.cores)) : "—")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Nebula.body)
                .frame(width: 44, alignment: .trailing)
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

    private var share: Double {
        switch sort {
        case .memory:
            guard let total = section.totalBytes, total > 0 else { return 0 }
            return Double(chat.footprint) / Double(total)
        case .compute:
            return chat.compute(cores: section.cores) / 100
        }
    }

    private var marker: (text: String, color: Color)? {
        if chat.kind == .leftRunning { return ("◦", Nebula.body) }
        switch chat.status {
        case .busy: return ("●", Nebula.ink)
        case .idle: return ("○", Nebula.body)
        case nil: return nil
        }
    }

    private var title: Text {
        let label = AgentsLayout.label(chat)
        let main = Text(label.main).foregroundStyle(Nebula.ink)
        guard let tool = label.tool else { return main }
        return main + Text(" · " + tool).foregroundStyle(Nebula.mute)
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
        let row = ZStack {
            ShareBar(share: share, tone: .white)
                .frame(height: 24)
            HStack(spacing: 6) {
                Text(marker?.text ?? "")
                    .font(.system(size: 10))
                    .foregroundStyle(marker?.color ?? Nebula.body)
                    .frame(width: 10)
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
                Text(ByteFormat.compact(chat.footprint))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Nebula.body)
                    .frame(width: 64, alignment: .trailing)
                Text(measured ? Share.label(chat.compute(cores: section.cores)) : "—")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Nebula.body)
                    .frame(width: 44, alignment: .trailing)
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 28)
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
