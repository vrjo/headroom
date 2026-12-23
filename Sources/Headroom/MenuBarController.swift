import AppKit
import Combine
import SwiftUI

/// Bewusst getrennt vom `AppDelegate`: der Delegat startet das Programm, dieser
/// Controller besitzt die Items. Er beobachtet ausschließlich `MenuBarState`, nie das
/// Modell — sonst zöge jede Messung ein Neuzeichnen des Symbols nach sich.
@MainActor
final class MenuBarController: NSObject, ObservableObject {
    private let model: MonitorModel
    private var hidingDotsForHover = false
    private lazy var hover = DotHoverPreviewController(
        model: model,
        eligible: { [weak self] in self?.pointerOverDot() == true },
        snapshot: { [weak self] in self?.hoverSnapshot() },
        select: { [weak self] in self?.select(dot: $0) },
        onVisibilityChange: { [weak self] visible in
            guard let self, self.hidingDotsForHover != visible else { return }
            self.hidingDotsForHover = visible
            if MenuBarLayout.compactMenuBar {
                self.redrawGroup()
            } else {
                self.redraw(dots: self.model.menuBar.dots)
            }
        }
    )
    private var dotsItem: NSStatusItem?
    private var visibleDots: [StatusDot] {
        StatusDot.allCases.filter { model.showsDot(for: $0.metric) }
    }
    private var layoutSettled = false
    private var loggedDotPositions: String?
    private var wattsItem: NSStatusItem?
    private var batteryItem: NSStatusItem?
    private var temperatureItem: NSStatusItem?
    private var fanItem: NSStatusItem?
    private var groupItem: NSStatusItem?
    private var widthStabilizer = MenuBarWidthStabilizer()
    private var shrinkTimer: Timer?
    private var displayedLayout: MenuBarGroupLayout?
    private var groupRedrawScheduled = false
    private var pendingGroupAccessibility: DispatchWorkItem?
    private var items: [NSStatusItem?] {
        MenuBarLayout.compactMenuBar ? [groupItem] : [dotsItem, wattsItem, temperatureItem, batteryItem, fanItem]
    }
    private var watchers: Set<AnyCancellable> = []
    private var moveObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var wattsItemInstallationAllowed = false
    private var batteryItemInstallationAllowed = false
    private var temperatureItemInstallationAllowed = false
    private var wattsAccessibilityScheduled = false
    private var batteryAccessibilityScheduled = false
    private var dotsAccessibilityScheduled = false
    private var temperatureAccessibilityScheduled = false
    private var watchdog: Timer?

    /// Legt ein Item mit stabiler programminterner Kennung an.
    ///
    /// AppKit vergibt selbst eine persistente Kennung, wenn `autosaveName` ungesetzt
    /// bleibt. Das funktioniert hier zuverlässig, weil immer dieselben Objekte in
    /// derselben Reihenfolge entstehen und bei fehlenden Messwerten nur unsichtbar
    /// werden. Einen eigenen `autosaveName` nachträglich zu setzen löste dagegen unter
    /// macOS beim Wiederherstellen mehrerer Positionen eine Layout-Rekursion aus.
    private func makeItem(named name: String, length: CGFloat = NSStatusItem.variableLength) -> NSStatusItem {
        // Gleich mit der endgültigen Länge anlegen. Ein Null-Punkte-Item sofort nach
        // dem Einfügen zu verbreitern zwingt AppKit während seines eigenen
        // Menüleisten-Layouts in einen zweiten Layout-Durchgang.
        let item = NSStatusBar.system.statusItem(withLength: length)
        item.button?.identifier = NSUserInterfaceItemIdentifier("Headroom.\(name)")
        return item
    }

    private func setItem(_ item: NSStatusItem, visible: Bool) {
        guard item.isVisible != visible else { return }
        item.isVisible = visible
        scheduleAdopt()
    }

    /// **Ein Tagebuch für die verschwindenden Punkte.**
    ///
    /// Von außen ist der Zustand eines Menüleisten-Items nicht zu messen: die
    /// Bedienungshilfen melden für alle Items Größe null, und in der Fensterliste
    /// tauchen sie gar nicht auf. Nur das Programm selbst sieht, ob sein Item noch da
    /// ist und wie breit. Also schreibt es das mit — eine Zeile je halbe Minute, und
    /// zusätzlich jedes Mal, wenn es selbst ein Item anlegt oder entfernt.
    ///
    /// Die Datei bleibt klein: die letzten 300 Zeilen, mehr nicht. Sie ist ein Werkzeug
    /// für diesen einen Fehler und verschwindet mit ihm.
    private static let diaryQueue = DispatchQueue(label: "com.headroom.menubar.diary", qos: .utility)

