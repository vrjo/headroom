import AppKit
import SwiftUI

// M-Ü2 K8: Verlauf mit Hauptspur, Arbeitsspuren, Achse und Summe.
// Zahlen und Texte kommen aus `HistoryRules`/`HistoryText`/`AgentsLayout`.

/// Töne der Modelle im Streifen und in den Agent-Bahnen – die einzige Farbausnahme neben der Ampel.
///
/// Begründung (gerechnet in CIE-Lab, auch mit Simulation von Protan-, Deutan- und Tritan-Sehen):
/// - **Helligkeit gestaffelt**, damit Rot-Grün-Schwäche nichts verliert: relative Leuchtdichte
///   fable ≈ 0,85 · sonnet ≈ 0,54 · opus ≈ 0,32 · other ≈ 0,16 · haiku ≈ 0,09. Jede Stufe ist rund 1,6- bis 2-mal
///   so hell wie die nächste; die Farbtöne (Lavendel, Himmelblau, Magenta, Grau, Indigo) liegen zusätzlich
///   auf der Blau-Gelb-/Violett-Achse, die bei Protan/Deutan erhalten bleibt.
/// - Auf `Nebula.void` hat jeder Ton einen Abstand ΔE ≥ 43 (Grau am wenigsten, dafür ist es „other“).
/// - **Nicht** die Ampelfarben der Punkte (Grün/Gelb/Rot): kein Ton liegt in der Nähe (kleinster ΔE zu Rot: Magenta ≈ 52).
/// - Codex- und agy-Läufe stehen in ihrer Werkzeugfarbe im Streifen (Konzept M-Ü2b [B11]); Claude-Orange bleibt draußen.
///   ΔE-Werte: `messung-mu2b.md`, Abschnitt K6 Farbprüfung.
/// - **Nicht** der Warn-Bernstein `Nebula.alert`: kein Gelb/Orange im Satz (kleinster ΔE ≈ 74).
/// - Die Balkenhöhe variiert in der Hauptspur. Alle Spuren zeigen die Stufe im Label und unter der Maus.
enum HistoryPalette {
    static let fable = Color(red: 0xF2 / 255, green: 0xEA / 255, blue: 0xFF / 255)
    static let sonnet = Color(red: 0x56 / 255, green: 0xD2 / 255, blue: 0xEC / 255)
    static let opus = Color(red: 0xEE / 255, green: 0x66 / 255, blue: 0xC8 / 255)
    static let haiku = Color(red: 0x4B / 255, green: 0x3F / 255, blue: 0xC4 / 255)
    /// Codex-Familie: drei deutlich getrennte Grüntöne, vor allem in der Helligkeit gestaffelt
    /// (Leuchtdichte astra ≈ 0,71 · terra ≈ 0,37 · sol ≈ 0,19; Verhältnis je Stufe ≥ 1,7), dazu Farbton
    /// Mint → Gelbgrün → Blaugrün. Alle ≥ 4,4:1 gegen `Nebula.void`; die Spur nennt das Modell zusätzlich im Label.
    static let astra = Color(red: 0x7C / 255, green: 0xF2 / 255, blue: 0xB8 / 255)
    static let terra = Color(red: 0x86 / 255, green: 0xB2 / 255, blue: 0x3F / 255)
    static let sol = Color(red: 0x0E / 255, green: 0x8A / 255, blue: 0x66 / 255)
    /// Unbekannte Modelle und Läufe ohne Modell.
    static let other = Color(red: 0x68 / 255, green: 0x6E / 255, blue: 0x7A / 255)

    static func color(_ model: ModelAlias?) -> Color {
        switch model {
        case .fable: return fable
        case .opus: return opus
        case .sonnet: return sonnet
        case .haiku: return haiku
        case .other, nil: return other
        }
    }

    /// Ton eines Punkts oder einer Bahn: Modellton oder Werkzeugfarbe.
    static func color(_ tone: DotTone) -> Color {
        switch tone {
        case .model(let model): return color(model)
        case .tool(let tool): return AgentToolColor.color(for: .chat(tool)) ?? Nebula.body
        }
    }
    static func color(_ model: String?, fallback: DotTone) -> Color {
        guard fallback == .tool(.codex) else { return color(fallback) }
        switch model?.lowercased() {
        case "astra": return astra
        case "sol": return sol
        case "terra": return terra
        default: return color(fallback)
        }
    }

}

enum HistoryGeometry {
    static let top: CGFloat = 2
    static let band: CGFloat = 22
    static let laneHeight: CGFloat = 20
    static let laneGap: CGFloat = 4
    static let textSize: CGFloat = 12
    static let summaryLineHeight: CGFloat = 20
    static let summaryHeight = 2 * summaryLineHeight + 6
    static let hatchStep: CGFloat = 5
    static let modelSwitchHeight: CGFloat = 20
    static var bandBottom: CGFloat { top + band }

    static func height(laneCount: Int, modelSwitchCount: Int = 0) -> CGFloat {
        let timeline = laneCount > 0 ? laneTop(laneCount) + laneHeight : bandBottom
        return timeline + CGFloat(modelSwitchCount) * modelSwitchHeight
    }

    static func laneTop(_ number: Int) -> CGFloat {
        bandBottom + laneGap + CGFloat(number - 1) * (laneHeight + laneGap)
    }

    /// Balkenhöhe der Hauptspur je Stufe; ohne Stufe wie medium. Auch bei `.low` mindestens
    /// `laneThickness + 5`, damit der Hauptchat in jeder Stufenkombination klar dicker als ein Worker bleibt.
    static func barHeight(_ effort: Effort?) -> CGFloat {
        switch effort {
        case .low: return 11
        case .medium, nil: return 13
        case .high: return 15
        case .xhigh: return 17
        case .max: return 19
        }
    }

    static let labelWidth: CGFloat = 112

    static let minuteChoices = [5, 15, 30, 60]

    static func divisions(minutes: Int) -> Int {
        switch minutes {
        case 5: return 5
        case 60: return 4
        default: return 3
        }
    }

    static let laneThickness: CGFloat = 6

    static let proMinimumWidth: CGFloat = 4

    static func barRange(left: CGFloat, right: CGFloat, width: CGFloat, pro: Bool) -> ClosedRange<CGFloat> {
        let span = right - left
        guard pro, span > 0, span < proMinimumWidth else { return left...right }
        let minimum = min(width, proMinimumWidth)
        let start = min(max(0, (left + right - minimum) / 2), width - minimum)
        return start...(start + minimum)
    }

    static func opacity(_ state: PhaseState) -> Double {
        switch state {
        case .working, .delegated: return 1
        case .waiting: return 0.3
        case .paused, .stale, .notLoaded: return 0
        }
    }

    static func x(_ time: TimeInterval, now: TimeInterval, width: CGFloat, window: TimeInterval = HistoryBuilder.window) -> CGFloat {
        let fraction = (time - (now - window)) / window
        return CGFloat(min(max(fraction, 0), 1)) * width
    }
}

