import AppKit
import Combine
import SwiftUI

/// Alles, was in der Menüleiste steht: das Punkte-Item, seine Klickzonen, das
/// Rückfall-Menü und die Ankerpunkte, auf die der Pfeil der Sprechblase zeigt.
///
/// Bewusst getrennt vom `AppDelegate`: der Delegat startet das Programm, dieser
/// Controller besitzt die Items. Er beobachtet ausschließlich `MenuBarState`, nie das
/// Modell — sonst zöge jede Messung ein Neuzeichnen des Symbols nach sich.
@MainActor
final class MenuBarController: NSObject, ObservableObject {
    private let model: MonitorModel
    private var dotsItem: NSStatusItem?
    private var wattsItem: NSStatusItem?
    private var batteryItem: NSStatusItem?
    private var temperatureItem: NSStatusItem?
    private var watchers: Set<AnyCancellable> = []
    private var moveObserver: NSObjectProtocol?
    /// Wann zuletzt ein eigenes Item entstand oder verschwand.
    ///
    /// **Der Grund, warum sich die Reihenfolge von selbst verstellte.** Verschwindet die
    /// Watt-Anzeige mangels Messwert und kommt zurück, setzt macOS sie **links** von den
    /// vorhandenen wieder ein — die Leiste ist danach anders sortiert, ohne dass jemand
    /// etwas gezogen hätte. Die Übernahme hielt das für eine Absicht des Benutzers und
    /// schrieb die Segmente um. Nach eigenem Zutun wird deshalb ein paar Sekunden lang
    /// nichts übernommen.
    private var lastChurn = Date.distantPast
    private var watchdog: Timer?

    /// Legt ein Item an und **gibt ihm einen Namen**.
    ///
    /// Ohne `autosaveName` merkt sich macOS die Stelle eines Items nicht. Jedes neu
    /// angelegte landet dann links außen — und weil unsere Anzeigen verschwinden, sobald
    /// sie keinen Messwert haben, und danach wiederkommen, ordnete sich die Leiste im
    /// Betrieb immer wieder um. Mit Namen bekommt jedes Item seinen Platz zurück, auch
    /// über einen Neustart hinweg, und ein Zug mit der Befehlstaste bleibt erhalten.
    private func makeItem(named name: String) -> NSStatusItem {
        lastChurn = Date()
        let item = NSStatusBar.system.statusItem(withLength: 0)
        item.autosaveName = "Headroom.\(name)"
        return item
    }

    private func removeItem(_ item: NSStatusItem) {
        lastChurn = Date()
        NSStatusBar.system.removeStatusItem(item)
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

    /// Die Metriken in der Reihenfolge, in der sie in der Menüleiste stehen — dieselbe
    /// wie im Schalter des Fensters. Punkte, Pfeil und Schalter sind damit immer
    /// gleich sortiert, ohne dass es irgendwo doppelt festgelegt wäre.
    private var activeMetrics: [Metric] {
        model.metricOrder.filter { Metric.dotMetrics.contains($0) && model.showsDot(for: $0) }
    }

    // MARK: Aufbau

    func install() {
        // Reihenfolge zählt: macOS reiht ein neues Item **links** vom vorhandenen ein.
        // Damit die Punkte links und die Watt rechts stehen — wie im Konzept skizziert —
        // muss das Watt-Item zuerst entstehen. Umgekehrt ausprobiert stand es links.
        // Wo beide am Ende landen, entscheidet ohnehin der Benutzer per Cmd-Ziehen.
        // Rechts nach links anlegen: macOS reiht jedes neue Item **links** vom
        // vorhandenen ein. Gewünscht ist Punkte · Watt · Temperatur · Batterie.
        rebuildBatteryItem()
        rebuildTemperatureItem()
        rebuildWattsItem()
        rebuildItem()

        // Farben: nur der Zustand der Menüleiste, nicht das Modell.
        model.menuBar.$dots
            .sink { [weak self] dots in self?.redraw(dots: dots) }
            .store(in: &watchers)

        // Sichtbarkeit der Punkte: ändert die Breite, also wird das Item neu gebaut.
        model.$visibleDots
            .dropFirst()
            .sink { [weak self] _ in
                // Erst nach dem Durchlauf, sonst liest `activeMetrics` noch den alten
                // Stand — die Veröffentlichung läuft `willSet`, nicht `didSet`.
                DispatchQueue.main.async { self?.rebuildItem() }
            }
            .store(in: &watchers)

        // Zieht jemand die Segmente im Fenster um, stehen die Punkte anders — und der
        // Pfeil zeigte auf den Punkt, der vorher an dieser Stelle stand. Er wird
        // deshalb hier nachgeführt; das ist neben dem Wechsel der Ansicht der zweite
        // und letzte Anlass, zu dem er sich bewegt.
        model.$metricOrder
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.redraw(dots: self.model.menuBar.dots)
                    TransientPanel.shared.updateArrow(
                        anchorScreenX: self.anchorScreenX(for: self.model.metric)
                    )
                }
            }
            .store(in: &watchers)

