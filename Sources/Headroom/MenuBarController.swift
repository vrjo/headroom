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
    private let isBoardWindowOnActiveSpace: (NSWindow) -> Bool
    private let makeStatusItem: (CGFloat) -> NSStatusItem
    private var dotsItem: NSStatusItem?
    private var wattsItem: NSStatusItem?
    private var batteryItem: NSStatusItem?
    private var temperatureItem: NSStatusItem?
    private var aiItem: NSStatusItem?
    private var remoteItems: [NSStatusItem] = []
    private weak var remoteBubbleButton: NSStatusBarButton?
    private weak var remoteBubbleWindow: NSWindow?
    private var lastDrawKey: [RemoteDrawKey?] = Array(repeating: nil, count: RemoteSlots.count)
    private var watchers: Set<AnyCancellable> = []
    private var moveObserver: NSObjectProtocol?
    private var wattsItemInstallationAllowed = false
    private var batteryItemInstallationAllowed = false
    private var temperatureItemInstallationAllowed = false
    private var aiItemInstallationAllowed = false
    private var wattsAccessibilityScheduled = false
    private var batteryAccessibilityScheduled = false
    private var temperatureAccessibilityScheduled = false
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

    /// Legt ein Item mit stabiler programminterner Kennung an.
    ///
    /// AppKit vergibt selbst eine persistente Kennung, wenn `autosaveName` ungesetzt
    /// bleibt. Das funktioniert hier zuverlässig, weil immer dieselben vier Objekte in
    /// derselben Reihenfolge entstehen und bei fehlenden Messwerten nur unsichtbar
    /// werden. Einen eigenen `autosaveName` nachträglich zu setzen löste dagegen unter
    /// macOS beim Wiederherstellen mehrerer Positionen eine Layout-Rekursion aus.
    private func makeItem(named name: String, length: CGFloat = NSStatusItem.variableLength) -> NSStatusItem {
        lastChurn = Date()
        // Gleich mit der endgültigen Länge anlegen. Ein Null-Punkte-Item sofort nach
        // dem Einfügen zu verbreitern zwingt AppKit während seines eigenen
        // Menüleisten-Layouts in einen zweiten Layout-Durchgang.
        let item = makeStatusItem(length)
        item.button?.identifier = NSUserInterfaceItemIdentifier("Headroom.\(name)")
        return item
    }

    private func removeItem(_ item: NSStatusItem) {
        lastChurn = Date()
        NSStatusBar.system.removeStatusItem(item)
    }

    private func setItem(_ item: NSStatusItem, visible: Bool) {
        guard item.isVisible != visible else { return }
        lastChurn = Date()
        item.isVisible = visible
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

    init(model: MonitorModel,
         makeStatusItem: @escaping @MainActor (CGFloat) -> NSStatusItem = {
             NSStatusBar.system.statusItem(withLength: $0)
         },
         isBoardWindowOnActiveSpace: @escaping @MainActor (NSWindow) -> Bool = { $0.isOnActiveSpace }) {
        self.model = model
        self.makeStatusItem = makeStatusItem
        self.isBoardWindowOnActiveSpace = isBoardWindowOnActiveSpace
        super.init()
    }

    /// Die Zellen der Punkte von links nach rechts. Im Stil „zwei Punkte" teilen sich
    /// CPU und GPU eine Zelle; im Stil „drei Punkte" gilt die Reihenfolge des Fensters.
    /// Punkte, Klickzonen und Pfeil lesen alle diese eine Stelle, damit nichts doppelt
    /// festgelegt ist.
    private var dotCells: [[Metric]] {
        DotLayout.cells(style: model.dotStyle, order: model.metricOrder, visible: model.visibleDots)
    }

    // MARK: Aufbau

    func install() {
        // Fern zuerst, rechts nach links; jedes Item bekommt einen eigenen AppKit-Durchgang.
        for (offset, slot) in RemoteSlots.creationOrder.enumerated() {
            let installRemote: @MainActor @Sendable () -> Void = { [weak self] in
                guard let self else { return }
                let item = self.makeItem(named: "remote.\(slot)")
                self.setItem(item, visible: false)
                item.button?.target = self
                item.button?.action = #selector(self.remoteClicked(_:))
                item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
                self.remoteItems.append(item)
                // Erst im nächsten AppKit-Durchgang zeichnen, damit Bild und Breite
                // während der Item-Anlage keine Layout-Rekursion auslösen.
                DispatchQueue.main.async { [weak self] in self?.redrawRemoteItems() }
            }
            if offset == 0 { installRemote() }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + Double(offset) * 0.35, execute: installRemote) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) { [weak self] in
            guard let self else { return }
            self.batteryItemInstallationAllowed = true
            self.rebuildBatteryItem()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            guard let self else { return }
            self.temperatureItemInstallationAllowed = true
            self.rebuildTemperatureItem()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.75) { [weak self] in
            guard let self else { return }
            self.wattsItemInstallationAllowed = true
            self.rebuildWattsItem()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.1) { [weak self] in
            self?.rebuildItem()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.45) { [weak self] in
            guard let self else { return }
            self.aiItemInstallationAllowed = true
            self.rebuildAIItem()
        }

        // Veröffentlichungen laufen vor willSet; erst danach den gemeinsamen Stand lesen.
        model.$remoteStates.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.redrawRemoteItems() }
        }.store(in: &watchers)
        model.$remoteHosts.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.redrawRemoteItems() }
        }.store(in: &watchers)
        model.$remoteItemsYielded.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.redrawRemoteItems() }
        }.store(in: &watchers)

        // Farben: nur der Zustand der Menüleiste, nicht das Modell.
        model.menuBar.$steps
            .dropFirst() // der Aufbau oben hat den aktuellen Wert bereits gezeichnet
            .sink { [weak self] steps in self?.redraw(steps: steps) }
            .store(in: &watchers)

        // Hover-Text und Bedienungshilfe: die Einzelwerte, die ein Punkt allein nicht nennt.
        model.menuBar.$dotsTooltip
            .dropFirst()
            .sink { [weak self] text in self?.applyDotsTooltip(text) }
            .store(in: &watchers)

        // Sichtbarkeit der Punkte: ändert die Breite, also wird das Item neu gebaut.
        model.$visibleDots
            .dropFirst()
            .sink { [weak self] _ in
                // Erst nach dem Durchlauf, sonst liest `dotCells` noch den alten
                // Stand — die Veröffentlichung läuft `willSet`, nicht `didSet`.
                DispatchQueue.main.async {
                    self?.rebuildItem()
                    self?.invalidateRemoteCells()
                }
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
                    self.redraw(steps: self.model.menuBar.steps)
                    self.invalidateRemoteCells()
                    TransientPanel.shared.updateArrow(
                        anchorScreenX: self.anchorScreenX(for: self.model.metric)
                    )
                }
            }
            .store(in: &watchers)

        // Der Stil ändert Zahl und Breite der Zellen: das Item wird neu gebaut, und der
        // Pfeil folgt der Zelle, in der die gezeigte Ansicht jetzt steht.
        model.$dotStyle
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.rebuildItem()
                    self.invalidateRemoteCells()
                    TransientPanel.shared.updateArrow(
                        anchorScreenX: self.anchorScreenX(for: self.model.metric)
                    )
                }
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

        model.$showAIItem
            .dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.rebuildAIItem() } }
            .store(in: &watchers)

        model.menuBar.$aiWorking
            .dropFirst()
            .sink { [weak self] working in self?.redrawAI(working) }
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
        // Beim Start erst nach AppKits eigener Wiederherstellung der gespeicherten
        // Status-Item-Positionen und der Churn-Sperre lesen. Verzögerte Main-Queue-
        // Blöcke setzen lastChurn erst bei ihrer Ausführung; feste Startzeiten bieten
        // deshalb keine sichere Reserve. Bis lastChurn + 5,1 s neu planen, höchstens
        // dreimal prüfen, damit anhaltender Churn keine endlosen Versuche erzeugt.
        // Fensterrahmen während des Layouts abzufragen kann einen verschachtelten
        // Layout-Durchgang auslösen.
        @MainActor func adoptAtStartup(_ controller: MenuBarController, attempt: Int) {
            let delay = controller.lastChurn.addingTimeInterval(5.1).timeIntervalSinceNow
            guard delay <= 0 else {
                guard attempt < 3 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak controller] in
                    guard let controller else { return }
                    adoptAtStartup(controller, attempt: attempt + 1)
                }
                return
            }
            controller.scheduleAdopt()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 7.25) { [weak self] in
            guard let self else { return }
            adoptAtStartup(self, attempt: 1)
        }

        // **Wachhund für das Punkte-Item.** Es ist der einzige Weg ins Programm; ist es
        // weg, ist Headroom nur noch über einen Neustart erreichbar. Alle dreißig
        // Sekunden wird nachgesehen: fehlt das Item, wird es neu angelegt. Ist es da,
        // aber ohne Breite, hat macOS es versteckt — dafür ist in der Leiste kein Platz
        // mehr, und dann hilft kein Neuanlegen, sondern nur die Wahrheit im Fenster.
        watchdog = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            // Erst binden, dann übergeben: `self?` im nebenläufigen Task ist unter
            // Swift 5.x ein Fehler (dieselbe Falle wie a344d47).
            guard let self else { return }
            Task { @MainActor in self.checkDotsItem() }
        }
        watchdog?.tolerance = 5
    }

    private func checkDotsItem() {
        let cells = dotCells
        guard !cells.isEmpty else {
            note("Punkte: keine aktive Zelle — genau hier würde das Item entfernt")
            return
        }
        guard let item = dotsItem else {
            note("Punkte: Item war weg, wird neu angelegt")
            rebuildItem()
            return
        }

        // **Eine ausgeblendete Menüleiste ist keine volle.** Im Vollbild oder mit
        // automatisch verborgener Leiste parkt macOS die Status-Fenster oberhalb des
        // Bildschirms. Die frühere Prüfung „liegt auf keinem Bildschirm" hielt das für
        // Platzmangel: falscher Hinweis in den Einstellungen und ein Neuaufbau alle zwei
        // Minuten, gemessen 78-mal an einem Vormittag. Solange die Leiste nicht zu sehen
        // ist, gibt es nichts zu prüfen.
        guard NSMenu.menuBarVisible() else { return }

        let window = item.button?.window
        let width = window?.frame.width ?? 0
        let x = window?.frame.minX ?? -1
        // Zwei Arten, weg zu sein: kein Fenster mehr oder keine Breite mehr. Waagerecht
        // außerhalb jedes Bildschirms zählt als dritte — senkrecht nicht, siehe oben.
        let onScreen = window.map { frame in
            NSScreen.screens.contains {
                frame.frame.maxX > $0.frame.minX && frame.frame.minX < $0.frame.maxX
            }
        } ?? false
        let hidden = window == nil || width < 1 || !onScreen
        if hidden != model.dotsHidden { model.dotsHidden = hidden }
        if !hidden { healedThisEpisode = false }

        // Nur bei Auffälligkeit oder alle zehn Runden schreiben — sonst wächst die Datei
        // um nichts.
        rounds += 1
        if hidden || rounds % 10 == 0 {
            note("""
                Punkte: Breite \(Int(width)), x \(Int(x)), Länge \(Int(item.length)), \
                Zellen \(cells.count), sichtbar \(item.isVisible), \
                Leistenhöhe \(Int(NSStatusBar.system.thickness)), \
                Bildschirme \(NSScreen.screens.count)\(hidden ? "  ← VERSTECKT" : "")
                """)
        }
        guard hidden else { return }
        if !model.remoteItemsYielded && remoteItems.contains(where: { $0.isVisible }) {
            for item in remoteItems { setItem(item, visible: false) }
            model.remoteItemsYielded = true
            note("Punkte: versteckt — Fern-Items weichen")
            return
        }

        // Neu anlegen hilft gegen einen Aussetzer, nicht gegen Platzmangel — also
        // **einmal** je Episode, nicht alle zwei Minuten aufs Neue.
        guard !healedThisEpisode else { return }
        healedThisEpisode = true
        note("Punkte: versteckt — Item wird neu angelegt")
        removeItem(item)
        dotsItem = nil
        rebuildItem()
    }

    private var rounds = 0
    private var healedThisEpisode = false

    private func isStatusWindow(_ window: NSWindow) -> Bool {
        ([dotsItem, wattsItem, temperatureItem, batteryItem, aiItem] + remoteItems.map { Optional($0) })
            .contains { $0?.isVisible == true && $0?.button?.window === window }
    }

    private func rebuildItem() {
        let cells = dotCells
        note("Punkte neu aufgebaut: \(cells.map { $0.map(\.rawValue).joined(separator: "+") }.joined(separator: ","))")
        guard !cells.isEmpty else {
            // Kann über die Einstellungen nicht eintreten — der letzte Schalter ist
            // dort gesperrt. Hier trotzdem abgefangen: ein Programm, das nur in der
            // Menüleiste lebt, darf sich nicht selbst unerreichbar machen.
            if let item = dotsItem { removeItem(item) }
            dotsItem = nil
            return
        }

        let length = StatusDot.cellWidth * CGFloat(cells.count)
        let item = dotsItem ?? makeItem(named: "dots", length: length)
        if item.length != length { item.length = length }
        item.button?.target = self
        item.button?.action = #selector(itemClicked)
        // Auf `mouseUp` statt `mouseDown`, weil die Klickzone aus der Mausposition des
        // Ereignisses kommt — und weil der Rechtsklick sonst nie ankäme.
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        dotsItem = item
        redraw(steps: model.menuBar.steps)
        applyDotsTooltip(model.menuBar.dotsTooltip)
    }

    private func redraw(steps: DotSteps) {
        guard let button = dotsItem?.button else { return }
        // Im Stil „two“ wechseln cpu/gpu die Stufe, ohne dass sich die Rechenzelle ändert;
        // der Cache liefert dann dasselbe Objekt, und es wird nichts neu gezeichnet.
        let image = StatusDot.image(for: dotCells.map { step(of: $0, in: steps) })
        if button.image !== image { button.image = image }
    }

    /// Die Farbstufe einer Zelle: die Rechenzelle zeigt den Engpass aus CPU und GPU.
    private func step(of cell: [Metric], in steps: DotSteps) -> Int? {
        if cell == [.ram] { return steps.ram }
        if cell == [.cpu] { return steps.cpu }
        if cell == [.gpu] { return steps.gpu }
        return steps.compute
    }

    private func applyDotsTooltip(_ text: String) {
        guard let button = dotsItem?.button else { return }
        if button.toolTip != text { button.toolTip = text }
        let label = "Headroom — " + text.replacingOccurrences(of: "\n", with: ", ")
        if button.accessibilityLabel() != label { button.setAccessibilityLabel(label) }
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
        if item.length != image.size.width { item.length = image.size.width }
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
        if item.length != image.size.width { item.length = image.size.width }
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
        if item.length != image.size.width { item.length = image.size.width }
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

    // MARK: AI-Item

    private func rebuildAIItem() {
        // Immer anlegen, auch bei ausgeschaltetem Item (dann unsichtbar): ein später
        // entstehendes Item stünde sonst an einer anderen Stelle der Leiste.
        if aiItem == nil {
            let item = makeItem(named: "ai", length: AIItemImage.image(model.menuBar.aiWorking).size.width)
            item.button?.target = self
            item.button?.action = #selector(aiClicked)
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            aiItem = item
        }
        redrawAI(model.menuBar.aiWorking)
    }

    private func redrawAI(_ working: AIWorking?) {
        guard aiItemInstallationAllowed || aiItem != nil else { return }
        guard let item = aiItem, let button = item.button else { return }
        AIItemImage.apply(working, to: item)
        setItem(item, visible: model.showAIItem)
        let text = AIItemImage.tooltip(working)
        button.setAccessibilityLabel("Headroom — \(text)")
        button.toolTip = text
    }

    @objc private func aiClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu(on: aiItem)
            return
        }
        switch FloatingWindow.agentsBoard.toggleDetachedBoardFromMenuBar(
            model: model, isOnActiveSpace: isBoardWindowOnActiveSpace
        ) {
        case .toggled:
            adoptMenuBarArrangement()
        case .onAnotherSpace:
            select(metric: .agents, forceAgentsBubble: true)
        case .noDetachedBoard:
            select(metric: .agents)
        }
    }

    private func boardIsOnAnotherSpace(probingMenuHiddenBoard: Bool) -> Bool {
        let board = FloatingWindow.agentsBoard
        if probingMenuHiddenBoard,
           let isOnActiveSpace = board.menuHiddenBoardIsOnActiveSpace(isBoardWindowOnActiveSpace) {
            return !isOnActiveSpace
        }
        guard let window = board.window, board.isOpen || BoardPlacement.isPinned(.standard) else { return false }
        return !isBoardWindowOnActiveSpace(window)
    }

    func isAIStatusItemWindow(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return aiItem?.button?.window === window
    }

    // MARK: Fern-Items

    private func invalidateRemoteCells() {
        lastDrawKey = Array(repeating: nil, count: RemoteSlots.count)
        redrawRemoteItems()
    }

    private var remoteMenuHosts: [String] {
        let countersOnly = Set(UserDefaults.standard.stringArray(forKey: "agentCounterOnlyHosts") ?? [])
        return model.remoteHosts.filter { !countersOnly.contains($0) }
    }

    private func redrawRemoteItems() {
        guard !model.remoteItemsYielded else { return }
        let assignment = RemoteSlots.assignment(enabled: remoteMenuHosts)
        let cells = dotCells
        for (slot, item) in zip(RemoteSlots.creationOrder, remoteItems) {
            guard let alias = assignment[slot] else {
                setItem(item, visible: false)
                continue
            }
            let state = model.remoteStates.first { $0.alias == alias } ?? RemoteHostState(alias: alias)
            guard let button = item.button else { continue }
            let key = RemoteMenuBar.drawKey(cells: cells, state: state)
            if lastDrawKey[slot] != key {
                let image = RemoteMenuBar.image(cells: cells, state: state)
                button.image = image
                if item.length != image.size.width { item.length = image.size.width }
                lastDrawKey[slot] = key
            }
            let text = RemoteMenuBar.tooltip(state)
            if button.toolTip != text { button.toolTip = text }
            if button.accessibilityLabel() != text { button.setAccessibilityLabel(text) }
            setItem(item, visible: !model.remoteItemsYielded)
        }
    }

    @objc private func remoteClicked(_ sender: NSStatusBarButton) {
        guard let (slot, item) = zip(RemoteSlots.creationOrder, remoteItems).first(where: { $0.1.button === sender }),
              let alias = RemoteSlots.assignment(enabled: remoteMenuHosts)[slot] else { return }
        if NSApp.currentEvent?.type == .rightMouseUp
            || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu(on: item)
            return
        }
        selectRemoteHost(alias, from: sender)
    }

    func selectRemoteHost(_ alias: String, from button: NSStatusBarButton) {
        model.agentsTab = AgentsLayout.storageKey(.host(alias))
        select(metric: .agents, from: button)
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
        let cells = dotCells
        guard let event, !cells.isEmpty else { return model.metric }
        let x = button.convert(event.locationInWindow, from: nil).x
        let index = min(max(Int(x / StatusDot.cellWidth), 0), cells.count - 1)
        let load = model.menuBarComputeLoad
        return DotLayout.metric(
            forCell: cells[index],
            current: model.metric,
            panelOpen: FloatingWindow.shared.isOpen || TransientPanel.shared.isOpen,
            cpu: load.cpu,
            gpu: load.gpu
        )
    }

    /// Die Verhaltensmatrix aus dem Konzept, an einer Stelle.
    ///
    /// Der gemeinsame Nenner: derselbe Punkt noch einmal schließt, ein anderer Punkt
    /// wechselt nur die Ansicht. Bei einem Fern-Item auf einem anderen Space
    /// wird die KI-Blase am angeklickten Item geöffnet.
    func select(metric: Metric, from remoteButton: NSStatusBarButton? = nil, forceAgentsBubble: Bool = false) {
        // Zweiter Weg neben der Fensterbewegung: spätestens wenn die Segmente sichtbar
        // werden, stehen sie wie die Symbole darüber. Hat sich nichts verschoben, tut
        // das hier nichts — eine von Hand gezogene Reihenfolge überlebt es also.
        adoptMenuBarArrangement()

        let useAgentsBubble = metric == .agents
            && (forceAgentsBubble || boardIsOnAnotherSpace(probingMenuHiddenBoard: remoteButton != nil))
        let button = useAgentsBubble ? remoteButton : nil
        let bubble = TransientPanel.shared
        let surface = FloatingWindow.shared
        if useAgentsBubble {
            if surface.isOpen { surface.close() }
        } else if metric == .agents, FloatingWindow.agentsBoard.isOpen {
            FloatingWindow.agentsBoard.bringToFront()
            return
        } else if surface.isOpen {
            if model.metric == metric { surface.close() } else { model.metric = metric }
            return
        }
        if bubble.isOpen {
            if let button {
                if remoteBubbleButton === button, remoteBubbleWindow === bubble.window,
                   model.metric == metric, model.page == .main { return }
                // Neu platzieren und das neue Status-Item hervorheben, auch auf einem anderen Display.
                bubble.close()
            } else {
                remoteBubbleButton = nil
                remoteBubbleWindow = nil
                if model.metric == metric, !useAgentsBubble || model.page == .main {
                    bubble.close()
                } else {
                    model.metric = metric
                    if useAgentsBubble { model.page = .main }
                }
                return
            }
        }
        model.metric = metric
        if useAgentsBubble { model.page = .main }
        bubble.open(
            model: model,
            from: button ?? (itemFor(metric) ?? dotsItem)?.button,
            anchorScreenX: button.flatMap(statusButtonMidX) ?? anchorScreenX(for: metric)
        )
        remoteBubbleButton = button
        remoteBubbleWindow = button == nil ? nil : bubble.window
    }

    func returnAgentsToPopover() {
        FloatingWindow.shared.close()
        model.metric = .agents
        model.page = .main
        TransientPanel.shared.open(
            model: model,
            from: (itemFor(.agents) ?? dotsItem)?.button,
            anchorScreenX: anchorScreenX(for: .agents)
        )
        TransientPanel.shared.window?.makeKeyAndOrderFront(nil)
        FloatingWindow.dockAgentsBoard()
    }

    func openBubbleFromBoard(page: Page) {
        if TransientPanel.shared.isOpen || FloatingWindow.shared.isOpen {
            model.page = page
            return
        }
        if model.metric == .agents { model.metric = .ram }
        model.page = page
        TransientPanel.shared.open(
            model: model,
            from: dotsItem?.button,
            anchorScreenX: anchorScreenX(for: model.metric)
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
        if metric == .agents, let remoteBubbleWindow, remoteBubbleWindow === TransientPanel.shared.window,
           let remoteBubbleButton {
            return statusButtonMidX(remoteBubbleButton)
        }
        // Jede der beiden Energie-Ansichten hat ihr eigenes Item — deshalb weiß der
        // Pfeil ohne Zutun, wohin er zeigt.
        if let item = itemFor(metric) {
            guard item.isVisible, let button = item.button else { return nil }
            return statusButtonMidX(button)
        }
        guard let button = dotsItem?.button, let window = button.window,
              let index = DotLayout.cellIndex(of: metric, in: dotCells)
        else { return nil }

        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        return frame.minX + StatusDot.cellWidth * (CGFloat(index) + 0.5)
    }

    private func statusButtonMidX(_ button: NSStatusBarButton) -> CGFloat? {
        button.window?.convertToScreen(button.convert(button.bounds, to: nil)).midX
    }

    // MARK: Die Anordnung der Items übernehmen

    /// Die Items von links nach rechts, jeweils mit den Ansichten, für die sie stehen.
    ///
    /// Ein Block ist **ein Item**. Die drei Punkte teilen sich eines und wandern nur
    /// gemeinsam; hier vertritt `ram` sie, egal welcher Punkt gerade vorne steht.
    private func itemBlocks() -> [(representative: Metric, metrics: [Metric])] {
        func midX(of item: NSStatusItem?) -> CGFloat? {
            // Ein ausgeblendetes Item ist für die Anordnung nicht da — sein Fenster
            // meldet eine alte Lage, und damit vertauschten sich Segmente von selbst.
            guard item?.isVisible == true,
                  let button = item?.button, let window = button.window else { return nil }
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
        case .agents: return aiItem
        case .ram, .cpu, .gpu: return nil
        }
    }

    /// Ausweichanker für das angeheftete Fenster: der ganze Knopf.
    var itemFrame: NSRect? {
        guard let button = dotsItem?.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }
}