struct AgentHistoryRangePicker: View {
    @Binding var minutes: Int

    var body: some View {
        Picker("Verlauf in Minuten", selection: $minutes) {
            ForEach(HistoryGeometry.minuteChoices, id: \.self) { Text("\($0)").tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 150)
        .controlSize(.regular)
    }
}

enum HistoryPulse {
    static let period: TimeInterval = 1.6

    static func opacity(at time: TimeInterval) -> Double {
        let cycle = time.truncatingRemainder(dividingBy: period) / period
        return 0.2 + 0.8 * (0.5 - 0.5 * cos(2 * .pi * cycle))
    }

    static func mainPhase(in phases: [Phase], live: LiveState) -> Int? {
        guard live == .working, let index = phases.indices.last,
              phases[index].state == .working, phases[index].isOpen else { return nil }
        return index
    }

    /// Lane index to the last drawn segment index, provided that segment is still working.
    static func workingLanes(_ lanes: [AgentLane], now: TimeInterval?, window: TimeInterval) -> [Int: Int] {
        guard let now else { return [:] }
        var result: [Int: Int] = [:]
        for (index, lane) in lanes.enumerated() where lane.running && lane.end == nil {
            let segments = AgentsLayout.laneBlocks(lane, now: now)
            guard let last = segments.lastIndex(where: {
                max($0.start, now - window) < min($0.end ?? now, now)
            }), segments[last].state == .working,
               segments[last].end == nil || lane.segments.isEmpty else { continue }
            result[index] = last
        }
        return result
    }
}

struct TimelineHoverCallout: Equatable {
    static let coordinateSpace = "headroom.timelineHover"
    let color: Color
    let header: String
    let activity: String?
    /// Rechteck des überfahrenen Balkens im Koordinatensystem des übergeordneten Overlays.
    let anchor: CGRect
}

/// Eigener Hover-Zustand für das Top-Level-Overlay, damit Hover-Wechsel niemals das ganze Dashboard neu bauen.
@MainActor
final class TimelineHoverModel: ObservableObject {
    @Published private(set) var callout: TimelineHoverCallout?
    private var owner: String?
    weak var overlayView: NSView?

    func update(owner: String, callout: TimelineHoverCallout?) {
        if let callout {
            if self.owner == owner && self.callout == callout { return }
            self.owner = owner
            self.callout = callout
        } else if self.owner == owner {
            self.owner = nil
            self.callout = nil
        }
    }

    func clear() {
        guard owner != nil || callout != nil else { return }
        owner = nil
        callout = nil
    }
}

struct TimelineHoverOverlayHost: View {
    @ObservedObject var model: TimelineHoverModel

    var body: some View {
        ZStack {
            TimelineHoverCoordinateAnchor(model: model)
            TimelineHoverOverlay(callout: model.callout)
        }
        .allowsHitTesting(false)
    }
}

private struct TimelineHoverCoordinateAnchor: NSViewRepresentable {
    let model: TimelineHoverModel

    final class AnchorView: NSView {
        weak var model: TimelineHoverModel?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            model?.overlayView = window != nil ? self : nil
        }
    }

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.model = model
        model.overlayView = view
        return view
    }

    func updateNSView(_ nsView: AnchorView, context: Context) {
        nsView.model = model
        if nsView.window != nil { model.overlayView = nsView }
    }

    static func dismantleNSView(_ nsView: AnchorView, coordinator: ()) {
        if nsView.model?.overlayView === nsView { nsView.model?.overlayView = nil }
    }
}

class TimelineWindowTrackingView: NSView {
    var isWindowVisible: Bool {
        guard let window else { return false }
        return window.isVisible && window.occlusionState.contains(.visible)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        center.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        if let window {
            center.addObserver(self, selector: #selector(windowOcclusionChanged),
                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
            center.addObserver(self, selector: #selector(windowWillClose),
                               name: NSWindow.willCloseNotification, object: window)
        }
        windowVisibilityChanged(isWindowVisible)
    }

    @objc private func windowOcclusionChanged(_ notification: Notification) {
        windowVisibilityChanged(isWindowVisible)
    }

    @objc private func windowWillClose(_ notification: Notification) {
        windowVisibilityChanged(false)
    }

    func windowVisibilityChanged(_ visible: Bool) {}
}

struct TimelineWindowVisibilityReader: NSViewRepresentable {
    @Binding var isVisible: Bool

    final class VisibilityView: TimelineWindowTrackingView {
        var onVisibilityChanged: ((Bool) -> Void)?

        override func windowVisibilityChanged(_ visible: Bool) {
            // Attaching the background view can happen during a SwiftUI update.
            DispatchQueue.main.async { [weak self] in
                self?.onVisibilityChanged?(visible)
            }
        }
    }

    func makeNSView(context: Context) -> VisibilityView { VisibilityView() }

    func updateNSView(_ view: VisibilityView, context: Context) {
        view.onVisibilityChanged = { visible in
            if isVisible != visible { isVisible = visible }
        }
    }
}

/// Natives AppKit-Hover-Tracking mit `.activeAlways`, damit Hovern auch in nicht-aktivierten Panels
/// (Menüleisten-Blase, KI-Board im Hintergrund, Detail-Fenster) sofort und ohne Klick funktioniert.
struct TimelineHoverTracker: NSViewRepresentable {
    let onMove: (CGPoint?, NSView) -> Void

    final class TrackingView: TimelineWindowTrackingView {
        var onMove: ((CGPoint?, NSView) -> Void)?
        private var tracking: NSTrackingArea?
        private var scrollObserver: NSObjectProtocol?
        private var globalMoveMonitor: Any?
        private var inside = false

        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            tracking = area
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let scrollObserver {
                NotificationCenter.default.removeObserver(scrollObserver)
                self.scrollObserver = nil
            }
            guard window != nil else { return }
            if let clipView = enclosingScrollView?.contentView {
                clipView.postsBoundsChangedNotifications = true
                scrollObserver = NotificationCenter.default.addObserver(
                    forName: NSView.boundsDidChangeNotification,
                    object: clipView,
                    queue: .main
                ) { [weak self] _ in
                    self?.syncCurrentPointer()
                }
            }
        }

        override func windowVisibilityChanged(_ visible: Bool) {
            if !visible { exitHover() }
        }

        override func mouseEntered(with event: NSEvent) {
            handleWindowPoint(event.locationInWindow)
        }

        override func mouseMoved(with event: NSEvent) {
            handleWindowPoint(event.locationInWindow)
        }

        override func mouseExited(with event: NSEvent) {
            exitHover()
        }

        func syncCurrentPointer() {
            guard let window, isWindowVisible else {
                exitHover()
                return
            }
            let topWindow = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
            guard topWindow == window.windowNumber else {
                exitHover()
                return
            }
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if visibleRect.contains(point) {
                enterHover(at: point)
            } else {
                exitHover()
            }
        }

        private func handleWindowPoint(_ windowPoint: NSPoint) {
            guard isWindowVisible else {
                exitHover()
                return
            }
            let point = convert(windowPoint, from: nil)
            if visibleRect.contains(point) {
                enterHover(at: point)
            } else {
                exitHover()
            }
        }

