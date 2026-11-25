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
    let cpuStep: Int?
    let deviceLoad: AgentDeviceLoad?
    let usedBytes: UInt64?
    let totalBytes: UInt64?
    /// System gesamt; nil → kein Wert.
    let watts: Int?
    let cores: Int
    /// nil → die erste Antwort steht aus.
    var report: AgentReport?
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
    @State private var showSavedChats = false
    @State var showProcesses = false
    @State private var detailID: String?
    @AppStorage("agentsHistoryMinutes") private var minutes = 60
    let sections: [AgentHostSection]
    let reserve: AgentsReserve
    /// Gruppe je Chat-id mit Hysterese (R6), vom Modell geführt; fehlt ein Eintrag, gilt idle.
    var groups: [String: AgentGroup] = [:]
    var sinceMinutes: [String: Int] = [:]
    var historyNow: TimeInterval? = nil
    var promptPreview: (String, Int64) -> String? = { _, _ in nil }
    var rolloutPreview: (String, RolloutPrompt) -> String? = { _, _ in nil }
    var promptOnHover = false
    /// Aufgeklappte Hauptchats (ids); ihre laufenden Agenten stehen als eingerückte Zeilen darunter.
    var expanded: Set<String> = []
    var onToggle: (String) -> Void = { _ in }
    var armedID: String? = nil
    /// Höhe, ab der die Chat-Liste scrollt (K4b setzt sie aus dem Bildschirm).
    var boardHeightCeiling: CGFloat = .greatestFiniteMagnitude
    var popoverHeightCeiling: CGFloat = .greatestFiniteMagnitude
    /// nil → kein Quit-Knopf.
    var onQuit: ((AgentChat) -> Void)? = nil
    var onSettings: () -> Void = {}
    var onExplain: () -> Void = {}
    var selectedTab: AgentsTab = .all
    var onSelectTab: (AgentsTab) -> Void = { _ in }
    var surface: AgentsSurface = .bubble
    var onPin: () -> Void = {}
    var alwaysOnTop: Binding<Bool> = .constant(false)
    var keepExpanded = false
    var onKeepExpanded: () -> Void = {}
    var allRowsLimit: Int = AgentsLayout.maxAllRows
    var boardWidth: CGFloat = BoardWidth.defaultWidth
    var onBoardHeadingHeightChanged: (CGFloat) -> Void = { _ in }
    var onBoardContentWidthChanged: (CGFloat) -> Void = { _ in }
    var onPopoverHeightChanged: () -> Void = {}
    var onHistorySelection: (String?) -> Void = { _ in }
    var subscriptionUsage: SubscriptionUsageView? = nil
    var isVisible = true

    private var displayed: [AgentHostSection] {
        guard !showProcesses else { return sections }
        let now = Date().timeIntervalSince1970
        return sections.map { section in
            var copy = section
            if var report = section.report {
                let recentWork = report.recentWorkChatIDs
                report.chats = report.chats.filter {
                    AgentsLayout.isRecentlyActiveChat($0, at: now) || recentWork.contains($0.id)
                }
                copy.report = report
            }
            copy.remoteRows = copy.remoteRows?.filter {
                $0.agent.status == "busy" || $0.agent.status == "waiting"
                    || ($0.agent.subagents ?? 0) > 0
                    || $0.agent.status == nil
            }
            return copy
        }
    }

    private var localReport: AgentReport? { sections.first(where: \.isLocal)?.report }
    private var workers: [SoloWorker] { localReport?.soloWorkers ?? [] }
    private var finishedWorkers: [SoloWorker] { localReport?.soloFinishedWorkers ?? [] }
    private var hosts: [String] { displayed.filter { !$0.isLocal && $0.remoteRows != nil }.map(\.id) }
    private var activeSections: [AgentHostSection] {
        guard !hosts.isEmpty else { return displayed }
        switch selectedTab {
        case .all: return Array(displayed.filter(\.isLocal).prefix(1))
        case .local: return displayed.filter(\.isLocal)
        case .host(let alias): return displayed.filter { $0.id == alias }
        }
    }
    private var combined: (rows: [AgentRow], more: Int)? {
        guard !hosts.isEmpty, selectedTab == .all else { return nil }
        return AgentsLayout.allRows(local: displayed.first(where: \.isLocal)?.report?.chats ?? [], groups: groups,
                                    remote: displayed.flatMap { $0.remoteRows ?? [] }, hosts: hosts, frozen: frozenOrder,
                                    expanded: expanded, limit: allRowsLimit, workers: workers)
    }

    /// **Solange der Zeiger auf den Zeilen steht, steht die Reihenfolge** – wie bei `ProgramList`:
    /// Werte laufen weiter, nur die Plätze bleiben, Neues kommt ans Ende. Eigener Zustand,
    /// nicht der der Programmliste.
    @State private var frozenOrder: [String]?
    @StateObject private var hoverModel = TimelineHoverModel()

    var body: some View {
        let topPadding: CGFloat = 18
        let bottomPadding: CGFloat = 10
        let board = surface == .board
        let ceiling = board ? boardHeightCeiling : popoverHeightCeiling
        let sectionRows = activeSections.map(sectionView)
        let reserveHeight = board ? sectionRows.reduce(CGFloat.zero) { $0 + $1.unusedReserveHeight } : 0
        AgentsPanelLayout(ceiling: max(0, ceiling - topPadding - bottomPadding), fillsHeight: board,
                          reserveHeight: reserveHeight) {
            heading.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                if board { onBoardHeadingHeightChanged(height) }
            }
            if board {
                ScrollView(.vertical) {
                    sectionViews(sectionRows)
                        .frame(width: max(0, boardWidth - 2 * BoardWidth.inset))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(BoardScrollIndicator())
                }
                .scrollBounceBehavior(.basedOnSize)
                // Extend the viewport into the trailing gutter while keeping the cards at their normal inset.
                .padding(.trailing, -BoardWidth.inset)
                .onPreferenceChange(BoardRowWidth.self, perform: onBoardContentWidthChanged)
            } else {
                ScrollView(.vertical) { sectionViews(sectionRows) }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.never)
            }
            VStack(spacing: 0) {
                if board, let local = activeSections.first(where: \.isLocal) {
                    AgentAppsLine(apps: local.report?.apps ?? [])
                }
                footer
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { _ in
                if board { onPopoverHeightChanged() }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { _ in
            if !board { onPopoverHeightChanged() }
        }
        .padding(.horizontal, BoardWidth.inset)
        .padding(.top, topPadding)
        .padding(.bottom, bottomPadding)
        .frame(width: surface == .board ? boardWidth : BoardWidth.defaultWidth)
        .coordinateSpace(name: TimelineHoverCallout.coordinateSpace)
        .overlay {
            TimelineHoverOverlayHost(model: hoverModel)
        }
        .background(AgentHistoryDetailWindow(detail: detail, baseWidth: surface == .board ? boardWidth : BoardWidth.defaultWidth)
            .allowsHitTesting(false))
        .onChange(of: detail?.sourceID) { _, id in if id == nil { selectHistory(nil) } }
        .onChange(of: selectedTab) { _, _ in hoverModel.clear() }
        .onChange(of: showProcesses) { _, _ in hoverModel.clear() }
        .onDisappear {
            hoverModel.clear()
            selectHistory(nil)
        }
    }

    private var detail: AgentHistoryDetail? {
        guard let detailID else { return nil }
        let chat = activeSections.lazy.compactMap { section in
            section.report?.chats.first { $0.id == detailID }
        }.first
        let visibleHostIDs = Set(tabContents(selectedTab).map(\.id))
        let worker = (workers + finishedWorkers).first {
            $0.id == detailID && visibleHostIDs.contains(AgentsLayout.soloHost($0))
        }
        guard chat != nil || worker != nil else { return nil }
        return AgentHistoryDetail(chat: chat, now: historyNow, minutes: $minutes,
            promptOnHover: promptOnHover, promptPreview: promptPreview, dismiss: { selectHistory(nil) },
            worker: worker, rolloutPreview: rolloutPreview)
    }

    private func selectHistory(_ id: String?) {
        guard id != detailID else { return }
        detailID = id
        onHistorySelection(id.flatMap { $0.hasPrefix("solo:") ? nil : $0 })
    }

    private var heading: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Nebula.hair).frame(height: 1)
            if !hosts.isEmpty { tabBar }
        }
    }

    private func sectionView(_ section: AgentHostSection) -> AgentHostSectionView {
        AgentHostSectionView(
            section: section, groups: groups, sinceMinutes: sinceMinutes, historyNow: historyNow,
            promptPreview: promptPreview, rolloutPreview: rolloutPreview, promptOnHover: promptOnHover,
            expanded: expanded, reserve: reserve, frozen: frozenOrder, armedID: armedID, onQuit: onQuit,
            onToggle: onToggle, onFreeze: { frozenOrder = $0 }, allRows: combined, allSections: displayed,
            hasHostTabs: !hosts.isEmpty, compact: surface == .bubble, workers: workers,
            onHistory: { selectHistory($0) },
            onContentHeightChanged: { if surface == .board { onPopoverHeightChanged() } },
            hoverModel: hoverModel,
            board: surface == .board,
            isVisible: isVisible
        )
    }

    private func sectionViews(_ sections: [AgentHostSectionView]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(sections.enumerated()), id: \.element.section.id) { index, section in
                if index > 0 { Rectangle().fill(Nebula.hair).frame(height: 1) }
                section
            }
            if let report = localReport {
                let rows = sections.filter { $0.section.isLocal }.flatMap(\.rows)
                OrchestratorWorkerActivity(workers: OrchestratorWorkerActivity.standaloneWorkers(
                    tabOrchestratorWorkers(selectedTab), chatIDs: report.orchestratorChatIDs,
                    rows: rows, expanded: expanded), isVisible: isVisible)
            }
            if let host = AgentsLayout.proHistoryHost(tab: selectedTab, hasHostTabs: !hosts.isEmpty),
               finishedWorkers.contains(where: { AgentsLayout.soloHost($0) == host }) {
                if isVisible {
                    TimelineView(.periodic(from: .now, by: 15)) { timeline in
                        soloHistory(host: host, now: timeline.date.timeIntervalSince1970)
                    }
                } else {
                    soloHistory(host: host, now: Date().timeIntervalSince1970)
                }
            }
        }
    }

    private func soloHistory(host: String, now: TimeInterval) -> some View {
        let finished = AgentsLayout.soloHistory(finishedWorkers, host: host, now: now, minutes: minutes)
        return VStack(alignment: .leading, spacing: 4) {
            Rectangle().fill(Nebula.hair).frame(height: 1)
            Text("Solo-Verlauf").font(.system(size: 11, weight: .semibold))
            if finished.isEmpty {
                Text("Keine abgeschlossenen Solo-Läufe in diesem Zeitraum.")
                    .font(.system(size: 11))
            }
            ForEach(finished) { worker in
                SoloWorkerRow(worker: worker, onHistory: { selectHistory(worker.id) })
                    .measureBoardRow(surface == .board)
            }
        }
        .foregroundStyle(Nebula.body)
        .padding(.vertical, 6)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(AgentsLayout.tabs(enabledHosts: hosts), id: \.storageID) { tab in
                let contents = tabContents(tab)
                let counts = AgentsLayout.toolCounts(local: contents.flatMap { $0.report?.chats ?? [] },
                                                     remote: contents.flatMap { $0.remoteRows ?? [] },
                                                     workers: tabWorkers(contents),
                                                     orchestratorWorkers: tabOrchestratorWorkers(tab))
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
        case .all: return displayed
        case .local: return displayed.filter(\.isLocal)
        case .host(let alias): return displayed.filter { $0.id == alias }
        }
    }

    private func tabWorkers(_ contents: [AgentHostSection]) -> [SoloWorker] {
        let hostIDs = Set(contents.map(\.id))
        return workers.filter { hostIDs.contains(AgentsLayout.soloHost($0)) }
    }

    private func tabOrchestratorWorkers(_ tab: AgentsTab) -> [OrchestratorWorkerStatus] {
        OrchestratorWorkerActivity.liveWorkers(localReport?.orchestratorWorkers ?? [], tab: tab,
                                               localDevice: LocalDeviceIdentity.label)
    }

    private var header: some View {
        let contents = tabContents(selectedTab)
        let count = AgentsCounting.header(local: contents.flatMap { $0.report?.chats ?? [] },
                                          groups: groups, remote: contents.flatMap { $0.remoteRows ?? [] },
                                          workers: tabWorkers(contents),
                                          orchestratorWorkers: tabOrchestratorWorkers(selectedTab))
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 0) {
                Text("KI-Agenten")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Nebula.ink)
                    .fixedSize()
                if surface == .board {
                    BoardDragZone()
                        .overlay {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 10))
                                .foregroundStyle(Nebula.mute)
                                .allowsHitTesting(false)
                        }
                        .frame(minWidth: 16)
                        .accessibilityHidden(true)
                } else {
                    Spacer(minLength: 0)
                }
                AgentHistoryRangePicker(minutes: $minutes)
                Spacer(minLength: 2)
                Button(action: onKeepExpanded) {
                    Image(systemName: "rectangle.expand.vertical")
                        .font(.system(size: 12))
                        .foregroundStyle(keepExpanded ? Nebula.ink : Nebula.mute)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(AgentsLayout.keepExpandedHelp(enabled: keepExpanded))
                .accessibilityLabel("Chats aufgeklappt halten")
                .accessibilityValue(keepExpanded ? "An" : "Aus")
                .padding(.trailing, 4)
                if surface == .board {
                    Button(action: onPin) {
                        Label("Kompakt", systemImage: "menubar.arrow.up.rectangle")
                            .font(.system(size: 11))
                            .foregroundStyle(Nebula.body)
                            .fixedSize()
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Zurück zur kompakten Ansicht in der Menüleiste")
                    .accessibilityLabel("Zurück zur kompakten Ansicht")
                } else {
                    icon("arrow.up.right.square", action: onPin)
                        .help("KI-Board als Fenster öffnen")
                        .accessibilityLabel("KI-Board als Fenster öffnen")
                }
            }
            .frame(height: 26)
            subscriptionUsageView
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
            HStack(spacing: 0) {
                Text(count.text)
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.body)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Text("Speicher")
                    .font(.system(size: 11))
                    .foregroundStyle(Nebula.mute)
                    .lineLimit(1)
                    .frame(width: AgentColumns.memory, alignment: .trailing)
            }
            .frame(height: 16)
        }
        // Rechter Rand wie in den Zeilen (6 pt Innenabstand), damit die Köpfe über den Zahlen stehen.
        .padding(.trailing, 6)
        .padding(.bottom, 4)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var subscriptionUsageView: SubscriptionUsageView {
        var view = subscriptionUsage ?? SubscriptionUsageView()
        // Keep the agent list reachable when the usage section is expanded.
        let budget = surface == .board ? boardHeightCeiling - 250 : popoverHeightCeiling - 160
        view.heightLimit = min(view.heightLimit, max(0, budget))
        return view
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Nebula.hair).frame(height: 1)
            HStack(spacing: surface == .board ? 8 : 14) {
                Button(showProcesses ? "Aktive Chats" : "Prozesse") { showProcesses.toggle() }.buttonStyle(.plain).font(.caption)
                Button("Codex-Hauptchats") { showSavedChats.toggle() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .popover(isPresented: $showSavedChats) { CodexThreads(project: nil) }
                Spacer(minLength: 0)
                if surface == .board {
                    Toggle("Immer oben", isOn: alwaysOnTop)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                        .controlSize(.small)
                        .fixedSize()
                }
                icon("gearshape", action: onSettings)
                icon("questionmark.circle", action: onExplain)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: surface == .board ? 40 : 28)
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

/// Misst Kopf und Fuß zuerst und gibt dem Mittelteil den Platz bis zum Bildschirmrand.
struct AgentsPanelLayout: Layout {
    let ceiling: CGFloat
    let fillsHeight: Bool
    var reserveHeight: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let height = fillsHeight ? proposal.height.flatMap { $0.isFinite ? $0 : nil } : nil
        let (heading, body, footer) = sizes(width: proposal.width, height: height, subviews: subviews)
        let chromeHeight = heading.height + footer.height
        let naturalHeight = chromeHeight + min(max(0, ceiling - chromeHeight), body.height + reserveHeight)
        return CGSize(width: max(heading.width, body.width, footer.width),
                      height: height.map { max($0, chromeHeight) } ?? naturalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (heading, body, footer) = sizes(width: bounds.width, height: bounds.height, subviews: subviews)
        let origins = [bounds.minY, bounds.minY + heading.height, bounds.maxY - footer.height]
        for (index, size) in [heading, body, footer].enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX, y: origins[index]), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: bounds.width, height: size.height))
        }
    }

    private func sizes(width: CGFloat?, height: CGFloat?, subviews: Subviews) -> (CGSize, CGSize, CGSize) {
        let intrinsic = ProposedViewSize(width: width, height: nil)
        let heading = subviews[0].sizeThatFits(intrinsic)
        let footer = subviews[2].sizeThatFits(intrinsic)
        if fillsHeight, let height, let width {
            // The body takes exactly the remaining height: no need to measure the scroll view again.
            return (heading, CGSize(width: width, height: Self.bodyHeight(total: height, heading: heading.height,
                                                                           footer: footer.height)), footer)
        }
        let available = max(0, (height ?? ceiling) - heading.height - footer.height)
        // The scroll view reports its document height when measured without a height proposal.
        // Keep the same scroll view in the hierarchy when the document starts or stops fitting.
        let idealBody = subviews[1].sizeThatFits(intrinsic)
        let bodyHeight = fillsHeight && height != nil ? available : min(available, idealBody.height)
        let body = CGSize(width: idealBody.width, height: bodyHeight)
        return (heading, body, footer)
    }

    static func bodyHeight(total: CGFloat, heading: CGFloat, footer: CGFloat) -> CGFloat {
        max(0, total - heading - footer)
    }
}

