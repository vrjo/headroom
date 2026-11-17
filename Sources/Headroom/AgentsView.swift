import SwiftUI
import HeadroomQueryCore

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
    var remoteRows: [RemoteAgentRow]? = nil
    var notice: String? = nil
}

/// Form des Statuspunkts (Ziel 1): arbeitet/wartet = Scheibe, idle = Ring, left running = Quadrat.
enum AgentDotShape: Equatable {
    case disc, ring, square
}

/// Pulsierender Statuspunkt auf Core-Animation-Ebene (E26, R10): Die Animation läuft im Render-Server
/// und kostet den Hauptthread nichts – eine SwiftUI-`repeatForever` würde ihn bei jedem Bild beschäftigen.
final class PulseLayerView: NSView {
    static let animationKey = "pulse"
    /// Nur für Snapshots: erzwingt „Bewegung reduzieren“ an oder aus.
    static var reduceMotionOverride: Bool?
    static var reduceMotionNow: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    let dot = CALayer()
    /// Eigener Verweis, damit `deinit` den Beobachter ohne Zugriff auf `NSWorkspace.shared` entfernen kann.
    private let center = NSWorkspace.shared.notificationCenter
    private var shape: AgentDotShape = .disc
    private var last: (pulsing: Bool, color: NSColor)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(dot)
        // Live: schaltet der Nutzer „Bewegung reduzieren“ um, ändert sich der offene Punkt sofort.
        center.addObserver(self, selector: #selector(displayOptionsChanged),
                           name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        configure(shape: .disc)
    }

    required init?(coder: NSCoder) { nil }

    deinit { center.removeObserver(self) }

    @objc private func displayOptionsChanged(_ note: Notification) {
        guard let last else { return }
        apply(pulsing: last.pulsing, color: last.color, reduceMotion: Self.reduceMotionNow)
    }

    /// Form und Größe: Scheibe 7 pt, Ring 7 pt mit 1 pt Rand, Quadrat 5 × 5 pt.
    func configure(shape: AgentDotShape) {
        self.shape = shape
        let side: CGFloat = shape == .square ? 5 : 7
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        dot.cornerRadius = shape == .square ? 0 : side / 2
        dot.borderWidth = shape == .ring ? 1 : 0
        CATransaction.commit()
        needsLayout = true
        applyColor()
    }