        private func enterHover(at point: CGPoint) {
            inside = true
            installGlobalMoveMonitorIfNeeded()
            onMove?(point, self)
        }

        private func exitHover() {
            removeGlobalMoveMonitor()
            guard inside else { return }
            inside = false
            onMove?(nil, self)
        }

        /// Wenn eine andere App aktiv ist, liefert AppKit zwar `mouseEntered`, aber `mouseMoved`
        /// nicht immer an das Hintergrund-Panel. Solange der Zeiger in dieser Spur liegt, verfolgt
        /// der Monitor jede Bewegung sofort und wird beim Verlassen sofort wieder entfernt.
        private func installGlobalMoveMonitorIfNeeded() {
            guard globalMoveMonitor == nil else { return }
            globalMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                self?.syncCurrentPointer()
            }
        }

        private func removeGlobalMoveMonitor() {
            if let globalMoveMonitor {
                NSEvent.removeMonitor(globalMoveMonitor)
                self.globalMoveMonitor = nil
            }
        }

        func teardown() {
            removeGlobalMoveMonitor()
            if let scrollObserver {
                NotificationCenter.default.removeObserver(scrollObserver)
                self.scrollObserver = nil
            }
            inside = false
        }

        deinit {
            removeGlobalMoveMonitor()
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        }
    }

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onMove = onMove
        return view
    }

    func updateNSView(_ nsView: TrackingView, context: Context) {
        nsView.onMove = onMove
        DispatchQueue.main.async { [weak nsView] in
            nsView?.syncCurrentPointer()
        }
    }

    static func dismantleNSView(_ nsView: TrackingView, coordinator: ()) {
        let callback = nsView.onMove
        nsView.onMove = nil
        nsView.teardown()
        DispatchQueue.main.async {
            callback?(nil, nsView)
        }
    }
}

/// Schwebendes Hover-Kärtchen auf oberster Ebene (über ScrollView und Karten), damit es nie
/// abgeschnitten wird, keine Tracking-Areas stört und den Balken selbst nicht verdeckt.
struct TimelineHoverOverlay: View {
    let callout: TimelineHoverCallout?

    var body: some View {
        if let callout {
            GeometryReader { geometry in
                TimelineHoverOverlayLayout(anchor: callout.anchor) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(callout.color)
                                .frame(width: 6, height: 6)
                            Text(callout.header)
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(Nebula.body)
                                .lineLimit(1)
                        }
                        if let activity = callout.activity, !activity.isEmpty {
                            Text(activity)
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(Nebula.ink)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(red: 0.11, green: 0.12, blue: 0.15).opacity(0.97))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.15), lineWidth: 0.75)
                    }
                    .shadow(color: .black.opacity(0.55), radius: 12, x: 0, y: 4)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .allowsHitTesting(false)
        }
    }
}

private struct TimelineHoverOverlayLayout: Layout {
    let anchor: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let card = subviews.first else { return }
        let margin: CGFloat = 10
        let gap: CGFloat = 8
        let maxWidth = min(340, max(180, bounds.width - 2 * margin))
        let size = card.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        let left = min(max(margin, anchor.midX - size.width / 2), max(margin, bounds.width - margin - size.width))
        let above = anchor.minY - gap - size.height
        let below = anchor.maxY + gap
        let top: CGFloat
        if above >= margin {
            top = above
        } else if below + size.height <= bounds.height - margin {
            top = below
        } else {
            top = max(margin, min(below, bounds.height - margin - size.height))
        }
        card.place(at: CGPoint(x: bounds.minX + left, y: bounds.minY + top), anchor: .topLeading,
                   proposal: ProposedViewSize(size))
    }
}

/// Hauptspur und beschriftete Arbeitsspuren mit gemeinsamer Zeitachse.
struct AgentsTimelineRow: View, Equatable {
    let history: ChatHistory?
    let live: LiveState
    let agentsRunning: Bool
    let now: TimeInterval?
    let indent: CGFloat
    /// Werkzeug der eigenständigen Zeile: ab `.codex` stehen die `.working`-Phasen in der Werkzeugfarbe.
    var tool: AgentTool = .claude
    var mainModel: ModelInfo? = nil
    var mainHost: String? = nil
    var mainRole = "Main"
    var mainIsWorker = false

    var minutes: Int = 60
    var hover: HistoryHover? = nil
    var hoverPrompt: String? = nil
    var promptOnHover = false
    var promptPreview: (Int64) -> String? = { _ in nil }
    var rolloutPreview: (RolloutPrompt) -> String? = { _ in nil }
    var workerTasks: [String: String] = [:]
    var workerBadges: [SoloTaskBadge] = []
    var mainWorkerBadge: SoloTaskBadge? = nil
    var hoverModel: TimelineHoverModel? = nil
    var hoverOwner: String = ""
    var onHoverCallout: (TimelineHoverCallout?) -> Void = { _ in }
    @State private var hoveredHit: HistoryHover?
    @State private var preview: (source: PromptSource, label: String?)?
    @State private var hoverCache = HoverCache()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pulseTime: TimeInterval? = nil
    var reduceMotionOverride: Bool? = nil
    var isVisible: Bool = true

    private enum PromptSource: Equatable {
        case transcript(Int64)
        case rollout(RolloutPrompt)
    }

    private final class HoverCache {
        var hit: HistoryHover?
        var source: PromptSource?
        var label: String?
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.minutes == rhs.minutes && lhs.history == rhs.history && lhs.live == rhs.live
            && lhs.agentsRunning == rhs.agentsRunning && lhs.now == rhs.now
            && lhs.indent == rhs.indent && lhs.hover == rhs.hover && lhs.tool == rhs.tool && lhs.mainModel == rhs.mainModel
            && lhs.hoverPrompt == rhs.hoverPrompt && lhs.promptOnHover == rhs.promptOnHover
            && lhs.mainHost == rhs.mainHost && lhs.mainRole == rhs.mainRole && lhs.mainIsWorker == rhs.mainIsWorker
            && lhs.workerTasks == rhs.workerTasks && lhs.workerBadges == rhs.workerBadges
            && lhs.mainWorkerBadge == rhs.mainWorkerBadge
            && lhs.hoverModel === rhs.hoverModel && lhs.hoverOwner == rhs.hoverOwner
            && lhs.pulseTime == rhs.pulseTime && lhs.reduceMotionOverride == rhs.reduceMotionOverride
            && lhs.isVisible == rhs.isVisible
    }