private struct BoardRowWidth: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Measure the same row with an unconstrained width while drawing it at the current width.
private struct BoardRowMeasurement: Layout {
    /// The unconstrained size is only measured again after the row's content changed:
    /// SwiftUI calls `updateCache` when the subviews change, not on every layout pass.
    struct Cache { var ideal: CGSize? }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache.ideal = nil }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        subviews[0].sizeThatFits(proposal)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
        let ideal = cache.ideal ?? subviews[0].sizeThatFits(.unspecified)
        cache.ideal = ideal
        subviews[1].place(at: bounds.origin, anchor: .topLeading,
                          proposal: ProposedViewSize(width: ceil(ideal.width), height: 0))
    }
}

private struct BoardMeasuresRowsKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False once the board width is user-fixed or already at its maximum; rows then skip measuring.
    var boardMeasuresRows: Bool {
        get { self[BoardMeasuresRowsKey.self] }
        set { self[BoardMeasuresRowsKey.self] = newValue }
    }
}

private struct BoardRowMeasurementModifier: ViewModifier {
    let enabled: Bool
    @Environment(\.boardMeasuresRows) private var measures

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled && measures {
            BoardRowMeasurement {
                content
                GeometryReader { geometry in
                    Color.clear.preference(key: BoardRowWidth.self, value: geometry.size.width)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        } else {
            content
        }
    }
}

private extension View {
    func measureBoardRow(_ enabled: Bool) -> some View {
        modifier(BoardRowMeasurementModifier(enabled: enabled))
    }
}

private struct BoardScrollIndicator: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.scheduleUpdate() }

    final class Probe: NSView {
        private weak var observedDocument: NSView?
        private weak var observedClip: NSClipView?
        private var updatePending = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleUpdate()
        }

        @objc private func geometryChanged(_ notification: Notification) { scheduleUpdate() }

        func scheduleUpdate() {
            guard !updatePending else { return }
            updatePending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.updatePending = false
                self.updateScrollView()
            }
        }

        private func updateScrollView() {
            guard let scroll = enclosingScrollView, let document = scroll.documentView else { return }
            let clip = scroll.contentView
            if observedDocument !== document || observedClip !== clip {
                let notifications = NotificationCenter.default
                notifications.removeObserver(self)
                for view in [document, clip] {
                    view.postsFrameChangedNotifications = true
                    notifications.addObserver(self, selector: #selector(geometryChanged),
                                              name: NSView.frameDidChangeNotification, object: view)
                }
                observedDocument = document
                observedClip = clip
            }
            if scroll.scrollerStyle != .legacy { scroll.scrollerStyle = .legacy }
            if !scroll.autohidesScrollers { scroll.autohidesScrollers = true }
            if scroll.verticalScrollElasticity != .none { scroll.verticalScrollElasticity = .none }

            if document.frame.height <= clip.bounds.height + 0.5 {
                let top = clip.isFlipped ? document.frame.minY : document.frame.maxY - clip.bounds.height
                if abs(clip.bounds.minY - top) > 0.5 {
                    clip.scroll(to: NSPoint(x: clip.bounds.minX, y: top))
                    scroll.reflectScrolledClipView(clip)
                }
            }
        }
    }
}

