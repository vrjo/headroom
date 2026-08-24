import SwiftUI
import AppKit
import Combine

@main
struct HeadroomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Keine eigene Szene: Menüleisten-Symbol und Fenster verwaltet der Delegat.
        // `MenuBarExtra` wäre kürzer, gibt aber das Klickverhalten nicht heraus — und
        // genau das wird gebraucht, damit ein Klick bei angehefteten Fenster schließt,
        // statt ein zweites zu öffnen.
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Die Menüleiste gehört dem Controller. Der Delegat startet nur.
    private(set) static var menuBar: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // **Nur eine Instanz, die neue gewinnt.** macOS verhindert Doppelstarts nur für
        // dasselbe Bundle am selben Ort. Liegt das Programm zweimal auf der Platte —
        // Arbeitskopie im Projektordner, installierte Kopie in /Applications —, laufen
        // beide nebeneinander: zwei Punktereihen, zwei Messungen, doppelte Anzeigen.
        // Die ältere Instanz wird gebeten zu gehen; sie sichert dabei ihren Verlauf
        // selbst, denn sie geht durch ihren regulären Beenden-Pfad.
        let mine = ProcessInfo.processInfo.processIdentifier
        for other in NSRunningApplication.runningApplications(
            withBundleIdentifier: Bundle.main.bundleIdentifier ?? "com.headroom.app"
        ) where other.processIdentifier != mine {
            other.terminate()
        }

        // Reines Menüleisten-Programm: kein Dock-Symbol, kein Programmmenü.
        NSApp.setActivationPolicy(.accessory)

        let model = MonitorModel.shared
        let controller = MenuBarController(model: model)
        controller.install()
        Self.menuBar = controller

        // Der Pfeil folgt **immer** `model.metric` — gleich ob der Wechsel aus der
        // Menüleiste kam oder aus dem Schalter im Fenster. Ein Beobachter statt zwei
        // getrennter Wege; sonst driften die beiden Pfade früher oder später
        // auseinander.
        TransientPanel.shared.followMetric(of: model) { [weak controller] metric in
            controller?.anchorScreenX(for: metric)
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

    var nsColor: NSColor {
        switch self {
        case .normal: return NSColor(red: 0.36, green: 0.94, blue: 0.74, alpha: 1)
        case .warning: return NSColor(red: 0.99, green: 0.80, blue: 0.36, alpha: 1)
        case .critical: return NSColor(red: 1.00, green: 0.45, blue: 0.48, alpha: 1)
        }
    }
}