    private func note(_ text: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date()))  \(text)\n"
        // **Nicht auf dem Hauptfaden.** Die erste Fassung las die ganze Datei, zerlegte
        // sie, kürzte sie und schrieb sie neu — synchron, alle dreißig Sekunden, in einem
        // Programm, dessen ganzer Anspruch „kostet im Hintergrund nichts" ist. Jetzt wird
        // angehängt, auf einer eigenen Warteschlange, und nur gekürzt, wenn die Datei
        // wirklich groß geworden ist.
        Self.diaryQueue.async {
            let url = URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support/Headroom/menubar.log")
            let data = Data(line.utf8)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url)
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int ?? 0
            guard size > 64 * 1024 else { return }
            let tail = (try? String(contentsOf: url, encoding: .utf8))?
                .split(separator: "\n").suffix(300).joined(separator: "\n") ?? ""
            try? (tail + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }
    private var pendingAdopt: DispatchWorkItem?

    init(model: MonitorModel) {
        self.model = model
        super.init()
    }

    // MARK: Aufbau

    func install() {
        if MenuBarLayout.compactMenuBar {
            installGroup()
        } else {
            installSeparateItems()
        }
        observeWindows()
    }

    private var hoverItem: NSStatusItem? {
        MenuBarLayout.compactMenuBar ? groupItem : dotsItem
    }

    private func trackDots(on item: NSStatusItem) {
        guard let button = item.button else { return }
        let tracker = DotHoverTrackingView(frame: button.bounds)
        tracker.pointerChanged = { [weak self] inside in
            self?.hover.buttonPointerChanged(inside: inside)
        }
        button.addSubview(tracker)
    }

    private func pointerOverDot() -> Bool {
        guard let item = hoverItem, item.isVisible, let button = item.button,
              let window = button.window else { return false }
        let local = button.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        guard button.bounds.contains(local) else { return false }
        let rect = imageRect(in: button)
        if !MenuBarLayout.compactMenuBar { return !visibleDots.isEmpty && rect.contains(local) }
        guard let layout = currentGroupLayout(in: rect) else { return false }
        return layout.hit(at: local.x)?.dot != nil && layout.dotFrame.insetBy(dx: -2, dy: 0).contains(local)
    }

    private func hoverSnapshot() -> DotHoverSnapshot? {
        guard let item = hoverItem, let rect = screenImage(of: item),
              let button = item.button, let window = button.window,
              let screen = window.screen, screen.frame.intersects(rect) else { return nil }
        let centers: [(StatusDot, CGFloat)]
        if MenuBarLayout.compactMenuBar {
            guard let layout = currentGroupLayout(in: rect) else { return nil }
            centers = DotHoverSnapshot.centers(in: layout)
        } else {
            centers = DotHoverSnapshot.centers(in: DotGeometry(imageRect: rect, visible: visibleDots))
        }
        guard !centers.isEmpty else { return nil }
        return DotHoverSnapshot(centers: centers,
                                buttonScreenFrame: window.convertToScreen(button.convert(button.bounds, to: nil)),
                                visibleFrame: screen.visibleFrame)
    }

    private func installGroup() {
        func watch<Value>(_ publisher: Published<Value>.Publisher) {
            publisher.dropFirst()
                .sink { [weak self] _ in self?.scheduleGroupRedraw() }
                .store(in: &watchers)
        }
        watch(model.menuBar.$dots)
        watch(model.$metricOrder)
        watch(model.$visibleDots)
        watch(model.$menuBarItemSpacing)
        watch(model.$menuBarDotSpacing)
        watch(model.menuBar.$watts)
        watch(model.$showWatts)
        watch(model.menuBar.$battery)
        watch(model.$showBattery)
        watch(model.menuBar.$temperature)
        watch(model.$showTemperature)
        watch(model.menuBar.$fans)
        watch(model.$showFans)
        scheduleGroupRedraw()
    }

    // @Published sends before storage changes. Coalesce the whole sample on the next turn.
    private func scheduleGroupRedraw() {
        guard !groupRedrawScheduled else { return }
        groupRedrawScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.groupRedrawScheduled = false
            self?.redrawGroup()
        }
    }

    static func availability(
        watts: WattsReadout?,
        temperature: TemperatureReadout?,
        battery: BatteryReadout?,
        fans: FanReadout?
    ) -> MenuBarAvailability {
        MenuBarAvailability(
            hasWatts: watts != nil,
            hasTemperature: temperature != nil,
            hasBattery: battery != nil,
            hasFans: fans != nil && fans != .unavailable
        )
    }

    private func redrawGroup() {
        defer { hover.reconcileAfterLayout() }
        let state = model.menuBar
        let resolution = MetricPreferences.resolvedMenuBarMetrics(
            order: model.metricOrder,
            enabled: model.enabledMenuBarMetrics,
            availability: Self.availability(
                watts: state.watts,
                temperature: state.temperature,
                battery: state.battery,
                fans: state.fans
            )
        )
        let now = Date()
        let widths = MenuBarGroupLayout.Widths(
            watts: widthStabilizer.update(.watts, required: state.watts.map(WattsImage.width(for:)), at: now),
            temperature: widthStabilizer.update(.temperature, required: state.temperature.map(TemperatureImage.width(for:)), at: now),
            battery: widthStabilizer.update(.battery, required: state.battery.map { BatteryImage.width(for: $0.charge) }, at: now),
            fans: widthStabilizer.update(.fans, required: state.fans.map(FanImage.width(for:)), at: now)
        )
        shrinkTimer?.invalidate()
        if let delay = widthStabilizer.nextShrinkDelay(at: now) {
            let timer = Timer(fire: now.addingTimeInterval(delay), interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleGroupRedraw() }
            }
            RunLoop.main.add(timer, forMode: .common)
            shrinkTimer = timer
        }
        let layout = MenuBarGroupLayout(
            metrics: resolution.metrics,
            widths: widths, dotGap: model.menuBarDotSpacing,
            segmentGap: model.menuBarItemSpacing, height: MenuBarImages.height
        )
        if groupItem == nil {
            let initialWidth = MenuBarImages.ceilToPixel(layout.totalWidth, scale: NSScreen.main?.backingScaleFactor ?? 2)
            let item = makeItem(named: "group", length: max(1, initialWidth))
            item.button?.target = self
            item.button?.action = #selector(groupClicked(_:))
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            item.button?.imagePosition = .imageOnly
            item.button?.imageScaling = .scaleNone
            groupItem = item
            trackDots(on: item)
        }
        guard let item = groupItem else { return }
        if displayedLayout?.items.elementsEqual(layout.items, by: {
            $0.segment == $1.segment && $0.frame == $1.frame
        }) != true { scheduleAdopt() }
        displayedLayout = layout
        scheduleGroupAccessibility()
        guard !layout.items.isEmpty else {
            setItem(item, visible: false)
            return
        }
        let backingScale = item.button?.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let width = MenuBarImages.ceilToPixel(layout.totalWidth, scale: backingScale)
        if item.length != width { item.length = width }
        let image = MenuBarGroupImage.make(layout: layout, dots: state.dots, watts: state.watts,
                                          temperature: state.temperature, battery: state.battery, fans: state.fans,
                                          width: width, hideDots: hidingDotsForHover)
        item.button?.image = image
        setItem(item, visible: true)
    }

    private func currentGroupLayout(in rect: CGRect) -> MenuBarGroupLayout? {
        displayedLayout?.offsetBy(rect.origin)
    }

    private static func accessibilityLabel(for dot: StatusDot, colors: DotColors) -> String {
        guard let level = dot.level(in: colors) else { return "GPU unavailable" }
        let name = dot == .ram ? "RAM pressure indicator" : dot.metric.label
        let label = "\(name) \(level)%"
        guard dot == .ram else { return label }
        switch colors.swap {
        case .none: return label
        case .active: return label + ", actively swapping"
        }
    }

    static func groupAccessibilityLabel(
        layout: MenuBarGroupLayout,
        dots: DotColors,
        watts: WattsReadout?,
        temperature: TemperatureReadout?,
        battery: BatteryReadout?,
        fans: FanReadout?
    ) -> String {
        let labels = layout.items.compactMap { item -> String? in
            switch item.segment {
            case .ramDot, .cpuDot, .gpuDot:
                return item.segment.dot.map { Self.accessibilityLabel(for: $0, colors: dots) }
            case .watts:
                guard let watts else { return nil }
                let input = watts.dcIn.map { "\($0) watt in" } ?? "input power unavailable"
                return "\(input), \(watts.systemTotal) watt system"
            case .temperature:
                guard let temp = temperature else { return nil }
                return "processor \(temp.cpu.map(String.init) ?? "unavailable") degrees, "
                    + "graphics \(temp.gpu.map(String.init) ?? "unavailable") degrees"
            case .battery: return battery.map { "battery \($0.charge) %" }
            case .fans: return fans?.accessibilityLabel
            }
        }
        return "Headroom — " + labels.joined(separator: ", ")
    }

    private func scheduleGroupAccessibility() {
        pendingGroupAccessibility?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let button = self.groupItem?.button, let layout = self.displayedLayout else { return }
            let state = self.model.menuBar
            button.setAccessibilityLabel(Self.groupAccessibilityLabel(
                layout: layout,
                dots: state.dots,
                watts: state.watts,
                temperature: state.temperature,
                battery: state.battery,
                fans: state.fans
            ))
            button.setAccessibilityCustomActions(layout.items.map { item in
                let metric: Metric = switch item.segment {
                case .ramDot: .ram
                case .cpuDot: .cpu
                case .gpuDot: .gpu
                case .watts: .energy
                case .temperature: .thermal
                case .battery: .battery
                case .fans: .fans
                }
                return NSAccessibilityCustomAction(name: "Open \(metric.label)") { [weak self] in
                    guard let self else { return false }
                    MainActor.assumeIsolated {
                        if let dot = item.segment.dot {
                            self.select(dot: dot)
                        } else {
                            self.select(metric: metric)
                        }
                    }
                    return true
                }
            })
            button.toolTip = state.fans?.accessibilityLabel
        }
        pendingGroupAccessibility = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    private func installSeparateItems() {
        // Jede vollständig eingerichtete Schaltfläche bekommt einen eigenen kurzen
        // AppKit-Durchgang. Mehrere Statusfenster zugleich einzufügen, zu beschriften
        // und zu vermessen erzeugte unter macOS eine Layout-Rekursion.
        batteryItemInstallationAllowed = true
        rebuildBatteryItem()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            self.temperatureItemInstallationAllowed = true
            self.rebuildTemperatureItem()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self else { return }
            self.wattsItemInstallationAllowed = true
            self.rebuildWattsItem()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) { [weak self] in
            self?.installDots()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.75) { [weak self] in
            guard let self else { return }
            self.model.menuBar.$fans
                .sink { [weak self] in self?.redrawFans($0) }
                .store(in: &self.watchers)
        }

        // Farben: nur der Zustand der Menüleiste, nicht das Modell.
        model.menuBar.$dots
            .dropFirst() // der Aufbau oben hat den aktuellen Wert bereits gezeichnet
            .sink { [weak self] dots in self?.redraw(dots: dots) }
            .store(in: &watchers)

        model.$menuBarDotSpacing.dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateDotVisibility() }
            }
            .store(in: &watchers)

        model.$visibleDots
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateDotVisibility() }
            }
            .store(in: &watchers)

        model.menuBar.$watts
            .dropFirst()
            .sink { [weak self] watts in self?.redrawWatts(watts) }
            .store(in: &watchers)

        model.$showWatts
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.rebuildWattsItem() } }
            .store(in: &watchers)

        model.menuBar.$battery
            .dropFirst()
            .sink { [weak self] battery in self?.redrawBattery(battery) }
            .store(in: &watchers)

        model.menuBar.$temperature
            .dropFirst()
            .sink { [weak self] temperature in self?.redrawTemperature(temperature) }
            .store(in: &watchers)

        model.$showTemperature
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.rebuildTemperatureItem() } }
            .store(in: &watchers)

    }

    private func observeWindows() {
        // Zieht jemand ein Item mit der Befehlstaste an eine andere Stelle, wandert
        // dessen Fenster — macOS sagt es uns auf keinem anderen Weg. Ein Zug meldet
        // dabei viele Bewegungen; `scheduleAdopt` sieht erst nach der letzten hin.
        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let window = notification.object as? NSWindow
            Task { @MainActor [weak self, weak window] in
                guard let self, let window, self.isStatusWindow(window) else { return }
                self.hover.reconcileAfterLayout()
                self.scheduleAdopt()
            }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if MenuBarLayout.compactMenuBar { self.scheduleGroupRedraw() }
                self.hover.reconcileAfterLayout()
                self.scheduleAdopt()
                self.checkDots()
            }
        }
        // AppKit stellt die gespeicherten Plätze teils erst nach dem Aufbau wieder her.
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.layoutSettled = true
            self?.scheduleAdopt()
        }

        watchdog = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            // Erst binden, dann übergeben: `self?` im nebenläufigen Task ist unter
            // Swift 5.x ein Fehler (dieselbe Falle wie a344d47).
            guard let self else { return }
            Task { @MainActor in self.checkDots() }
        }
        watchdog?.tolerance = 5
    }

    private func checkDots() {
        // Im Vollbild parkt macOS die Fenster oberhalb des Bildschirms.
        guard NSMenu.menuBarVisible() else { return }
        let screens = NSScreen.screens.map(\.frame)
        if MenuBarLayout.compactMenuBar {
            let expectedWidth = displayedLayout?.totalWidth ?? 0
            let frame = screenImage(of: groupItem)
            let hidden = expectedWidth > 0 && !Self.compactItemIsOnScreen(
                frame, expectedWidth: expectedWidth, screens: screens
            )
            if model.dotsHidden != hidden { model.dotsHidden = hidden }
            return
        }
        let count = visibleDots.count
        if dotsItem == nil { installDots() }
        if let item = dotsItem { setItem(item, visible: count > 0) }
        let frame = dotsItem?.button?.window?.frame
        let hidden = count > 0 && !Self.dotIsOnScreen(frame, screens: screens, count: count, dotCellWidth: dotCellWidth)
        if model.dotsHidden != hidden { model.dotsHidden = hidden }
    }

    private var dotCellWidth: CGFloat { StatusDot.diameter + model.menuBarDotSpacing }

    static func compactItemIsOnScreen(_ frame: NSRect?, expectedWidth: CGFloat, screens: [NSRect]) -> Bool {
        guard expectedWidth > 0, let frame,
              frame.width + 0.5 >= expectedWidth,
              frame.height > 0 else { return false }
        return screens.contains { $0.contains(frame) }
    }

    static func dotIsOnScreen(_ frame: NSRect?, screens: [NSRect], count: Int = 1,
                              dotCellWidth: CGFloat = StatusDot.cellWidth) -> Bool {
        guard let frame, frame.width >= dotCellWidth * CGFloat(count), frame.height > 0 else { return false }
        return screens.contains { $0.contains(frame) }
    }

    func isStatusWindow(_ window: NSWindow) -> Bool {
        items.contains { $0?.isVisible == true && $0?.button?.window === window }
    }

    private func installDots() {
        guard dotsItem == nil else { return }
        let item = makeItem(named: "dots", length: dotCellWidth * CGFloat(max(1, visibleDots.count)))
        dotsItem = item
        trackDots(on: item)
        if let button = item.button {
            button.target = self
            button.action = #selector(dotClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
        }
        updateDotVisibility()
    }

    private func updateDotVisibility() {
        defer { hover.reconcileAfterLayout() }
        guard let item = dotsItem else { return }
        setItem(item, visible: !visibleDots.isEmpty)
        redraw(dots: model.menuBar.dots)
        scheduleAdopt()
    }

    private func redraw(dots: DotColors) {
        defer { hover.reconcileAfterLayout() }
        let visible = visibleDots
        guard let item = dotsItem, !visible.isEmpty else { return }
        let image = StatusDot.image(for: visible, colors: dots, dotGap: model.menuBarDotSpacing,
                                    hideDots: hidingDotsForHover)
        if item.length != image.size.width { item.length = image.size.width }
        item.button?.image = image
        guard !dotsAccessibilityScheduled else { return }
        dotsAccessibilityScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            self.dotsAccessibilityScheduled = false
            let dots = self.model.menuBar.dots
            let labels = self.visibleDots.map {
                Self.accessibilityLabel(for: $0, colors: dots)
            }
            self.dotsItem?.button?.setAccessibilityLabel("Headroom — " + labels.joined(separator: ", "))
        }
    }

    private func logDotPositions() {
        guard layoutSettled else { return }
        let positions = StatusDot.allCases.map { dot in
            let x = anchorScreenX(for: dot.metric).map { String(Double($0)) } ?? "hidden"
            return "\(dot.rawValue.uppercased()) x=\(x)"
        }.joined(separator: ", ")
        if loggedDotPositions != positions {
            note("Punkte: " + positions)
            loggedDotPositions = positions
        }
    }

    // MARK: Watt-Item

    private func rebuildWattsItem() {
        if wattsItem == nil {
            let item = makeItem(named: "watts")
            item.button?.target = self
            item.button?.action = #selector(wattsClicked)
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            wattsItem = item
        }
        redrawWatts(model.menuBar.watts)
    }

    private func redrawWatts(_ watts: WattsReadout?) {
        guard wattsItemInstallationAllowed || wattsItem != nil else { return }
        guard model.showWatts, let watts else {
            // Kein Messwert: das Item verschwindet, statt „0W" zu behaupten.
            if let item = wattsItem { setItem(item, visible: false) }
            return
        }
        let image = WattsImage.image(for: watts)
        if wattsItem == nil {
            let item = makeItem(named: "watts", length: image.size.width)
            item.button?.target = self
            item.button?.action = #selector(wattsClicked)
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            wattsItem = item
        }
        guard let item = wattsItem, let button = item.button else { return }
        button.image = image
        if item.length != image.size.width {
            item.length = image.size.width
            scheduleAdopt()
        }
        setItem(item, visible: true)
        scheduleWattsAccessibility()
    }

    private func scheduleWattsAccessibility() {
        guard !wattsAccessibilityScheduled else { return }
        wattsAccessibilityScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            self.wattsAccessibilityScheduled = false
            guard let watts = self.model.menuBar.watts,
                  let button = self.wattsItem?.button else { return }
            let incoming = watts.dcIn.map { "\($0) watt in" } ?? "input power unavailable"
            button.setAccessibilityLabel(
                "Headroom — \(incoming), \(watts.systemTotal) watt system"
            )
        }
    }

    @objc private func wattsClicked() {
        hover.clicked()
        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu(on: wattsItem)
            return
        }
        select(metric: .energy)
    }

    // MARK: Temperatur-Item

    private func rebuildTemperatureItem() {
        if temperatureItem == nil {
            let item = makeItem(named: "temperature")
            item.button?.target = self
            item.button?.action = #selector(temperatureClicked)
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            temperatureItem = item
        }
        redrawTemperature(model.menuBar.temperature)
    }

    private func redrawTemperature(_ temperature: TemperatureReadout?) {
        guard temperatureItemInstallationAllowed || temperatureItem != nil else { return }
        guard model.showTemperature, let temperature else {
            if let item = temperatureItem { setItem(item, visible: false) }
            return
        }
        let image = TemperatureImage.image(for: temperature)
        if temperatureItem == nil {
            let item = makeItem(named: "temperature", length: image.size.width)
            item.button?.target = self
            item.button?.action = #selector(temperatureClicked)
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            temperatureItem = item
        }
        guard let item = temperatureItem, let button = item.button else { return }

        button.image = image
        if item.length != image.size.width {
            item.length = image.size.width
            scheduleAdopt()
        }
        setItem(item, visible: true)
        scheduleTemperatureAccessibility()
    }

    /// Das Setzen der Bedienungshilfe-Beschriftung kann das Element an den
    /// Accessibility-Server ausliefern. Das darf nicht in demselben Durchgang passieren,
    /// in dem das neue Bild gerade die Fenstergeometrie geändert hat.
    private func scheduleTemperatureAccessibility() {
        guard !temperatureAccessibilityScheduled else { return }
        temperatureAccessibilityScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            self.temperatureAccessibilityScheduled = false
            guard let temperature = self.model.menuBar.temperature,
                  let button = self.temperatureItem?.button else { return }
            // Ohne die Auspackung stünde hier „Optional(69) degrees" — vorgelesen
            // wird das genauso.
            button.setAccessibilityLabel(
                "Headroom — processor \(temperature.cpu.map(String.init) ?? "unavailable") degrees, "
                    + "graphics \(temperature.gpu.map(String.init) ?? "unavailable") degrees"
            )
        }
    }

    @objc private func temperatureClicked() {
        hover.clicked()
        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu(on: temperatureItem)
            return
        }
        select(metric: .thermal)
    }

    // MARK: Batterie-Item

    private func rebuildBatteryItem() {
        if batteryItem == nil {
            let item = makeItem(named: "battery")
            item.button?.target = self
            item.button?.action = #selector(batteryClicked)
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            batteryItem = item
        }
        redrawBattery(model.menuBar.battery)
    }

    private func redrawBattery(_ battery: BatteryReadout?) {
        guard batteryItemInstallationAllowed || batteryItem != nil else { return }
        guard model.showBattery, let battery else {
            if let item = batteryItem { setItem(item, visible: false) }
            return
        }
        let image = BatteryImage.image(for: battery.charge, level: battery.level)
        if batteryItem == nil {
            let item = makeItem(named: "battery", length: image.size.width)
            item.button?.target = self
            item.button?.action = #selector(batteryClicked)
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            batteryItem = item
        }
        guard let item = batteryItem, let button = item.button else { return }

        button.image = image
        // Das Item ist so breit wie sein Bild — sonst zentriert AppKit das Symbol in
        // einer weiteren Fläche und die Klickfläche passt nicht mehr zum Gesehenen.
        if item.length != image.size.width {
            item.length = image.size.width
            scheduleAdopt()
        }
        setItem(item, visible: true)
        scheduleBatteryAccessibility()
    }

    private func scheduleBatteryAccessibility() {
        guard !batteryAccessibilityScheduled else { return }
        batteryAccessibilityScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            self.batteryAccessibilityScheduled = false
            guard let battery = self.model.menuBar.battery,
                  let button = self.batteryItem?.button else { return }
            button.setAccessibilityLabel("Headroom — battery \(battery.charge) %")
        }
    }

    @objc private func batteryClicked() {
        hover.clicked()
        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu(on: batteryItem)
            return
        }
        select(metric: .battery)
    }

    private func redrawFans(_ reading: FanReadout?) {
        guard let reading else {
            if let item = fanItem { setItem(item, visible: false) }
            return
        }
        let image = FanImage.image(for: reading)
        if fanItem == nil {
            let item = makeItem(named: "fans", length: image.size.width)
            item.button?.target = self
            item.button?.action = #selector(fansClicked)
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            fanItem = item
            scheduleAdopt()
        }
        guard let item = fanItem else { return }
        item.button?.image = image
        if item.length != image.size.width { item.length = image.size.width }
        setItem(item, visible: true)
        DispatchQueue.main.async { [weak self] in
            let label = reading.accessibilityLabel
            self?.fanItem?.button?.toolTip = label
            self?.fanItem?.button?.setAccessibilityLabel(label)
        }
    }

    @objc private func fansClicked() {
        hover.clicked()
        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu(on: fanItem)
            return
        }
        select(metric: .fans)
    }

    // MARK: Klicks

    private func clickX(_ sender: NSStatusBarButton, event: NSEvent?) -> CGFloat? {
        guard let event, event.type == .leftMouseUp || event.type == .leftMouseDown else {
            return imageRect(in: sender).minX
        }
        guard let window = sender.window else { return nil }
        func localPoint(_ screen: NSPoint) -> NSPoint {
            sender.convert(window.convertPoint(fromScreen: screen), from: nil)
        }
        let pointer = localPoint(NSEvent.mouseLocation)
        let eventPoint = event.window.map { localPoint($0.convertPoint(toScreen: event.locationInWindow)) }
        guard let local = DotGeometry.preferredPoint(pointer: pointer, event: eventPoint, in: sender.bounds)
        else { return nil }
        note("click pointer=\(pointer) event=\(eventPoint.map { "\($0)" } ?? "nil") imageRect=\(imageRect(in: sender))")
        return local.x
    }

    @objc private func groupClicked(_ sender: NSStatusBarButton) {
        hover.clicked()
        guard sender === groupItem?.button else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu(on: groupItem)
            return
        }
        guard let x = clickX(sender, event: event),
              let segment = currentGroupLayout(in: imageRect(in: sender))?.hit(at: x) else { return }
        note("groupClick x=\(x) segment=\(segment)")
        switch segment {
        case .ramDot: select(dot: .ram)
        case .cpuDot: select(dot: .cpu)
        case .gpuDot: select(dot: .gpu)
        case .watts: select(metric: .energy)
        case .temperature: select(metric: .thermal)
        case .battery: select(metric: .battery)
        case .fans: select(metric: .fans)
        }
    }

    @objc private func dotClicked(_ sender: NSStatusBarButton) {
        hover.clicked()
        guard sender === dotsItem?.button else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu(on: dotsItem)
            return
        }
        let geometry = DotGeometry(imageRect: imageRect(in: sender), visible: visibleDots)
        guard let x = clickX(sender, event: event), let dot = geometry.hit(at: x) else { return }
        note("dotClick x=\(x) dot=\(dot.rawValue)")
        select(dot: dot)
    }

    private func select(dot: StatusDot) {
        let action = DotClickRouter.action(
            for: dot, isOpen: FloatingWindow.shared.isOpen || TransientPanel.shared.isOpen,
            page: model.page, current: model.metric
        )
        switch action {
        case .close: closePanel()
        case .showMain(let metric): showMain(metric)
        }
    }

    private func closePanel() {
        if FloatingWindow.shared.isOpen { FloatingWindow.shared.close() }
        else { TransientPanel.shared.close() }
    }

    /// Die Verhaltensmatrix aus dem Konzept, an einer Stelle.
    ///
    /// Der gemeinsame Nenner: derselbe Punkt noch einmal schließt, ein anderer Punkt
    /// wechselt nur die Ansicht. Das Fenster bewegt sich dabei nie — es wandert
    /// ausschließlich der Pfeil, und um den kümmert sich das Panel selbst, weil es
    /// `model.metric` beobachtet.
    private func select(metric: Metric) {
        if (FloatingWindow.shared.isOpen || TransientPanel.shared.isOpen)
            && model.page == .main && model.metric == metric {
            closePanel()
            return
        }
        showMain(metric)
    }

    private func showMain(_ metric: Metric) {
        hover.clicked()
        // Zweiter Weg neben der Fensterbewegung: spätestens wenn die Segmente sichtbar
        // werden, stehen sie wie die Symbole darüber. Hat sich nichts verschoben, tut
        // das hier nichts — eine von Hand gezogene Reihenfolge überlebt es also.
        adoptMenuBarArrangement()

        let floating = FloatingWindow.shared.isOpen
        let transient = TransientPanel.shared
        if model.page != .main { model.page = .main }
        if model.metric != metric { model.metric = metric }
        if floating { return }
        if transient.isOpen {
            transient.updateArrow(anchorScreenX: anchorScreenX(for: metric))
            transient.window?.makeKey()
            return
        }
        TransientPanel.shared.open(
            model: model,
            from: button(for: metric),
            anchorScreenX: anchorScreenX(for: metric)
        )
    }

    /// Rückfallebene: erreichbar, auch wenn das Fenster einmal nicht aufgeht.
    private func showMenu(on item: NSStatusItem?) {
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "")
            .target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Headroom", action: #selector(quit), keyEquivalent: "q")
            .target = self

        // Das Menü nur für diesen Klick anhängen: dauerhaft gesetzt würde es auch den
        // Linksklick abfangen, und dann käme man nie ans Fenster.
        item?.menu = menu
        item?.button?.performClick(nil)
        item?.menu = nil
    }

    @objc private func openSettings() {
        model.page = .settings
        guard !FloatingWindow.shared.isOpen, !TransientPanel.shared.isOpen else { return }
        TransientPanel.shared.open(
            model: model,
            from: button(for: model.metric) ?? firstVisibleButton,
            anchorScreenX: anchorScreenX(for: model.metric)
        )
    }

    @objc private func quit() {
        model.quit()
    }

    // MARK: Anker für den Pfeil

    /// The status button may include AppKit padding. Use its rendered image
    /// for sorting and the arrow, including on scaled screens.
    private func imageRect(in button: NSStatusBarButton) -> NSRect {
        if let rect = button.cell?.imageRect(forBounds: button.bounds), rect.width > 0 {
            return rect
        }
        let width = max(1, button.image?.size.width ?? button.bounds.width)
        return NSRect(x: button.bounds.midX - width / 2, y: 0, width: width, height: button.bounds.height)
    }

    private func screenImage(of item: NSStatusItem?) -> NSRect? {
        guard item?.isVisible == true, let button = item?.button,
              let window = button.window else { return nil }
        return window.convertToScreen(button.convert(imageRect(in: button), to: nil))
    }

    func button(for metric: Metric) -> NSStatusBarButton? {
        guard anchorScreenX(for: metric) != nil else { return nil }
        return itemFor(metric)?.button
    }

    func containsStatusPoint(_ point: NSPoint) -> Bool {
        items.contains { $0?.isVisible == true && $0?.button?.window?.frame.contains(point) == true }
    }

    func groupCenter(on screen: NSScreen?) -> CGFloat? {
        let frames = items.compactMap(screenImage).filter { screen?.frame.intersects($0) ?? true }
        return Self.groupCenter(frames)
    }

    static func groupCenter(_ frames: [NSRect]) -> CGFloat? {
        guard let first = frames.first else { return nil }
        return frames.dropFirst().reduce(first) { $0.union($1) }.midX
    }

    func anchorScreenX(for metric: Metric) -> CGFloat? {
        guard let rect = screenImage(of: itemFor(metric)) else { return nil }
        if MenuBarLayout.compactMenuBar { return currentGroupLayout(in: rect)?.center(for: metric) }
        if let dot = StatusDot.allCases.first(where: { $0.tabs.contains(metric) }) {
            return DotGeometry(imageRect: rect, visible: visibleDots).center(of: dot)
        }
        return rect.midX
    }

    // MARK: Die Anordnung der Items übernehmen

    private func itemBlocks() -> [(metrics: [Metric], x: CGFloat)] {
        func midX(of item: NSStatusItem?) -> CGFloat? { screenImage(of: item)?.midX }

        var found: [(metrics: [Metric], x: CGFloat)] = []
        for dot in visibleDots {
            if let x = anchorScreenX(for: dot.metric) { found.append((dot.tabs, x)) }
        }
        if let x = midX(of: wattsItem) { found.append(([.energy], x)) }
        if let x = midX(of: temperatureItem) { found.append(([.thermal], x)) }
        if let x = midX(of: batteryItem) { found.append(([.battery], x)) }
        if let x = midX(of: fanItem) { found.append(([.fans], x)) }
        return found.sorted { $0.x < $1.x }
    }

    func adoptMenuBarArrangement() {
        guard !MenuBarLayout.compactMenuBar else { return }
        let blocks = itemBlocks()
        guard !blocks.isEmpty else { return }
        let visible = blocks.flatMap(\.metrics)
        let result = visible + Metric.allCases.filter { !visible.contains($0) }
        if model.metricOrder != result { model.metricOrder = result }
    }

    /// Ein Zug an einem Item löst eine ganze Reihe von Bewegungen aus — deshalb wird
    /// erst nach der letzten hingesehen.
    private func scheduleAdopt() {
        pendingAdopt?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.logDotPositions()
            // Der Pfeil zeigt auf eine Stelle des Bildschirms. Steht das Item jetzt
            // woanders, zeigt er ins Leere — auch dann, wenn sich an der Reihenfolge
            // nichts geändert hat.
            TransientPanel.shared.updateArrow(anchorScreenX: self.anchorScreenX(for: self.model.metric))
            self.adoptMenuBarArrangement()
            self.checkDots()
        }
        pendingAdopt = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func itemFor(_ metric: Metric) -> NSStatusItem? {
        if MenuBarLayout.compactMenuBar { return groupItem }
        switch metric {
        case .fans: return fanItem
        case .energy: return wattsItem
        case .battery: return batteryItem
        case .thermal: return temperatureItem
        case .ram, .cpu, .gpu: return model.showsDot(for: metric) ? dotsItem : nil
        }
    }

    /// Ausweichanker, wenn ohne geöffnete Blase angeheftet wird.
    var itemFrame: NSRect? {
        let button = button(for: model.metric) ?? firstVisibleButton
        guard let button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private var firstVisibleButton: NSStatusBarButton? {
        items.compactMap { $0 }.first(where: { $0.isVisible })?.button
    }
}