/// Spaltenbreiten der Zeilen und der Spaltenköpfe.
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

/// Kopf, Zeilenblock und Apps-Zeile eines Rechners.
struct AgentHostSectionView: View {
    @AppStorage("agentsHistoryMinutes") private var minutes = 60
    let workers: [SoloWorker]
    let section: AgentHostSection
    let groups: [String: AgentGroup]
    let sinceMinutes: [String: Int]
    let historyNow: TimeInterval?
    let promptPreview: (String, Int64) -> String?
    let rolloutPreview: (String, RolloutPrompt) -> String?
    let promptOnHover: Bool
    private let historyHover: HistoryHover?
    private let hoverPrompt: String?
    let expanded: Set<String>
    let reserve: AgentsReserve
    let frozen: [String]?
    let armedID: String?
    let onQuit: ((AgentChat) -> Void)?
    let onToggle: (String) -> Void
    let onFreeze: ([String]?) -> Void
    let onHistory: (String) -> Void
    let onContentHeightChanged: () -> Void
    let hoverModel: TimelineHoverModel?

    var allRows: (rows: [AgentRow], more: Int)? = nil
    var allSections: [AgentHostSection] = []
    let hasHostTabs: Bool
    let compact: Bool
    let board: Bool
    let isVisible: Bool

