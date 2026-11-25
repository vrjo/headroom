import SwiftUI
import AppKit

struct AgentHistoryDetail: View {
    let chat: AgentChat?
    let now: TimeInterval?
    @Binding var minutes: Int
    let promptOnHover: Bool
    let promptPreview: (String, Int64) -> String?
    var dismiss: () -> Void
    var worker: SoloWorker? = nil
    var hover: HistoryHover? = nil
    var rolloutPreview: (String, RolloutPrompt) -> String? = { _, _ in nil }
    @StateObject private var hoverModel = TimelineHoverModel()
    @State private var isWindowVisible = false

    var sourceID: String? { worker?.id ?? chat?.id }
    var laneCount: Int { AgentsLayout.visibleLanes(chat?.history, now: now, minutes: minutes).count }
    var modelSwitchCount: Int { AgentsLayout.visibleModelSwitches(chat?.history, now: now, minutes: minutes).count }

    var body: some View {
        ZStack {
            if worker != nil && isWindowVisible {
                TimelineView(.periodic(from: .now, by: 5)) { timeline in
                    content(timeline: timelineRow(at: timeline.date.timeIntervalSince1970,
                                                  hoverModel: hoverModel, isVisible: true))
                }
            } else {
                let time = worker == nil ? now : Date().timeIntervalSince1970
                content(timeline: timelineRow(at: time, hoverModel: hoverModel, isVisible: isWindowVisible))
            }
        }
        .background(TimelineWindowVisibilityReader(isVisible: $isWindowVisible).allowsHitTesting(false))
    }

    func timelineRow(at time: TimeInterval?, hoverModel: TimelineHoverModel? = nil,
                     isVisible: Bool = true) -> AgentsTimelineRow {
        let history: ChatHistory?
        let live: LiveState
        if let worker, let time {
            let running = worker.job.isRunning()
            live = running ? .working : .idle
            history = worker.history(now: time, running: running)
        } else {
            live = chat.map(HistoryRules.live(for:)) ?? .idle
            history = chat?.history
        }
        return AgentsTimelineRow(history: history, live: live, agentsRunning: (chat?.workingAgents ?? 0) > 0,
            now: time, indent: 0, tool: worker?.tool ?? chat.map(AgentsLayout.chatTool) ?? .codex,
            mainModel: worker?.model ?? chat?.model, mainHost: AgentsLayout.deviceName(worker?.host ?? "local"),
            mainRole: worker?.job.workerName ?? (chat?.desktopIsInteractive == false ? "Thread" : "Main"),
            mainIsWorker: worker != nil, minutes: minutes, hover: hover, promptOnHover: promptOnHover,
            promptPreview: { offset in chat.flatMap { promptPreview($0.id, offset) } },
            rolloutPreview: { prompt in chat.flatMap { rolloutPreview($0.id, prompt) } },
            workerTasks: chat.map(AgentsLayout.workerTasks) ?? [:],
            workerBadges: chat?.soloTaskBadges ?? [],
            mainWorkerBadge: live == .working ? worker?.taskBadge : nil,
            hoverModel: hoverModel,
            hoverOwner: sourceID ?? "detail", isVisible: isVisible)
    }

