import SwiftUI
import AppKit
import Combine

/// Das transiente Fenster an der Menüleiste — der Ersatz für `NSPopover`.
///
/// Warum überhaupt ersetzt: Der Pfeil eines `NSPopover` zeigt immer auf die Mitte
/// seines `positioningRect`. Ein anderes Rechteck verschiebt das **ganze** Fenster.
/// Der wandernde Pfeil bei stehendem Fenster ist damit nicht zu haben, und den
/// Systempfeil zu übermalen hieße, in private Rahmenansichten zu greifen — genau die
/// Sorte Eingriff, die dieses Projekt meidet.
///
/// `FloatingWindow` beweist seit dem angehefteten Fenster, dass ein randloses
/// `KeyablePanel` alles kann, was gebraucht wird. Diese Datei baut dieselbe Bauform
/// ein zweites Mal — mit einer Sprechblase, die ihren Pfeil selbst zeichnet und ihn
/// deshalb gleiten lassen kann.
///
/// Nebeneffekt im Sinne von „lieber entfernen als hinzufügen": der Hack, der bisher
/// den grauen Systempfeil übermalte, entfällt ersatzlos.
@MainActor
final class TransientPanel: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = TransientPanel()

    @Published private(set) var isOpen = false

    /// Die Pfeilposition sitzt in einem **eigenen** kleinen Objekt. Hinge der
    /// Fensterinhalt am ganzen Controller, löste jede Zustandsänderung hier — auch
    /// `isOpen` — einen SwiftUI-Durchlauf aus, und der traf auf die Fenster-Callbacks.
    /// Genau dieselbe Trennung wie beim Menüleisten-Punkt, der nur die Ampelfarbe
    /// beobachtet und nicht das Modell.
    let arrow = ArrowPosition()

    private var panel: NSPanel?
    private weak var controller: NSHostingController<BubbleRoot>?
    private var contentWatcher: AnyCancellable?
    private var anchor: NSPoint?
    private var repositioning = false
    /// Letzte gesehene Fenstergröße. Ohne diesen Vergleich rief jede Neupositionierung
    /// ein weiteres Layout hervor, das erneut eine Größe meldete — eine Rekursion, die
    /// als Stack Overflow in Auto Layout endete. `FloatingWindow` prüft den
    /// Wiedereintritt nur in `windowDidMove`; hier wird auch beim Ändern der Größe
    /// geprüft, weil `sizingOptions` die Größe aus dem Inhalt zurückspielt.
    private var lastSize: NSSize = .zero

    /// Ob dieses Fenster beim Modell als offen angemeldet ist. Das Fenster meldet sich
    /// selbst an und ab, statt es SwiftUI zu überlassen: `onDisappear` kommt beim
    /// Schließen eines Panels auf macOS 26 nicht an, und das Programm blieb danach
    /// für den Rest der Sitzung im Offen-Modus — 3-s-Scans, `top`, Detailmessungen.
    private var counted = false

    private var globalClickMonitor: Any?
    private var spaceObserver: NSObjectProtocol?

    /// Wird beim Öffnen gesetzt, damit der Menüleisten-Knopf hervorgehoben bleibt,
    /// solange das Fenster steht — `NSPopover` erledigte das von selbst, und sein
    /// Fehlen fiele sofort auf.
    private weak var highlightedButton: NSStatusBarButton?

    private var metricWatcher: AnyCancellable?

    /// Lässt den Pfeil `model.metric` folgen — der einzige Weg, auf dem er sich bewegt.
    func followMetric(of model: MonitorModel, anchor: @escaping (Metric) -> CGFloat?) {
        metricWatcher = model.$metric
            .dropFirst()
            .sink { [weak self] metric in
                // Erst nach dem Durchlauf: `@Published` meldet vor der Zuweisung, und
                // der Anker soll den neuen Stand sehen.
                DispatchQueue.main.async { self?.updateArrow(anchorScreenX: anchor(metric)) }
            }
    }

    // MARK: Öffnen und Schließen

    func toggle(model: MonitorModel, from button: NSStatusBarButton?, anchorScreenX: CGFloat?) {
        if isOpen { close() } else { open(model: model, from: button, anchorScreenX: anchorScreenX) }
    }

    func open(model: MonitorModel, from button: NSStatusBarButton?, anchorScreenX: CGFloat?) {
        guard !isOpen else { return }

        let controller = NSHostingController(rootView: BubbleRoot(model: model, arrow: arrow))
        // **Bewusst leer.** Mit `.preferredContentSize` verändert SwiftUI die
        // Fenstergröße selbst — aus `NSHostingView.windowDidLayout` heraus, mitten im
        // Layout, und über mehrere Bilder hinweg (`updateAnimatedWindowSize`). Ändert
        // sich die Höhe währenddessen erneut, überlappen sich die Durchgänge und der
        // Stapel läuft voll. Sieben Abstürze mit identischer Signatur in Auto Layout
        // gingen alle auf diesen einen Mechanismus zurück, und jeder Versuch, ihn zu
        // zähmen — verzögern, entkoppeln, entanimieren — hat ihn nur verschoben.
        //
        // `.intrinsicContentSize` ist die passende Zwischenstufe: SwiftUI **misst**
        // den Inhalt und meldet die Größe an die Ansicht, rührt aber das Fenster nicht
        // an. Mit leeren `sizingOptions` misst es gar nicht mehr — `fittingSize` lieferte
        // dann Fantasiewerte, und die Blase erschien zu groß und um eine halbe Breite
        // neben ihrem Item.
        //
        // Das Fenster stellt dieses Panel selbst ein: eine Änderung je Auslöser,
        // außerhalb jedes Layout-Durchgangs. Siehe `watchContentSize`.
        controller.sizingOptions = [.intrinsicContentSize]
        self.controller = controller
        let size = controller.view.fittingSize
        controller.view.setFrameSize(size)

        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = controller
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Den Schatten rechnet AppKit aus der gezeichneten Form — inklusive Pfeil.
        panel.hasShadow = true
        panel.level = .statusBar
        // Anders als das angeheftete Fenster begleitet dieses nicht alle Schreibtische:
        // es ist transient und gehört auf den, auf dem es geöffnet wurde.
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.delegate = self
        // Bewusst **nicht** verschiebbar — Fenster bewegen ist Sache des angehefteten.

        let buttonFrame = button?.window.map { $0.convertToScreen(button!.convert(button!.bounds, to: nil)) }
        let screen = button?.window?.screen ?? NSScreen.main
        let center = AppDelegate.menuBar?.groupCenter(on: screen) ?? buttonFrame?.midX
        place(panel, size: size, center: center, buttonFrame: buttonFrame, screen: screen)

        panel.orderFrontRegardless()
        panel.makeKey()

        // SwiftUI vermisst den Inhalt erst endgültig, wenn er in einem Fenster hängt.
        controller.view.layoutSubtreeIfNeeded()
        panel.setContentSize(controller.view.intrinsicContentSize)

        // **Und jetzt erst den Anker setzen.** Er hängt an der halben Fensterbreite,
        // und die stand vor dem Layout noch nicht fest — seit das Panel seine Größe
        // selbst misst, lieferte `fittingSize` davor eine ganz andere Breite. Die
        // Blase erschien dadurch um eine halbe Fensterbreite neben ihrem Item.
        place(panel, size: panel.frame.size, center: center,
              buttonFrame: buttonFrame, screen: screen)

        self.panel = panel
        lastSize = panel.frame.size
        isOpen = true
        if !counted {
            counted = true
            model.popoverOpened()
        }

        watchContentSize(of: model)
        model.fitListToScreen()
        updateArrow(anchorScreenX: anchorScreenX, animated: false)
        installMonitors()

    }

    func close() {
        contentWatcher = nil
        controller = nil
        removeMonitors()
        highlightedButton?.highlight(false)
        highlightedButton = nil
        // Erst den Inhalt lösen, dann schließen: so verschwindet der SwiftUI-Baum
        // wirklich und rendert nicht unsichtbar weiter.
        panel?.contentViewController = nil
        panel?.close()
        panel = nil
        anchor = nil
        lastSize = .zero
        isOpen = false
        releaseSurface()
    }

    private func releaseSurface() {
        guard counted else { return }
        counted = false
        MonitorModel.shared.popoverClosed()
    }

    /// Die Bildschirmfläche der Blase **ohne** Pfeilstreifen — genau das Rechteck, das
    /// das angeheftete Fenster übernimmt, damit der Inhalt beim Anheften stehen bleibt.
    /// Das Fenster, in dem der Inhalt gerade steckt — für den Größengriff, der wissen
    /// muss, wie viel Platz der Bildschirm noch hergibt.
    var window: NSWindow? { panel }

    var contentFrame: NSRect? {
        guard isOpen, let panel else { return nil }
        var frame = panel.frame
        frame.size.height -= BubbleShape.arrowHeight
        return frame
    }

    /// Passt die Fenstergröße an, wenn sich am Inhalt etwas ändert, das die Höhe
    /// betrifft — und **nur** dann. Weder der Sekundentakt noch 3-s-Prozessscans
    /// lösen unnötige Layout-Durchläufe aus.
    private func watchContentSize(of model: MonitorModel) {
        contentWatcher = Publishers.MergeMany(
            model.$listHeight.map { _ in () }.eraseToAnyPublisher(),
            model.$programsExpanded.map { _ in () }.eraseToAnyPublisher(),
            model.$page.map { _ in () }.eraseToAnyPublisher(),
            model.$metric.map { _ in () }.eraseToAnyPublisher(),
            model.$showDetails.map { _ in () }.eraseToAnyPublisher(),
            model.$expanded.map { _ in () }.eraseToAnyPublisher(),
            model.$confirmingQuitAll.map { _ in () }.eraseToAnyPublisher(),
            model.$screenListCeiling.map { _ in () }.eraseToAnyPublisher()
        )
        // Erst nach dem Durchlauf: `@Published` meldet **vor** der Zuweisung, und die
        // neue Größe entsteht erst, wenn SwiftUI den neuen Zustand gezeichnet hat.
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            self?.scheduleFit()
        }
    }

    private var fitScheduled = false

    private func scheduleFit(remaining: Int = 1) {
        guard !fitScheduled else { return }
        fitScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.fitToContent(remaining: remaining)
        }
    }

    private func fitToContent(remaining: Int) {
        fitScheduled = false
        guard let panel, let controller, let anchor else { return }
        controller.view.layoutSubtreeIfNeeded()
        let size = controller.view.intrinsicContentSize

        let changed = size.height > 0 && abs(size.height - panel.frame.height) > 0.5
        if changed {
            repositioning = true
            panel.setContentSize(size)
            panel.setFrameTopLeftPoint(anchor)
            repositioning = false
            lastSize = panel.frame.size
        }
        // Passt das Fenster nicht mehr auf den Bildschirm, gibt die Liste nach —
        // auch beim ersten Öffnen, wenn die gespeicherte Höhe bereits gesetzt ist.
        MonitorModel.shared.fitListToScreen()
        if changed && remaining > 0 {
            scheduleFit(remaining: remaining - 1)
        }
    }

    // MARK: Position und Pfeil

    private func place(
        _ panel: NSPanel,
        size: NSSize,
        center: CGFloat?,
        buttonFrame: NSRect?,
        screen: NSScreen?
    ) {
        // Oberkante so, dass die Pfeilspitze zwei Punkte unter der Menüleiste endet.
        let top = buttonFrame.map { $0.minY - 2 } ?? (screen?.visibleFrame.maxY ?? 0)
        let centre = center ?? (screen?.frame.midX ?? 0)

        var left = centre - size.width / 2
        if let visible = screen?.visibleFrame {
            let margin: CGFloat = 8
            left = min(max(left, visible.minX + margin), visible.maxX - size.width - margin)
        }

        anchor = NSPoint(x: left, y: top)
        reposition(panel, to: anchor!)
    }

    private func reposition(_ panel: NSPanel, to point: NSPoint) {
        repositioning = true
        panel.setFrameTopLeftPoint(point)
        repositioning = false
    }

    /// Keep the panel still while the arrow can reach the selected icon.
    func updateArrow(anchorScreenX: CGFloat?, animated: Bool = true) {
        guard let panel else { return }
        let button = AppDelegate.menuBar?.button(for: MonitorModel.shared.metric)
        if highlightedButton !== button {
            highlightedButton?.highlight(false)
            highlightedButton = button
            button?.highlight(true)
        }
        guard let anchorScreenX else {
            arrow.visible = false
            return
        }
        let wasVisible = arrow.visible
        arrow.visible = true
        let inset = BubbleShape.cornerRadius + BubbleShape.arrowWidth / 2
        let offset = anchorScreenX - panel.frame.minX
        if let button, let window = button.window, let screen = window.screen,
           panel.screen != screen || offset < inset || offset > panel.frame.width - inset {
            let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
            place(panel, size: panel.frame.size, center: anchorScreenX, buttonFrame: frame, screen: screen)
        }
        let target = min(max(anchorScreenX - panel.frame.minX, inset), panel.frame.width - inset)
        guard abs(target - arrow.x) > 0.001 else { return }

        if animated && wasVisible {
            withAnimation(.easeOut(duration: Tuning.arrowSlide)) { arrow.x = target }
        } else {
            arrow.x = target
        }
    }

    // MARK: Schließbedingungen
    //
    // Ersetzt `NSPopover.behavior = .transient`, das all das von selbst tat. Die
    // Monitore werden beim Schließen **immer** abgeräumt — ein Leck ausgerechnet in
    // diesem Programm wäre peinlich.

    private func installMonitors() {
        // Globale Monitore sehen nur fremde Prozesse; Klicks auf unsere eigenen
        // Status-Items laufen über deren Action und sind dort geregelt.
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            // Erst binden, dann übergeben — `self?` im Task kompiliert unter Swift 5.x nicht.
            guard let self else { return }
            Task { @MainActor in self.close() }
        }

        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.close() }
        }
    }

    private func removeMonitors() {
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
        }
        globalClickMonitor = nil
        spaceObserver = nil
    }

    // MARK: NSWindowDelegate

    /// Wie beim angehefteten Fenster: AppKit hält bei Größenänderungen die **untere**
    /// Kante fest, also wandert die Oberkante. Hier wird die obere festgehalten und
    /// nach unten gewachsen.
    func windowDidResize(_ notification: Notification) {
        guard !repositioning, let panel, let anchor else { return }
        let size = panel.frame.size
        guard size != lastSize else { return }
        lastSize = size

        // Rückfallebene: die eigenen Größenänderungen laufen über `fitToContent`, das
        // die Position gleich mitzieht. Hier landen nur die fremden — ein Bildschirm
        // wechselt die Auflösung, AppKit passt das Fenster ein. Auch dann bleibt die
        // Oberkante, wo sie war.
        reposition(panel, to: anchor)
    }

    func windowDidResignKey(_ notification: Notification) {
        // A status button can take focus on mouse-down before its action on mouse-up.
        if let window = NSApp.currentEvent?.window,
           AppDelegate.menuBar?.isStatusWindow(window) == true { return }
        if AppDelegate.menuBar?.containsStatusPoint(NSEvent.mouseLocation) == true { return }
        close()
    }

    func windowWillClose(_ notification: Notification) {
        removeMonitors()
        highlightedButton?.highlight(false)
        highlightedButton = nil
        panel = nil
        anchor = nil
        lastSize = .zero
        isOpen = false
        releaseSurface()
    }
}