    /// Der Testeinstieg setzt nur View-Zustand, niemals Modell- oder Feed-Felder.
    init(section: AgentHostSection, groups: [String: AgentGroup], sinceMinutes: [String: Int] = [:],
         historyNow: TimeInterval?, promptPreview: @escaping (String, Int64) -> String? = { _, _ in nil },
         rolloutPreview: @escaping (String, RolloutPrompt) -> String? = { _, _ in nil },
         promptOnHover: Bool = false, expanded: Set<String>, reserve: AgentsReserve, frozen: [String]? = nil,
         armedID: String? = nil,
         onQuit: ((AgentChat) -> Void)? = nil, onToggle: @escaping (String) -> Void = { _ in },
         onFreeze: @escaping ([String]?) -> Void = { _ in },
         allRows: (rows: [AgentRow], more: Int)? = nil, allSections: [AgentHostSection] = [],
         hasHostTabs: Bool = false, compact: Bool = false,
         workers: [SoloWorker] = [],
         historyHover: HistoryHover? = nil, hoverPrompt: String? = nil,
         onHistory: @escaping (String) -> Void = { _ in },
         onContentHeightChanged: @escaping () -> Void = {},
         hoverModel: TimelineHoverModel? = nil,
         board: Bool = false, isVisible: Bool = true) {
        self.section = section
        self.groups = groups
        self.sinceMinutes = sinceMinutes
        self.historyNow = historyNow
        self.promptPreview = promptPreview
        self.rolloutPreview = rolloutPreview
        self.promptOnHover = promptOnHover
        self.expanded = expanded
        self.reserve = reserve
        self.frozen = frozen
        self.armedID = armedID
        self.onQuit = onQuit
        self.onToggle = onToggle
        self.onFreeze = onFreeze
        self.onHistory = onHistory
        self.onContentHeightChanged = onContentHeightChanged
        self.hoverModel = hoverModel
        self.allRows = allRows
        self.allSections = allSections
        self.hasHostTabs = hasHostTabs
        self.compact = compact
        self.board = board
        self.isVisible = isVisible
        self.workers = workers
        self.historyHover = historyHover
        self.hoverPrompt = hoverPrompt
    }