    private func content(timeline: AgentsTimelineRow) -> some View {
        let hasTimeline = worker != nil ? timeline.history?.phases.isEmpty == false
            : timeline.history != nil || chat?.role == .main || chat.map(AgentsLayout.isStandaloneRun) == true
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(worker?.title ?? chat.map { AgentsLayout.label($0).main } ?? "")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Nebula.ink)
                        .lineLimit(2)
                    if let worker {
                        let status = timeline.live == .working ? worker.status
                            : worker.job.ended != nil ? "Fertig" : "Inaktiv"
                        Text([worker.projectLabel, status, worker.parentContext].joined(separator: " · "))
                            .font(.system(size: HistoryGeometry.textSize)).lineLimit(1)
                            .help(worker.parentHelp)
                    } else if let id = chat?.desktopURL?.lastPathComponent {
                        Text("Thread " + String(id.suffix(8)))
                            .font(.system(size: HistoryGeometry.textSize)).help(id)
                    }
                }
                Spacer(minLength: 8)
                if hasTimeline { AgentHistoryRangePicker(minutes: $minutes) }
                if let url = worker?.parentURL ?? chat?.desktopURL {
                    let label = worker == nil ? "Originalchat öffnen" : "Übergeordneten Chat öffnen"
                    Link(destination: url) { Image(systemName: "arrow.up.forward") }
                        .buttonStyle(.plain).help(label)
                        .accessibilityLabel(label)
                }
                Button(action: dismiss) { Image(systemName: "xmark") }
                    .buttonStyle(.plain).help("Verlauf schließen")
                    .accessibilityLabel("Verlauf schließen")
            }
            if hasTimeline {
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        timeline.equatable()
                        AgentsSummaryRow(history: timeline.history, live: timeline.live, agentsRunning: timeline.agentsRunning,
                                         now: timeline.now, indent: 0, minutes: minutes)
                            .equatable()
                    }
                }
                .scrollIndicators(.automatic)
            } else {
                Text(worker == nil ? "Für diesen Chat ist kein Verlauf verfügbar." : "Laufzeiten sind nicht verfügbar.")
                    .font(.system(size: HistoryGeometry.textSize))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(16)
        .foregroundStyle(Nebula.body)
        .background(Nebula.void, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Nebula.hair).allowsHitTesting(false))
        .coordinateSpace(name: TimelineHoverCallout.coordinateSpace)
        .overlay {
            TimelineHoverOverlayHost(model: hoverModel)
        }
        .preferredColorScheme(.dark)
    }
}

@MainActor
struct AgentHistoryDetailWindow: NSViewRepresentable {
    let detail: AgentHistoryDetail?
    let baseWidth: CGFloat

    static func frame(parent: CGRect, visible: CGRect, baseWidth: CGFloat, lanes: Int,
                      modelSwitches: Int = 0, headerExtra: CGFloat = 0) -> CGRect {
        let width = min(baseWidth * 2, visible.width)
        // 32 pt Außenabstand, 10 pt Abstand zum Verlauf und 34 pt für den Kopf.
        let chromeHeight: CGFloat = 32 + 10 + 34
        let height = min(HistoryGeometry.height(laneCount: lanes, modelSwitchCount: modelSwitches)
            + HistoryGeometry.summaryHeight + chromeHeight + headerExtra, visible.height)
        let x = min(max(parent.midX - width / 2, visible.minX), visible.maxX - width)
        let y = min(max(parent.midY - height / 2, visible.minY), visible.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    enum EventAction { case pass, dismiss, dismissAndConsume }

    static func action(type: NSEvent.EventType, keyCode: UInt16 = 0, inDetail: Bool, inParent: Bool) -> EventAction {
        if type == .keyDown { return keyCode == 53 && (inDetail || inParent) ? .dismissAndConsume : .pass }
        return inDetail ? .pass : .dismiss
    }

    final class AnchorView: NSView {
        var windowChanged: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            windowChanged?()
        }
    }

    func makeNSView(context: Context) -> AnchorView { AnchorView() }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateNSView(_ view: AnchorView, context: Context) {
        let coordinator = context.coordinator
        view.windowChanged = { [weak view, weak coordinator] in
            coordinator?.update(detail, baseWidth: baseWidth, parent: view?.window)
        }
        view.windowChanged?()
    }

    static func dismantleNSView(_ view: AnchorView, coordinator: Coordinator) {
        view.windowChanged = nil
        coordinator.close()
    }

    static func dismiss(in parent: NSWindow?) -> Bool {
        guard let panel = detailPanel(in: parent) else { return false }
        panel.dismiss?()
        return true
    }

    static func updateLevel(in parent: NSWindow) {
        guard let panel = detailPanel(in: parent) else { return }
        panel.collectionBehavior = parent.collectionBehavior
        panel.level = parent.level
    }

    static func orderOut(in parent: NSWindow) -> DetailPanel? {
        let panel = detailPanel(in: parent)
        panel?.orderOut(nil)
        return panel
    }

    private static func detailPanel(in parent: NSWindow?) -> DetailPanel? {
        parent?.childWindows?.compactMap { $0 as? DetailPanel }.first
    }

    final class DetailPanel: NSPanel {
        // AppKit drops the child-window relationship when the detail is ordered out.
        weak var owner: NSWindow?
        var dismiss: (() -> Void)?
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }

        func restore(to parent: NSWindow) {
            guard owner === parent else { return }
            collectionBehavior = parent.collectionBehavior
            level = parent.level
            parent.addChildWindow(self, ordered: .above)
            orderFrontRegardless()
        }
    }

