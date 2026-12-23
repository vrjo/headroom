import ServiceManagement
import SwiftUI

/// Settings, in the program's own visual language rather than a system menu.
///
/// The system menu was quick to build and wrong for two reasons: it looked nothing
/// like the rest, and a bare list of switches gives no idea what any of them do. Every
/// row here carries one line explaining the consequence — that is the difference
/// between a settings list and settings someone can actually use.
struct MetricReorderSession: Equatable {
    private(set) var dragged: Metric?
    private(set) var dragToken: String?
    private(set) var insertionIndex: Int?

    func isDimmed(_ metric: Metric) -> Bool {
        dragged == metric
    }

    @discardableResult
    mutating func beginDrag(_ metric: Metric, token: String = UUID().uuidString) -> String {
        dragged = metric
        dragToken = token
        insertionIndex = nil
        return token
    }

    func matches(token: String?) -> Bool {
        guard let dragToken, let token else { return false }
        return dragToken == token
    }

    /// Computes the static insertion slot (`0...rowMidpoints.count`) for a pointer Y
    /// coordinate in the row container's coordinate space. Because rows stay stationary
    /// during drag, a stationary pointer always maps to the same index.
    static func insertionIndex(for y: CGFloat, rowMidpoints: [CGFloat]) -> Int {
        guard y.isFinite else { return 0 }
        for (index, midpoint) in rowMidpoints.enumerated() where y < midpoint {
            return index
        }
        return rowMidpoints.count
    }

    func isEffectiveInsertion(_ index: Int, in order: [Metric]) -> Bool {
        guard let dragged, let sourceIndex = order.firstIndex(of: dragged) else { return false }
        return (0...order.count).contains(index)
            && index != sourceIndex
            && index != sourceIndex + 1
    }

    @discardableResult
    mutating func updateInsertion(y: CGFloat, rowMidpoints: [CGFloat], token: String? = nil) -> Int? {
        guard dragged != nil else { return nil }
        if let token, !matches(token: token) { return nil }
        let next = Self.insertionIndex(for: y, rowMidpoints: rowMidpoints)
        insertionIndex = next
        return next
    }

    mutating func clearInsertion() {
        insertionIndex = nil
    }

    mutating func commitDrop(base: [Metric], token: String? = nil) -> [Metric]? {
        if let token, !matches(token: token) { return nil }
        guard let dragged,
              let insertionIndex,
              let sourceIndex = base.firstIndex(of: dragged) else {
            cancel()
            return nil
        }
        let effective = insertionIndex != sourceIndex && insertionIndex != sourceIndex + 1
        cancel()
        guard effective else { return nil }
        return MetricPreferences.moving(from: sourceIndex, toInsertionIndex: insertionIndex, in: base)
    }

    mutating func cancel() {
        dragged = nil
        dragToken = nil
        insertionIndex = nil
    }
}

private struct MetricRowFramesKey: PreferenceKey {
    static var defaultValue: [Metric: CGRect] = [:]