    var body: some View {
        let switches = AgentsLayout.visibleModelSwitches(history, now: now, minutes: minutes)
        VStack(alignment: .leading, spacing: 0) {
            timeline
            ForEach(Array(switches.enumerated()), id: \.offset) { _, change in
                Text(HistoryText.modelSwitch(change))
                    .font(.system(size: HistoryGeometry.textSize).monospacedDigit())
                    .foregroundStyle(Nebula.ink)
                    .lineLimit(1)
                    .frame(height: HistoryGeometry.modelSwitchHeight)
            }
        }
        .padding(.leading, indent)
        .padding(.trailing, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Aktivität in den letzten \(minutes) Minuten")
    }

    private var timeline: some View {
        let visibleLanes = AgentsLayout.visibleLanes(history, now: now, minutes: minutes)
        let window = Double(minutes * 60)
        let host = mainHost ?? AgentsLayout.deviceName("local")
        let mainPro = host == "Pro"
        let visiblePhases: [Phase]
        if let history, let now {
            visiblePhases = HistoryRules.phases(history, live: live, agentsRunning: agentsRunning, now: now)
                .filter { $0.end > now - window }
        } else {
            visiblePhases = []
        }
        let (phases, model, effort, lanes) = HistoryRules.splitGeminiExecutionRow(
            phases: visiblePhases, lanes: visibleLanes.lanes,
            fallbackModel: history?.lastModelName ?? mainModel?.model ?? history?.lastModel?.display,
            fallbackEffort: history?.lastEffort?.rawValue ?? mainModel?.effort)
        let tracks = Dictionary(grouping: lanes, by: \.lane)
        let laneCount = HistoryLanes(lanes: lanes).count
        let activePhase = HistoryPulse.mainPhase(in: phases, live: live)
        let activeLanes = HistoryPulse.workingLanes(lanes, now: now, window: window)
        let mainLabel = HistoryText.trackLabel(role: mainRole, model: model, effort: effort, worker: mainIsWorker)
        let mainDetails = HistoryText.trackDetails(role: mainRole, host: host, model: model, effort: effort)
        let height = HistoryGeometry.height(laneCount: laneCount)
        return GeometryReader { geometry in
            let chartWidth = max(0, geometry.size.width - HistoryGeometry.labelWidth)
            let chartSize = CGSize(width: chartWidth, height: height)
            let selection = hoveredHit ?? hover
            let programmaticSource = hoverModel == nil ? promptSource(for: hover) : nil
            let rowFrame = geometry.frame(in: .named(TimelineHoverCallout.coordinateSpace))
            let programmaticCallout: TimelineHoverCallout? = hoverModel == nil ? hover.flatMap { hit in
                calloutState(for: hit, promptLabel: promptLabel(for: hit, source: programmaticSource),
                             lanes: lanes, mainPro: mainPro, window: window,
                             chartOrigin: CGPoint(x: rowFrame.minX + HistoryGeometry.labelWidth, y: rowFrame.minY),
                             chartWidth: chartWidth)
            } : nil
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: HistoryGeometry.laneGap) {
                        label(mainLabel, details: mainDetails, height: HistoryGeometry.band, pro: mainPro, main: true,
                              activities: phases.map { HistoryText.phaseHeader($0, trackModel: model, trackEffort: effort) },
                              badge: mainWorkerBadge)
                        ForEach(0..<laneCount, id: \.self) { index in
                            if let track = tracks[index + 1], let lane = track.last {
                                let observedLabel = observedWorkerLabel(for: lane)
                                label(observedLabel ?? lane.trackLabel, details: lane.trackDetails, height: HistoryGeometry.laneHeight,
                                      pro: track.allSatisfy(\.isPro), activities: laneActivities(track, label: lane),
                                      badge: workerBadge(for: lane), minimumScale: observedLabel == nil ? 1 : 0.6)
                            } else {
                                Color.clear.frame(height: HistoryGeometry.laneHeight)
                            }
                        }
                    }
                    .padding(.top, HistoryGeometry.top)
                    .frame(width: HistoryGeometry.labelWidth, alignment: .topLeading)
                    ZStack {
                        chart(phases: phases, lanes: lanes, activePhase: activePhase, activeLanes: activeLanes,
                              hover: selection, window: window, width: chartWidth, mainPro: mainPro)
                        if let hoverModel {
                            TimelineHoverTracker { point, trackingView in
                                handleLiveHover(point: point, trackingView: trackingView, hoverModel: hoverModel,
                                                chartSize: chartSize, phases: phases, lanes: lanes,
                                                window: window, mainPro: mainPro,
                                                fallbackOrigin: CGPoint(x: rowFrame.minX + HistoryGeometry.labelWidth, y: rowFrame.minY))
                            }
                        }
                    }
                    .frame(width: chartWidth, height: height)
                    .accessibilityHidden(true)
                }
                .frame(height: height)
            }
            .onChange(of: programmaticSource, initial: true) { _, source in
                guard hoverModel == nil else { return }
                preview = source.map { source in
                    let text: String?
                    switch source {
                    case .transcript(let offset): text = promptPreview(offset)
                    case .rollout(let reference): text = rolloutPreview(reference)
                    }
                    return (source, HistoryTaskLabel.hoverExcerpt(text))
                }
            }
            .onChange(of: programmaticCallout, initial: true) { _, next in
                guard hoverModel == nil else { return }
                onHoverCallout(next)
            }
            .onDisappear {
                hoverCache.hit = nil
                if hoveredHit != nil { hoveredHit = nil }
                if let hoverModel {
                    hoverModel.update(owner: hoverOwner, callout: nil)
                } else {
                    onHoverCallout(nil)
                }
            }
        }
        .frame(height: height)
    }

    @MainActor
    private func handleLiveHover(point: CGPoint?, trackingView: NSView, hoverModel: TimelineHoverModel,
                                 chartSize: CGSize, phases: [Phase], lanes: [AgentLane],
                                 window: TimeInterval, mainPro: Bool, fallbackOrigin: CGPoint) {
        let newHit: HistoryHover? = point.flatMap { point in
            now.flatMap { now in
                Self.drawnHit(at: point, size: chartSize, phases: phases, lanes: lanes, now: now,
                              window: window, mainPro: mainPro, mainIsWorker: mainIsWorker)
                    ?? AgentsLayout.historyHit(x: point.x, y: point.y, width: chartSize.width,
                                               phases: phases, lanes: lanes, now: now,
                                               window: window, mainPro: mainPro)
            }
        }
        if newHit != hoverCache.hit {
            hoverCache.hit = newHit
            if hoveredHit != newHit { hoveredHit = newHit }
        }
        guard let newHit else {
            hoverModel.update(owner: hoverOwner, callout: nil)
            return
        }
        let source = promptSource(for: newHit)
        let resolvedPrompt: String?
        if let source {
            if hoverCache.source == source {
                resolvedPrompt = hoverCache.label
            } else {
                let raw: String?
                switch source {
                case .transcript(let offset): raw = promptPreview(offset)
                case .rollout(let reference): raw = rolloutPreview(reference)
                }
                let excerpt = HistoryTaskLabel.hoverExcerpt(raw)
                hoverCache.source = source
                hoverCache.label = excerpt
                resolvedPrompt = excerpt
            }
        } else {
            resolvedPrompt = nil
        }
        let callout = calloutState(for: newHit, promptLabel: resolvedPrompt,
                                   lanes: lanes, mainPro: mainPro, window: window,
                                   chartOrigin: fallbackOrigin, chartWidth: chartSize.width,
                                   trackingView: trackingView, overlayView: hoverModel.overlayView)
        hoverModel.update(owner: hoverOwner, callout: callout)
    }

    nonisolated static func shouldPulse(isVisible: Bool, reduceMotion: Bool, width: CGFloat,
                                       activePhase: Int?, activeLanes: [Int: Int]) -> Bool {
        isVisible && !reduceMotion && width > 0 && (activePhase != nil || !activeLanes.isEmpty)
    }

    private func chart(phases: [Phase], lanes: [AgentLane], activePhase: Int?, activeLanes: [Int: Int],
                       hover: HistoryHover?, window: TimeInterval, width: CGFloat, mainPro: Bool) -> some View {
        let pulse = Self.shouldPulse(isVisible: isVisible, reduceMotion: reduceMotionOverride ?? reduceMotion,
                                     width: width, activePhase: activePhase, activeLanes: activeLanes)
        // A fixed `pulseTime` (snapshots) paints the pulse statically into the canvas. Live, the canvas is
        // strictly static and the active bars' fill is a Core Animation layer behind it that pulses on the GPU.
        let layered = pulse && pulseTime == nil
        let staticOpacity: Double? = layered ? nil : (pulse ? pulseTime.map { HistoryPulse.opacity(at: $0) } ?? 1 : 1)
        let bars = layered
            ? now.map { now in
                Self.pulseBars(phases: phases, lanes: lanes, now: now, window: window, width: width,
                               tool: tool, mainPro: mainPro, mainIsWorker: mainIsWorker,
                               activePhase: activePhase, activeLanes: activeLanes)
            } ?? []
            : []
        return ZStack {
            PulseBarsOverlay(bars: bars, animating: layered)
                .allowsHitTesting(false)
            Canvas { [now, tool, mainIsWorker] context, size in
                Self.draw(&context, size: size, phases: phases, now: now, hover: hover, tool: tool,
                          window: window, lanes: lanes, mainPro: mainPro, mainIsWorker: mainIsWorker,
                          activePhase: activePhase, activeLanes: activeLanes, pulseOpacity: staticOpacity)
            }
        }
    }

    /// Bars whose flat fill is drawn by a pulsing layer instead of the canvas.
    struct PulseBar: Equatable {
        let rect: CGRect
        let color: NSColor
        let opacity: Double
    }

    static func pulseBars(phases: [Phase], lanes: [AgentLane], now: TimeInterval, window: TimeInterval,
                          width: CGFloat, tool: AgentTool, mainPro: Bool, mainIsWorker: Bool,
                          activePhase: Int?, activeLanes: [Int: Int]) -> [PulseBar] {
        var bars: [PulseBar] = []
        if let index = activePhase, phases.indices.contains(index) {
            let phase = phases[index]
            let quiet = phase.state == .stale || phase.state == .notLoaded
            if !quiet, let bar = phaseBar(phase, now: now, width: width, window: window,
                                          pro: mainPro, worker: mainIsWorker) {
                let tone = tool != .claude && phase.state == .working
                    ? HistoryPalette.color(phase.modelName, fallback: .tool(tool)) : HistoryPalette.color(phase.model)
                bars.append(PulseBar(rect: bar, color: NSColor(tone), opacity: HistoryGeometry.opacity(phase.state)))
            }
        }
        for (index, lane) in lanes.enumerated() {
            guard let active = activeLanes[index] else { continue }
            let segments = AgentsLayout.laneBlocks(lane, now: now)
            guard segments.indices.contains(active), segments[active].state == .working || segments[active].state == .waiting,
                  let bar = segmentBar(segments[active], in: lane, now: now, width: width, window: window)
            else { continue }
            let tone = HistoryPalette.color(lane.modelName, fallback: lane.tone)
            let segmentTone = segments[active].model.map { HistoryPalette.color($0, fallback: lane.tone) } ?? tone
            let opacity = segments[active].state == .waiting ? HistoryGeometry.opacity(.waiting) : 1
            bars.append(PulseBar(rect: bar, color: NSColor(segmentTone), opacity: opacity))
        }
        return bars
    }

    /// Zero-CPU pulse: one `CALayer` per active bar, driven by a `CABasicAnimation` on `opacity`.
    struct PulseBarsOverlay: NSViewRepresentable {
        let bars: [PulseBar]
        let animating: Bool

        func makeNSView(context: Context) -> PulseBarsLayerView {
            let view = PulseBarsLayerView(frame: .zero)
            view.apply(bars: bars, animating: animating)
            return view
        }

        func updateNSView(_ view: PulseBarsLayerView, context: Context) {
            view.apply(bars: bars, animating: animating)
        }
    }

    final class PulseBarsLayerView: NSView {
        static let animationKey = "headroom.timelinePulse"
        private(set) var barLayers: [CALayer] = []
        private var last: (bars: [PulseBar], animating: Bool) = ([], false)

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            place()
        }

        func apply(bars: [PulseBar], animating: Bool) {
            last = (bars, animating && !bars.isEmpty)
            place()
        }

        private func place() {
            guard let root = layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            while barLayers.count > last.bars.count { barLayers.removeLast().removeFromSuperlayer() }
            while barLayers.count < last.bars.count {
                let layer = CALayer()
                root.addSublayer(layer)
                barLayers.append(layer)
            }
            for (layer, bar) in zip(barLayers, last.bars) {
                // SwiftUI coordinates are top-left; this view is not flipped.
                layer.frame = CGRect(x: bar.rect.minX, y: bounds.height - bar.rect.maxY,
                                     width: bar.rect.width, height: bar.rect.height)
                layer.cornerRadius = min(3, bar.rect.width / 2, bar.rect.height / 2)
                layer.backgroundColor = bar.color.withAlphaComponent(bar.color.alphaComponent * bar.opacity).cgColor
                layer.opacity = 1
            }
            CATransaction.commit()
            for layer in barLayers {
                if last.animating {
                    // Attach only once: re-adding would restart the cycle on every update.
                    guard layer.animation(forKey: Self.animationKey) == nil else { continue }
                    let pulse = CABasicAnimation(keyPath: "opacity")
                    pulse.fromValue = 1
                    pulse.toValue = 0.2
                    pulse.duration = HistoryPulse.period / 2
                    pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    pulse.autoreverses = true
                    pulse.repeatCount = .infinity
                    pulse.isRemovedOnCompletion = false
                    layer.add(pulse, forKey: Self.animationKey)
                } else {
                    layer.removeAllAnimations()
                }
            }
        }
    }

    private func promptSource(for hit: HistoryHover?) -> PromptSource? {
        guard promptOnHover, let hit, let phase = hit.phase,
              SoloHoverDetail.parse(phase.taskLabel).label == nil,
              phase.state == .working || phase.state == .delegated else { return nil }
        if let reference = phase.rolloutPrompt { return .rollout(reference) }
        guard hit.agentID == nil, let offset = phase.promptOffset else { return nil }
        return .transcript(offset)
    }

    private func promptLabel(for hit: HistoryHover, source: PromptSource?) -> String? {
        guard let source else { return nil }
        if let preview, source == preview.source { return preview.label }
        return hit == hover ? HistoryTaskLabel.hoverExcerpt(hoverPrompt) : nil
    }

    private func calloutState(for hit: HistoryHover, promptLabel: String?,
                              lanes: [AgentLane], mainPro: Bool, window: TimeInterval,
                              chartOrigin: CGPoint, chartWidth: CGFloat,
                              trackingView: NSView? = nil, overlayView: NSView? = nil) -> TimelineHoverCallout? {
        guard let phase = hit.phase, let now else { return nil }
        let matchedLane = hit.agentID.flatMap { id in lanes.first { $0.agentID == id } }
        let isPro = matchedLane?.isPro ?? (hit.agentID == nil && mainPro)

        let color: Color
        if phase.state == .waiting {
            color = Nebula.body
        } else if phase.state == .stale || phase.state == .paused || phase.state == .notLoaded {
            color = Nebula.mute
        } else if let lane = matchedLane {
            color = lane.tool == .claude
                ? HistoryPalette.color(phase.model ?? lane.model)
                : HistoryPalette.color(phase.modelName ?? lane.modelName, fallback: .tool(lane.tool))
        } else {
            color = tool == .claude
                ? HistoryPalette.color(phase.model)
                : HistoryPalette.color(phase.modelName, fallback: .tool(tool))
        }

        var meta: [String] = []
        if let model = phase.modelName ?? (phase.model == .other ? nil : phase.model?.display),
           !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           model != "Unknown model", model != "Unbekanntes Modell" {
            meta.append(HistoryText.trackLabel(role: "", model: model, effort: phase.effort?.rawValue))
        }
        if isPro { meta.append("Pro") }
        let span = "\(HistoryText.clock(phase.start))–\(HistoryText.clock(phase.end))"
        meta.append(span)
        let duration = phase.end - phase.start
        if duration.isFinite, duration > 0 {
            meta.append(HistoryText.duration(duration))
        }

        var activity: String?
        if phase.state == .working || phase.state == .delegated {
            let carried = SoloHoverDetail.parse(phase.taskLabel)
            let base = taskLine(for: hit, promptLabel: promptLabel)
            if let explicitPhase = carried.phase {
                let title = SoloHoverDetail.activity(explicitPhase, target: carried.target)
                let topic = base.flatMap { SoloHoverDetail.topic(label: $0, phase: explicitPhase) }
                activity = [title, topic].compactMap { $0 }.joined(separator: " ")
            } else if let base, !base.isEmpty {
                activity = base
            } else if phase.state == .delegated {
                activity = "Delegiert an Agenten"
            } else if phase.planning {
                activity = "Plant"
            } else {
                activity = hit.agentID != nil ? "Agent aktiv" : "Aktiv"
            }
        } else {
            activity = HistoryText.phaseStatus(phase)
        }

        let header = meta.joined(separator: " · ")
        guard !header.isEmpty || activity != nil else { return nil }
        let leftX = HistoryGeometry.x(phase.start, now: now, width: chartWidth, window: window)
        let rightX = HistoryGeometry.x(phase.end, now: now, width: chartWidth, window: window)
        let barTop: CGFloat = hit.lane.map { HistoryGeometry.laneTop($0) } ?? HistoryGeometry.top
        let barHeight: CGFloat = hit.lane != nil ? HistoryGeometry.laneHeight : HistoryGeometry.band
        let localBar = CGRect(x: leftX, y: barTop, width: max(4, rightX - leftX), height: barHeight)
        let anchor: CGRect
        if let trackingView, let overlayView,
           trackingView.window != nil, trackingView.window === overlayView.window {
            anchor = overlayView.convert(localBar, from: trackingView)
        } else {
            anchor = CGRect(x: chartOrigin.x + localBar.minX, y: chartOrigin.y + localBar.minY,
                            width: localBar.width, height: localBar.height)
        }
        return TimelineHoverCallout(color: color, header: header, activity: activity, anchor: anchor)
    }

    func taskLine(for hit: HistoryHover?, promptLabel: String?) -> String? {
        guard let hit, let phase = hit.phase,
              phase.state == .working || phase.state == .delegated else { return nil }
        return SoloHoverDetail.parse(phase.taskLabel).label ?? (promptOnHover ? promptLabel : nil)
            ?? hit.agentID.flatMap { workerTasks[$0] }
    }

    func hoverText(for hit: HistoryHover?, promptLabel: String?) -> String? {
        guard let hit, let phase = hit.phase else { return nil }
        var parts: [String] = []
        if let model = phase.modelName ?? (phase.model == .other ? nil : phase.model?.display),
           !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, model != "Unknown model" {
            parts.append(HistoryText.trackLabel(role: "", model: model, effort: phase.effort?.rawValue))
        }
        if phase.state == .working || phase.state == .delegated {
            let carried = SoloHoverDetail.parse(phase.taskLabel)
            let base = taskLine(for: hit, promptLabel: promptLabel)
            if let activity = carried.phase {
                let title = SoloHoverDetail.activity(activity, target: carried.target)
                let topic = base.flatMap { SoloHoverDetail.topic(label: $0, phase: activity) }
                parts.append([title, topic].compactMap { $0 }.joined(separator: " "))
            } else if let base, !base.isEmpty {
                parts.append(base)
            }
        }
        let duration = phase.end - phase.start
        if duration.isFinite, duration > 0 {
            parts.append(HistoryText.duration(duration))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func workerBadge(for lane: AgentLane) -> SoloTaskBadge? {
        guard lane.running else { return nil }
        return workerBadges.first { $0.id == lane.agentID }
    }

    func observedWorkerLabel(for lane: AgentLane) -> String? {
        // RunLedger supplies verified names for observed Codex workers owned by Claude.
        // Solo also uses workerName and marks its lanes with the same prefix as AgentLane.trackLabel.
        guard tool == .claude, mainRole == "Main", !mainIsWorker, lane.tool == .codex,
              !lane.agentID.hasPrefix("solo:"), let role = lane.workerName,
              ["Build", "Review", "Diagnosis", "Research"].contains(role) else { return nil }
        let compactModel = HistoryText.trackLabel(role: "", model: lane.modelName ?? lane.model?.display,
                                                  effort: lane.effort?.rawValue)
            .trimmingCharacters(in: .whitespaces)
        return compactModel.isEmpty ? role : "\(role) · \(compactModel)"
    }

    private func laneActivities(_ track: [AgentLane], label: AgentLane) -> [String] {
        guard let now else { return [] }
        return track.flatMap { lane in
            AgentsLayout.laneBlocks(lane, now: now).map { AgentsLayout.lanePhase(lane, segment: $0, now: now) }
        }
        .sorted { $0.start < $1.start }
        .map { HistoryText.phaseHeader($0, trackModel: label.displayModel, trackEffort: label.effort?.rawValue) }
    }

    private func label(_ title: String, details: String, height: CGFloat, pro: Bool, main: Bool = false,
                       activities: [String], badge: SoloTaskBadge?, minimumScale: CGFloat = 1) -> some View {
        HStack(spacing: 4) {
            trackLabel(title, details: details, pro: pro, main: main, activities: activities, minimumScale: minimumScale)
            if let badge {
                SoloPhaseMark(badge: badge)
            }
        }
        .frame(height: height)
        .padding(.trailing, 5)
    }

    private func trackLabel(_ title: String, details: String, pro: Bool, main: Bool,
                            activities: [String], minimumScale: CGFloat) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: HistoryGeometry.textSize, weight: main ? .bold : .medium))
                .foregroundStyle(main ? Nebula.ink : Nebula.body)
                .lineLimit(1)
                .minimumScaleFactor(minimumScale)
            if pro {
                Text("PRO")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Nebula.ink)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 3))
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(details)
        .accessibilityChildren {
            ForEach(activities.indices, id: \.self) { index in
                Text(activities[index])
            }
        }
    }

    private static func draw(_ context: inout GraphicsContext, size: CGSize, phases: [Phase],
                             now: TimeInterval?, hover: HistoryHover?,
                             tool: AgentTool, window: TimeInterval, lanes: [AgentLane], mainPro: Bool, mainIsWorker: Bool,
                             activePhase: Int?, activeLanes: [Int: Int], pulseOpacity: Double?) {
        var lines = Path()
        let divisions = HistoryGeometry.divisions(minutes: Int(window / 60))
        for division in 1..<divisions {
            let fraction = CGFloat(division) / CGFloat(divisions)
            let x = size.width * fraction
            lines.move(to: CGPoint(x: x, y: 0))
            lines.addLine(to: CGPoint(x: x, y: size.height))
        }
        context.stroke(lines, with: .color(Nebula.hair), lineWidth: 1)
        guard let now else { return }

        for (index, phase) in phases.enumerated() {
            drawPhase(&context, phase, now: now, width: size.width, window: window, tool: tool,
                      pro: mainPro, worker: mainIsWorker, selected: hover?.agentID == nil && hover?.phase == phase,
                      pulseOpacity: index == activePhase ? pulseOpacity : 1)
        }
        for (index, lane) in lanes.enumerated() {
            drawLane(&context, lane, now: now, width: size.width, window: window, hover: hover,
                     activeSegment: activeLanes[index], pulseOpacity: pulseOpacity)
        }
    }

    private static func drawPhase(_ context: inout GraphicsContext, _ phase: Phase, now: TimeInterval,
                                  width: CGFloat, window: TimeInterval, tool: AgentTool,
                                  pro: Bool, worker: Bool, selected: Bool, pulseOpacity: Double?) {
        guard let bar = phaseBar(phase, now: now, width: width, window: window, pro: pro, worker: worker)
        else { return }
        let quiet = phase.state == .stale || phase.state == .notLoaded
        if quiet {
            context.fill(barShape(bar), with: .color(Nebula.mute.opacity(0.16)))
            if pro { hatch(&context, bar, color: Nebula.ink.opacity(0.68)) }
        } else {
            let tone = tool != .claude && phase.state == .working
                ? HistoryPalette.color(phase.modelName, fallback: .tool(tool)) : HistoryPalette.color(phase.model)
            fillBar(&context, bar, color: tone, opacity: HistoryGeometry.opacity(phase.state),
                    pro: pro, pulseOpacity: pulseOpacity)
        }
        if selected { outline(&context, bar) }
    }

    private static func drawLane(_ context: inout GraphicsContext, _ lane: AgentLane, now: TimeInterval,
                                 width: CGFloat, window: TimeInterval, hover: HistoryHover?, activeSegment: Int?,
                                 pulseOpacity: Double?) {
        let tone = HistoryPalette.color(lane.modelName, fallback: lane.tone)
        let pro = lane.isPro
        let segments = AgentsLayout.laneBlocks(lane, now: now)
        for (index, segment) in segments.enumerated() {
            guard let bar = segmentBar(segment, in: lane, now: now, width: width, window: window) else { continue }
            let segmentTone = segment.model.map { HistoryPalette.color($0, fallback: lane.tone) } ?? tone
            switch segment.state {
            case .working, .waiting:
                let opacity = segment.state == .waiting ? HistoryGeometry.opacity(.waiting) : 1
                fillBar(&context, bar, color: segmentTone, opacity: opacity, pro: pro,
                        pulseOpacity: index == activeSegment ? pulseOpacity : 1)
            case .stale:
                context.fill(barShape(bar), with: .color(segmentTone.opacity(0.18)))
                if pro { hatch(&context, bar, color: Nebula.ink.opacity(0.68)) }
            }
            if hover?.agentID == lane.agentID, hover?.lane == lane.lane, hover?.phase?.start == segment.start {
                outline(&context, bar)
            }
        }
    }

    static func drawnHit(at point: CGPoint, size: CGSize, phases: [Phase], lanes: [AgentLane],
                         now: TimeInterval, window: TimeInterval, mainPro: Bool,
                         mainIsWorker: Bool) -> HistoryHover? {
        guard CGRect(origin: .zero, size: size).contains(point) else { return nil }
        func contains(_ rect: CGRect?) -> Bool {
            guard let rect, rect.contains(point) else { return false }
            return barShape(rect).contains(point)
        }
        // The last painted path that contains the point is visible on top.
        for lane in lanes.reversed() {
            let top = HistoryGeometry.laneTop(lane.lane)
            guard point.y >= top, point.y < top + HistoryGeometry.laneHeight else { continue }
            if let segment = AgentsLayout.laneBlocks(lane, now: now).last(where: {
                contains(segmentBar($0, in: lane, now: now, width: size.width, window: window))
            }) {
                return HistoryHover(chatID: "", phase: AgentsLayout.lanePhase(lane, segment: segment, now: now),
                                    agentID: lane.agentID, lane: lane.lane)
            }
        }
        return phases.last(where: {
            contains(phaseBar($0, now: now, width: size.width, window: window, pro: mainPro, worker: mainIsWorker))
        }).map { HistoryHover(chatID: "", phase: $0, agentID: nil) }
    }

    private static func phaseBar(_ phase: Phase, now: TimeInterval, width: CGFloat,
                                 window: TimeInterval, pro: Bool, worker: Bool) -> CGRect? {
        guard phase.state != .paused else { return nil }
        let quiet = phase.state == .stale || phase.state == .notLoaded
        let height = worker ? HistoryGeometry.laneThickness
            : (quiet ? HistoryGeometry.band : HistoryGeometry.barHeight(phase.effort))
        let y = worker ? HistoryGeometry.top + (HistoryGeometry.band - height) / 2 : HistoryGeometry.bandBottom - height
        return barRect(start: phase.start, end: phase.end, y: y, height: height,
                       now: now, width: width, window: window, pro: pro)
    }

    private static func segmentBar(_ segment: LaneSegment, in lane: AgentLane, now: TimeInterval,
                                   width: CGFloat, window: TimeInterval) -> CGRect? {
        let height = HistoryGeometry.laneThickness
        let y = HistoryGeometry.laneTop(lane.lane) + (HistoryGeometry.laneHeight - height) / 2
        return barRect(start: segment.start, end: segment.end ?? lane.end ?? now,
                       y: y, height: height, now: now, width: width, window: window, pro: lane.isPro)
    }

    private static func barRect(start: TimeInterval, end: TimeInterval, y: CGFloat, height: CGFloat,
                                now: TimeInterval, width: CGFloat, window: TimeInterval, pro: Bool) -> CGRect? {
        let left = HistoryGeometry.x(start, now: now, width: width, window: window)
        let right = HistoryGeometry.x(end, now: now, width: width, window: window)
        guard right > left else { return nil }
        let range = HistoryGeometry.barRange(left: left, right: right, width: width, pro: pro)
        return CGRect(x: range.lowerBound, y: y, width: range.upperBound - range.lowerBound, height: height)
    }

    private static func fillBar(_ context: inout GraphicsContext, _ bar: CGRect, color: Color,
                                opacity: Double, pro: Bool, pulseOpacity: Double?) {
        let shape = barShape(bar)
        let hatchColor = opacity < 0.5 ? Nebula.ink.opacity(0.7) : Nebula.void.opacity(0.78)
        // `nil`: the flat fill is a pulsing Core Animation layer behind the canvas (see `PulseBarsOverlay`).
        guard let pulseOpacity else {
            if pro { hatch(&context, bar, color: hatchColor) }
            return
        }
        guard pro else {
            context.fill(shape, with: .color(color.opacity(opacity * pulseOpacity)))
            return
        }
        if pulseOpacity < 1 {
            var faded = context
            faded.opacity *= pulseOpacity
            faded.drawLayer { layer in
                layer.fill(shape, with: .color(color.opacity(opacity)))
                hatch(&layer, bar, color: hatchColor)
            }
        } else {
            context.fill(shape, with: .color(color.opacity(opacity)))
            hatch(&context, bar, color: hatchColor)
        }
    }

    private static func outline(_ context: inout GraphicsContext, _ bar: CGRect) {
        let shape = barShape(bar.insetBy(dx: min(0.5, bar.width / 3), dy: 0.5))
        context.stroke(shape, with: .color(Nebula.ink.opacity(0.58)), lineWidth: 0.75)
    }

    private static func barShape(_ rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: min(3, rect.width / 2, rect.height / 2))
    }

    private static func hatch(_ context: inout GraphicsContext, _ rect: CGRect, color: Color) {
        var clipped = context
        clipped.clip(to: barShape(rect))
        let step = HistoryGeometry.hatchStep
        var path = Path()
        // Center a stroke on short Pro bars so the device pattern remains visible.
        let origin = rect.width < step ? rect.midX - rect.height / 2 : 0
        var x = origin + ((rect.minX - rect.height - origin) / step).rounded(.down) * step
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += step
        }
        clipped.stroke(path, with: .color(color), lineWidth: 1.3)
    }
}

