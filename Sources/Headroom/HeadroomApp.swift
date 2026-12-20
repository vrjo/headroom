import SwiftUI
import AppKit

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

/// Deterministic single-instance ownership: a newer launch takes over from
/// older peers, and simultaneous launches break ties by higher PID so two
/// copies never terminate each other or stay alive side-by-side.
enum SingleInstanceOwnership {
    struct Candidate: Equatable {
        let pid: pid_t
        let launchDate: Date?
    }

    enum Decision: Equatable {
        case takeOwnership(terminatePIDs: [pid_t])
        case yieldToNewer(ownerPID: pid_t)
    }

    static func isNewer(_ lhs: Candidate, than rhs: Candidate) -> Bool {
        switch (lhs.launchDate, rhs.launchDate) {
        case let (l?, r?) where l != r:
            return l > r
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        default:
            return lhs.pid > rhs.pid
        }
    }

    static func evaluate(current: Candidate, peers: [Candidate]) -> Decision {
        let others = peers.filter { $0.pid != current.pid }
        if let owner = others
            .filter({ isNewer($0, than: current) })
            .max(by: { isNewer($1, than: $0) }) {
            return .yieldToNewer(ownerPID: owner.pid)
        }
        return .takeOwnership(terminatePIDs: others.map(\.pid))
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Die Menüleiste gehört dem Controller. Der Delegat startet nur.
    private(set) static var menuBar: MenuBarController?
    private var ownsInstance = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // **Nur eine Instanz, die neue gewinnt.** macOS verhindert Doppelstarts nur für
        // dasselbe Bundle am selben Ort. Liegt das Programm zweimal auf der Platte —
        // Arbeitskopie im Projektordner, installierte Kopie in /Applications —, laufen
        // beide nebeneinander: zwei Punktereihen, zwei Messungen, doppelte Anzeigen.
        // Die ältere Instanz wird gebeten zu gehen; sie sichert dabei ihren Verlauf
        // selbst, denn sie geht durch ihren regulären Beenden-Pfad.
        //
        // Deterministische Eigentumsprüfung: bei zeitgleichem Start entscheidet die
        // höhere PID, und eine ältere Kopie tritt sofort zurück, statt doppelt zu starten.
        let mine = NSRunningApplication.current
        let running = NSRunningApplication.runningApplications(
            withBundleIdentifier: Bundle.main.bundleIdentifier ?? "com.headroom.app"
        )
        let currentCandidate = SingleInstanceOwnership.Candidate(
            pid: mine.processIdentifier,
            launchDate: mine.launchDate
        )
        let peerCandidates = running.map {
            SingleInstanceOwnership.Candidate(pid: $0.processIdentifier, launchDate: $0.launchDate)
        }

        switch SingleInstanceOwnership.evaluate(current: currentCandidate, peers: peerCandidates) {
        case .yieldToNewer:
            ownsInstance = false
            NSApp.terminate(nil)
            return
        case .takeOwnership(let terminatePIDs):
            let terminateSet = Set(terminatePIDs)
            let older = running.filter { terminateSet.contains($0.processIdentifier) }
            for other in older { other.terminate() }
            let deadline = Date().addingTimeInterval(2)
            while older.contains(where: { !$0.isTerminated }), Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            if older.contains(where: { !$0.isTerminated }) {
                ownsInstance = false
                NSApp.terminate(nil)
                return
            }
            ownsInstance = true
        }

        // Reines Menüleisten-Programm: kein Dock-Symbol, kein Programmmenü.
        NSApp.setActivationPolicy(.accessory)

        let model = MonitorModel.shared
        let controller = MenuBarController(model: model)
        Self.menuBar = controller

        // Erst außerhalb des laufenden Start-/Layout-Durchgangs in die Systemleiste
        // eingreifen. AppKit baut an dieser Stelle selbst seine Fensterhierarchie auf;
        // ein mehrzeiliges Statusbild darin anzulegen löste einen verschachtelten
        // `layoutSubtreeIfNeeded`-Durchgang aus. Ein Hauptschleifen-Takt später ist
        // derselbe sichtbare Start, aber eine saubere Layout-Grenze.
        DispatchQueue.main.async {
            controller.install()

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
        guard ownsInstance else { return }
        // Auch Abmelden, System-Neustart und das Beenden einer doppelten Instanz gehen
        // durch diesen Pfad. Nur der sichtbare Quit-Knopf abzudecken ließ dort die
        // jüngsten Verlaufsdaten liegen.
        MonitorModel.shared.flushPersistence()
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
