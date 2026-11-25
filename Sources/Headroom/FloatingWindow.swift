import SwiftUI
import AppKit
import Combine

enum FloatingContent { case surface, agentsBoard }
enum AgentsSurface { case bubble, board }

private struct AgentsSurfaceKey: EnvironmentKey {
    static let defaultValue = AgentsSurface.bubble
}

extension EnvironmentValues {
    var agentsSurface: AgentsSurface {
        get { self[AgentsSurfaceKey.self] }
        set { self[AgentsSurfaceKey.self] = newValue }
    }
}

/// Verwaltet das abgelöste AI-Board und das schwebende Metrikfenster.
@MainActor
final class FloatingWindow: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = FloatingWindow(content: .surface)
    static let agentsBoard = FloatingWindow(content: .agentsBoard)

    private let content: FloatingContent
    private var placementWork: DispatchWorkItem?

    private init(content: FloatingContent) {
        self.content = content
        super.init()
    }

    /// Beobachtbar, nicht abgefragt. Vorher hielt die Fußzeile eine Kopie des
    /// Zustands vom Zeitpunkt ihres Aufbaus — schloss man das Fenster über seinen
    /// eigenen Knopf oder über die Menüleiste, blieb die Nadel gefüllt.
    @Published private(set) var isOpen = false
    @Published private(set) var boardWidth = BoardWidth.defaultWidth
    @Published private(set) var alwaysOnTop = false
    /// Whether board rows report their ideal width (see `measureBoardRow`).
    @Published private(set) var measuresBoardRows = true

    @Published private(set) var boardHeightCeiling: CGFloat = .greatestFiniteMagnitude
    private var boardHeight: CGFloat?
    private var boardHeadingHeight: CGFloat = 0
    private(set) var automaticBoardWidth = BoardWidth.defaultWidth
    private var boardWidthPreference = BoardWidth.Preference(.standard)
    private var liveResizeStart: (size: NSSize, automaticWidth: CGFloat)?
    private var resizingContent = false

    private var panel: NSPanel?
    private weak var controller: NSHostingController<AnyView>?
    private var contentWatcher: AnyCancellable?
    private var boardEventMonitor: Any?
    private var fitWork: DispatchWorkItem?
    private var hiddenByMenuBar = false
    private weak var hiddenDetail: AgentHistoryDetailWindow.DetailPanel?

    /// Die obere linke Ecke, an der das Fenster erscheinen soll.
    private var anchor: NSPoint?
    /// Gesetzt, sobald das Fenster von Hand verschoben wurde — ab dann bestimmt der
    /// Benutzer die Lage, nicht mehr der Anker.
    private var movedByUser = false
    /// Unterscheidet eigene Positionierung von einer Bewegung des Benutzers.
    private var repositioning = false
    /// Meldet das Fenster beim Modell an und ab — siehe `TransientPanel.counted`.
    private var counted = false

    var window: NSWindow? { panel }

    func beginContentResize() { resizingContent = true }
    func endContentResize() { resizingContent = false }

    func setAlwaysOnTop(_ enabled: Bool) {
        guard content == .agentsBoard, let panel, enabled != alwaysOnTop else { return }
        alwaysOnTop = enabled
        panel.collectionBehavior = enabled ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.managed, .fullScreenNone]
        panel.level = enabled ? .floating : .normal
        AgentHistoryDetailWindow.updateLevel(in: panel)
        if enabled && isOpen { panel.orderFrontRegardless() }
    }

    private var minimumBoardHeight: CGFloat {
        // Leave room for the apps line, footer, outer padding and one chat row.
        max(148, boardHeadingHeight + 22 + 40 + 28 + CGFloat(AgentsLayout.rowHeight))
    }

    func boardHeadingHeightChanged(_ height: CGFloat) {
        guard boardHeadingHeight != height else { return }
        boardHeadingHeight = height
        MonitorModel.shared.agentPopoverSizeChanged.send()
    }

    func boardContentWidthChanged(_ width: CGFloat) {
        if liveResizeStart == nil {
            boardWidthPreference.migrate(automatic: automaticBoardWidth, in: .standard)
        }
        updateBoardRowMeasuring()
        // A user-chosen width is never driven by content.
        guard !boardWidthPreference.isManual else { return }
        let required = BoardWidth.clamped(ceil(width + 2 * BoardWidth.inset))
        // Grow-only with a deadband while the board is open; an unchanged width signals nothing.
        guard let next = BoardWidth.stabilizedAutomatic(current: automaticBoardWidth, required: required) else { return }
        automaticBoardWidth = next
        updateBoardRowMeasuring()
        MonitorModel.shared.agentPopoverSizeChanged.send()
    }

    /// Starts a fresh open of the board: the automatic high-water mark is reset. Also the seam for tests.
    func resetAutomaticBoardWidth(preference: BoardWidth.Preference = BoardWidth.Preference(.standard)) {
        automaticBoardWidth = BoardWidth.defaultWidth
        boardWidthPreference = preference
        updateBoardRowMeasuring()
    }

    /// Row measurement is only useful while the content can still drive the width: not for a manual
    /// width and not once the automatic width has reached the maximum.
    private func updateBoardRowMeasuring() {
        let enabled = !boardWidthPreference.isManual && automaticBoardWidth < BoardWidth.maximum
        if measuresBoardRows != enabled { measuresBoardRows = enabled }
    }

    func toggle(model: MonitorModel) {
        if isOpen { close() } else { open(model: model) }
    }

    static func pinAgentsBoard(model: MonitorModel) {
        agentsBoard.open(model: model)
        if let panel = agentsBoard.panel {
            let number = panel.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            BoardPlacement.save(BoardFrame(x: panel.frame.minX, top: panel.frame.maxY,
                                           screen: number?.uint32Value), to: .standard)
        }
        BoardPlacement.setPinned(true, .standard)
        TransientPanel.shared.close()
        if shared.isOpen, model.metric == .agents { shared.close() }
    }

    static func unpinAgentsBoard() {
        BoardPlacement.setPinned(false, .standard)
        agentsBoard.close()
    }

    static func dockAgentsBoard() {
        BoardPlacement.setPinned(false, .standard)
        agentsBoard.hideBoard(fromMenuBar: false)
        agentsBoard.releaseSurface()
    }

    enum BoardToggleResult { case toggled, onAnotherSpace, noDetachedBoard }

    /// Uses the existing window and hosting tree so ordering it out also preserves the scroll view.
    func toggleDetachedBoardFromMenuBar(model: MonitorModel,
                                        isOnActiveSpace: @escaping (NSWindow) -> Bool) -> BoardToggleResult {
        guard content == .agentsBoard, let panel, isOpen || hiddenByMenuBar else { return .noDetachedBoard }
        if isOpen {
            guard isOnActiveSpace(panel) else { return .onAnotherSpace }
            hideBoard(fromMenuBar: true)
        } else if !restoreBoard(panel, model: model, checkingSpace: isOnActiveSpace) {
            return .onAnotherSpace
        }
        return .toggled
    }

    private func hideBoard(fromMenuBar: Bool) {
        guard let panel, isOpen else { return }
        placementWork?.cancel()
        placementWork = nil
        fitWork?.cancel()
        fitWork = nil
        hiddenByMenuBar = fromMenuBar
        isOpen = false
        hiddenDetail = AgentHistoryDetailWindow.orderOut(in: panel)
        panel.orderOut(nil)
        MonitorModel.shared.agentsBoardOcclusionChanged(visible: false)
    }

    func bringToFront() { panel?.orderFrontRegardless() }

    func menuHiddenBoardIsOnActiveSpace(_ isOnActiveSpace: @escaping (NSWindow) -> Bool) -> Bool? {
        guard content == .agentsBoard, hiddenByMenuBar, !isOpen, let panel, !panel.isVisible else { return nil }
        return orderBoardForSpaceCheck(panel, keepVisible: false, checkingSpace: isOnActiveSpace)
    }

    private func orderBoardForSpaceCheck(_ panel: NSPanel, keepVisible: Bool,
                                         checkingSpace: ((NSWindow) -> Bool)?) -> Bool {
        let frame = panel.frame
        repositioning = true
        panel.orderFrontRegardless()
        // AppKit kann das ausgeblendete Fenster dem aktiven Space zuordnen.
        // Erst das sichtbare Panel zeigt, auf welchem Space es tatsächlich steht.
        let onActiveSpace = checkingSpace.map { panel.isVisible && $0(panel) } ?? true
        let staysVisible = keepVisible && onActiveSpace
        if !staysVisible { panel.orderOut(nil) }
        if panel.frame != frame { panel.setFrame(frame, display: staysVisible) }
        repositioning = false
        return onActiveSpace
    }

    private func restoreBoard(_ panel: NSPanel, model: MonitorModel,
                              checkingSpace: ((NSWindow) -> Bool)? = nil) -> Bool {
        guard orderBoardForSpaceCheck(panel, keepVisible: true, checkingSpace: checkingSpace) else { return false }

        let resumeFromMenuBar = hiddenByMenuBar
        hiddenByMenuBar = false
        if checkingSpace != nil { TransientPanel.shared.close() }
        hiddenDetail?.restore(to: panel)
        hiddenDetail = nil
        panel.makeKey()
        isOpen = true
        if !counted {
            counted = true
            model.agentsBoardOpened(visible: panel.occlusionState.contains(.visible))
        } else {
            model.agentsBoardOcclusionChanged(visible: panel.occlusionState.contains(.visible),
                                              refreshImmediately: !resumeFromMenuBar)
        }
        return true
    }

    func open(model: MonitorModel) {
        guard !isOpen else { return }
        if content == .agentsBoard, let panel {
            _ = restoreBoard(panel, model: model)
            return
        }
        // Lage merken, solange das transiente Fenster noch steht.
        let popoverFrame = TransientPanel.shared.contentFrame
        let buttonFrame = AppDelegate.menuBar?.itemFrame

        let root: AnyView
        switch content {
        case .surface: root = AnyView(FloatingRoot(model: model))
        case .agentsBoard:
            boardHeadingHeight = 0
            let saved = BoardPlacement.load(.standard)
            resetAutomaticBoardWidth()
            let desired = boardWidthPreference.width(automatic: automaticBoardWidth)
            let fallback = popoverFrame.map { NSPoint(x: $0.minX, y: $0.maxY) }
                ?? buttonFrame.map { NSPoint(x: $0.midX - desired / 2, y: $0.minY - 6) }
                ?? .zero
            // Dieselbe Bildschirmwahl wie bei BoardPlacement.restored.
            let screen = NSScreen.screens.first {
                if let saved {
                    return ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                        == saved.screen
                }
                return $0.visibleFrame.contains(fallback)
            } ?? NSScreen.screens.first
            boardWidth = BoardWidth.clamped(desired, screenWidth: screen?.visibleFrame.width ?? .infinity)
            boardHeightCeiling = screen?.visibleFrame.height ?? .greatestFiniteMagnitude
            root = AnyView(AgentsBoardRoot(model: model, window: self))
        }
        let controller = NSHostingController(rootView: root)
        // `.intrinsicContentSize`, nicht `.preferredContentSize`: mit letzterem
        // verändert SwiftUI die Fenstergröße selbst, aus dem eigenen Layout-Durchgang
        // heraus und über mehrere Bilder verteilt. Ändert sich die Höhe dabei erneut —
        // und der Größengriff tut das vierzigmal je Sekunde —, überlappen sich die
        // Durchgänge bis zum Stack Overflow. Am transienten Fenster kostete das sieben
        // Abstürze; hier ist derselbe Mechanismus, also dieselbe Lösung, bevor er
        // jemanden trifft.
        controller.sizingOptions = [.intrinsicContentSize]
        self.controller = controller
        let size = controller.view.intrinsicContentSize
        controller.view.setFrameSize(size)

        let isBoard = content == .agentsBoard
        var style: NSWindow.StyleMask = [.borderless, .nonactivatingPanel, .fullSizeContentView]
        if isBoard { style.insert(.resizable) }
        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = controller
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = !isBoard
        panel.isFloatingPanel = !isBoard
        panel.level = isBoard ? .normal : .floating
        panel.acceptsMouseMovedEvents = true
        alwaysOnTop = false
        boardHeight = nil
        liveResizeStart = nil
        if isBoard {
            panel.contentMinSize = NSSize(width: min(BoardWidth.defaultWidth, boardWidth), height: minimumBoardHeight)
            panel.contentMaxSize = NSSize(width: BoardWidth.maximum, height: panel.contentMaxSize.height)
        }
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = isBoard ? [.managed, .fullScreenNone] : [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        // Obere linke Ecke deckungsgleich mit der Blase. Oben bündig und nicht unten:
        // das schwebende Fenster hat den Schließen-Streifen zusätzlich, unten bündig
        // würde der Inhalt sichtbar nach oben springen.
        if let popoverFrame {
            anchor = NSPoint(x: popoverFrame.minX, y: popoverFrame.maxY)
        } else if let buttonFrame {
            // Kein offenes Fenster: mittig unter die Menüleisten-Schaltfläche, also
            // dorthin, wo es erschienen wäre.
            anchor = NSPoint(x: buttonFrame.midX - size.width / 2, y: buttonFrame.minY - 6)
        } else {
            anchor = nil
        }

        if content == .agentsBoard {
            anchor = restoredBoardAnchor(size: size, fallback: anchor ?? .zero)
        }
        movedByUser = false
        if let anchor {
            place(panel, at: anchor)
        } else {
            panel.center()
        }

        panel.orderFrontRegardless()
        if !isBoard { panel.makeKey() }

        // Erst jetzt steht die endgültige Größe fest: SwiftUI vermisst den Inhalt
        // nicht, bevor er in einem Fenster hängt. Also Layout erzwingen, Größe
        // übernehmen und danach die Ecke setzen.
        controller.view.layoutSubtreeIfNeeded()
        panel.setContentSize(controller.view.intrinsicContentSize)
        // Der Ausweich-Anker hängt an der halben Fensterbreite, und die stand vor dem
        // Layout noch nicht fest.
        if content == .agentsBoard {
            let fallback = popoverFrame.map { NSPoint(x: $0.minX, y: $0.maxY) }
                ?? buttonFrame.map { NSPoint(x: $0.midX - panel.frame.width / 2, y: $0.minY - 6) }
                ?? anchor ?? .zero
            anchor = restoredBoardAnchor(size: panel.frame.size, fallback: fallback)
        } else if popoverFrame == nil, let buttonFrame {
            anchor = NSPoint(x: buttonFrame.midX - panel.frame.width / 2, y: buttonFrame.minY - 6)
        }
        if let anchor { place(panel, at: anchor) }

        self.panel = panel
        watchContentSize(of: model)
        isOpen = true
        if !counted {
            counted = true
            switch content {
            case .surface: model.popoverOpened()
            case .agentsBoard: model.agentsBoardOpened(visible: panel.occlusionState.contains(.visible))
            }
        }

        if isBoard {
            panel.makeKey()
            model.agentsBoardOcclusionChanged(visible: panel.occlusionState.contains(.visible))
            boardEventMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak panel, weak model] event in
                    if let panel, event.window === panel { model?.agentsBoardTouched() }
                    return event
                }
        }

        // Das transiente Fenster daneben stehen zu lassen, wäre derselbe Inhalt zweimal.
        if content == .surface { TransientPanel.shared.close() }
    }

    private func restoredBoardAnchor(size: NSSize, fallback: NSPoint) -> NSPoint {
        BoardPlacement.restored(BoardPlacement.load(.standard), size: size,
            screens: NSScreen.screens.map {
                (($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0,
                 $0.visibleFrame)
            }, fallback: fallback)
    }

    func close() {
        placementWork?.cancel()
        placementWork = nil
        fitWork?.cancel()
        fitWork = nil
        hiddenByMenuBar = false
        hiddenDetail = nil
        contentWatcher = nil
        if let boardEventMonitor { NSEvent.removeMonitor(boardEventMonitor) }
        boardEventMonitor = nil
        controller = nil
        panel?.contentViewController = nil
        panel?.close()
        panel = nil
        anchor = nil
        isOpen = false
        releaseSurface()
    }

    private func releaseSurface() {
        guard counted else { return }
        counted = false
        switch content {
        case .surface: MonitorModel.shared.popoverClosed()
        case .agentsBoard: MonitorModel.shared.agentsBoardClosed()
        }
    }

    /// Passt die Fenstergröße an, wenn sich am Inhalt etwas ändert, das die Maße
    /// betrifft. Beobachtet werden nur diese wenigen Zustände — das Modell als Ganzes
    /// meldet jede Sekunde einen Messwert, und daraus würde ein Abgleich im Sekundentakt.
    private func watchContentSize(of model: MonitorModel) {
        let changes: AnyPublisher<Void, Never>
        switch content {
        case .agentsBoard:
            changes = Publishers.MergeMany(
                $boardWidth.map { _ in () }.eraseToAnyPublisher(),
                model.agentPopoverSizeChanged.eraseToAnyPublisher(),
                NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
                    .map { _ in () }.eraseToAnyPublisher(),
                model.$agentsKeepExpanded.map { _ in () }.eraseToAnyPublisher(),
                model.$agentReserve.map { _ in () }.eraseToAnyPublisher(),
                model.$agentsTab.map { _ in () }.eraseToAnyPublisher(),
                model.$remoteHosts.map { _ in () }.eraseToAnyPublisher(),
                model.$expandedAgentChats.map { _ in () }.eraseToAnyPublisher()
            ).eraseToAnyPublisher()
        case .surface:
            changes = Publishers.MergeMany(
                model.$listHeight.map { _ in () }.eraseToAnyPublisher(),
                model.$programsExpanded.map { _ in () }.eraseToAnyPublisher(),
                model.$page.map { _ in () }.eraseToAnyPublisher(),
                model.$metric.map { _ in () }.eraseToAnyPublisher(),
                model.$showDetails.map { _ in () }.eraseToAnyPublisher(),
                model.$expanded.map { _ in () }.eraseToAnyPublisher(),
                model.$confirmingQuitAll.map { _ in () }.eraseToAnyPublisher(),
                model.$screenListCeiling.map { _ in () }.eraseToAnyPublisher(),
                model.$groups.map { _ in () }.eraseToAnyPublisher(),
                model.agentPopoverSizeChanged.eraseToAnyPublisher(),
                NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
                    .map { _ in () }.eraseToAnyPublisher()
            ).eraseToAnyPublisher()
        }
        contentWatcher = changes
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            guard let self, self.isOpen, self.fitWork == nil else { return }
            self.fitToContent()
        }
    }

    /// Hält die aktuelle Oberkante und bei einem randnahen Board die rechte Kante fest.
    /// Im Bildschirminneren wächst das Board von seiner aktuellen linken Kante aus.
    private func fitToContent(remaining: Int = 4) {
        fitWork?.cancel()
        fitWork = nil
        guard isOpen, let panel, let controller, liveResizeStart == nil else { return }
        if content == .surface, MonitorModel.shared.metric == .agents {
            MonitorModel.shared.fitAgentPopoverToScreen(top: panel.frame.maxY, screen: panel.screen)
        }
        let frame = panel.frame
        let screen = panel.screen ?? (content == .agentsBoard
            ? NSScreen.screens.first { $0.frame.intersects(frame) } ?? NSScreen.main : nil)
        let visible = screen?.visibleFrame
        let minHeight = min(minimumBoardHeight, boardHeight ?? .infinity, visible?.height ?? .infinity)
        let top = if content == .agentsBoard, let visible {
            min(visible.maxY, max(frame.maxY, visible.minY + minHeight))
        } else { frame.maxY }
        let availableHeight = visible.map { top - $0.minY } ?? .greatestFiniteMagnitude
        var changed = false
        if content == .agentsBoard {
            let screenWidth = visible?.width ?? .infinity
            let width = boardWidthPreference.width(automatic: automaticBoardWidth, screenWidth: screenWidth)
            if width != boardWidth {
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) { boardWidth = width }
                changed = true
            }
            var minSize = panel.contentMinSize
            var maxSize = panel.contentMaxSize
            minSize.width = BoardWidth.clamped(BoardWidth.defaultWidth, screenWidth: screenWidth)
            maxSize.width = BoardWidth.clamped(BoardWidth.maximum, screenWidth: screenWidth)
            minSize.height = minHeight
            if let visible { maxSize.height = visible.height }
            if panel.contentMinSize != minSize { panel.contentMinSize = minSize; changed = true }
            if panel.contentMaxSize != maxSize { panel.contentMaxSize = maxSize; changed = true }
            let ceiling = min(boardHeight ?? availableHeight, availableHeight)
            if boardHeightCeiling != ceiling { boardHeightCeiling = ceiling; changed = true }
        }
        controller.view.layoutSubtreeIfNeeded()
        let size = controller.view.intrinsicContentSize
        let height = content == .agentsBoard
            ? max(panel.contentMinSize.height, min(boardHeight ?? size.height, availableHeight))
            : size.height
        let left = if content == .agentsBoard, let visible {
            BoardWidth.leftEdge(of: frame, for: boardWidth, in: visible)
        } else { frame.minX }
        let widthChanged = content == .agentsBoard && abs(boardWidth - frame.width) > 0.5
        if size.width > 0, size.height > 0,
           widthChanged || abs(height - frame.height) > 0.5 || top != frame.maxY || left != frame.minX {
            repositioning = true
            if content == .agentsBoard {
                panel.setFrame(NSRect(x: left, y: top - height,
                                      width: boardWidth, height: height), display: true, animate: false)
            } else {
                panel.setContentSize(size)
                panel.setFrameTopLeftPoint(NSPoint(x: frame.minX, y: frame.maxY))
            }
            repositioning = false
            changed = true
        }
        if content == .surface { MonitorModel.shared.fitListToScreen() }
        // Content that settled in one pass needs no follow-up pass.
        guard Self.needsAnotherFitPass(changed: changed, remaining: remaining), fitWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.fitToContent(remaining: remaining - 1) }
        fitWork = work
        DispatchQueue.main.async(execute: work)
    }

    /// Re-run `fitToContent` only while the previous pass still changed something and passes are left.
    nonisolated static func needsAnotherFitPass(changed: Bool, remaining: Int) -> Bool {
        changed && remaining > 0
    }

    private func place(_ panel: NSPanel, at point: NSPoint) {
        repositioning = true
        panel.setFrameTopLeftPoint(point)
        repositioning = false
    }

    // MARK: NSWindowDelegate

    func windowWillStartLiveResize(_ notification: Notification) {
        guard content == .agentsBoard, let panel else { return }
        placementWork?.cancel()
        placementWork = nil
        liveResizeStart = (panel.frame.size, automaticBoardWidth)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let start = liveResizeStart, let panel else { return }
        liveResizeStart = nil
        let frame = panel.frame
        if abs(frame.height - start.size.height) > 0.5 { boardHeight = frame.height }
        if abs(frame.width - start.size.width) > 0.5 {
            boardWidthPreference.setAdjustment(frame.width - start.automaticWidth, in: .standard)
        } else {
            boardWidthPreference.migrate(automatic: automaticBoardWidth, in: .standard)
        }
        updateBoardRowMeasuring()
        anchor = NSPoint(x: frame.minX, y: frame.maxY)
        movedByUser = true
        scheduleBoardPlacement()
        fitToContent()
    }

    // Bei automatischen Größenänderungen bleibt die obere Kante am Anker.
    func windowDidResize(_ notification: Notification) {
        if liveResizeStart != nil, let panel {
            if boardWidth != panel.frame.width { boardWidth = panel.frame.width }
            return
        }
        guard isOpen, !repositioning, !movedByUser, let panel, let anchor else { return }
        place(panel, at: anchor)
    }

    func windowDidMove(_ notification: Notification) {
        guard isOpen, !repositioning else { return }
        // Entscheidend: `windowDidMove` feuert auch, wenn **AppKit** das Fenster
        // verschiebt — beim Einpassen auf den sichtbaren Bildschirmbereich etwa.
        // Vorher galt das als Benutzereingriff und schaltete die Korrektur ab, bevor
        // sie überhaupt greifen konnte. Eine gedrückte Maustaste unterscheidet ein
        // echtes Ziehen von einer Verschiebung durch das System.
        guard !resizingContent, liveResizeStart == nil, NSEvent.pressedMouseButtons != 0 else { return }
        movedByUser = true
        if content == .agentsBoard { scheduleBoardPlacement() }
    }

    /// Nach dem letzten Ziehen einrasten und nur die vom Benutzer gewählte Lage sichern.
    private func scheduleBoardPlacement() {
        placementWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panel else { return }
            guard NSEvent.pressedMouseButtons == 0 else {
                self.scheduleBoardPlacement()
                return
            }
            guard let screen = panel.screen else { return }
            let point = BoardPlacement.snapped(
                topLeft: NSPoint(x: panel.frame.minX, y: panel.frame.maxY),
                size: panel.frame.size, visible: screen.visibleFrame)
            self.place(panel, at: point)
            self.anchor = point
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            BoardPlacement.save(BoardFrame(x: point.x, top: point.y, screen: number?.uint32Value), to: .standard)
            self.placementWork = nil
            self.fitToContent()
        }
        placementWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func windowDidChangeScreen(_ notification: Notification) {
        if content == .agentsBoard, liveResizeStart == nil, !repositioning { fitToContent() }
        else if content == .surface, let panel, MonitorModel.shared.metric == .agents {
            MonitorModel.shared.fitAgentPopoverToScreen(top: panel.frame.maxY, screen: panel.screen)
        }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard content == .agentsBoard, !hiddenByMenuBar, let panel else { return }
        MonitorModel.shared.agentsBoardOcclusionChanged(visible: isOpen && panel.occlusionState.contains(.visible))
    }

    func windowWillClose(_ notification: Notification) {
        placementWork?.cancel()
        placementWork = nil
        fitWork?.cancel()
        fitWork = nil
        hiddenByMenuBar = false
        hiddenDetail = nil
        contentWatcher = nil
        if let boardEventMonitor { NSEvent.removeMonitor(boardEventMonitor) }
        boardEventMonitor = nil
        panel = nil
        anchor = nil
        isOpen = false
        releaseSurface()
    }
}