    private static let rowHeight = CGFloat(AgentsLayout.rowHeight)

    fileprivate var rows: [AgentRow] {
        if let allRows { return allRows.rows }
        let native = section.remoteRows?.map { AgentRow.remote($0) }
            ?? AgentsLayout.rows(section.report?.chats ?? [], groups: groups, expanded: expanded, frozen: frozen)
        return native + AgentsLayout.soloRows(workers, host: section.id)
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
        chat(chatID)?.history?.lanes.filter { $0.agentID == agent.id }.max { $0.start < $1.start }
    }

    private var notice: String? { allRows == nil ? section.notice : nil }

    private func unusedSlots(rowCount: Int) -> Int {
        let used = max(1, rowCount + (notice != nil ? 1 : 0))
        return AgentsLayout.slots(reserve: reserve, used: used) - used
    }

    var unusedReserveHeight: CGFloat { CGFloat(unusedSlots(rowCount: rows.count)) * Self.rowHeight }

    var body: some View {
        let rows = rows
        let blocks = AgentsLayout.blockParts(rows)
        let empty = rows.isEmpty && (allRows != nil || section.remoteRows != nil || section.report?.chats.isEmpty == true)
        let placeholder = notice ?? (empty ? "Keine aktiven Agenten" : nil)
        VStack(spacing: 0) {
            if allRows == nil {
                hostHeader(for: section, working: working(in: section))
                if section.isLocal { loadBlock }
                else if !compact && hasHostTabs { Color.clear.frame(height: AgentsLayout.loadBlockHeight) }
            }
            let list = VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    Group {
                    switch row {
                    case .host(let id):
                        overviewHeader(id: id, first: index == 0)
                    case .remote(let remote):
                        RemoteAgentChatRow(row: remote,
                            section: allSections.first { $0.id == remote.host } ?? section)
                            .measureBoardRow(board)
                    case .solo(let worker):
                        SoloWorkerRow(worker: worker, onHistory: { onHistory(worker.id) })
                            .measureBoardRow(board)
                    case .chat(let chat):
                        AgentChatRow(chat: chat, section: section, armedID: armedID,
                                     expanded: expanded.contains(chat.id), onQuit: onQuit, onToggle: onToggle,
                                     sinceMinutes: sinceMinutes[chat.id], onHistory: { onHistory(chat.id) })
                            .measureBoardRow(board)
                    case .agent(let chatID, let agent):
                        AgentSubRow(agent: agent, lane: lane(of: agent, in: chatID), now: historyNow)
                            .measureBoardRow(board)
                    case .more(_, let count):
                        AgentMoreRow(count: count)
                    case .timeline(let chatID):
                        let chat = chat(chatID)
                        AgentsTimelineRow(history: chat?.history, live: chat.map(HistoryRules.live(for:)) ?? .idle,
                                          agentsRunning: (chat?.workingAgents ?? 0) > 0,
                                          now: historyNow, indent: 6,
                                          tool: chat.map(AgentsLayout.chatTool) ?? .claude, mainModel: chat?.model,
                                          mainHost: AgentsLayout.deviceName("local"),
                                          mainRole: chat?.desktopIsInteractive == false ? "Thread" : "Main",
                                          minutes: minutes, hover: historyHover?.chatID == chatID ? historyHover : nil,
                                          hoverPrompt: historyHover?.chatID == chatID ? hoverPrompt : nil,
                                          promptOnHover: promptOnHover, promptPreview: { promptPreview(chatID, $0) },
                                          rolloutPreview: { rolloutPreview(chatID, $0) },
                                          workerTasks: chat.map(AgentsLayout.workerTasks) ?? [:],
                                          workerBadges: chat?.soloTaskBadges ?? [],
                                          hoverModel: hoverModel,
                                          hoverOwner: chatID, isVisible: isVisible)
                            .equatable()
                    case .summary(let chatID):
                        let chat = chat(chatID)
                        AgentsSummaryRow(history: chat?.history, live: chat.map(HistoryRules.live(for:)) ?? .idle,
                                         agentsRunning: (chat?.workingAgents ?? 0) > 0,
                                         now: historyNow, indent: 6,
                                         minutes: minutes)
                            .equatable()
                    }
                    }
                    // [D9] Jede Zeile zeichnet ihr Stück von Fläche und Rahmen des Chat-Blocks selbst.
                    .background(ChatBlockBackground(block: blocks[index]))
                }
                if let placeholder {
                    Text(placeholder)
                        .font(.system(size: 12))
                        .foregroundStyle(Nebula.mute)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: Self.rowHeight, maxHeight: Self.rowHeight, alignment: .leading)
                }
                if !compact {
                    if rows.isEmpty && placeholder == nil { Color.clear.frame(height: Self.rowHeight) }
                    if !board {
                        ForEach(0..<unusedSlots(rowCount: rows.count), id: \.self) { _ in
                            Color.clear.frame(height: Self.rowHeight)
                        }
                    }
                }
            }
            list.onHover { inside in onFreeze(inside ? rows.map(\.id) : nil) }
            if compact && section.isLocal {
                AgentAppsLine(apps: section.report?.apps ?? [], leadingInset: 16)
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { _ in onContentHeightChanged() }
    }

    // MARK: Kopf

    private func working(in section: AgentHostSection) -> Int {
        AgentsLayout.hostWorking(local: section.report?.chats ?? [], remote: section.remoteRows ?? [],
            workers: workers.filter { AgentsLayout.soloHost($0) == section.id })
    }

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
            VStack(spacing: 0) {
                Color.clear.frame(height: 6)
                hostHeader(for: target, working: working(in: target), showsNotice: true)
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
        let compute = section.notice == nil ? section.deviceLoad : nil
        var memory: String?
        if answered, let used = section.usedBytes, let total = section.totalBytes {
            memory = AgentsLayout.memoryHeader(used: used, total: total)
        }
        let watts = section.watts.map { "\($0) W" }
        let notice = showsNotice ? section.notice : nil
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                Text(AgentText.clean(section.name))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(notice != nil ? Nebula.mute : Nebula.ink)
                    .lineLimit(1)
                    .frame(width: 80, alignment: .leading)
                if let notice {
                    Text(notice)
                        .font(.system(size: 11))
                        .foregroundStyle(Nebula.mute)
                    Spacer(minLength: 0)
                    if working > 0 {
                        Text("\(working) aktiv").font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Nebula.body)
                    }
                } else {
                    HStack(spacing: 3) {
                        dot(answered ? section.ramStep : nil)
                        dot(answered ? section.cpuStep : nil)
                    }
                    Text(compute?.cpuLabel ?? AgentDeviceLoad.missingCPULabel)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Nebula.ink)
                        .fixedSize()
                        .help(AgentDeviceLoad.help)
                    Text(memory ?? "—")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Nebula.body)
                    Spacer(minLength: 0)
                    if working > 0 {
                        Text("\(working) aktiv")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Nebula.body)
                    } else if showsNotice && !section.isLocal && answered {
                        Text("Leerlauf")
                            .font(.system(size: 11))
                            .foregroundStyle(Nebula.mute)
                    }
                    Text(answered ? (watts ?? "—") : "—")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Nebula.body)
                }
            }
            if notice == nil {
                Text(compute?.gpuLabel ?? AgentDeviceLoad.missingGPULabel)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Nebula.body)
                    .padding(.leading, 113)
            }
        }
        .lineLimit(1)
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
            loadLine("Sonstige", value: nil, parts: load == nil ? "—" : (other.isEmpty ? "—" : other.joined(separator: " · ")))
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
}