    private func applyColor() {
        guard let color = last?.color else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if shape == .ring {
            dot.backgroundColor = nil
            dot.borderColor = color.cgColor
        } else {
            dot.backgroundColor = color.cgColor
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    /// Pulsieren nur, wenn gewünscht und Bewegung nicht reduziert ist. Die Animation wird nur angehängt, wenn
    /// der Schlüssel fehlt: Ein Neuanhängen je Messlauf ließe den Takt jedes Mal von vorn beginnen.
    func apply(pulsing: Bool, color: NSColor, reduceMotion: Bool) {
        last = (pulsing, color)
        applyColor()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.opacity = 1
        CATransaction.commit()
        if pulsing && !reduceMotion {
            guard dot.animation(forKey: Self.animationKey) == nil else { return }
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.35
            pulse.duration = 0.8
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            // Ohne das würde die Animation entfernt, wenn das Fenster verschwindet (Dashboard schließt).
            pulse.isRemovedOnCompletion = false
            dot.add(pulse, forKey: Self.animationKey)
        } else {
            dot.removeAllAnimations()
        }
    }
}

/// Statuspunkt einer Chat-Zeile in einer 10 × 40 pt Spalte.
struct AgentStatusDot: NSViewRepresentable {
    enum State: Equatable {
        case working(Color), waiting, idle, leftRunning
    }

    let state: State

    func makeNSView(context: Context) -> PulseLayerView {
        let view = PulseLayerView(frame: NSRect(x: 0, y: 0, width: 10, height: 40))
        update(view)
        return view
    }

    func updateNSView(_ view: PulseLayerView, context: Context) { update(view) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PulseLayerView, context: Context) -> CGSize? {
        CGSize(width: 10, height: 40)
    }

    private func update(_ view: PulseLayerView) {
        let shape: AgentDotShape
        let color: NSColor
        var pulsing = false
        switch state {
        case .working(let tint):
            shape = .disc
            color = NSColor(tint)
            pulsing = true
        case .waiting:
            shape = .disc
            color = NSColor(Nebula.body)
        case .idle:
            shape = .ring
            color = NSColor(Nebula.mute)
        case .leftRunning:
            shape = .square
            color = NSColor(Nebula.body)
        }
        view.configure(shape: shape)
        view.apply(pulsing: pulsing, color: color, reduceMotion: PulseLayerView.reduceMotionNow)
    }
}

extension AgentStatusDot.State {
    /// [D1]: Modellton (`HistoryPalette`) oder Werkzeugfarbe (`AgentToolColor`) aus der reinen Regel `AgentsLayout.chatDot`.
    init(_ dot: ChatDot) {
        switch dot {
        case .working(.model(let model)): self = .working(HistoryPalette.color(model))
        case .working(.tool(let tool)): self = .working(AgentToolColor.color(for: .chat(tool)) ?? Nebula.body)
        case .waiting: self = .waiting
        case .idle: self = .idle
        case .leftRunning: self = .leftRunning
        }
    }
}

/// Rein, ohne Modell – für Snapshots und den Höhentest.
struct AgentsDashboard: View {
    let sections: [AgentHostSection]
    let reserve: AgentsReserve
    /// Gruppe je Chat-id mit Hysterese (R6), vom Modell geführt; fehlt ein Eintrag, gilt idle.
    var groups: [String: AgentGroup] = [:]
    var sinceMinutes: [String: Int] = [:]
    var historyNow: TimeInterval? = nil
    var promptPreview: (String, Int64) -> String? = { _, _ in nil }
    var promptOnHover = false
    /// Aufgeklappte Hauptchats (ids); ihre laufenden Agenten stehen als eingerückte Zeilen darunter.
    var expanded: Set<String> = []
    var onToggle: (String) -> Void = { _ in }
    var armedID: String? = nil
    /// Höhe, ab der die Chat-Liste scrollt (K4b setzt sie aus dem Bildschirm).
    var listCeiling: Double = .greatestFiniteMagnitude
    /// nil → kein Quit-Knopf.
    var onQuit: ((AgentChat) -> Void)? = nil
    var onSettings: () -> Void = {}
    var onExplain: () -> Void = {}
    var selectedTab: AgentsTab = .all
    var onSelectTab: (AgentsTab) -> Void = { _ in }
    var surface: AgentsSurface = .bubble
    var onPin: () -> Void = {}
    var keepExpanded = false
    var onKeepExpanded: () -> Void = {}
    var allRowsLimit: Int = AgentsLayout.maxAllRows
    var boardWidth: CGFloat = BoardWidth.defaultWidth
    var onTimelineHeightChanged: () -> Void = {}

    private var hosts: [String] { sections.filter { !$0.isLocal && $0.remoteRows != nil }.map(\.id) }
    private var activeSections: [AgentHostSection] {
        guard !hosts.isEmpty else { return sections }
        switch selectedTab {
        case .all: return Array(sections.filter(\.isLocal).prefix(1))
        case .local: return sections.filter(\.isLocal)
        case .host(let alias): return sections.filter { $0.id == alias }
        }
    }
    private var combined: (rows: [AgentRow], more: Int)? {
        guard !hosts.isEmpty, selectedTab == .all else { return nil }
        return AgentsLayout.allRows(local: sections.first(where: \.isLocal)?.report?.chats ?? [], groups: groups,
                                    remote: sections.flatMap { $0.remoteRows ?? [] }, hosts: hosts, frozen: frozenOrder, expanded: expanded, limit: allRowsLimit)
    }

    /// Sichtbare Streifen bestimmen die Zusatzhöhe der Liste und ob die Legende erscheint.
    private var timelineCount: Int {
        if let combined { return AgentsLayout.timelineCount(in: combined.rows) }
        return activeSections.filter { $0.remoteRows == nil }.reduce(0) { count, section in
            count + AgentsLayout.timelineCount(in: AgentsLayout.rows(
                section.report?.chats ?? [], groups: groups, expanded: expanded, frozen: nil))
        }
    }

    /// Töne der Legende ([D4]): nur Modelle und Werkzeuge, die in den sichtbaren Zeilen und Streifen vorkommen.
    private var legendTones: [DotTone] {
        let chats = activeSections.flatMap { $0.report?.chats ?? [] }
        if let combined { return AgentsLayout.legendEntries(rows: combined.rows, chats: chats, now: historyNow) }
        let rows = activeSections.filter { $0.remoteRows == nil }.flatMap {
            AgentsLayout.rows($0.report?.chats ?? [], groups: groups, expanded: expanded, frozen: nil)
        }
        return AgentsLayout.legendEntries(rows: rows, chats: chats, now: historyNow)
    }

    /// **Solange der Zeiger auf den Zeilen steht, steht die Reihenfolge** – wie bei `ProgramList`:
    /// Werte laufen weiter, nur die Plätze bleiben, Neues kommt ans Ende. Eigener Zustand,
    /// nicht der der Programmliste.
    @State private var frozenOrder: [String]?

    var body: some View {
        let timelineCount = timelineCount
        VStack(spacing: 0) {
            header
            Rectangle().fill(Nebula.hair).frame(height: 1)
            if !hosts.isEmpty { tabBar }
            ForEach(Array(activeSections.enumerated()), id: \.element.id) { index, section in
                if index > 0 { Rectangle().fill(Nebula.hair).frame(height: 1) }
                AgentHostSectionView(
                    section: section, groups: groups, sinceMinutes: sinceMinutes, historyNow: historyNow, promptPreview: promptPreview, promptOnHover: promptOnHover, expanded: expanded, reserve: reserve, frozen: frozenOrder,
                    armedID: armedID, listCeiling: listCeiling, onQuit: onQuit, onToggle: onToggle,
                    onFreeze: { frozenOrder = $0 },
                    allRows: combined, allSections: sections, fixedChrome: !hosts.isEmpty
                )
            }
            if timelineCount > 0 { AgentsLegend(tones: legendTones) }
            footer
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 10)
        .frame(width: surface == .board ? boardWidth : BoardWidth.defaultWidth)
        .onChange(of: timelineCount) { _, _ in onTimelineHeightChanged() }
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(AgentsLayout.tabs(enabledHosts: hosts), id: \.storageID) { tab in
                let contents = tabContents(tab)
                let counts = AgentsLayout.toolCounts(local: contents.flatMap { $0.report?.chats ?? [] },
                                                     remote: contents.flatMap { $0.remoteRows ?? [] })
                Button { onSelectTab(tab) } label: {
                    Text(tab.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(tab == selectedTab ? Nebula.ink : Nebula.mute)
                        .overlay(alignment: .bottom) {
                            GeometryReader { geometry in
                                let total = counts.reduce(0) { $0 + $1.count }
                                HStack(spacing: 0) {
                                    ForEach(counts, id: \.tool.rawValue) { item in
                                        AgentToolColor.color(for: .chat(item.tool))
                                            .frame(width: total > 0 ? geometry.size.width * Double(item.count) / Double(total) : 0)
                                    }
                                }
                                .frame(width: geometry.size.width, alignment: .leading)
                                .background(Color.white.opacity(0.07))
                                .clipShape(Capsule())
                            }
                            .frame(height: 3)
                            .offset(y: 5)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6)
                            .fill(Color.white.opacity(tab == selectedTab ? 0.10 : 0)))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .frame(height: AgentsLayout.tabBarHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(Nebula.hair).frame(height: 1) }
    }

    private func tabContents(_ tab: AgentsTab) -> [AgentHostSection] {
        switch tab {
        case .all: return sections
        case .local: return sections.filter(\.isLocal)
        case .host(let alias): return sections.filter { $0.id == alias }
        }
    }

    private var header: some View {
        let contents = tabContents(selectedTab)
        let count = AgentsCounting.header(local: contents.flatMap { $0.report?.chats ?? [] },
                                          groups: groups, remote: contents.flatMap { $0.remoteRows ?? [] })
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 0) {
                Text("AI agents")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Nebula.ink)
                Spacer(minLength: 0)
                Button(action: onKeepExpanded) {
                    Image(systemName: "rectangle.expand.vertical")
                        .font(.system(size: 12))
                        .foregroundStyle(keepExpanded ? Nebula.ink : Nebula.mute)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Keep chats expanded")
                .accessibilityLabel("Keep chats expanded")
                .padding(.trailing, 8)
                icon(surface == .board ? "xmark" : "pin", action: onPin)
                    .help(surface == .board ? "Close board" : "Keep on screen")
                    .accessibilityLabel(surface == .board ? "Close board" : "Keep on screen")
            }
            .frame(height: 22)
            HStack(spacing: 0) {
                Text(count.text)
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.body)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Text("Memory")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.mute)
                    .lineLimit(1)
                    .frame(width: AgentColumns.memory, alignment: .trailing)
            }
            .frame(height: 16)
        }
        // Rechter Rand wie in den Zeilen (6 pt Innenabstand), damit die Köpfe über den Zahlen stehen.
        .padding(.trailing, 6)
        .frame(height: 44)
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

/// Eine kleine Legende für alle Verlauf-Streifen: Modellfarben (nur die zu sehenden), die Treppe „effort“,
/// wenn Platz ist auch Hauptchat und Agenten. Steht über der Fußzeile; passt nicht alles, entfällt zuerst der
/// rechte Teil, dann die Treppe (`ViewThatFits`).
struct AgentsLegend: View {
    let tones: [DotTone]

    private func name(_ tone: DotTone) -> String {
        switch tone {
        case .model(let model): return model.display
        case .tool(.codex): return "Codex"
        case .tool(let tool): return tool.rawValue
        }
    }

    private func text(_ value: String) -> some View {
        Text(value).font(.system(size: 9)).foregroundStyle(Nebula.mute).lineLimit(1).fixedSize()
    }

    private var toneItems: some View {
        HStack(spacing: 7) {
            ForEach(Array(tones.enumerated()), id: \.offset) { _, tone in
                HStack(spacing: 3) {
                    Circle().fill(HistoryPalette.color(tone)).frame(width: 6, height: 6)
                    text(name(tone))
                }
            }
        }
    }

    /// Vier Stufen 2/4/6/8 pt hoch: die Balkenhöhe im Streifen ist die Stufe.
    private var effortItems: some View {
        HStack(spacing: 3) {
            HStack(alignment: .bottom, spacing: 1) {
                ForEach([2, 4, 6, 8], id: \.self) { height in
                    RoundedRectangle(cornerRadius: 0.5).fill(Nebula.mute).frame(width: 3, height: CGFloat(height))
                }
            }
            text("effort")
        }
    }

    private var shapeItems: some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 1).fill(Nebula.mute).frame(width: 10, height: 4)
                text("main chat")
            }
            HStack(spacing: 3) {
                VStack(spacing: 1.5) {
                    Rectangle().fill(Nebula.mute).frame(width: 10, height: 1)
                    Rectangle().fill(Nebula.mute).frame(width: 10, height: 1)
                }
                text("agents")
            }
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { toneItems; Spacer(minLength: 8); effortItems; Spacer().frame(width: 8); shapeItems }
            HStack(spacing: 0) { toneItems; Spacer(minLength: 8); effortItems }
            HStack(spacing: 0) { toneItems; Spacer(minLength: 0) }
        }
        .padding(.horizontal, 6)
        .frame(height: CGFloat(AgentsLayout.legendHeight))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Colour is the model. Bar height is the effort. Wide bar main chat, thin lines agents.")
    }
}