/// Inhalt des schwebenden Fensters: dieselbe Oberfläche, gerundet beschnitten und mit
/// einem eigenen Schließen-Knopf statt einer Titelleiste.
private struct FloatingRoot: View {
    @ObservedObject var model: MonitorModel

    var body: some View {
        // Dieselbe Form wie die transiente Blase, nur ohne Pfeil: so sehen die beiden
        // Fenster nicht zufällig gleich aus, sondern per Konstruktion.
        PopoverView(model: model, floating: true)
            .clipShape(BubbleShape(arrowX: nil))
            .overlay(BubbleShape(arrowX: nil).stroke(Color.white.opacity(0.10), lineWidth: 1).allowsHitTesting(false))
    }
}

/// Das Board bleibt unabhängig von der gewählten Metrik auf den Agenten.
private struct AgentsBoardRoot: View {
    let model: MonitorModel
    @ObservedObject var window: FloatingWindow

    var body: some View {
        AgentsView(model: model, boardWidth: window.boardWidth, alwaysOnTop: Binding(
            get: { window.alwaysOnTop }, set: { window.setAlwaysOnTop($0) }),
            boardHeightCeiling: window.boardHeightCeiling,
            onBoardHeadingHeightChanged: window.boardHeadingHeightChanged,
            onBoardContentWidthChanged: window.boardContentWidthChanged, explain: {})
            .frame(maxHeight: .infinity, alignment: .top)
            .environment(\.agentsSurface, .board)
            .environment(\.boardMeasuresRows, window.measuresBoardRows)
            .onContinuousHover { phase in
                if case .active = phase { model.agentsBoardTouched() }
            }
            .background(Nebula.void)
            .environment(\.colorScheme, .dark)
            .clipShape(BubbleShape(arrowX: nil))
            .overlay(BubbleShape(arrowX: nil).stroke(Color.white.opacity(0.10), lineWidth: 1).allowsHitTesting(false))
    }
}

/// AppKit verschiebt das Fenster nur bei einem Mausklick in dieser Kopfzone.
struct BoardDragZone: NSViewRepresentable {
    final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}