    final class HostingView: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    @MainActor
    final class Coordinator {
        private let visibleFrame: @MainActor (NSWindow) -> CGRect?
        private var panel: DetailPanel?
        private var host: HostingView?
        private var localMonitor: Any?
        private var globalMonitor: Any?
        private var parentObservers: [NSObjectProtocol] = []
        private var baseWidth: CGFloat = 0
        private var lanes = 0
        private var modelSwitches = 0
        private var headerExtra: CGFloat = 0

        init(visibleFrame: @escaping @MainActor (NSWindow) -> CGRect? = { ($0.screen ?? NSScreen.main)?.visibleFrame }) {
            self.visibleFrame = visibleFrame
        }

        private func align(to parent: NSWindow) {
            guard let panel, parent.isVisible, let visible = visibleFrame(parent) else { return }
            let frame = AgentHistoryDetailWindow.frame(parent: parent.frame, visible: visible,
                baseWidth: baseWidth, lanes: lanes, modelSwitches: modelSwitches, headerExtra: headerExtra)
            if panel.frame != frame { panel.setFrame(frame, display: true) }
        }

        func update(_ detail: AgentHistoryDetail?, baseWidth: CGFloat, parent: NSWindow?) {
            guard let detail, let parent, let visible = visibleFrame(parent) else { close(); return }
            self.baseWidth = baseWidth
            lanes = detail.laneCount
            modelSwitches = detail.modelSwitchCount
            headerExtra = detail.worker != nil || detail.chat?.desktopURL != nil ? 24 : 0
            let frame = AgentHistoryDetailWindow.frame(parent: parent.frame, visible: visible,
                baseWidth: baseWidth, lanes: lanes, modelSwitches: modelSwitches, headerExtra: headerExtra)
            if let panel, let host, panel.owner === parent {
                host.rootView = root(for: detail, panel: panel)
                align(to: parent)
                return
            }
            close()
            let panel = DetailPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
            let host = HostingView(rootView: root(for: detail, panel: panel))
            panel.contentView = host
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.acceptsMouseMovedEvents = true
            panel.owner = parent
            // The dashboard keeps keyboard focus while mouse interaction takes place in the detail.
            let dismiss = detail.dismiss
            panel.dismiss = { [weak self] in
                self?.close()
                dismiss()
            }
            self.panel = panel
            self.host = host
            if parent.isVisible { panel.restore(to: parent) }
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification,
                         NSWindow.willCloseNotification] {
                let observer = NotificationCenter.default.addObserver(forName: name, object: parent, queue: .main) {
                    [weak self, weak parent] notification in
                    MainActor.assumeIsolated {
                        if notification.name == NSWindow.willCloseNotification { self?.close() }
                        else if let parent { self?.align(to: parent) }
                    }
                }
                parentObservers.append(observer)
            }
            localMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
            ) { [weak panel, weak parent] event in
                guard let panel else { return event }
                guard parent?.isVisible == true,
                      AppDelegate.menuBar?.isAIStatusItemWindow(event.window) != true else { return event }
                let action = AgentHistoryDetailWindow.action(type: event.type,
                    keyCode: event.type == .keyDown ? event.keyCode : 0,
                    inDetail: event.window === panel, inParent: event.window === parent)
                if action != .pass { panel.dismiss?() }
                return action == .dismissAndConsume ? nil : event
            }
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
                [weak panel, weak parent] _ in
                Task { @MainActor in if parent?.isVisible == true { panel?.dismiss?() } }
            }
        }

        private func root(for detail: AgentHistoryDetail, panel: DetailPanel) -> AnyView {
            var view = detail
            view.dismiss = { [weak panel] in panel?.dismiss?() }
            return AnyView(view.id(detail.sourceID).frame(maxWidth: .infinity, maxHeight: .infinity))
        }

        func close() {
            if let localMonitor { NSEvent.removeMonitor(localMonitor) }
            if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
            localMonitor = nil
            globalMonitor = nil
            for observer in parentObservers { NotificationCenter.default.removeObserver(observer) }
            parentObservers.removeAll()
            if let panel {
                panel.dismiss = nil
                panel.owner = nil
                panel.parent?.removeChildWindow(panel)
                panel.orderOut(nil)
                panel.contentView = nil
                self.panel = nil
            }
            host = nil
        }
    }
}
