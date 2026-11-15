import AppKit

/// Öffnet die Aktivitätsanzeige auf dem Tab, der zur gerade gezeigten Ansicht passt.
///
/// Die Aktivitätsanzeige lässt sich nicht per AppleScript steuern — sie bringt gar
/// keine Skript-Schnittstelle mit. Sie merkt sich ihren Tab aber in der eigenen
/// Einstellung `SelectedTab`, und die liest sie **beim Start**. Also wird der Wert
/// gesetzt und dann gestartet.
///
/// Die Zuordnung ist durchprobiert, nicht geraten (16. August 2026, macOS 26):
/// 0 = CPU, 1 = Speicher, 2 = Energie, 3 = Festplatte, 4 = Netzwerk.
///
/// **Läuft sie bereits, ignoriert sie die geänderte Einstellung** — auch ein zweites
/// `open` wechselt den Tab nicht. Deshalb wird eine laufende Instanz vorher beendet
/// und neu gestartet. Das ist vertretbar, weil dort nichts zu verlieren ist: die
/// Aktivitätsanzeige zeigt an, sie hält keinen ungesicherten Zustand. Beendet wird
/// regulär, nicht abgeschossen.
///
/// **Für die Grafik gibt es kein Ziel.** Die Aktivitätsanzeige hat keinen GPU-Tab; die
/// Grafikwerte stehen dort als zusätzliche Spalten im CPU-Tab und in einem eigenen
/// Fenster, das nur über ihr Menü erreichbar ist. Einen Knopf anzubieten, der
/// woandershin führt, wäre schlechter als keiner.
@MainActor
enum ActivityMonitorLink {
    private static let bundleID = "com.apple.ActivityMonitor"

    /// Der Tab zu einer Ansicht, oder `nil`, wenn es keinen passenden gibt.
    static func tab(for metric: Metric) -> Int? {
        switch metric {
        case .cpu: return 0
        case .ram: return 1
        // Energie und Batterie führen beide zum Energie-Tab: dort zeigt die
        // Aktivitätsanzeige den Verbrauch **und** den Akkuverlauf.
        case .energy, .battery: return 2
        // Für Grafik und Temperatur hat die Aktivitätsanzeige keinen Tab — die
        // Grafikwerte stehen dort als Spalten, Temperatur führt sie gar nicht.
        case .gpu, .thermal, .agents: return nil
        }
    }

    static func canOpen(_ metric: Metric) -> Bool { tab(for: metric) != nil }

    static func open(_ metric: Metric) {
        guard let tab = tab(for: metric) else { return }

        // `UserDefaults(suiteName:)` schreibt fremde Domänen nicht zuverlässig, weil
        // der Einstellungsdienst sie zwischenspeichert. Diese beiden Aufrufe sind das,
        // was auch das `defaults`-Werkzeug benutzt.
        CFPreferencesSetAppValue(
            "SelectedTab" as CFString, tab as CFNumber, bundleID as CFString
        )
        CFPreferencesAppSynchronize(bundleID as CFString)

        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard running.isEmpty else {
            for app in running { app.terminate() }
            // Erst starten, wenn sie wirklich weg ist — sonst kommt das `open` beim
            // noch lebenden Prozess an und der Tab bleibt, wie er war.
            waitForExit(of: running) { launch() }
            return
        }
        launch()
    }

    private static func waitForExit(
        of apps: [NSRunningApplication], attempt: Int = 0,
        then action: @escaping @MainActor @Sendable () -> Void
    ) {
        guard apps.contains(where: { !$0.isTerminated }), attempt < 20 else {
            action()
            return
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 100_000_000)
            waitForExit(of: apps, attempt: attempt + 1, then: action)
        }
    }

    private static func launch() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}
