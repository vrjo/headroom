import AppKit
import ServiceManagement
import ChargeLimitShared

/// Headroom Mini: ein einziges Menüleisten-Item mit zwei Zahlen — oben, was das
/// Netzteil liefert, unten, was das System aufnimmt — und ein schlichtes Menü für das
/// Ladelimit.
///
/// ## Was hier weggelassen ist, damit es leicht bleibt
///
/// - **Kein SwiftUI, kein Combine.** Allein das Laden von SwiftUI kostet ein
///   Menüleisten-Programm mehrere Megabyte; ein `NSMenu` braucht nichts davon.
/// - **Kein Fenster, keine Verläufe, keine Prozesslisten, kein `top`.**
/// - **Ein Takt von zwei Sekunden** statt einer, mit Toleranz, damit macOS ihn mit
///   anderen Weckern bündeln kann — und **kein Takt**, solange der Bildschirm schläft.
/// - **Neu gezeichnet wird nur bei geänderter Zahl** (siehe `settle`).
/// - Ladestand und Helfer werden **nur beim Öffnen des Menüs** gefragt.
@main
@MainActor
final class MiniApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// Hält den Delegaten: `NSApplication.delegate` ist schwach.
    private static var shared: MiniApp?

    static func main() {
        let app = NSApplication.shared
        let delegate = MiniApp()
        shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    /// Sekunden zwischen zwei Messungen. Zwei SMC-Lesevorgänge kosten zusammen etwa
    /// 0,6 ms; bei zwei Sekunden ist das im Mittel weniger als 0,03 % eines Kerns.
    private static let interval: TimeInterval = 2

    // `lazy`: entstehen beim ersten Zugriff in `applicationDidFinishLaunching`, also
    // sicher auf dem Hauptfaden und erst, wenn `NSApplication` steht.
    private lazy var item = NSStatusBar.system.statusItem(withLength: 0)
    private lazy var menu = NSMenu()
    private lazy var helper = ChargeHelper()
    private let power = PowerReader()
    private var timer: Timer?
    private var systemHold = Hold()
    private var dcInHold = Hold()
    private var shown: WattsReadout?
    private var drawnOnce = false
    private var menuOpen = false

    private static let loginKey = "launchAtLogin"

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Nur eine Instanz: die neue gewinnt. Gleiche Begründung wie in Headroom.
        let mine = ProcessInfo.processInfo.processIdentifier
        for other in NSRunningApplication.runningApplications(
            withBundleIdentifier: Bundle.main.bundleIdentifier ?? "com.headroom.mini"
        ) where other.processIdentifier != mine {
            other.terminate()
        }

        // Ohne Namen merkt sich macOS die Stelle des Items nicht.
        item.autosaveName = "HeadroomMini.watts"
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu

        helper.onChange = { [weak self] in
            guard let self, self.menuOpen else { return }
            self.rebuildMenu()
        }

        applyLaunchAtLogin()
        tick()
        startTimer()

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification] {
            center.addObserver(self, selector: #selector(pause), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification] {
            center.addObserver(self, selector: #selector(resume), name: name, object: nil)
        }
    }

    // MARK: Takt

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.interval, target: self, selector: #selector(tick),
                          userInfo: nil, repeats: true)
        timer.tolerance = Self.interval / 4
        // `.common`, damit die Zahl auch bei offenem Menü weiterläuft.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func pause() {
        timer?.invalidate()
        timer = nil
    }

    @objc private func resume() {
        tick()
        startTimer()
    }

    @objc private func tick() {
        let reading = power.read()
        guard let system = systemHold.update(reading.systemTotal) else {
            draw(nil)
            return
        }
        let dcIn = dcInHold.update(reading.dcIn) ?? 0
        draw(WattsReadout(
            dcIn: settle(dcIn, shown: shown?.dcIn),
            systemTotal: settle(system, shown: shown?.systemTotal)
        ))
    }

    private func draw(_ readout: WattsReadout?) {
        guard !drawnOnce || readout != shown else { return }
        drawnOnce = true
        shown = readout
        guard let button = item.button else { return }

        // **Das Item bleibt immer stehen**, auch ohne Messwert: es ist der einzige Weg
        // ins Menü — und damit zum Ladelimit und zum Beenden.
        let image = readout.map { WattsImage.make(top: "\($0.dcIn)W", bottom: "\($0.systemTotal)W") }
            ?? WattsImage.make(top: "–W", bottom: "–W")
        button.image = image
        item.length = image.size.width
        button.setAccessibilityLabel(readout.map {
            "Headroom Mini — \($0.dcIn) watt in, \($0.systemTotal) watt system"
        } ?? "Headroom Mini — no power reading")
    }

    // MARK: Menü

    func menuWillOpen(_ menu: NSMenu) {
        menuOpen = true
        rebuildMenu()
        helper.refresh()
    }

    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let battery = Battery.read()

        if battery.available {
            menu.addItem(info("Battery \(battery.charge) % — \(battery.stateText)"))
        }
        if let shown {
            menu.addItem(info("Adapter \(shown.dcIn) W · System \(shown.systemTotal) W"))
        }
        menu.addItem(.separator())
        addChargeLimit(battery: battery)
        menu.addItem(.separator())

        let login = action("Open at Login", #selector(toggleLogin))
        login.state = UserDefaults.standard.bool(forKey: Self.loginKey) ? .on : .off
        menu.addItem(login)
        // Selten gebraucht, deshalb nur mit gedrückter Wahltaste sichtbar.
        if helper.isInstalled, NSEvent.modifierFlags.contains(.option) {
            menu.addItem(action("Remove Charge Helper…", #selector(removeHelper)))
        }
        menu.addItem(action("Quit Headroom Mini", #selector(quit), key: "q"))
    }

    private func addChargeLimit(battery: Battery) {
        guard helper.isInstalled else {
            menu.addItem(action("Set Up Charge Limit…", #selector(installHelper)))
            menu.addItem(info(helper.problem ?? "Installs a small helper once — asks for your password."))
            return
        }
        guard helper.answered else {
            if let problem = helper.problem {
                menu.addItem(info(problem))
                menu.addItem(action("Update Charge Helper…", #selector(installHelper)))
            } else {
                menu.addItem(info("Charge limit — asking the helper…"))
            }
            return
        }

        let state = helper.state
        // Läuft ein älterer Helfer, als Mini mitbringt, wird das Angebot zuerst
        // gezeigt: ein neuerer kann, was dem alten fehlt — seit Fassung 8 etwa das
        // Ladegatter älterer Firmware (M1–M3).
        if state.version < ChargeLimit.protocolVersion {
            menu.addItem(action("Update Charge Helper…", #selector(installHelper)))
        }
        guard state.supported else {
            menu.addItem(info("No known charge gate on this Mac."))
            if helper.searching {
                menu.addItem(info("Searching… keep it plugged in (up to 10 min)."))
            } else if state.version >= ChargeLimit.protocolVersion {
                menu.addItem(action("Search for Charge Gate (plugged in, charging)", #selector(searchGate)))
            }
            if let summary = ChargeHelper.searchSummary() {
                menu.addItem(info(summary))
            }
            return
        }

        let toggle = action("Limit Charging", #selector(toggleLimit))
        toggle.state = state.enabled ? .on : .off
        menu.addItem(toggle)

        let limits = NSMenuItem(title: "Stop at \(state.limit) %", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        var values = Array(stride(from: ChargeLimit.minimumLimit, through: ChargeLimit.maximumLimit, by: 5))
        if !values.contains(state.limit) { values.append(state.limit); values.sort() }
        for value in values {
            let entry = action("\(value) %", #selector(pickLimit(_:)))
            entry.tag = value
            entry.state = value == state.limit ? .on : .off
            submenu.addItem(entry)
        }
        limits.submenu = submenu
        menu.addItem(limits)
        menu.addItem(info(limitNote(state, battery: battery)))

        if state.fullChargeInterrupted {
            menu.addItem(info("Unplugged before full — the next charge stops at \(state.limit) % again."))
        }
        if state.enabled {
            let full = action("Charge to Full Once", #selector(toggleFullCharge))
            full.state = state.fullChargeOverride ? .on : .off
            menu.addItem(full)
        }
        if !state.proven {
            menu.addItem(info(state.faultCode == 2
                ? "The stop command had no effect when last measured."
                : "Not proven on this Mac yet."))
            let check = action(helper.checking ? "Checking… (up to 20 s)" : "Check Now (plugged in, charging)",
                               #selector(checkGate))
            check.isEnabled = !helper.checking
            menu.addItem(check)
        }
        if let problem = helper.problem {
            menu.addItem(info(problem))
        }
    }

    /// Ein Satz, der sagt, was die Regel gerade tut — die Kurzform von `limitNote` in
    /// Headroom.
    private func limitNote(_ state: ChargeLimitState, battery: Battery) -> String {
        let limit = state.limit
        guard state.enabled else { return "Off — the Mac charges to 100 % as usual." }
        if state.fullChargeOverride { return "Charging to full once — then \(limit) % again." }
        if battery.charge > limit { return "Above \(limit) % — not charging; it falls only through use." }
        if state.paused { return "Holding at \(limit) %." }
        if battery.charging { return "Charging to \(limit) %." }
        if battery.onAC { return "Plugged in, not charging." }
        return "On battery — charging stops at \(limit) % once plugged in."
    }

    private func info(_ title: String) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        entry.isEnabled = false
        return entry
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        entry.target = self
        return entry
    }

    // MARK: Aktionen

    @objc private func installHelper() { helper.install() }
    @objc private func removeHelper() { helper.remove() }
    @objc private func toggleLimit() { helper.setEnabled(!helper.state.enabled) }
    @objc private func pickLimit(_ sender: NSMenuItem) { helper.setLimit(sender.tag) }
    @objc private func toggleFullCharge() { helper.setFullChargeOverride(!helper.state.fullChargeOverride) }
    @objc private func checkGate() { helper.verifyGate() }
    @objc private func searchGate() { helper.searchGate() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleLogin() {
        let wish = !UserDefaults.standard.bool(forKey: Self.loginKey)
        UserDefaults.standard.set(wish, forKey: Self.loginKey)
        applyLaunchAtLogin()
    }

    /// **Der Wunsch ist gespeichert, nicht der Zustand** — und wird bei jedem Start
    /// erneut angewandt. Eine einmal abgelehnte Anmeldung bleibt so nicht für immer aus
    /// (die Lehre aus Headroom, Commit „One Headroom, and it starts with the Mac").
    private func applyLaunchAtLogin() {
        let wish = UserDefaults.standard.bool(forKey: Self.loginKey)
        do {
            if wish {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            }
        } catch {
            NSLog("Headroom Mini: Autostart nicht anzumelden: \(error.localizedDescription)")
        }
    }
}