/// Zeile „Achse + Summe“: relative Teilstriche, darunter eine Zeile Minuten je Modell.
struct AgentsSummaryRow: View, Equatable {
    static let nowAxisLabel = "jetzt"

    let history: ChatHistory?
    let live: LiveState
    let agentsRunning: Bool
    let now: TimeInterval?
    let indent: CGFloat

    var minutes: Int = 60
    var zone: TimeZone = .current

    private var historySummary: HistorySummary? {
        guard let history, let now else { return nil }
        let phases = HistoryRules.phases(history, live: live, agentsRunning: agentsRunning, now: now)
        let left = now - Double(minutes * 60)
        let visible = phases.compactMap { original -> Phase? in
            guard original.end > left else { return nil }
            var phase = original
            phase.start = max(phase.start, left)
            return phase
        }
        return HistoryRules.summary(visible)
    }

    var isReadingMainHistory: Bool {
        guard let history else { return false }
        return history.loadedFrom != nil && history.phases.isEmpty
            && history.lastEvent == nil && !history.lanes.isEmpty
    }

    @ViewBuilder
    private var secondLine: some View {
        if isReadingMainHistory {
            Text("Lade Hauptverlauf…")
        } else if minutes == 60, let history, !history.runTotals.isEmpty {
            ViewThatFits(in: .horizontal) {
                ForEach(Array(HistoryText.runSummaryLines(history.runTotals).enumerated()), id: \.offset) { _, line in
                    Text(line)
                }
            }
        } else if let historySummary {
            if historySummary.models.isEmpty && historySummary.waited == 0
                && historySummary.delegated == 0 && historySummary.paused == 0 {
                Text(minutes == 60 ? "Keine Aktivität in der letzten Stunde" : "Keine Aktivität in den letzten \(minutes) Min.")
            } else {
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(HistoryText.summaryLines(historySummary).enumerated()), id: \.offset) { _, line in
                        Text(line)
                    }
                }
            }
        } else {
            Text("Lade Verlauf…")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Canvas { context, size in
                Self.drawAxis(&context, size: size, minutes: minutes)
            }
            .frame(height: HistoryGeometry.summaryLineHeight)
            .padding(.leading, HistoryGeometry.labelWidth)
            .accessibilityHidden(true)
            secondLine
                .font(.system(size: HistoryGeometry.textSize))
                .foregroundStyle(isReadingMainHistory || historySummary == nil ? Nebula.mute : Nebula.body)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: HistoryGeometry.summaryLineHeight)
        }
        .padding(.leading, indent)
        .padding(.trailing, 6)
        .frame(height: HistoryGeometry.summaryHeight, alignment: .top)
    }

    private static func drawAxis(_ context: inout GraphicsContext, size: CGSize, minutes: Int) {
        func resolve(_ words: String) -> GraphicsContext.ResolvedText {
            context.resolve(Text(words).font(.system(size: HistoryGeometry.textSize).monospacedDigit()).foregroundColor(Nebula.body))
        }
        let nowText = resolve(nowAxisLabel)
        let firstTick = resolve("-" + String(minutes))
        let firstEnd = firstTick.measure(in: size).width
        let nowStart = size.width - nowText.measure(in: size).width
        let clearance: CGFloat = 6
        let y = size.height / 2
        if firstEnd + clearance <= nowStart {
            context.draw(firstTick, at: CGPoint(x: 0, y: y), anchor: .leading)
        }
        let divisions = HistoryGeometry.divisions(minutes: minutes)
        for part in 1..<divisions {
            let tick = resolve("-" + String(minutes * (divisions - part) / divisions))
            let x = size.width * CGFloat(part) / CGFloat(divisions)
            let halfWidth = tick.measure(in: size).width / 2
            if x - halfWidth >= firstEnd + clearance && x + halfWidth <= nowStart - clearance {
                context.draw(tick, at: CGPoint(x: x, y: y), anchor: .center)
            }
        }
        context.draw(nowText, at: CGPoint(x: size.width, y: y), anchor: .trailing)
    }
}
