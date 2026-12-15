import AppKit
import Combine
import SwiftUI

/// Bewusst getrennt vom `AppDelegate`: der Delegat startet das Programm, dieser
/// Controller besitzt die Items. Er beobachtet ausschließlich `MenuBarState`, nie das
/// Modell — sonst zöge jede Messung ein Neuzeichnen des Symbols nach sich.
@MainActor
final class MenuBarController: NSObject, ObservableObject {
    private let model: MonitorModel
    private var dotsItem: NSStatusItem?
    private lazy var dotButtons = DotButtons { [weak self] dot in self?.dotClicked(dot) }
    private var layoutSettled = false
    private var loggedDotPositions: String?
    private var wattsItem: NSStatusItem?
    private var batteryItem: NSStatusItem?
    private var temperatureItem: NSStatusItem?
    private var fanItem: NSStatusItem?
    private var items: [NSStatusItem?] { [dotsItem, wattsItem, temperatureItem, batteryItem, fanItem] }
    private var watchers: Set<AnyCancellable> = []
    private var moveObserver: NSObjectProtocol?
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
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

        // Bei einer Änderung bleibt das gemeinsame Item an seinem Platz.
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

        // Zieht jemand ein Item mit der Befehlstaste an eine andere Stelle, wandert
        // dessen Fenster — macOS sagt es uns auf keinem anderen Weg. Ein Zug meldet
        // dabei viele Bewegungen; `scheduleAdopt` sieht erst nach der letzten hin.
        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let window = notification.object as? NSWindow
            Task { @MainActor [weak self, weak window] in
                guard let self, let window, self.isStatusWindow(window) else { return }
                self.scheduleAdopt()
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
        guard let item = dotsItem else {
            installDots()
            return
        }
        guard !dotButtons.visible.isEmpty else { return }
        if !item.isVisible { setItem(item, visible: true) }
        let visible = item.button?.window.map { window in
            let frame = window.frame
            return frame.width >= 1 && NSScreen.screens.contains {
                frame.maxX > $0.frame.minX && frame.minX < $0.frame.maxX
            }
        } ?? false
        if model.dotsHidden != !visible { model.dotsHidden = !visible }
    }

    func isStatusWindow(_ window: NSWindow) -> Bool {
        items.contains { $0?.isVisible == true && $0?.button?.window === window }
    }

    private var activeDots: [StatusDot] {
        StatusDot.allCases.filter { model.showsDot(for: $0.metric) }
    }

    private func installDots() {
        let length = StatusDot.cellWidth * CGFloat(max(1, activeDots.count))
        let item = makeItem(named: "dots", length: length)
        dotsItem = item
        if let button = item.button { dotButtons.install(on: button) }
        updateDotVisibility()
    }

    private func updateDotVisibility() {
        guard let item = dotsItem, let button = item.button else { return }
        let dots = activeDots
        let length = StatusDot.cellWidth * CGFloat(max(1, dots.count))
        if item.length != length { item.length = length }
        dotButtons.show(dots, in: button)
        redraw(dots: model.menuBar.dots)
        setItem(item, visible: !dots.isEmpty)
        scheduleAdopt()
    }