    static func reduce(value: inout [Metric: CGRect], nextValue: () -> [Metric: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct SettingsView: View {
    private static let reorderCoordinateSpace = "headroom.settings.metricReorderList"

    @ObservedObject var model: MonitorModel
    let back: () -> Void
    @State private var reorderSession = MetricReorderSession()
    @State private var rowFrames: [Metric: CGRect] = [:]

    private var metricOrder: [Metric] {
        model.canonicalMetricOrder
    }

    private func moveMetric(from sourceIndex: Int, toInsertionIndex insertionIndex: Int) {
        reorderSession.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            model.moveMetric(from: sourceIndex, toInsertionIndex: insertionIndex)
        }
    }

    private func insertionLineY(for insertionIndex: Int, in order: [Metric]) -> CGFloat? {
        guard !order.isEmpty else { return nil }
        if insertionIndex <= 0 {
            guard let first = rowFrames[order[0]] else { return nil }
            return max(0, first.minY - 4)
        }
        let prevIndex = min(insertionIndex - 1, order.count - 1)
        guard let prev = rowFrames[order[prevIndex]] else { return nil }
        return prev.maxY - 12
    }

    /// **Bedienung ist kein Zustand.** Die Schalter trugen die Ampelfarbe des
    /// Speicherdrucks — bei angespanntem Speicher stand die ganze Seite in Warngelb, als
    /// wäre jede Einstellung ein Problem. Dieselbe Regel wie beim Ansichtsschalter:
    /// Navigation und Bedienung sind neutral, Farbe gehört dem Zustand.
    private var accent: Color { Nebula.control }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Settings", back: back)
                .padding(.horizontal, 18)
                .padding(.top, 18)

            ScrollViewReader { scrollProxy in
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
                        // Alle 7 Metriken in der gemeinsamen kanonischen Reihenfolge:
                        // dieselbe Liste steuert Menüleiste, Tabs, Wischen und VoiceOver.
                        // Zeilen bleiben beim Ziehen fest stehen; nur die Einfügelinie wandert.
                        let order = metricOrder
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(order.enumerated()), id: \.element.id) { index, metric in
                                MetricOrderRow(
                                    title: metricTitle(for: metric),
                                    note: metricNote(for: metric),
                                    canMoveUp: index > 0,
                                    canMoveDown: index + 1 < order.count,
                                    isDragging: reorderSession.isDimmed(metric),
                                    moveUp: {
                                        moveMetric(from: index, toInsertionIndex: index - 1)
                                    },
                                    moveDown: {
                                        moveMetric(from: index, toInsertionIndex: index + 2)
                                    }
                                ) {
                                    Switch(
                                        isOn: Binding(
                                            get: { model.showsInMenuBar(metric) },
                                            set: { model.setMenuBarMetric(metric, visible: $0) }
                                        ),
                                        accent: accent,
                                        // Mindestens eine Metrik bleibt aktiv, damit das
                                        // Programm in der Menüleiste erreichbar bleibt.
                                        enabled: model.showsInMenuBar(metric)
                                            ? model.canDisableMenuBarMetric(metric)
                                            : true,
                                        label: metricTitle(for: metric)
                                    )
                                }
                                .background(
                                    GeometryReader { proxy in
                                        Color.clear.preference(
                                            key: MetricRowFramesKey.self,
                                            value: [metric: proxy.frame(in: .named(Self.reorderCoordinateSpace))]
                                        )
                                    }
                                )
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.reorderCoordinateSpace))
                                        .onChanged { value in
                                            if reorderSession.dragged == nil {
                                                reorderSession.beginDrag(metric)
                                            }
                                            guard reorderSession.dragged == metric else { return }
                                            let orderedFrames = order.compactMap { rowFrames[$0] }
                                            let midpoints = orderedFrames.map(\.midY)
                                            let minY = (orderedFrames.first?.minY ?? 0) - 20
                                            let maxY = (orderedFrames.last?.maxY ?? .greatestFiniteMagnitude) + 20
                                            if (minY...maxY).contains(value.location.y) {
                                                reorderSession.updateInsertion(y: value.location.y, rowMidpoints: midpoints)
                                            } else {
                                                reorderSession.clearInsertion()
                                            }
                                        }
                                        .onEnded { _ in
                                            if let committed = reorderSession.commitDrop(base: model.canonicalMetricOrder) {
                                                let normalized = MetricPreferences.normalizedOrder(committed)
                                                if normalized != model.metricOrder {
                                                    withAnimation(.easeOut(duration: 0.16)) {
                                                        model.metricOrder = normalized
                                                    }
                                                }
                                            }
                                        }
                                )
                            }
                        }
                        .coordinateSpace(name: Self.reorderCoordinateSpace)
                        .onPreferenceChange(MetricRowFramesKey.self) { frames in
                            rowFrames = frames
                        }
                        .overlay(alignment: .topLeading) {
                            if let insertion = reorderSession.insertionIndex,
                               reorderSession.isEffectiveInsertion(insertion, in: order),
                               let lineY = insertionLineY(for: insertion, in: order) {
                                Capsule()
                                    .fill(accent)
                                    .frame(height: 2)
                                    .offset(y: lineY)
                                    .allowsHitTesting(false)
                            }
                        }
                        SettingRow(title: "Item spacing",
                                   note: "Gap between readouts and dots in the menu bar.",
                                   divider: true) {
                            spacingSlider($model.menuBarItemSpacing, setting: .item)
                        }
                        SettingRow(title: "Dot spacing",
                                   note: "Edge-to-edge gap between adjacent dots.",
                                   divider: true) {
                            spacingSlider($model.menuBarDotSpacing, setting: .dot)
                        }
                        SettingRow(title: "Hover load preview",
                                   note: "Shows vertical 0–100% load axes when hovering over the menu bar dots.",
                                   divider: model.dotHoverPreviewEnabled) {
                            Switch(isOn: $model.dotHoverPreviewEnabled, accent: accent, label: "Hover load preview")
                        }
                        .id("hoverPreview")
                        if model.dotHoverPreviewEnabled {
                            SettingRow(title: "Hover animation",
                                       note: "Drop speed for the vertical load preview. Set to Off for instant display.") {
                                HStack(spacing: 8) {
                                    Slider(value: $model.dotHoverAnimationDuration,
                                           in: DotHoverAnimation.range,
                                           step: DotHoverAnimation.step)
                                        .frame(width: 112)
                                        .accessibilityLabel("Hover animation")
                                    Text(model.dotHoverAnimationDuration <= 0.001
                                         ? "Off"
                                         : String(format: "%.2f s", model.dotHoverAnimationDuration))
                                        .font(.system(size: 12, design: .monospaced))
                                        .lineLimit(1)
                                        .fixedSize()
                                        .frame(width: 50, alignment: .trailing)
                                }
                            }
                        }
                        if model.dotsHidden {
                            // Sagen, statt raten lassen: das Menüleisten-Item ist nicht abgestürzt,
                            // es hat keinen Platz mehr.
                            Hint("macOS is hiding Headroom's menu bar item right now — the menu bar is full. Close another icon up there, or switch off one of Headroom's readouts to make room.")
                                .padding(.top, 14)
                        }

                        // Eine Geste ohne sichtbaren Griff findet niemand von selbst.
                        Hint(MenuBarLayout.compactMenuBar
                             ? "Drag rows or use the arrows to reorder. The same order drives the menu bar and tabs. If every enabled item is temporarily unavailable, a temporary RAM dot appears."
                             : "Each dot opens its own tab. Command-drag menu bar items to reorder them.")
                            .padding(.top, 14)
                    }

                    group("DISPLAY") {
                        SettingRow(
                            title: "Details panel",
                            note: "Memory breakdown at the bottom of the RAM list.",
                            divider: true
                        ) {
                            Switch(isOn: $model.showDetails, accent: accent, label: "Details panel")
                        }
                        SettingRow(
                            title: "System and background services",
                            note: "Apple's own daemons and agents. Most run as root and cannot be quit at all; the ones that belong to your login can, and \u{201C}Quit all\u{201D} includes them on purpose. Hidden by default because the list is long.",
                            divider: true
                        ) {
                            Switch(isOn: $model.showEverything, accent: accent, label: "System and background services")
                        }
                        SettingRow(
                            title: "Group by vendor",
                            note: "Merges programs carrying the same developer signature — Claude and Claude Code become one row.",
                            divider: true
                        ) {
                            Switch(isOn: $model.mergeByTeamID, accent: accent, label: "Group by vendor")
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
                            Switch(isOn: $model.notifyOnPressure, accent: accent, label: "Notify on elevated pressure")
                        }
                        // Ein Schalter auf „an“, hinter dem macOS jede Mitteilung verwirft,
                        // ist eine Lüge. Der Grund steht deshalb direkt darunter.
                        if model.notifyOnPressure, let problem = model.notificationProblem {
                            Hint(problem).padding(.top, 10)
                        }
                    }
                    .onAppear { model.refreshNotificationStatus() }

                    group("SYSTEM") {
                        SettingRow(
                            title: "Launch at login",
                            note: "Registered with macOS once — it then appears under Login Items in System Settings. If registration is refused, Headroom retries at every start instead of silently giving up."
                        ) {
                            Switch(isOn: $model.launchAtLogin, accent: accent, label: "Launch at login")
                        }
                        if let problem = model.loginItemProblem {
                            VStack(alignment: .leading, spacing: 8) {
                                Hint(problem)
                                Button {
                                    SMAppService.openSystemSettingsLoginItems()
                                } label: {
                                    Text("Open Login Items")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Nebula.void)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(accent.opacity(0.85), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.top, 10)
                        }
                    }
                    .onAppear { model.refreshLoginItemStatus() }
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                        model.refreshLoginItemStatus()
                    }
                    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
                        model.refreshLoginItemStatus()
                    }
                    .onHover { inside in
                        if inside { model.refreshLoginItemStatus() }
                    }

                    group("PRIVACY") {
                        Hint("Nothing leaves this Mac. The program contains no networking code. Its local history and diagnostic files live in ~/Library/Application Support/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Headroom")/ — delete the folder any time and it starts over.")
                    }
                }
                .padding(.leading, 18)
                .padding(.trailing, 16)
                .padding(.bottom, 20)
            }
                .scrollIndicators(.automatic)
                .scrollIndicatorsFlash(onAppear: true)
                .onAppear {
                    if let target = model.settingsScrollTarget {
                        scrollProxy.scrollTo(target, anchor: .center)
                    }
                }
            }
        }
        .frame(width: 384, height: FloatingWindow.clampedSecondaryHeight(preferred: 600))
        .background(Nebula.void)
        .environment(\.colorScheme, .dark)
        .onExitCommand {
            reorderSession.cancel()
        }
        .onDisappear {
            reorderSession.cancel()
        }
    }

    private func spacingSlider(_ value: Binding<Double>, setting: MenuBarSpacing) -> some View {
        HStack(spacing: 8) {
            Slider(value: value, in: setting.range, step: 1)
                .frame(width: 112)
                .accessibilityLabel(setting == .item ? "Item spacing" : "Dot spacing")
            Text("\(Int(value.wrappedValue)) pt")
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 40, alignment: .trailing)
        }
    }

    private func metricTitle(for metric: Metric) -> String {
        switch metric {
        case .ram: return "RAM dot"
        case .cpu: return "CPU dot"
        case .gpu: return "GPU dot"
        case .energy: return "Power readout"
        case .battery: return "Battery percentage"
        case .thermal: return "Chip temperature"
        case .fans: return "Fan speed"
        }
    }

    private func metricNote(for metric: Metric) -> String {
        switch metric {
        case .ram: return "Active swapping makes the RAM dot hollow and can raise its colour to amber or red."
        case .cpu: return "Smoothed CPU load across all cores, from cyan at idle to red at full load."
        case .gpu: return "Smoothed graphics load. A grey dot means GPU readings are unavailable."
        case .energy: return "Two lines of watts: what the adapter delivers, and what the system draws. Only on Macs whose controller reports it."
        case .battery: return "The charge as a plain figure, coloured by whether the battery gains or pays. Clicking it opens the battery view."
        case .thermal: return "Two lines: the hottest processor core over the hottest spot of the graphics unit. Temperature history continues when hidden."
        case .fans: return "Shows the highest available speed. Fan history continues when hidden."
        }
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

private struct MetricOrderRow<Control: View>: View {
    let title: String
    let note: String
    let canMoveUp: Bool
    let canMoveDown: Bool
    let isDragging: Bool
    let moveUp: () -> Void
    let moveDown: () -> Void
    @ViewBuilder let control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Nebula.mute)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(Nebula.ink)
                Spacer(minLength: 6)
                HStack(spacing: 2) {
                    Button(action: moveUp) {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(canMoveUp ? Nebula.body : Nebula.mute.opacity(0.35))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canMoveUp)
                    .accessibilityLabel("Move \(title) up")

                    Button(action: moveDown) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(canMoveDown ? Nebula.body : Nebula.mute.opacity(0.35))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canMoveDown)
                    .accessibilityLabel("Move \(title) down")
                }
                control
            }
            Text(note)
                .font(.system(size: 12))
                .foregroundStyle(Nebula.mute)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(1)
                .padding(.top, 3)
                .padding(.leading, 19)
                .padding(.trailing, 40)
            Rectangle().fill(Nebula.hair).frame(height: 1).padding(.vertical, 11)
        }
        .opacity(isDragging ? 0.55 : 1)
        .accessibilityAction(named: "Move \(title) up") {
            if canMoveUp { moveUp() }
        }
        .accessibilityAction(named: "Move \(title) down") {
            if canMoveDown { moveDown() }
        }
    }
}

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
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { selection = option.1 }
                } label: {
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
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
                .help("Select \(option.0)")
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.06), in: Capsule())
    }
}