/// Spaltenbreiten der Zeilen und der Spaltenköpfe (auch von `AgentPastRow` genutzt).
enum AgentColumns {
    static let tool: CGFloat = 46
    static let memory: CGFloat = 56
    static let gap: CGFloat = 6
    static let status: CGFloat = 10
    /// Spalte des Aufklapp-Pfeils ganz links, in jeder Chat-Zeile (auch leer), damit alle Punkte fluchten.
    static let chevron: CGFloat = 12
    /// Einzug der Agentenzeilen: Pfeilspalte + Innenabstand, damit ihr Punkt unter dem der Chat-Zeile steht.
    static let indent: CGFloat = 24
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
                .fill(tint.map { $0.opacity(0.9) } ?? Color.white.opacity(0.6))
                .frame(width: fill)
        }
        .frame(width: width, height: 3)
    }
}

/// Kopf, Zeilenblock und Apps-Zeile eines Rechners. Die Höhe kommt allein aus der Reserve.
struct AgentHostSectionView: View {
    let section: AgentHostSection
    let groups: [String: AgentGroup]
    let sinceMinutes: [String: Int]
    let historyNow: TimeInterval?
    let promptPreview: (String, Int64) -> String?
    let promptOnHover: Bool
    @State private var historyHover: HistoryHover?
    @State private var hoverPrompt: String?
    let expanded: Set<String>
    let reserve: AgentsReserve
    let frozen: [String]?
    let armedID: String?
    let listCeiling: Double
    let onQuit: ((AgentChat) -> Void)?
    let onToggle: (String) -> Void
    let onFreeze: ([String]?) -> Void

    var allRows: (rows: [AgentRow], more: Int)? = nil
    var allSections: [AgentHostSection] = []
    var fixedChrome = false