        model.menuBar.$watts
            .sink { [weak self] watts in self?.redrawWatts(watts) }
            .store(in: &watchers)

        model.$showWatts
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.rebuildWattsItem() } }
            .store(in: &watchers)

        model.menuBar.$battery
            .sink { [weak self] battery in self?.redrawBattery(battery) }
            .store(in: &watchers)

        model.menuBar.$temperature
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
            DispatchQueue.main.async {
                guard let self, let window, self.isStatusWindow(window) else { return }
                self.scheduleAdopt()
            }
        }
        // Einmal beim Start, sobald die Items ihren Platz gefunden haben.
        scheduleAdopt()

        // **Wachhund für das Punkte-Item.** Es ist der einzige Weg ins Programm; ist es
        // weg, ist Headroom nur noch über einen Neustart erreichbar. Alle dreißig
        // Sekunden wird nachgesehen: fehlt das Item, wird es neu angelegt. Ist es da,
        // aber ohne Breite, hat macOS es versteckt — dafür ist in der Leiste kein Platz
        // mehr, und dann hilft kein Neuanlegen, sondern nur die Wahrheit im Fenster.
        watchdog = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkDotsItem() }
        }
        watchdog?.tolerance = 5
    }

    private func checkDotsItem() {
        let metrics = activeMetrics
        guard !metrics.isEmpty else {
            note("Punkte: keine aktive Metrik — genau hier würde das Item entfernt")
            return
        }
        guard let item = dotsItem else {
            note("Punkte: Item war weg, wird neu angelegt")
            rebuildItem()
            return
        }

        let window = item.button?.window
        let width = window?.frame.width ?? 0
        let x = window?.frame.minX ?? -1
        // **Drei Arten, weg zu sein.** Kein Fenster mehr, keine Breite mehr, oder das
        // Fenster liegt auf keinem Bildschirm. Die erste Fassung kannte nur die Breite —
        // eine Annahme darüber, wie AppKit ein verdrängtes Item meldet, und wenn sie
        // nicht zutrifft, greift weder die Selbstheilung noch der Hinweis im Fenster.
        let onScreen = window.map { frame in
            NSScreen.screens.contains { $0.frame.intersects(frame.frame) }
        } ?? false
        let hidden = window == nil || width < 1 || !onScreen
        if hidden != model.dotsHidden { model.dotsHidden = hidden }

        // Nur bei Auffälligkeit oder alle zehn Runden schreiben — sonst wächst die Datei
        // um nichts.
        rounds += 1
        if hidden || rounds % 10 == 0 {
            note("""
                Punkte: Breite \(Int(width)), x \(Int(x)), Länge \(Int(item.length)), \
                Metriken \(metrics.count), sichtbar \(item.isVisible), \
                Leistenhöhe \(Int(NSStatusBar.system.thickness)), \
                Bildschirme \(NSScreen.screens.count)\(hidden ? "  ← VERSTECKT" : "")
                """)
        }
        guard hidden else { return }

        // Neu anlegen hilft gegen einen Aussetzer, nicht gegen Platzmangel. Höchstens
        // alle zwei Minuten, damit daraus kein Flackern wird.
        guard Date().timeIntervalSince(lastHealing) > 120 else { return }
        lastHealing = Date()
        note("Punkte: versteckt — Item wird neu angelegt")
        removeItem(item)
        dotsItem = nil
        rebuildItem()
    }

    private var rounds = 0
    private var lastHealing = Date.distantPast

    private func isStatusWindow(_ window: NSWindow) -> Bool {
        [dotsItem, wattsItem, temperatureItem, batteryItem]
            .contains { $0?.button?.window === window }
    }

    private func rebuildItem() {
        let metrics = activeMetrics
        note("Punkte neu aufgebaut: \(metrics.map(\.rawValue).joined(separator: ","))")
        guard !metrics.isEmpty else {
            // Kann über die Einstellungen nicht eintreten — der letzte Schalter ist
            // dort gesperrt. Hier trotzdem abgefangen: ein Programm, das nur in der
            // Menüleiste lebt, darf sich nicht selbst unerreichbar machen.
            if let item = dotsItem { removeItem(item) }
            dotsItem = nil
            return
        }

        let item = dotsItem ?? makeItem(named: "dots")
        item.length = StatusDot.cellWidth * CGFloat(metrics.count)
        item.button?.target = self
        item.button?.action = #selector(itemClicked)
        // Auf `mouseUp` statt `mouseDown`, weil die Klickzone aus der Mausposition des
        // Ereignisses kommt — und weil der Rechtsklick sonst nie ankäme.
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        dotsItem = item
        redraw(dots: model.menuBar.dots)
    }

    private func redraw(dots: DotColors) {
        guard let button = dotsItem?.button else { return }
        let metrics = activeMetrics
        button.image = StatusDot.image(for: metrics.map { level(of: $0, in: dots) })
        button.setAccessibilityLabel(accessibilityLabel(dots: dots, metrics: metrics))
    }

    private func level(of metric: Metric, in dots: DotColors) -> PressureLevel {
        switch metric {
        case .ram: return dots.ram
        case .cpu: return dots.cpu
        case .gpu: return dots.gpu
        case .energy, .battery, .thermal: return .normal   // haben keinen Punkt, siehe `Metric.dotMetrics`
        }
    }

    private func accessibilityLabel(dots: DotColors, metrics: [Metric]) -> String {
        let parts = metrics.map { metric -> String in
            switch metric {
            case .ram: return "RAM \(dots.ram.label.lowercased())"
            case .cpu: return "CPU \(Int(model.displayCPU.rounded())) %"
            case .gpu: return "GPU \(Int(model.displayGPU.rounded())) %"
            case .energy, .battery, .thermal: return ""
            }
        }
        return "Headroom — " + parts.joined(separator: ", ")
    }

    // MARK: Watt-Item

    private func rebuildWattsItem() {
        guard model.showWatts else {
            if let item = wattsItem { removeItem(item) }
            wattsItem = nil
            return
        }
        guard wattsItem == nil else { return }

        let item = makeItem(named: "watts")
        item.button?.target = self
        item.button?.action = #selector(wattsClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        wattsItem = item
        redrawWatts(model.menuBar.watts)
    }

    private func redrawWatts(_ watts: WattsReadout?) {
        guard let button = wattsItem?.button else { return }
        guard let watts else {
            // Kein Messwert: das Item verschwindet, statt „0W" zu behaupten.
            if let item = wattsItem { removeItem(item) }
            wattsItem = nil
            return
        }
        let image = WattsImage.image(for: watts)
        button.image = image
        // Breite aus dem Bild: die Zahlen wechseln die Stellenzahl selten, und eine
        // feste Breite für den seltenen dreistelligen Fall stünde im Alltag als leerer
        // Klickraum links neben der Zahl.
        wattsItem?.length = image.size.width
        button.setAccessibilityLabel(
            "Headroom — \(watts.dcIn) watt in, \(watts.systemTotal) watt system"
        )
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
        guard model.menuBar.temperature != nil else {
            if let item = temperatureItem { removeItem(item) }
            temperatureItem = nil
            return
        }
        guard temperatureItem == nil else { return }

        let item = makeItem(named: "temperature")
        item.button?.target = self
        item.button?.action = #selector(temperatureClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        temperatureItem = item
    }

    private func redrawTemperature(_ temperature: TemperatureReadout?) {
        guard let temperature else {
            if let item = temperatureItem { removeItem(item) }
            temperatureItem = nil
            return
        }
        if temperatureItem == nil { rebuildTemperatureItem() }
        guard let item = temperatureItem, let button = item.button else { return }

        let image = TemperatureImage.image(for: temperature)
        button.image = image
        item.length = image.size.width
        button.setAccessibilityLabel(
            // Ohne die Auspackung stünde hier „Optional(69) degrees" — vorgelesen wird
            // das genauso.
            "Headroom — processor \(temperature.cpu.map(String.init) ?? "unavailable") degrees, "
                + "graphics \(temperature.gpu.map(String.init) ?? "unavailable") degrees"
        )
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
        guard model.menuBar.battery != nil else {
            if let item = batteryItem { removeItem(item) }
            batteryItem = nil
            return
        }
        guard batteryItem == nil else { return }

        let item = makeItem(named: "battery")
        item.button?.target = self
        item.button?.action = #selector(batteryClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        batteryItem = item
    }

    private func redrawBattery(_ battery: BatteryReadout?) {
        guard let battery else {
            if let item = batteryItem { removeItem(item) }
            batteryItem = nil
            return
        }
        if batteryItem == nil { rebuildBatteryItem() }
        guard let item = batteryItem, let button = item.button else { return }

        let image = BatteryImage.image(for: battery.charge, level: battery.level)
        button.image = image
        // Das Item ist so breit wie sein Bild — sonst zentriert AppKit das Symbol in
        // einer weiteren Fläche und die Klickfläche passt nicht mehr zum Gesehenen.
        item.length = image.size.width
        button.setAccessibilityLabel(
            "Headroom — battery \(battery.charge) %"
        )
    }

    @objc private func batteryClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu(on: batteryItem)
            return
        }
        select(metric: .battery)
    }

    // MARK: Klicks

    @objc private func itemClicked() {
        guard let button = dotsItem?.button else { return }

        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu()
            return
        }

        select(metric: metric(at: NSApp.currentEvent, in: button))
    }

    /// Welcher Punkt getroffen wurde. Ohne greifbares Ereignis — etwa wenn ein
    /// Bedienungshilfen-Werkzeug den Knopf auslöst — bleibt es bei der zuletzt
    /// gewählten Metrik, statt willkürlich die erste zu nehmen.
    private func metric(at event: NSEvent?, in button: NSStatusBarButton) -> Metric {
        let metrics = activeMetrics
        guard let event, !metrics.isEmpty else { return model.metric }
        let x = button.convert(event.locationInWindow, from: nil).x
        let index = min(max(Int(x / StatusDot.cellWidth), 0), metrics.count - 1)
        return metrics[index]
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

        if FloatingWindow.shared.isOpen {
            if model.metric == metric { FloatingWindow.shared.close() } else { model.metric = metric }
            return
        }
        if TransientPanel.shared.isOpen {
            if model.metric == metric { TransientPanel.shared.close() } else { model.metric = metric }
            return
        }
        model.metric = metric
        TransientPanel.shared.open(
            model: model,
            from: (itemFor(metric) ?? dotsItem)?.button,
            anchorScreenX: anchorScreenX(for: metric)
        )
    }

    /// Rückfallebene: erreichbar, auch wenn das Fenster einmal nicht aufgeht.
    private func showMenu(on item: NSStatusItem? = nil) {
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "")
            .target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Headroom", action: #selector(quit), keyEquivalent: "q")
            .target = self

        // Das Menü nur für diesen Klick anhängen: dauerhaft gesetzt würde es auch den
        // Linksklick abfangen, und dann käme man nie ans Fenster.
        let target = item ?? dotsItem
        target?.menu = menu
        target?.button?.performClick(nil)
        target?.menu = nil
    }

    @objc private func openSettings() {
        model.page = .settings
        guard !FloatingWindow.shared.isOpen, !TransientPanel.shared.isOpen else { return }
        TransientPanel.shared.open(
            model: model,
            from: dotsItem?.button,
            anchorScreenX: anchorScreenX(for: model.metric)
        )
    }

    @objc private func quit() {
        model.quit()
    }

    // MARK: Anker für den Pfeil

    /// Die Bildschirmmitte der Zelle, auf die der Pfeil zeigen soll — **bei jedem
    /// Aufruf frisch berechnet**. Status-Items verschieben sich, sobald ein anderes
    /// Programm eines an- oder abmeldet; ein gemerkter Wert zeigt danach ins Leere.
    ///
    /// `nil`, wenn dieser Punkt ausgeblendet ist: dann bleibt der Pfeil, wo er ist,
    /// statt auf etwas zu deuten, das es nicht gibt.
    func anchorScreenX(for metric: Metric) -> CGFloat? {
        // Jede der beiden Energie-Ansichten hat ihr eigenes Item — deshalb weiß der
        // Pfeil ohne Zutun, wohin er zeigt.
        if let item = itemFor(metric) {
            guard let button = item.button, let window = button.window else { return nil }
            return window.convertToScreen(button.convert(button.bounds, to: nil)).midX
        }
        guard let button = dotsItem?.button, let window = button.window,
              let index = activeMetrics.firstIndex(of: metric)
        else { return nil }

        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        return frame.minX + StatusDot.cellWidth * (CGFloat(index) + 0.5)
    }

    // MARK: Die Anordnung der Items übernehmen

    /// Die Items von links nach rechts, jeweils mit den Ansichten, für die sie stehen.
    ///
    /// Ein Block ist **ein Item**. Die drei Punkte teilen sich eines und wandern nur
    /// gemeinsam; hier vertritt `ram` sie, egal welcher Punkt gerade vorne steht.
    private func itemBlocks() -> [(representative: Metric, metrics: [Metric])] {
        func midX(of item: NSStatusItem?) -> CGFloat? {
            guard let button = item?.button, let window = button.window else { return nil }
            return window.convertToScreen(button.convert(button.bounds, to: nil)).midX
        }

        var found: [(representative: Metric, metrics: [Metric], x: CGFloat)] = []
        let dots = model.metricOrder.filter { Metric.dotMetrics.contains($0) }
        if !dots.isEmpty, let x = midX(of: dotsItem) { found.append((.ram, dots, x)) }
        if let x = midX(of: wattsItem) { found.append((.energy, [.energy], x)) }
        if let x = midX(of: temperatureItem) { found.append((.thermal, [.thermal], x)) }
        if let x = midX(of: batteryItem) { found.append((.battery, [.battery], x)) }
        return found.sorted { $0.x < $1.x }.map { ($0.representative, $0.metrics) }
    }

    /// Übernimmt die Anordnung der Menüleiste in die Reihenfolge der Segmente.
    ///
    /// **Nur diese Richtung.** Die Items ordnet der Benutzer mit Befehlstaste und Maus
    /// selbst, und kein Programm kann sie dort verschieben — die Segmente können also
    /// der Leiste folgen, umgekehrt ginge es gar nicht.
    ///
    /// Übernommen wird nur, wenn sich die Anordnung seit dem letzten Blick wirklich
    /// **geändert** hat. Bei jeder Gelegenheit zu übernehmen hieße, ein von Hand
    /// gezogenes Segment beim nächsten Öffnen wieder einzufangen: das Umräumen ist ein
    /// Anlass, kein Dauerzustand.
    ///
    /// Kommt ein Item hinzu oder fällt eines weg — Watt ohne Messwert, Akku
    /// abgeschaltet —, wird die neue Aufstellung nur vermerkt. Dann ist nichts
    /// umgezogen, und die übrigen Segmente sollen deshalb auch nicht springen.
    func adoptMenuBarArrangement() {
        // Erst zur Ruhe kommen lassen: siehe `lastChurn`.
        guard Date().timeIntervalSince(lastChurn) > 5 else { return }
        let blocks = itemBlocks()
        guard blocks.count > 1 else { return }
        let arrangement = blocks.map(\.representative)
        defer { model.menuBarArrangement = arrangement.map(\.rawValue) }

        let previous = model.menuBarArrangement.compactMap(Metric.init(rawValue:))
        // Beim allerersten Mal gibt es keine Erinnerung — dann wird einmal angeglichen,
        // damit Segmente und Symbole von Anfang an dieselbe Reihenfolge haben.
        guard previous.isEmpty || Set(previous) == Set(arrangement) else { return }
        guard previous != arrangement else { return }

        // Die Ansichten mit Item werden in der neuen Reihenfolge auf ihre bisherigen
        // Plätze verteilt; was kein Item hat, bleibt liegen, wo es lag.
        var queue = blocks.flatMap(\.metrics)
        let present = Set(queue)
        var result: [Metric] = []
        for metric in model.metricOrder {
            result.append(present.contains(metric) ? queue.removeFirst() : metric)
        }
        guard result != model.metricOrder else { return }
        model.metricOrder = result
    }

    /// Ein Zug an einem Item löst eine ganze Reihe von Bewegungen aus — deshalb wird
    /// erst nach der letzten hingesehen.
    private func scheduleAdopt() {
        pendingAdopt?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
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
        case .energy: return wattsItem
        case .battery: return batteryItem
        case .thermal: return temperatureItem
        case .ram, .cpu, .gpu: return nil
        }
    }

    /// Ausweichanker für das angeheftete Fenster: der ganze Knopf.
    var itemFrame: NSRect? {
        guard let button = dotsItem?.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }
}
