import SwiftUI
import AppKit
import Combine
import HeadroomQueryCore

@main
struct HeadroomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Keine eigene Szene: Menüleisten-Symbol und Fenster verwaltet der Delegat.
        // `MenuBarExtra` wäre kürzer, gibt aber das Klickverhalten nicht heraus — und
        // genau das wird gebraucht, damit ein Klick bei angehefteten Fenster schließt,
        // statt ein zweites zu öffnen.
        Settings { EmptyView() }
            // ⌘, öffnete sonst SwiftUIs leeres 900×450-Fenster „Headroom Settings“ und
            // schloss dabei die Blase. Jetzt führt es auf die eigene Einstellungsseite.
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { MonitorModel.shared.page = .settings }
                        .keyboardShortcut(",")
                }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Die Menüleiste gehört dem Controller. Der Delegat startet nur.
    private(set) static var menuBar: MenuBarController?
    /// Abfrage-Socket (M-C1). Nur vom Hauptfaden gestartet und gestoppt; sein `respond` kennt nur `QueryState`.
    private(set) static var queryServer: QueryServer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // **Nur eine Instanz, die neue gewinnt.** macOS verhindert Doppelstarts nur für
        // dasselbe Bundle am selben Ort. Liegt das Programm zweimal auf der Platte —
        // Arbeitskopie im Projektordner, installierte Kopie in /Applications —, laufen
        // beide nebeneinander: zwei Punktereihen, zwei Messungen, doppelte Anzeigen.
        // Die ältere Instanz wird gebeten zu gehen; sie sichert dabei ihren Verlauf
        // selbst, denn sie geht durch ihren regulären Beenden-Pfad.
        //
        // **Nur ältere Instanzen**, und erst weiter, wenn sie fort sind. Vorher lud die
        // neue ihren Verlauf, während die alte noch sicherte — und überschrieb dann
        // deren letzte Minuten. Zwei fast gleichzeitig gestartete Kopien beendeten
        // sich außerdem gegenseitig; mit dem Startzeitpunkt als Regel bleibt eine.
        let mine = NSRunningApplication.current
        let older = NSRunningApplication.runningApplications(
            withBundleIdentifier: Bundle.main.bundleIdentifier ?? "com.headroom.app"
        ).filter { other in
            other.processIdentifier != mine.processIdentifier
                && (other.launchDate ?? .distantPast) <= (mine.launchDate ?? .distantFuture)
        }
        for other in older { other.terminate() }
        let deadline = Date().addingTimeInterval(2)
        while older.contains(where: { !$0.isTerminated }), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }

        // Reines Menüleisten-Programm: kein Dock-Symbol, kein Programmmenü.
        NSApp.setActivationPolicy(.accessory)

        let model = MonitorModel.shared
        let controller = MenuBarController(model: model)
        Self.menuBar = controller

        // Erst hier: die Wartezeit auf ältere Instanzen ist vorbei, ihr Socket ist freigegeben.
        Self.startQueryServer(state: model.queryState)

        // Erst außerhalb des laufenden Start-/Layout-Durchgangs in die Systemleiste
        // eingreifen. AppKit baut an dieser Stelle selbst seine Fensterhierarchie auf;
        // ein mehrzeiliges Statusbild darin anzulegen löste einen verschachtelten
        // `layoutSubtreeIfNeeded`-Durchgang aus. Ein Hauptschleifen-Takt später ist
        // derselbe sichtbare Start, aber eine saubere Layout-Grenze.
        DispatchQueue.main.async {
            controller.install()
            if model.showAIItem, BoardPlacement.isPinned(.standard) {
                FloatingWindow.agentsBoard.open(model: model)
            }

            // Der Pfeil folgt **immer** `model.metric` — gleich ob der Wechsel aus der
            // Menüleiste kam oder aus dem Schalter im Fenster. Ein Beobachter statt zwei
            // getrennter Wege; sonst driften die beiden Pfade früher oder später
            // auseinander.
            TransientPanel.shared.followMetric(of: model) { [weak controller] metric in
                controller?.anchorScreenX(for: metric)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Auch Abmelden, System-Neustart und das Beenden einer doppelten Instanz gehen
        // durch diesen Pfad. Nur der sichtbare Quit-Knopf abzudecken ließ dort die
        // jüngsten Verlaufsdaten liegen.
        MonitorModel.shared.flushPersistence()
        // Nach dem Sichern: `stop()` entfernt nur den eigenen Socket.
        Self.queryServer?.stop()
        MonitorModel.shared.remote.shutdown()
    }

    /// Öffnet den Socket für `headroom-query`. Hält ihn eine ältere Instanz noch, versucht es der Start bis zu
    /// sechsmal im Abstand von 2 s erneut (Hauptfaden; Fenster ≈ 10 s, die alte Instanz braucht beim Beenden
    /// Sichern plus bis zu `serverDeadline` + 0,5 s). Der Server fasst nur `QueryState` an, nie das Modell.
    private static func startQueryServer(state: QueryState, attempt: Int = 1) {
        let server = queryServer ?? QueryServer(socketPath: QueryPaths.defaultSocket(),
                                                respond: { state.response(for: $0) })
        queryServer = server
        let result = server.start()
        NSLog("Headroom query socket: %@", "\(result)")
        if result == .otherServerRunning, attempt < 6 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                startQueryServer(state: state, attempt: attempt + 1)
            }
        }
    }
}

extension PressureLevel {
    var color: Color {
        switch self {
        case .normal: return .green
        case .warning: return .yellow
        case .critical: return .red
        }
    }

    /// Die Ampelfarbe für die **Menüleiste** — dynamisch, weil die Leiste hell oder
    /// dunkel sein kann (auf macOS 26 je nach Hintergrundbild sogar wechselnd). Die
    /// Pastelltöne des dunklen Fensters waren auf heller Leiste kaum zu lesen; dort
    /// stehen sattere Töne derselben drei Farben.
    var nsColor: NSColor {
        let dark: NSColor
        let light: NSColor
        switch self {
        case .normal:
            dark = NSColor(red: 0.36, green: 0.94, blue: 0.74, alpha: 1)
            light = NSColor(red: 0.05, green: 0.58, blue: 0.40, alpha: 1)
        case .warning:
            dark = NSColor(red: 0.99, green: 0.80, blue: 0.36, alpha: 1)
            light = NSColor(red: 0.80, green: 0.50, blue: 0.00, alpha: 1)
        case .critical:
            dark = NSColor(red: 1.00, green: 0.45, blue: 0.48, alpha: 1)
            light = NSColor(red: 0.84, green: 0.16, blue: 0.20, alpha: 1)
        }
        return NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark])
            return match == .darkAqua || match == .vibrantDark ? dark : light
        }
    }
}