    /// Der Testeinstieg setzt nur View-Zustand, niemals Modell- oder Feed-Felder.
    init(section: AgentHostSection, groups: [String: AgentGroup], sinceMinutes: [String: Int] = [:],
         historyNow: TimeInterval?, promptPreview: @escaping (String, Int64) -> String? = { _, _ in nil },
         promptOnHover: Bool = false, expanded: Set<String>, reserve: AgentsReserve, frozen: [String]? = nil,
         armedID: String? = nil, listCeiling: Double = .greatestFiniteMagnitude,
         onQuit: ((AgentChat) -> Void)? = nil, onToggle: @escaping (String) -> Void = { _ in },
         onFreeze: @escaping ([String]?) -> Void = { _ in },
         allRows: (rows: [AgentRow], more: Int)? = nil, allSections: [AgentHostSection] = [],
         fixedChrome: Bool = false, historyHover: HistoryHover? = nil, hoverPrompt: String? = nil) {
        self.section = section
        self.groups = groups
        self.sinceMinutes = sinceMinutes
        self.historyNow = historyNow
        self.promptPreview = promptPreview
        self.promptOnHover = promptOnHover
        self.expanded = expanded
        self.reserve = reserve
        self.frozen = frozen
        self.armedID = armedID
        self.listCeiling = listCeiling
        self.onQuit = onQuit
        self.onToggle = onToggle
        self.onFreeze = onFreeze
        self.allRows = allRows
        self.allSections = allSections
        self.fixedChrome = fixedChrome
        _historyHover = State(initialValue: historyHover)
        _hoverPrompt = State(initialValue: hoverPrompt)
    }

    private func clearHistoryHover() {
        historyHover = nil
        hoverPrompt = nil
    }

    private func updateHistoryHover(_ hit: HistoryHover?, chatID: String) {
        let next = hit.map { HistoryHover(chatID: chatID, phase: $0.phase, agentID: $0.agentID) }
        guard next != historyHover else { return }
        historyHover = next
        hoverPrompt = nil
        if let next, next.agentID == nil, let offset = next.phase?.promptOffset, promptOnHover {
            hoverPrompt = promptPreview(chatID, offset)
        }
    }

    private func hoveredAgent(in chat: AgentChat?) -> SubagentInfo? {
        guard let id = historyHover?.agentID else { return nil }
        return ((chat?.subagents ?? []) + (chat?.pastAgents ?? [])).first { $0.id == id }
    }

    private static let rowHeight = CGFloat(AgentsLayout.rowHeight)

    private var rows: [AgentRow] {
        if let allRows { return allRows.rows }
        if let remote = section.remoteRows { return remote.map { .remote($0) } }
        return AgentsLayout.rows(section.report?.chats ?? [], groups: groups, expanded: expanded, frozen: frozen)
    }

    /// Chat zu einer Zeile des Verlaufs: im Reiter „All“ stehen die Chats in allen Rechnerabschnitten.
    private func chat(_ id: String) -> AgentChat? {
        if let found = section.report?.chats.first(where: { $0.id == id }) { return found }
        for other in allSections {
            if let found = other.report?.chats.first(where: { $0.id == id }) { return found }
        }
        return nil
    }

    private func lane(of agent: SubagentInfo, in chatID: String) -> AgentLane? {
        chat(chatID)?.history?.lanes.first { $0.agentID == agent.id }
    }