    private func redraw(dots: DotColors) {
        guard let button = dotsItem?.button, !dotButtons.visible.isEmpty else { return }
        button.image = StatusDot.image(for: dotButtons.visible, colors: dots)
        guard !dotsAccessibilityScheduled else { return }
        dotsAccessibilityScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            self.dotsAccessibilityScheduled = false
            let dots = self.model.menuBar.dots
            let labels = self.dotButtons.visible.map { dot in
                let label = dot == .ram ? "RAM pressure indicator \(dots.memory)%"
                    : "CPU or GPU peak \(dots.compute)%"
                self.dotButtons.button(for: dot).setAccessibilityLabel("Headroom — " + label)
                return label
            }
            self.dotsItem?.button?.setAccessibilityLabel("Headroom — " + labels.joined(separator: ", "))
        }
    }

    private func alignDots() {
        guard let button = dotsItem?.button else { return }
        dotButtons.layout(in: button)
        guard layoutSettled else { return }
        let positions = StatusDot.allCases.map { dot in
            let x = anchorScreenX(for: dot.metric).map { String(Double($0)) } ?? "hidden"
            let action = dotButtons.button(for: dot).action.map(NSStringFromSelector) ?? "none"
            return "\(dot.rawValue.uppercased()) x=\(x) action=\(action)"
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
        // Breite aus dem Bild: die Zahlen wechseln die Stellenzahl selten, und eine
        // feste Breite für den seltenen dreistelligen Fall stünde im Alltag als leerer
        // Klickraum links neben der Zahl.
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
            let label = "Fastest fan · \(reading.rpm) rpm" + (reading.warning ? " · Warning" : "")
            self?.fanItem?.button?.toolTip = label
            self?.fanItem?.button?.setAccessibilityLabel(label)
        }
    }

    @objc private func fansClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu(on: fanItem)
            return
        }
        select(metric: .fans)
    }

    // MARK: Klicks

    private func dotClicked(_ dot: StatusDot) {
        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu(on: dotsItem)
            return
        }
        select(metric: dot.metric)
    }

    /// Die Verhaltensmatrix aus dem Konzept, an einer Stelle.
    ///
    /// Der gemeinsame Nenner: derselbe Punkt noch einmal schließt, ein anderer Punkt
    /// wechselt nur die Ansicht. Das Fenster bewegt sich dabei nie — es wandert
    /// ausschließlich der Pfeil, und um den kümmert sich das Panel selbst, weil es
    /// `model.metric` beobachtet.
    private func select(metric: Metric) {
        // Zweiter Weg neben der Fensterbewegung: spätestens wenn die Segmente sichtbar
        // werden, stehen sie wie die Symbole darüber. Hat sich nichts verschoben, tut
        // das hier nichts — eine von Hand gezogene Reihenfolge überlebt es also.
        adoptMenuBarArrangement()

        let floating = FloatingWindow.shared.isOpen
        let transient = TransientPanel.shared
        if (floating || transient.isOpen) && model.page == .main && model.metric == metric {
            if floating { FloatingWindow.shared.close() } else { transient.close() }
            return
        }
        if model.page != .main { model.page = .main }
        if model.metric != metric { model.metric = metric }
        if floating { return }
        if transient.isOpen {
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
        guard let frame = screenImage(of: itemFor(metric)) else { return nil }
        guard let index = dotButtons.visible.firstIndex(where: { $0.tabs.contains(metric) }) else {
            return frame.midX
        }
        let count = CGFloat(dotButtons.visible.count)
        return frame.midX + (CGFloat(index) + 0.5 - count / 2) * StatusDot.cellWidth
    }

    // MARK: Die Anordnung der Items übernehmen

    private func itemBlocks() -> [(metrics: [Metric], x: CGFloat)] {
        func midX(of item: NSStatusItem?) -> CGFloat? { screenImage(of: item)?.midX }

        var found: [(metrics: [Metric], x: CGFloat)] = []
        if let x = midX(of: dotsItem) {
            found.append((dotButtons.visible.flatMap(\.tabs), x))
        }
        if let x = midX(of: wattsItem) { found.append(([.energy], x)) }
        if let x = midX(of: temperatureItem) { found.append(([.thermal], x)) }
        if let x = midX(of: batteryItem) { found.append(([.battery], x)) }
        if let x = midX(of: fanItem) { found.append(([.fans], x)) }
        return found.sorted { $0.x < $1.x }
    }

    func adoptMenuBarArrangement() {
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
            self.alignDots()
            // Der Pfeil zeigt auf eine Stelle des Bildschirms. Steht das Item jetzt
            // woanders, zeigt er ins Leere — auch dann, wenn sich an der Reihenfolge
            // nichts geändert hat.
            TransientPanel.shared.updateArrow(anchorScreenX: self.anchorScreenX(for: self.model.metric))
            self.adoptMenuBarArrangement()
        }
        pendingAdopt = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func itemFor(_ metric: Metric) -> NSStatusItem? {
        switch metric {
        case .fans: return fanItem
        case .energy: return wattsItem
        case .battery: return batteryItem
        case .thermal: return temperatureItem
        case .ram, .cpu, .gpu:
            return dotButtons.visible.contains(where: { $0.tabs.contains(metric) }) ? dotsItem : nil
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