private struct AgentAppsLine: View {
    let apps: [AgentApp]
    var leadingInset: CGFloat = 0

    var body: some View {
        let measuredApps = apps.filter { $0.footprint > 0 }
        if !measuredApps.isEmpty {
            let text = measuredApps
                .map { "\(AgentText.clean($0.name)) \(ByteFormat.compact($0.footprint))" }
                .joined(separator: " · ")
            Text("Apps: " + text)
                .font(.system(size: 10))
                .foregroundStyle(Nebula.mute)
                .lineLimit(1)
                .padding(.leading, leadingInset)
                .frame(maxWidth: .infinity, minHeight: 22, maxHeight: 22, alignment: .leading)
                .help("Apps: " + text)
        }
    }
}

private struct SoloWorkerRow: View {
    let worker: SoloWorker
    let onHistory: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            AgentHistoryZoomButton(action: onHistory)
            AgentStatusDot(state: worker.job.ended == nil
                ? .working(HistoryPalette.color(worker.model.model, fallback: .tool(worker.tool))) : .idle)
            VStack(alignment: .leading, spacing: 2) {
                Text(worker.title).font(.system(size: 12)).foregroundStyle(Nebula.ink)
                let status = worker.job.ended.map {
                    "Fertig " + Date(timeIntervalSince1970: $0).formatted(date: .omitted, time: .shortened)
                } ?? worker.status
                let model = ModelName.text(worker.model)
                HStack(spacing: 4) {
                    let full = Text([worker.projectLabel, model, status].compactMap { $0 }.joined(separator: " · "))
                    if let badge = worker.taskBadge {
                        SoloPhaseMark(badge: badge)
                        ViewThatFits(in: .horizontal) {
                            full
                            Text([model, status].compactMap { $0 }.joined(separator: " · "))
                            Text(model ?? status)
                            Text(HistoryText.trackLabel(role: worker.job.workerName,
                                                        model: worker.model.model, effort: worker.model.effort))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    } else {
                        full
                    }
                }
                .font(.system(size: 10)).foregroundStyle(Nebula.body)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: CGFloat(AgentsLayout.rowHeight))
            Group {
                if let url = worker.parentURL {
                    Link(worker.parentContext, destination: url)
                } else {
                    Text(worker.parentContext)
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(Nebula.body)
            .lineLimit(1)
            .frame(maxWidth: 124, alignment: .leading)
            .help(worker.parentHelp)
        }
        .padding(.horizontal, 8)
    }
}

private struct AgentHistoryZoomButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 9))
                .foregroundStyle(Nebula.body)
                .frame(width: 16, height: CGFloat(AgentsLayout.rowHeight))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Verlauf im großen Fenster öffnen")
        .accessibilityLabel("Verlauf vergrößern")
    }
}

private struct AgentChatRow: View {
    @State private var showCodexThreads = false
    let chat: AgentChat
    let section: AgentHostSection
    let armedID: String?
    let expanded: Bool
    let onQuit: ((AgentChat) -> Void)?
    let onToggle: (String) -> Void
    var sinceMinutes: Int? = nil
    var onHistory: () -> Void = {}

    private var memoryShare: Double {
        guard let total = section.totalBytes, total > 0 else { return 0 }
        return Double(chat.footprint) / Double(total)
    }

    /// Zustand des Punkts (Ziel 1): arbeitet = Claude `busy`, bei Codex/agy (kein Status) jede Tätigkeit.
    private var dotState: AgentStatusDot.State {
        AgentStatusDot.State(AgentsLayout.chatDot(chat))
    }

    private var toolColor: Color? { AgentToolColor.color(for: chat.kind) }