    var body: some View {
        let rows = rows
        let blocks = AgentsLayout.blockParts(rows)
        let notice = allRows == nil ? section.notice : nil
        let empty = rows.isEmpty && (allRows != nil || section.remoteRows != nil || section.report?.chats.isEmpty == true)
        let used = max(1, rows.count + (notice != nil ? 1 : 0))
        let slots = AgentsLayout.slots(reserve: reserve, used: used)
        VStack(spacing: 0) {
            if fixedChrome {
                // Gleicher Rand in allen Reitern; Fernrechner bekommen keinen lokalen Last-Block.
                // Im Reiter „All“ beginnt die Liste direkt unter der Reiterleiste, der Platz steht unten.
                if allRows == nil {
                    VStack(spacing: 0) {
                        hostHeader(for: section, working: 0)
                        if section.isLocal { loadBlock }
                        else { Color.clear.frame(height: AgentsLayout.loadBlockHeight) }
                    }
                    .frame(height: 34 + AgentsLayout.loadBlockHeight)
                }
            } else {
                hostHeader(for: section, working: 0)
                if section.isLocal { loadBlock }
            }
            // Wie die Programmliste: feste Höhe, ab dem Deckel scrollt sie; keine Rollbalken.
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        Group {
                        switch row {
                        case .host(let id):
                            overviewHeader(id: id, first: index == 0)
                        case .remote(let remote):
                            RemoteAgentChatRow(row: remote,
                                section: allSections.first { $0.id == remote.host } ?? section)
                        case .chat(let chat):
                            AgentChatRow(chat: chat, section: section, armedID: armedID,
                                         expanded: expanded.contains(chat.id), onQuit: onQuit, onToggle: onToggle,
                                         allowsExpansion: true,
                                         sinceMinutes: sinceMinutes[chat.id])
                        case .agent(let chatID, let agent):
                            AgentSubRow(agent: agent, lane: lane(of: agent, in: chatID), now: historyNow,
                                        highlighted: historyHover?.chatID == chatID && historyHover?.agentID == agent.id)
                        case .more(_, let count):
                            AgentMoreRow(count: count)
                        case .timeline(let chatID):
                            let chat = chat(chatID)
                            AgentsTimelineRow(history: chat?.history, live: chat.map(HistoryRules.live(for:)) ?? .idle,
                                              agentsRunning: (chat?.workingAgents ?? 0) > 0,
                                              now: historyNow, indent: AgentColumns.indent,
                                              tool: chat.flatMap { AgentsLayout.isStandaloneRun($0) ? AgentTool.codex : nil } ?? .claude,
                                              hover: historyHover?.chatID == chatID ? historyHover : nil,
                                              onHover: { updateHistoryHover($0, chatID: chatID) })
                                .equatable()
                        case .summary(let chatID):
                            let chat = chat(chatID)
                            AgentsSummaryRow(history: chat?.history, live: chat.map(HistoryRules.live(for:)) ?? .idle,
                                             agentsRunning: (chat?.workingAgents ?? 0) > 0,
                                             now: historyNow, indent: AgentColumns.indent,
                                             hover: historyHover?.chatID == chatID ? historyHover : nil,
                                             agent: hoveredAgent(in: chat), hoverPrompt: hoverPrompt)
                                .equatable()
                        case .pastAgent(let chatID, let agent):
                            AgentPastRow(agent: agent, lane: lane(of: agent, in: chatID), now: historyNow,
                                         highlighted: historyHover?.chatID == chatID && historyHover?.agentID == agent.id)
                        case .earlier(_, let count):
                            AgentMoreRow(count: count, word: "earlier")
                        }
                        }
                        // [D9] Jede Zeile zeichnet ihr Stück von Fläche und Rahmen des Chat-Blocks selbst.
                        .background(ChatBlockBackground(block: blocks[index]))
                    }
                    if notice != nil || empty {
                        Text(notice ?? "No agents running")
                            .font(.system(size: 12))
                            .foregroundStyle(Nebula.mute)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: Self.rowHeight, maxHeight: Self.rowHeight, alignment: .leading)
                    }
                    if rows.isEmpty && !empty && notice == nil { Color.clear.frame(height: Self.rowHeight) }
                    ForEach(0..<(slots - used), id: \.self) { _ in
                        Color.clear.frame(height: Self.rowHeight)
                    }
                }
            }
            .scrollIndicators(.never)
            .frame(height: CGFloat(AgentsLayout.listHeight(slots: slots, ceiling: listCeiling,
                timelineCount: AgentsLayout.timelineCount(in: rows))))
            .onHover { inside in onFreeze(inside ? rows.map(\.id) : nil) }
            if reserve.appsLine {
                if section.isLocal { appsLine } else { Color.clear.frame(height: 22) }
            }
            // Reiter „All“: der Platz von Rechnerzeile und Last-Block (gleiche Gesamthöhe wie die Einzelreiter) steht unten.
            if fixedChrome && allRows != nil {
                Color.clear.frame(height: 34 + AgentsLayout.loadBlockHeight)
            }
        }
        .onChange(of: historyNow) { _, _ in clearHistoryHover() }
        .onChange(of: promptOnHover) { _, _ in clearHistoryHover() }
        .onChange(of: expanded) { _, value in
            if let historyHover,
               !AgentsLayout.hoverStillValid(historyHover, expanded: value, promptOnHover: promptOnHover) {
                clearHistoryHover()
            }
        }
        .onDisappear { clearHistoryHover() }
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

    /// Überschriftzeile eines Rechners im Reiter „All“ ([D10]): 6 pt frei, darunter die Rechnerzeile; ab der zweiten eine Haarlinie.
    @ViewBuilder
    private func overviewHeader(id: String, first: Bool) -> some View {
        if let target = allSections.first(where: { $0.id == id }) {
            let working = target.notice != nil ? 0
                : AgentsLayout.hostWorking(local: target.isLocal ? (target.report?.chats ?? []) : [],
                                           remote: target.isLocal ? [] : (target.remoteRows ?? []))
            VStack(spacing: 0) {
                Color.clear.frame(height: 6)
                hostHeader(for: target, working: working, showsNotice: true)
            }
            .frame(height: Self.rowHeight)
            .overlay(alignment: .top) {
                if !first { Rectangle().fill(Nebula.hair).frame(height: 1) }
            }
        } else {
            Color.clear.frame(height: Self.rowHeight)
        }
    }

    /// Rechnerzeile (34 pt). `working` > 0 zeigt „n working“ vor dem Watt-Wert (nur die Überschrift im Reiter „All“);
    /// `showsNotice`: Rechner ohne Daten mit gedimmtem Namen und Hinweistext statt Punkten und Werten.
    private func hostHeader(for section: AgentHostSection, working: Int, showsNotice: Bool = false) -> some View {
        let answered = section.report != nil || (section.remoteRows != nil && section.notice == nil)
        let compute = section.computePercent.map { Share.label(min(max($0, 0), 100)) }
        var memory: String?
        if answered, let used = section.usedBytes, let total = section.totalBytes {
            memory = AgentsLayout.memoryHeader(used: used, total: total)
        }
        let watts = section.watts.map { "\($0) W" }
        let notice = showsNotice ? section.notice : nil
        return HStack(spacing: 8) {
            Text(AgentText.clean(section.name))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(notice != nil ? Nebula.mute : Nebula.ink)
                .lineLimit(1)
                .frame(width: 92, alignment: .leading)
            if let notice {
                Text(notice)
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.mute)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            } else {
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
                if working > 0 {
                    Text("\(working) working")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Nebula.body)
                }
                Text(answered ? (watts ?? "—") : "—")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Nebula.body)
            }
        }
        .frame(height: 34)
    }

    // MARK: Last-Block

    /// Wohin die Last geht: Claude, Chats, Other. Immer genau `loadBlockHeight` (6 + 3 × 16 + 6), auch ohne Messwerte,
    /// damit nichts springt, wenn `load` eintrifft.
    private var loadBlock: some View {
        let load = section.report?.load
        let claudeValue = load.map { load -> String in
            var text = Share.label(load.claudeCPU) + " CPU"
            if let gpu = load.claudeGPU { text += " · " + Share.label(gpu) + " GPU" }
            return text
        }
        let claudeParts = load?.claudeParts.map { "\($0.label) \(Share.label($0.percent))" }.joined(separator: " · ")
        // Chats: die Tätigkeit steht im Namen des Teils, der Wert davor ist die Summe.
        let chatParts = load?.chatParts.map(\.label).joined(separator: ", ")
        var other: [String] = []
        if let system = load?.system { other.append("System " + Share.label(system)) }
        other += load?.other.map { "\($0.label) \(Share.label($0.percent))" } ?? []
        return VStack(spacing: 0) {
            loadLine("Claude", value: load == nil ? "—" : claudeValue, parts: claudeParts)
            loadLine("Chats", value: load.map { Share.label($0.chatsCPU) } ?? "—", parts: chatParts)
            loadLine("Other", value: nil, parts: load == nil ? "—" : (other.isEmpty ? "—" : other.joined(separator: " · ")))
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .frame(height: CGFloat(AgentsLayout.loadBlockHeight))
    }

    private func loadLine(_ name: String, value: String?, parts: String?) -> some View {
        HStack(spacing: 6) {
            Text(name)
                .font(.system(size: 11))
                .foregroundStyle(Nebula.body)
                .frame(width: 48, alignment: .leading)
            if let value {
                Text(value)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Nebula.ink)
                    .lineLimit(1)
                    .fixedSize()
            }
            Text(parts ?? "")
                .font(.system(size: 10))
                .foregroundStyle(Nebula.mute)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .frame(height: 16)
    }

    // MARK: Zeilen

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
    let armedID: String?
    let expanded: Bool
    let onQuit: ((AgentChat) -> Void)?
    let onToggle: (String) -> Void
    var allowsExpansion = true
    var sinceMinutes: Int? = nil

    private var memoryShare: Double {
        guard let total = section.totalBytes, total > 0 else { return 0 }
        return Double(chat.footprint) / Double(total)
    }

    /// Zustand des Punkts (Ziel 1): arbeitet = Claude `busy`, bei Codex/agy (kein Status) jede Tätigkeit.
    private var dotState: AgentStatusDot.State {
        AgentStatusDot.State(AgentsLayout.chatDot(chat))
    }

    private var toolColor: Color? { AgentToolColor.color(for: chat.kind) }

    /// Unterzeile ([D2], [D6]): die erste der drei Fassungen, die passt; `emphasized` in `Nebula.ink`, Rest `Nebula.mute`.
    private var detailLine: some View {
        let versions = AgentsLayout.details(chat, cores: section.cores, sinceMinutes: sinceMinutes, expanded: expanded)
        return ViewThatFits(in: .horizontal) {
            // `.tail` gilt für alle; nur die letzte Fassung wird je abgeschnitten (Rückfall).
            ForEach(Array(versions.enumerated()), id: \.offset) { _, parts in
                detailText(parts).truncationMode(.tail)
            }
        }
    }

    private func detailText(_ parts: [DetailPart]) -> some View {
        var result = Text("")
        for (index, part) in parts.enumerated() {
            if index > 0 { result = result + Text(" · ").foregroundColor(Nebula.mute) }
            result = result + Text(part.text).foregroundColor(part.emphasized ? Nebula.ink : Nebula.mute)
        }
        return result.font(.system(size: 10).monospacedDigit()).lineLimit(1)
    }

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
        AgentsLayout.quitTarget(.chat(chat), isLocal: section.isLocal) != nil && onQuit != nil
    }

    private var quitButton: some View {
        Button {
            if let target = AgentsLayout.quitTarget(.chat(chat), isLocal: section.isLocal) { onQuit?(target) }
        } label: {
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

    /// Pfeil für aufklappbare Chats; sonst bleibt die Spalte leer. Keine Animation beim Umschalten.
    @ViewBuilder
    private var chevron: some View {
        if allowsExpansion && AgentsLayout.canExpand(chat) {
            Button { onToggle(chat.id) } label: {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8))
                    .foregroundStyle(Nebula.body)
                    .frame(width: AgentColumns.chevron, height: CGFloat(AgentsLayout.rowHeight))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .transaction { $0.animation = nil }
            .accessibilityLabel(expanded ? "Hide agents" : "Show agents")
        } else {
            Color.clear.frame(width: AgentColumns.chevron, height: CGFloat(AgentsLayout.rowHeight))
        }
    }

    var body: some View {
        let row = HStack(spacing: AgentColumns.gap) {
            chevron
            AgentStatusDot(state: dotState)
                .frame(width: AgentColumns.status, height: CGFloat(AgentsLayout.rowHeight))
            // „left running“ hat kein Werkzeug: der Platz geht an den Titel (dort steht der Quit-Hinweis).
            if toolColor != nil { toolPill }
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if showsQuit && armed {
                        Text("Click again to quit \(AgentText.clean(processName))")
                            .foregroundStyle(Nebula.ink)
                    } else {
                        title
                    }
                }
                .font(.system(size: 12))
                detailLine
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsQuit { quitButton }
            MetricColumn(text: ByteFormat.compact(chat.footprint), share: memoryShare,
                         width: AgentColumns.memory, tint: toolColor)
        }
        .padding(.horizontal, 6)
        .frame(height: CGFloat(AgentsLayout.rowHeight))
        // Fläche und gestrichelter Rahmen des Chats liefert `ChatBlockBackground` ([D9]).
        if let path = chat.project?.path {
            row.help(AgentText.clean(path))
        } else {
            row
        }
    }
}