// MARK: - Fenster

/// Ein randloses Fenster wird normalerweise nie Tastaturfenster — dann nähme kein
/// Bedienelement darin Eingaben an. Von beiden Fensterarten benutzt.
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    private var swipe = TabSwipe()

    private func navigate(_ event: NSEvent) -> Bool {
        guard attachedSheet == nil, !(firstResponder is NSTextView),
              NSEvent.pressedMouseButtons == 0 else { return false }
        let model = MonitorModel.shared
        guard let action = PanelNavigation.resolve(
            key: event.keyCode, characters: event.charactersIgnoringModifiers,
            modifiers: event.modifierFlags, page: model.page, pinned: model.pinned,
            confirming: model.confirmingQuitAll, order: model.metricOrder
        ) else { return false }

        // Repeat only a step, never a toggle or an additional dismissal.
        if event.isARepeat, event.keyCode != 123, event.keyCode != 124 { return true }
        switch action {
        case .back: model.page = .main
        case .cancelQuit: model.confirmingQuitAll = false
        case .hold:
            guard model.metric != .battery else { return false }
            if model.inspection.allowsQuit {
                model.togglePin(at: model.history.indices.last)
            } else {
                model.togglePin(model.inspection)
            }
        case .live: model.releaseTimeline()
        case .dismissPopover:
            guard TransientPanel.shared.window === self else { return false }
            TransientPanel.shared.close()
        case .select(let metric):
            if model.metric != metric { model.metric = metric }
        case .step(let offset): model.stepInspection(by: offset)
        }
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, navigate(event) { return }
        if event.type == .scrollWheel,
           MonitorModel.shared.page == .main,
           let step = swipe.step(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                                 time: event.timestamp, phase: event.phase,
                                 momentum: !event.momentumPhase.isEmpty,
                                 precise: event.hasPreciseScrollingDeltas) {
            let model = MonitorModel.shared
            if let target = TabSwipe.target(from: model.metric, order: model.metricOrder, step: step) {
                model.metric = target
            }
            return
        }
        super.sendEvent(event)
    }
}