    /// Unterzeile ([D2], [D6]): die erste passende Fassung, mit kompaktem Modell neben Phasenmarken.
    private var detailLine: some View {
        let versions = AgentsLayout.details(chat, cores: section.cores, sinceMinutes: sinceMinutes, expanded: expanded)
        return ViewThatFits(in: .horizontal) {
            // `.tail` gilt für alle; nur die letzte Fassung wird je abgeschnitten (Rückfall).
            ForEach(Array(versions.enumerated()), id: \.offset) { _, parts in
                detailText(parts).truncationMode(.tail)
            }
            if !chat.soloTaskBadges.isEmpty, let model = chat.model?.model {
                let label = HistoryText.trackLabel(role: model, model: model, effort: chat.model?.effort)
                detailText([DetailPart(text: label)])
                    .fixedSize(horizontal: true, vertical: false)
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
                ToolWordmark(name: name, color: color, working: {
                    if case .working = dotState { return true }
                    return chat.workingAgents > 0
                }())
                    .fixedSize()
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(color)
                    .lineLimit(1)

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
        if AgentsLayout.canExpand(chat) {
            Button { onToggle(chat.id) } label: {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8))
                    .foregroundStyle(Nebula.body)
                    .frame(width: AgentColumns.chevron, height: CGFloat(AgentsLayout.rowHeight))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .transaction { $0.animation = nil }
            .accessibilityLabel(expanded ? "Chat zuklappen" : "Chat aufklappen")
        } else {
            Color.clear.frame(width: AgentColumns.chevron, height: CGFloat(AgentsLayout.rowHeight))
        }
    }

    private var chatTitle: some View {
        Group {
            if showsQuit && armed {
                Text("Erneut klicken zum Beenden: \(AgentText.clean(processName))").foregroundStyle(Nebula.ink)
            } else if chat.desktopURL != nil {
                Text(AgentText.clean(chat.title)).foregroundStyle(Nebula.ink)
            } else {
                title
            }
        }
        .font(.system(size: 12))
    }

    private var chatBody: some View {
        HStack(spacing: AgentColumns.gap) {
            if toolColor == nil {
                AgentStatusDot(state: dotState)
                    .frame(width: AgentColumns.status, height: CGFloat(AgentsLayout.rowHeight))
            }
            if toolColor != nil { toolPill }
            VStack(alignment: .leading, spacing: 2) {
                if chat.soloTaskBadges.isEmpty {
                    chatTitle
                    detailLine
                } else {
                    if let path = chat.project?.path {
                        chatTitle.help(AgentText.clean(path))
                    } else {
                        chatTitle
                    }
                    HStack(spacing: 5) {
                        detailLine
                        SoloPhaseMarks(badges: chat.soloTaskBadges)
                    }
                    .accessibilityElement(children: .contain)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !AgentsLayout.showsChatMemory(chat, sinceMinutes: sinceMinutes) {
                if let minutes = chat.waitingSince.map({ max(0, Int(Date().timeIntervalSince1970 - $0) / 60) }) ?? sinceMinutes,
                   chat.activity == .waitingForUser {
                    Text(minutes < 1 ? "wartet <1 Min." : "wartet \(minutes) Min.")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } else {
                MetricColumn(text: ByteFormat.compact(chat.footprint), share: memoryShare,
                             width: AgentColumns.memory, tint: toolColor)
            }
        }
        .frame(height: CGFloat(AgentsLayout.rowHeight))
        .contentShape(Rectangle())
    }

    var body: some View {
        let row = HStack(spacing: AgentColumns.gap) {
            chevron
            if chat.role == .main || AgentsLayout.isStandaloneRun(chat) || chat.history != nil {
                AgentHistoryZoomButton(action: onHistory)
            }
            if AgentsLayout.canExpand(chat) {
                Button { onToggle(chat.id) } label: { chatBody }
                    .buttonStyle(.plain)
                    .transaction { $0.animation = nil }
                    .accessibilityHint(expanded ? "Chat zuklappen" : "Chat aufklappen")
            } else {
                chatBody
            }
            if chat.desktopURL == nil, chat.kind == .chat(.codex), section.isLocal, let path = chat.project?.path {
                Button { showCodexThreads.toggle() } label: { Image(systemName: "text.bubble") }
                    .buttonStyle(.plain).help("Codex-Hauptchats anzeigen")
                    .accessibilityLabel("Codex-Hauptchats anzeigen")
                    .popover(isPresented: $showCodexThreads) { CodexThreads(project: path) }
            }
            if showsQuit { quitButton }
            if let url = chat.desktopURL {
                Link(destination: url) { Image(systemName: "arrow.up.forward") }
                    .buttonStyle(.plain).help("Hauptchat in Codex öffnen")
            }

        }
        .padding(.horizontal, 6)
        .frame(height: CGFloat(AgentsLayout.rowHeight))
        // Fläche und gestrichelter Rahmen des Chats liefert `ChatBlockBackground` ([D9]).
        if chat.soloTaskBadges.isEmpty, let path = chat.project?.path {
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

/// Überlauf der Agentenliste.
private struct AgentMoreRow: View {
    let count: Int

    var body: some View {
        Text("+ \(count) weitere")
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
    @State private var isWindowVisible = false
    let model: MonitorModel
    @ObservedObject var feed: AgentsFeed
    let explain: () -> Void
    let boardWidth: CGFloat
    let alwaysOnTop: Binding<Bool>
    let boardHeightCeiling: CGFloat
    let onBoardHeadingHeightChanged: (CGFloat) -> Void
    let onBoardContentWidthChanged: (CGFloat) -> Void

    init(model: MonitorModel, boardWidth: CGFloat = BoardWidth.defaultWidth,
         alwaysOnTop: Binding<Bool> = .constant(false),
         boardHeightCeiling: CGFloat = .greatestFiniteMagnitude,
         onBoardHeadingHeightChanged: @escaping (CGFloat) -> Void = { _ in },
         onBoardContentWidthChanged: @escaping (CGFloat) -> Void = { _ in }, explain: @escaping () -> Void) {
        self.model = model
        self.feed = model.agentsFeed
        self.boardWidth = boardWidth
        self.alwaysOnTop = alwaysOnTop
        self.boardHeightCeiling = boardHeightCeiling
        self.onBoardHeadingHeightChanged = onBoardHeadingHeightChanged
        self.onBoardContentWidthChanged = onBoardContentWidthChanged
        self.explain = explain
    }

    var body: some View {
        AgentsDashboard(
            sections: [localSection] + remoteSections,
            reserve: feed.state.reserve,
            groups: feed.state.groups,
            sinceMinutes: feed.state.sinceMinutes,
            historyNow: feed.state.historyNow,
            promptPreview: { model.agentPromptPreview(chatID: $0, offset: $1) },
            rolloutPreview: { model.agentRolloutPromptPreview(chatID: $0, prompt: $1) },
            promptOnHover: feed.state.promptOnHover,
            expanded: feed.state.expanded,
            onToggle: { model.toggleAgentChat($0, surface: surface) },
            armedID: feed.state.armedID,
            boardHeightCeiling: boardHeightCeiling,
            popoverHeightCeiling: feed.state.popoverHeightCeiling,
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
                if surface == .board { AppDelegate.menuBar?.returnAgentsToPopover() }
                else { FloatingWindow.pinAgentsBoard(model: model) }
            },
            alwaysOnTop: alwaysOnTop,
            keepExpanded: feed.state.keepExpanded,
            onKeepExpanded: { model.setAgentsKeepExpanded(!feed.state.keepExpanded, surface: surface) },
            allRowsLimit: allRowsLimit,
            boardWidth: boardWidth,
            onBoardHeadingHeightChanged: onBoardHeadingHeightChanged,
            onBoardContentWidthChanged: onBoardContentWidthChanged,
            onPopoverHeightChanged: { model.agentPopoverSizeChanged.send() },
            onHistorySelection: { model.selectAgentHistory($0, surface: surface) },
            isVisible: feed.isVisible && isWindowVisible
        )
        .background(TimelineWindowVisibilityReader(isVisible: $isWindowVisible).allowsHitTesting(false))
        .onAppear { updateBoardReserve() }
        .onChange(of: boardVisibleRows) { _, _ in updateBoardReserve() }
        .onChange(of: boardAppsLine) { _, _ in updateBoardReserve() }
    }

    private var selectedTab: AgentsTab {
        AgentsLayout.selectedTab(stored: feed.state.agentsTab, enabledHosts: dashboardHosts)
    }

    private var allRowsLimit: Int {
        surface == .board ? AgentsLayout.maxAllRowsBoard : AgentsLayout.maxAllRows
    }

    private var boardVisibleRows: Int {
        guard surface == .board else { return 0 }
        return AgentsLayout.visibleRows(tab: selectedTab, report: feed.state.report,
                                        remoteStates: feed.state.remoteStates, groups: feed.state.groups,
                                        expanded: feed.state.expanded, limit: allRowsLimit, includeSoloWorkers: false)
    }

    private var boardAppsLine: Bool {
        surface == .board && feed.state.report?.apps.contains { $0.footprint > 0 } == true
    }

    private func updateBoardReserve() {
        guard surface == .board else { return }
        model.growAgentBoardReserve(visibleRows: boardVisibleRows, appsLine: boardAppsLine)
    }

    private var dashboardHosts: [String] {
        let peer = AgentsLayout.peerAlias()
        let hasPeerWorker = feed.state.report?.orchestratorWorkers.contains {
            $0.endedAt == nil && $0.location.matches(.host(peer))
        } == true
        let knownHosts = (feed.state.report?.soloHosts ?? []) + (hasPeerWorker ? [peer] : [])
        return AgentsLayout.dashboardHosts(feed.state.remoteHosts, workers: feed.state.report?.soloWorkers ?? [],
                                           knownHosts: knownHosts)
    }

    private var remoteSections: [AgentHostSection] {
        dashboardHosts.map { alias in
            let state = feed.state.remoteStates.first { $0.alias == alias }
            return Self.remoteSection(state ?? RemoteHostState(alias: alias,
                status: feed.state.remoteHosts.contains(alias) ? .unknown : .ok))
        }
    }

    /// Auch Snapshots nutzen die echte Zustandsabbildung, ohne Modell oder Defaults.
    static func remoteSection(_ state: RemoteHostState) -> AgentHostSection {
        let system = state.snapshot?.system
        let cells: [[Metric]] = [[.ram], [.cpu]]
        let steps = RemoteMenuBar.cellSteps(cells: cells, system: system, status: state.status)
        let cpu = system?.cpuPct.flatMap { cpu in
            system?.cores.flatMap { $0 > 0 && cpu.isFinite ? Share.percent(cpuPercent: cpu, cores: $0) : nil }
        }
        let notice: String?
        switch state.status {
        case .unknown: notice = "Warte auf erste Antwort…"
        case .offline:
            notice = RemoteMonitor.causeText(state.failure ?? .failed, alias: state.alias, everSucceeded: state.everSucceeded)
        case .stale: notice = "Live-Daten veraltet"
        case .ok: notice = state.snapshot?.agents == nil ? "Keine Live-Daten verfügbar" : nil
        }
        return AgentHostSection(
            id: state.alias, name: AgentsLayout.deviceName(state.alias), isLocal: false,
            ramStep: steps.first ?? nil, cpuStep: steps.dropFirst().first ?? nil,
            deviceLoad: AgentDeviceLoad(cpu: cpu, gpu: system?.gpuPct),
            usedBytes: system?.ramUsed, totalBytes: system?.ramTotal,
            watts: system?.watts.map { Int($0.rounded()) }, cores: system?.cores ?? 1, report: nil,
            remoteRows: notice == nil ? AgentsLayout.remoteRows(alias: state.alias, snapshot: state.snapshot) : [],
            notice: notice)
    }

    private var localSection: AgentHostSection {
        let head = feed.state.head
        return AgentHostSection(
            id: "local", name: AgentsLayout.deviceName("local"), isLocal: true,
            ramStep: head.ramStep,
            cpuStep: head.cpuStep,
            deviceLoad: head.deviceLoad,
            usedBytes: head.usedBytes,
            totalBytes: head.totalBytes,
            watts: head.watts,
            cores: head.cores,
            report: feed.state.report
        )
    }
}

private extension AgentsTab {
    var storageID: String { AgentsLayout.storageKey(self) }
    var title: String {
        switch self {
        case .all: return "Alle"
        case .local: return AgentsLayout.deviceName("local")
        case .host(let alias): return AgentsLayout.deviceName(alias)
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
            ToolWordmark(name: row.agent.tool == "agy" ? "agy" : row.agent.tool.capitalized,
                         color: tint,
                         working: row.agent.status == "busy" || row.agent.status == nil || (row.agent.subagents ?? 0) > 0)
                .fixedSize()
                .font(.system(size: 10, weight: .medium)).foregroundStyle(tint)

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