/// Laufender Subagent unter einem aufgeklappten Hauptchat: Typ und Beschreibung, darunter Modell und Stufe.
private struct AgentSubRow: View {
    let agent: SubagentInfo
    var lane: AgentLane? = nil
    var now: TimeInterval? = nil
    var highlighted = false

    var body: some View {
        HStack(spacing: AgentColumns.gap) {
            AgentStatusDot(state: .working(HistoryPalette.color(AgentsLayout.agentDot(agent, lane: lane))))
                .frame(width: AgentColumns.status, height: CGFloat(AgentsLayout.rowHeight))
            VStack(alignment: .leading, spacing: 2) {
                let title = AgentsLayout.agentTitle(agent)
                (Text(title.name).foregroundStyle(Nebula.ink)
                    + Text(" " + title.rest).foregroundStyle(Nebula.body))
                    .font(.system(size: 12))
                Text(AgentsLayout.agentDetail(agent, lane: lane, now: now))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(Nebula.mute)
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, AgentColumns.indent)
        .padding(.trailing, 6)
        .frame(height: CGFloat(AgentsLayout.rowHeight))
        .background(Rectangle().fill(Color.white.opacity(highlighted ? 0.04 : 0)))
    }
}

/// Fläche (Weiß 4 %, Radius 6) und gestrichelter Rahmen eines Chat-Blocks; jede Zeile zeichnet nur ihr Stück ([D9]).
private struct ChatBlockBackground: View {
    let block: ChatBlock

    var body: some View {
        ZStack {
            switch block.part {
            case .none:
                Color.clear
            case .single:
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.04))
            case .top:
                UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 0, bottomTrailingRadius: 0,
                                       topTrailingRadius: 6, style: .continuous).fill(Color.white.opacity(0.04))
            case .middle:
                Rectangle().fill(Color.white.opacity(0.04))
            case .bottom:
                UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 6, bottomTrailingRadius: 6,
                                       topTrailingRadius: 0, style: .continuous).fill(Color.white.opacity(0.04))
            }
            if block.dashed && block.part != .none {
                ChatBlockEdge(part: block.part)
                    .stroke(Nebula.mute, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        }
    }
}