// MARK: - Sprechblase

/// Blase und Pfeil als **ein einziger Pfad**. Zwei Teilpfade würden beim Füllen zwar
/// gleich aussehen, beim Umranden aber je eine Linie quer durch die Nahtstelle
/// ziehen. Ein Pfad heißt: der Rand läuft durchgehend um beides.
///
/// Dieselbe Form trägt auch das angeheftete Fenster (dort ohne Pfeil) — damit sehen
/// transient und angeheftet nicht zufällig gleich aus, sondern per Konstruktion.
struct BubbleShape: Shape {
    /// Fensterkoordinate der Pfeilspitze. `nil` heißt: keine Spitze, reine Blase.
    var arrowX: CGFloat?
    var showTip = true

    static let arrowHeight: CGFloat = 8
    static let arrowWidth: CGFloat = 14
    static let cornerRadius: CGFloat = 14

    /// Macht die Wanderung des Pfeils animierbar. SwiftUI interpoliert nur
    /// animierbare Größen — dieselbe Lektion wie beim Lichtband im Balken.
    var animatableData: CGFloat {
        get { arrowX ?? 0 }
        set { if arrowX != nil { arrowX = newValue } }
    }

    func path(in rect: CGRect) -> Path {
        let strip = arrowX == nil ? 0 : Self.arrowHeight
        let body = CGRect(
            x: rect.minX, y: rect.minY + strip,
            width: rect.width, height: rect.height - strip
        )
        let r = Self.cornerRadius

        var path = Path()
        path.move(to: CGPoint(x: body.minX + r, y: body.minY))

        if let arrowX, showTip {
            let half = Self.arrowWidth / 2
            let tip = min(max(arrowX, body.minX + r + half), body.maxX - r - half)
            path.addLine(to: CGPoint(x: tip - half, y: body.minY))
            path.addLine(to: CGPoint(x: tip, y: rect.minY))
            path.addLine(to: CGPoint(x: tip + half, y: body.minY))
        }

        path.addLine(to: CGPoint(x: body.maxX - r, y: body.minY))
        path.addArc(
            center: CGPoint(x: body.maxX - r, y: body.minY + r), radius: r,
            startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false
        )
        path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - r))
        path.addArc(
            center: CGPoint(x: body.maxX - r, y: body.maxY - r), radius: r,
            startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false
        )
        path.addLine(to: CGPoint(x: body.minX + r, y: body.maxY))
        path.addArc(
            center: CGPoint(x: body.minX + r, y: body.maxY - r), radius: r,
            startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false
        )
        path.addLine(to: CGPoint(x: body.minX, y: body.minY + r))
        path.addArc(
            center: CGPoint(x: body.minX + r, y: body.minY + r), radius: r,
            startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

/// Der Fensterinhalt: Pfeilstreifen, darunter die Blase mit der unveränderten
/// Oberfläche. Füllung und Rand exakt wie beim angehefteten Fenster.
private struct BubbleRoot: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var arrow: ArrowPosition

    var body: some View {
        PopoverView(model: model)
            .padding(.top, BubbleShape.arrowHeight)
            .background(BubbleShape(arrowX: arrow.x, showTip: arrow.visible).fill(Nebula.void))
            // Zuschneiden, nicht nur hinterlegen: der Inhalt bringt seinen eigenen
            // rechteckigen Grund mit und füllte damit die Ecken aus — der runde Bogen
            // wurde zwar gezeichnet, lag aber auf einer eckigen Fläche. Das angeheftete
            // Fenster schneidet aus genau diesem Grund seit jeher zu.
            .clipShape(BubbleShape(arrowX: arrow.x, showTip: arrow.visible))
            .overlay(
                BubbleShape(arrowX: arrow.x, showTip: arrow.visible)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            )
    }
}

/// Trägt allein die Pfeilposition — mehr beobachtet der Fensterinhalt nicht.
final class ArrowPosition: ObservableObject {
    @Published var x: CGFloat = 0
    @Published var visible = false
}
