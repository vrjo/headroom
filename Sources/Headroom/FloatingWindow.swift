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

/// „Keep on top“.
///
/// Ein Menüleisten-Popup kann das grundsätzlich nicht: macOS schließt es, sobald es
/// den Fokus verliert — das ist der Zweck der Bauform. Der Nadel-Knopf öffnet deshalb
/// ein eigenes, schwebendes Fenster mit demselben Inhalt und demselben Modell.
///
/// Es hat **keine Titelleiste**. Ein Systemrahmen mit Ampelknöpfen sähe wie ein
/// fremdes Fenster aus; stattdessen ist der Rahmen randlos und durchsichtig, die
/// Ecken rundet der Inhalt selbst, und geschlossen wird über einen Knopf in der
/// Gestaltung des Programms.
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

    private var panel: NSPanel?
    private weak var controller: NSHostingController<AnyView>?
    private var contentWatcher: AnyCancellable?
    private var boardEventMonitor: Any?
    private var fitScheduled = false

    /// Die obere linke Ecke, an der das Fenster erscheinen soll.
    private var anchor: NSPoint?
    /// Gesetzt, sobald das Fenster von Hand verschoben wurde — ab dann bestimmt der
    /// Benutzer die Lage, nicht mehr der Anker.
    private var movedByUser = false
    /// Unterscheidet eigene Positionierung von einer Bewegung des Benutzers.
    private var repositioning = false
    /// Gesetzt, solange am Griff gezogen wird. Dabei wächst das Fenster, AppKit
    /// verschiebt dafür den Ursprung — und weil die Maustaste gedrückt ist, sähe das
    /// wie ein Verschieben des Fensters aus. Genau daraus entstand das Zittern: die
    /// Positionskorrektur schaltete sich mitten in der Bewegung ab.
    private var resizingContent = false
    /// Meldet das Fenster beim Modell an und ab — siehe `TransientPanel.counted`.
    private var counted = false

    var window: NSWindow? { panel }

    func beginContentResize() { resizingContent = true }
    func endContentResize() { resizingContent = false }

    func resizeBoardWidth(to width: CGFloat) {
        guard content == .agentsBoard, let panel else { return }
        // Die linke Kante steht fest: begrenzt wird auch auf den Platz rechts vom Fenster.
        let screenWidth = panel.screen.map { screen -> CGFloat in
            let visible = screen.visibleFrame
            let room = max(BoardWidth.defaultWidth + 16, visible.maxX - panel.frame.minX + 8)
            return min(visible.width, room)
        } ?? .infinity
        let target = BoardWidth.clamped(width, screenWidth: screenWidth)
        guard target != boardWidth else { return }
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { boardWidth = target }
    }

    func persistBoardWidth() {
        BoardWidth.save(boardWidth, to: .standard)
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

    func bringToFront() { panel?.orderFrontRegardless() }

    func open(model: MonitorModel) {
        guard !isOpen else { return }
        // Lage merken, solange das transiente Fenster noch steht.
        let popoverFrame = TransientPanel.shared.contentFrame
        let buttonFrame = AppDelegate.menuBar?.itemFrame

        let root: AnyView
        switch content {
        case .surface: root = AnyView(FloatingRoot(model: model))
        case .agentsBoard:
            let saved = BoardPlacement.load(.standard)
            let desired = BoardWidth.load(.standard)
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

        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: size),
            // Randlos: kein Systemrahmen, keine Ampelknöpfe, keine Titelzeile.
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = controller
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        // Nicht ausblenden, wenn das Programm inaktiv wird — sonst wäre der Zweck dahin.
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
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
        panel.makeKey()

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

        if content == .agentsBoard {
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
                NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
                    .map { _ in () }.eraseToAnyPublisher(),
                model.$agentsKeepExpanded.map { _ in () }.eraseToAnyPublisher(),
                model.$agentReserve.map { _ in () }.eraseToAnyPublisher(),
                model.$agentListCeiling.map { _ in () }.eraseToAnyPublisher(),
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
                model.$agentsKeepExpanded.map { _ in () }.eraseToAnyPublisher(),
                model.$agentReserve.map { _ in () }.eraseToAnyPublisher(),
                model.$agentListCeiling.map { _ in () }.eraseToAnyPublisher()
            ).eraseToAnyPublisher()
        }
        contentWatcher = changes
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            guard let self, !self.fitScheduled else { return }
            self.fitToContent()
        }
    }

    /// Hält die **aktuelle** obere linke Ecke fest, nicht den Anker vom Öffnen: dieses
    /// Fenster darf verschoben werden, und nach dem Verschieben gehört die Lage dem
    /// Benutzer. AppKit hielte bei einer Größenänderung die untere Kante fest, das
    /// Fenster wüchse also nach oben.
    private func fitToContent(remaining: Int = 4) {
        fitScheduled = false
        guard let panel, let controller else { return }
        if content == .agentsBoard { resizeBoardWidth(to: boardWidth) }
        controller.view.layoutSubtreeIfNeeded()
        let size = controller.view.intrinsicContentSize

        let frame = panel.frame
        let widthChanged = content == .agentsBoard && abs(size.width - frame.width) > 0.5
        if size.width > 0, size.height > 0, widthChanged || abs(size.height - frame.height) > 0.5 {
            repositioning = true
            if content == .agentsBoard {
                panel.setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height,
                                      width: size.width, height: size.height), display: true, animate: false)
            } else {
                panel.setContentSize(size)
                panel.setFrameTopLeftPoint(NSPoint(x: frame.minX, y: frame.maxY))
            }
            repositioning = false
        }
        // Passt das Fenster nicht mehr auf den Bildschirm, gibt die Liste nach.
        switch content {
        case .surface:
            MonitorModel.shared.fitListToScreen()
            MonitorModel.shared.fitAgentListToScreen()
        case .agentsBoard:
            MonitorModel.shared.fitAgentListToScreen(window: panel, board: true)
        }
        guard remaining > 0, !fitScheduled else { return }
        fitScheduled = true
        DispatchQueue.main.async { [weak self] in self?.fitToContent(remaining: remaining - 1) }
    }

    private func place(_ panel: NSPanel, at point: NSPoint) {
        repositioning = true
        panel.setFrameTopLeftPoint(point)
        repositioning = false
    }

    // MARK: NSWindowDelegate

    /// Der Kern der Sache: SwiftUI vermisst den Inhalt erst nach dem Anzeigen
    /// endgültig, und beim Auf- und Zuklappen von Abschnitten ändert sich die Höhe
    /// erneut. AppKit hält bei einer Größenänderung die **untere** Kante fest, also
    /// wandert die Oberkante — das Fenster sprang dadurch sichtbar weg von der Stelle,
    /// an der es erscheinen sollte. Hier wird stattdessen die obere Kante festgehalten
    /// und nach unten gewachsen, bis der Benutzer das Fenster selbst verschiebt.
    /// Rückfallebene für fremde Größenänderungen — die eigenen laufen über
    /// `fitToContent`, das die Ecke gleich mitzieht.
    func windowDidResize(_ notification: Notification) {
        guard !repositioning, !movedByUser, let panel, let anchor else { return }
        place(panel, at: anchor)
    }

    func windowDidMove(_ notification: Notification) {
        guard !repositioning else { return }
        // Entscheidend: `windowDidMove` feuert auch, wenn **AppKit** das Fenster
        // verschiebt — beim Einpassen auf den sichtbaren Bildschirmbereich etwa.
        // Vorher galt das als Benutzereingriff und schaltete die Korrektur ab, bevor
        // sie überhaupt greifen konnte. Eine gedrückte Maustaste unterscheidet ein
        // echtes Ziehen von einer Verschiebung durch das System.
        guard !resizingContent, NSEvent.pressedMouseButtons != 0 else { return }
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
        }
        placementWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func windowDidChangeScreen(_ notification: Notification) {
        if content == .agentsBoard { resizeBoardWidth(to: boardWidth) }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard content == .agentsBoard, let panel else { return }
        MonitorModel.shared.agentsBoardOcclusionChanged(visible: panel.occlusionState.contains(.visible))
    }

    func windowWillClose(_ notification: Notification) {
        placementWork?.cancel()
        placementWork = nil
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
            .overlay(BubbleShape(arrowX: nil).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }
}

/// Das Board bleibt unabhängig von der gewählten Metrik auf den Agenten.
private struct AgentsBoardRoot: View {
    let model: MonitorModel
    @ObservedObject var window: FloatingWindow

    var body: some View {
        AgentsView(model: model, boardWidth: window.boardWidth, explain: {})
            .environment(\.agentsSurface, .board)
            .onContinuousHover { phase in
                if case .active = phase { model.agentsBoardTouched() }
            }
            .background(Nebula.void)
            .environment(\.colorScheme, .dark)
            .clipShape(BubbleShape(arrowX: nil))
            .overlay(BubbleShape(arrowX: nil).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }
}