/// Offener Rahmenpfad eines Zeilenstücks: oben ohne untere Kante, Mitte nur Seiten, unten ohne obere Kante.
private struct ChatBlockEdge: Shape {
    let part: ChatBlock.Part

    func path(in rect: CGRect) -> Path {
        let radius: CGFloat = 5.5   // Radius 6 abzüglich der halben Linienbreite, wie `strokeBorder`
        let left = rect.minX + 0.5, right = rect.maxX - 0.5
        let hasTop = part == .single || part == .top
        let hasBottom = part == .single || part == .bottom
        let top = hasTop ? rect.minY + 0.5 : rect.minY
        let bottom = hasBottom ? rect.maxY - 0.5 : rect.maxY
        var path = Path()
        switch part {
        case .none:
            break
        case .single:
            path.addRoundedRect(in: CGRect(x: left, y: top, width: right - left, height: bottom - top),
                                cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        case .top:
            path.move(to: CGPoint(x: left, y: bottom))
            path.addLine(to: CGPoint(x: left, y: top + radius))
            path.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: left + radius, y: top), radius: radius)
            path.addLine(to: CGPoint(x: right - radius, y: top))
            path.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: right, y: top + radius), radius: radius)
            path.addLine(to: CGPoint(x: right, y: bottom))
        case .middle:
            path.move(to: CGPoint(x: left, y: top))
            path.addLine(to: CGPoint(x: left, y: bottom))
            path.move(to: CGPoint(x: right, y: top))
            path.addLine(to: CGPoint(x: right, y: bottom))
        case .bottom:
            path.move(to: CGPoint(x: left, y: top))
            path.addLine(to: CGPoint(x: left, y: bottom - radius))
            path.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left + radius, y: bottom), radius: radius)
            path.addLine(to: CGPoint(x: right - radius, y: bottom))
            path.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: right, y: bottom - radius), radius: radius)
            path.addLine(to: CGPoint(x: right, y: top))
        }
        return path
    }
}

/// Überlauf der Agentenliste: „+ n more“ oder „+ n earlier“.
private struct AgentMoreRow: View {
    let count: Int
    var word = "more"

    var body: some View {
        Text("+ \(count) \(word)")
            .font(.system(size: 11))
            .foregroundStyle(Nebula.mute)
            .padding(.leading, AgentColumns.indent)
            .frame(maxWidth: .infinity, minHeight: CGFloat(AgentsLayout.rowHeight),
                   maxHeight: CGFloat(AgentsLayout.rowHeight), alignment: .leading)
    }
}

/// Hängt `AgentsDashboard` ans Modell.
struct AgentsView: View {
    @Environment(\.agentsSurface) private var surface
    let model: MonitorModel
    @ObservedObject var feed: AgentsFeed
    let explain: () -> Void
    let boardWidth: CGFloat

    init(model: MonitorModel, boardWidth: CGFloat = BoardWidth.defaultWidth, explain: @escaping () -> Void) {
        self.model = model
        self.feed = model.agentsFeed
        self.boardWidth = boardWidth
        self.explain = explain
    }

    var body: some View {
        AgentsDashboard(
            sections: [localSection] + remoteSections,
            reserve: feed.state.reserve[surface],
            groups: feed.state.groups,
            sinceMinutes: feed.state.sinceMinutes,
            historyNow: feed.state.historyNow,
            promptPreview: { model.agentPromptPreview(chatID: $0, offset: $1) },
            promptOnHover: feed.state.promptOnHover,
            expanded: feed.state.expanded,
            onToggle: { model.toggleAgentChat($0, surface: surface) },
            armedID: feed.state.armedID,
            listCeiling: feed.state.listCeiling,
            onQuit: { model.quitLeftRunning($0) },
            onSettings: {
                if surface == .board { AppDelegate.menuBar?.openBubbleFromBoard(page: .settings) }
                else { model.page = .settings }
            },
            onExplain: {
                if surface == .board { AppDelegate.menuBar?.openBubbleFromBoard(page: .explanation) }
                else { explain() }
            },
            selectedTab: selectedTab,
            onSelectTab: { model.selectAgentsTab(AgentsLayout.storageKey($0), surface: surface) },
            surface: surface,
            onPin: {
                if surface == .board { FloatingWindow.unpinAgentsBoard() }
                else { FloatingWindow.pinAgentsBoard(model: model) }
            },
            keepExpanded: feed.state.keepExpanded,
            onKeepExpanded: { model.setAgentsKeepExpanded(!feed.state.keepExpanded, surface: surface) },
            allRowsLimit: allRowsLimit,
            boardWidth: boardWidth,
            onTimelineHeightChanged: { model.agentTimelineHeightChanged() }
        )
        .overlay(alignment: .trailing) {
            if surface == .board { BoardWidthGrabber(width: boardWidth) }
        }
        .onAppear { growReserve() }
        .onChange(of: visibleRows) { _, _ in growReserve() }
        .onChange(of: appsLine) { _, _ in growReserve() }
    }

    private var selectedTab: AgentsTab {
        AgentsLayout.selectedTab(stored: feed.state.agentsTab, enabledHosts: feed.state.remoteHosts)
    }

    private var allRowsLimit: Int {
        surface == .board ? AgentsLayout.maxAllRowsBoard : AgentsLayout.maxAllRows
    }

    private var visibleRows: Int {
        if feed.state.remoteHosts.isEmpty || selectedTab == .local {
            return max(1, AgentsLayout.rows(feed.state.report?.chats ?? [], groups: feed.state.groups,
                                          expanded: feed.state.expanded, frozen: nil).count)
        }
        return AgentsLayout.visibleRows(tab: selectedTab, report: feed.state.report,
                                        remoteStates: feed.state.remoteStates, groups: feed.state.groups, expanded: feed.state.expanded, limit: allRowsLimit)
    }

    private var appsLine: Bool { feed.state.report?.apps.contains { $0.footprint > 0 } == true }

    private func growReserve() { model.growAgentReserve(visibleRows: visibleRows, appsLine: appsLine, surface: surface) }

    private var remoteSections: [AgentHostSection] {
        feed.state.remoteHosts.map { alias in
            Self.remoteSection(feed.state.remoteStates.first { $0.alias == alias } ?? RemoteHostState(alias: alias))
        }
    }

    /// Auch Snapshots nutzen die echte Zustandsabbildung, ohne Modell oder Defaults.
    static func remoteSection(_ state: RemoteHostState) -> AgentHostSection {
        let system = state.snapshot?.system
        let cells = DotLayout.cells(style: .two, order: [.ram, .cpu, .gpu], visible: [.ram, .cpu, .gpu])
        let steps = RemoteMenuBar.cellSteps(cells: cells, system: system, status: state.status)
        let notice: String?
        switch state.status {
        case .unknown: notice = "Waiting for first answer…"
        case .offline:
            notice = RemoteMonitor.causeText(state.failure ?? .failed, alias: state.alias, everSucceeded: state.everSucceeded)
        case .ok, .stale: notice = nil
        }
        return AgentHostSection(
            id: state.alias, name: state.alias, isLocal: false,
            ramStep: steps.first ?? nil, computeStep: steps.dropFirst().first ?? nil,
            computePercent: system?.cpuPct.flatMap { cpu in
                guard let cores = system?.cores, cores > 0 else { return nil }
                return max(cpu / Double(cores), system?.gpuPct ?? 0)
            }, usedBytes: system?.ramUsed, totalBytes: system?.ramTotal,
            watts: system?.watts.map { Int($0.rounded()) }, cores: system?.cores ?? 1, report: nil,
            remoteRows: notice == nil ? AgentsLayout.remoteRows(alias: state.alias, snapshot: state.snapshot) : [],
            notice: notice)
    }

    private var localSection: AgentHostSection {
        let head = feed.state.head
        return AgentHostSection(
            id: "local", name: "This Mac", isLocal: true,
            ramStep: head.ramStep,
            computeStep: head.computeStep,
            computePercent: head.computePercent,
            usedBytes: head.usedBytes,
            totalBytes: head.totalBytes,
            watts: head.watts,
            cores: head.cores,
            report: feed.state.report
        )
    }
}

/// Der unsichtbare Griff liegt in der Außenkante und braucht keinen Platz im Inhalt.
private struct BoardWidthGrabber: View {
    let width: CGFloat
    @State private var dragStart: (width: CGFloat, pointerX: CGFloat)?
    @State private var hovering = false

    var body: some View {
        Color.clear
            .frame(width: 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { inside in
                guard hovering != inside else { return }
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let board = FloatingWindow.agentsBoard
                    // Die Mausposition im Fenster ändert sich mit dem Layout; die
                    // Bildschirmkoordinate bleibt beim Vermessen des Fensters stabil.
                    let pointerX = NSEvent.mouseLocation.x
                    if dragStart == nil {
                        dragStart = (width, pointerX - drag.translation.width)
                        board.beginContentResize()
                    }
                    if let start = dragStart {
                        board.resizeBoardWidth(to: start.width + (pointerX - start.pointerX))
                    }
                }
                .onEnded { _ in
                    guard dragStart != nil else { return }
                    dragStart = nil
                    FloatingWindow.agentsBoard.endContentResize()
                    FloatingWindow.agentsBoard.persistBoardWidth()
                })
            .onTapGesture(count: 2) {
                let board = FloatingWindow.agentsBoard
                board.resizeBoardWidth(to: BoardWidth.defaultWidth)
                board.persistBoardWidth()
            }
            .onDisappear {
                if hovering {
                    hovering = false
                    NSCursor.pop()
                }
                if dragStart != nil {
                    dragStart = nil
                    FloatingWindow.agentsBoard.endContentResize()
                }
            }
            .accessibilityHidden(true)
    }
}

private extension AgentsTab {
    var storageID: String { AgentsLayout.storageKey(self) }
    var title: String {
        switch self {
        case .all: return "All"
        case .local: return "This Mac"
        case .host(let alias): return alias
        }
    }
}

/// Fern-Zeilen besitzen weder Aufklappzustand noch einen Quit-Callback.
private struct RemoteAgentChatRow: View {
    let row: RemoteAgentRow
    let section: AgentHostSection

    private var tint: Color { AgentToolColor.color(for: .chat(AgentTool(rawValue: row.agent.tool) ?? .codex)) ?? Nebula.body }
    private var detail: String { AgentsLayout.remoteDetail(row.agent) }
    private var dot: AgentStatusDot.State { AgentStatusDot.State(AgentsLayout.remoteDot(row.agent)) }

    var body: some View {
        HStack(spacing: AgentColumns.gap) {
            Color.clear.frame(width: AgentColumns.chevron)
            AgentStatusDot(state: dot).frame(width: AgentColumns.status, height: AgentsLayout.rowHeight)
            Text(row.agent.tool == "agy" ? "agy" : row.agent.tool.capitalized)
                .font(.system(size: 10, weight: .medium)).foregroundStyle(tint)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(tint.opacity(0.18)))
                .frame(width: AgentColumns.tool, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(AgentsLayout.remoteLabel(row.agent)).font(.system(size: 12)).foregroundStyle(Nebula.ink)
                Text(detail).font(.system(size: 10).monospacedDigit()).foregroundStyle(Nebula.mute)
            }
            .lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
            MetricColumn(text: row.agent.cpuPct.map { Share.label($0 / Double(max(1, section.cores))) },
                         share: (row.agent.cpuPct ?? 0) / Double(max(1, section.cores)) / 100,
                         width: 32, tint: tint)
            MetricColumn(text: row.agent.ram.map { ByteFormat.compact($0) },
                         share: section.totalBytes.flatMap { total in
                             total > 0 ? Double(row.agent.ram ?? 0) / Double(total) : nil
                         } ?? 0, width: AgentColumns.memory, tint: tint)
        }
        .padding(.horizontal, 6).frame(height: AgentsLayout.rowHeight)
    }
}
