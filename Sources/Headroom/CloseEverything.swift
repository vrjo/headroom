import AppKit

/// „Alles schließen“ — jedes Programm beenden, auch die von Apple, und danach
/// Headroom wieder öffnen (und was sonst auf der Wiederöffnen-Liste stand und lief).
///
/// ## Warum das etwas anderes ist als „Quit all“
///
/// „Quit all“ trifft die Zeilen der Programmliste: eigene Programme, keine
/// Systemdienste. Das hier geht weiter — Finder-Fenster, Systemeinstellungen,
/// Menüleisten-Programme, alles. Deshalb steht es hinter einer eigenen Bestätigung
/// und nicht hinter derselben.
///
/// ## Warum manches stehen bleibt
///
/// Ohne Dock, Kontrollzentrum, Anmeldefenster und Finder ist ein Mac nicht mehr
/// bedienbar — kein Schreibtisch, keine Menüleiste rechts, kein Weg zurück. Das sind
/// keine Programme im Sinne der Frage, sondern die Oberfläche selbst. Sie stehen auf
/// einer festen Liste, die sich nicht abschalten lässt.
///
/// Hintergrunddienste (`activationPolicy == .prohibited`) werden ebenfalls nicht
/// angefasst: das sind launchd-Dienste, XPC-Helfer und Ähnliches. Sie zu beenden hieße
/// nicht „aufräumen“, sondern das System zerlegen — und launchd startet sie ohnehin
/// sofort neu.
///
/// **`.prohibited` allein reicht dafür nicht.** WebKit-Dienste, die Helfer von Finder
/// und Kontrollzentrum und Apples Agenten unter `/System` laufen als `.accessory` —
/// gemessen standen 50 Ziele in der Bestätigung, während das Dock 8 zeigte, und die
/// Helfer der geschützten Oberfläche wurden nach sechs Sekunden abgeschossen. Deshalb
/// zählen nur Programme, für die macOS selbst verantwortlich zeichnet, und keine
/// Nicht-Programme aus Systempfaden oder XPC-Bündeln.
///
/// Was der Benutzer in der Liste vor dem Beenden geschützt hat, bleibt ebenfalls
/// stehen — der Schutz verspricht genau das.
///
/// ## Warum erst bitten und dann erzwingen
///
/// Ein reguläres Beenden ist eine **Bitte**. Programme dürfen sie ablehnen oder
/// zurückfragen — genau daran ist Brave hängengeblieben: ein Browser mit offenen Tabs
/// zeigt „wirklich beenden?“ und wartet auf eine Antwort, die nie kommt. Deshalb
/// zweistufig: erst fragen, dann nach einer Frist erzwingen.
///
/// **Die Frist ist der Kompromiss, und sie kostet etwas.** Wer nach Ablauf noch offen
/// ist, wird abgeschossen und verliert Ungesichertes. Sechs Sekunden sind genug, damit
/// ein normales Programm sichern und gehen kann, und kurz genug, dass die Funktion
/// tut, was ihr Name sagt.
@MainActor
enum CloseEverything {
    /// Ohne diese ist der Mac nicht mehr zu bedienen.
    private static let protectedIdentifiers: Set<String> = [
        "com.apple.loginwindow",
        "com.apple.dock",
        "com.apple.dock.extra",
        "com.apple.systemuiserver",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.WindowManager",
        // Ohne Finder verschwindet der Schreibtisch. Er startet zwar von selbst neu,
        // aber das Flackern wäre genau der „große Bug“, der hier nicht sein soll.
        "com.apple.finder"
    ]

    /// Was danach wieder aufgeht — **nur, wenn es vorher lief.** Headroom kommt immer
    /// zurück: es beendet sich selbst als letztes und braucht jemanden, der es
    /// zurückholt. Die übrigen Einträge sind ein Komfort des Owners; vorher öffnete die
    /// Funktion sie bei jedem, auch wenn sie nie liefen oder gar nicht installiert waren.
    private static let extraRelaunchIdentifiers = ["com.sidekick.Sidekick"]

    private static var ownIdentifier: String { Bundle.main.bundleIdentifier ?? "com.headroom.app" }

    /// So lange darf ein Programm um sein Leben bitten, bevor es abgeschossen wird.
    private static let graceSeconds: TimeInterval = 6

    /// Wie viele Programme der Rundumschlag treffen würde. Für die Bestätigung.
    static var targetCount: Int { targets().count }

    /// Die Namen dessen, was danach wieder aufgeht — für den Satz in der Bestätigung,
    /// aus derselben Prüfung wie das Wiederöffnen selbst.
    static var relaunchNames: [String] {
        let running = NSWorkspace.shared.runningApplications
        return ["Headroom"] + extraRelaunchIdentifiers.compactMap { id in
            running.first { $0.bundleIdentifier == id }?.localizedName
        }
    }

    private static func targets() -> [NSRunningApplication] {
        let model = MonitorModel.shared
        let shielded = Set(
            model.groups.filter(model.isProtected).flatMap(\.processes).map(\.pid)
        )
        let own = ownIdentifier
        return NSWorkspace.shared.runningApplications.filter { app in
            // Hintergrunddienste bleiben unangetastet.
            guard app.activationPolicy != .prohibited else { return false }
            guard let identifier = app.bundleIdentifier else { return false }
            guard !protectedIdentifiers.contains(identifier) else { return false }
            // Die Dock-Erweiterungen tragen wechselnde Kennungen je Programm.
            guard !identifier.hasPrefix("com.apple.dock") else { return false }
            // Vom Benutzer geschützt.
            guard !shielded.contains(app.processIdentifier) else { return false }
            // Helfer gehen mit ihrem Programm: wer einem anderen Prozess untersteht,
            // ist dessen Teil, kein eigenes Programm.
            if let responsible = ProcessScanner.responsiblePID?(app.processIdentifier),
               responsible > 0, responsible != app.processIdentifier {
                return false
            }
            if app.activationPolicy != .regular, isSystemComponent(app) { return false }
            // Sich selbst zuletzt, nicht in dieser Runde.
            return identifier != own
        }
    }

    /// Ein Nicht-Programm (Menüleisten-Agent, XPC-Dienst) aus Apples Systempfaden.
    private static func isSystemComponent(_ app: NSRunningApplication) -> Bool {
        guard let path = app.bundleURL?.path else { return true }
        if path.hasSuffix(".xpc") || path.contains("/XPCServices/") { return true }
        return ProcessScanner.systemRoots.contains { path.hasPrefix($0) }
    }

    /// Beendet alles, startet das Wiederöffnen-Skript und geht dann selbst.
    static func run() {
        let apps = targets()
        let running = NSWorkspace.shared.runningApplications
        let reopen = [ownIdentifier] + extraRelaunchIdentifiers.filter { id in
            running.contains { $0.bundleIdentifier == id && !shieldedOrExcluded($0, from: apps) }
        }
        for app in apps { app.terminate() }

        // Das Skript wird **vor** dem eigenen Ende gestartet und überlebt es: der
        // Kindprozess wird beim Beenden an launchd weitergereicht, nicht mitgenommen.
        // Anders ginge es nicht — wer sich selbst beendet, kann sich nicht selbst
        // wieder öffnen.
        launchRelaunchScript(reopen)

        DispatchQueue.main.asyncAfter(deadline: .now() + graceSeconds) {
            for app in apps where !app.isTerminated {
                app.forceTerminate()
            }
            // Kurz Luft lassen, damit die letzten wirklich weg sind, bevor Headroom
            // geht — sonst stünde das Skript vor einem halb geräumten Feld.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                // **Über den regulären Weg beenden.** `NSApp.terminate` sprang am
                // Sicherungspfad vorbei: Verlauf, Aufzeichnung und Leak-Radar wurden
                // nicht mehr geschrieben, und die Messdaten der letzten Minuten waren
                // weg — ausgerechnet bei der Aktion, nach der man sie am ehesten
                // nachsehen will.
                MonitorModel.shared.quit()
            }
        }
    }

    /// Wieder geöffnet wird nur, was auch beendet wurde — ein geschütztes Programm
    /// läuft ja weiter.
    private static func shieldedOrExcluded(_ app: NSRunningApplication, from targets: [NSRunningApplication]) -> Bool {
        !targets.contains { $0.processIdentifier == app.processIdentifier }
    }

    private static func launchRelaunchScript(_ identifiers: [String]) {
        let openCommands = identifiers
            .map { "/usr/bin/open -b \($0)" }
            .joined(separator: "\n")
        // Wartezeit: Frist plus Abschuss plus etwas Luft. Startete das Skript früher,
        // würde Headroom in derselben Sekunde beendet, in der es wieder aufgeht.
        let script = """
            #!/bin/sh
            trap 'rm -f -- "$0"' EXIT
            sleep \(Int(graceSeconds) + 4)
            \(openCommands)
            """

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("headroom-relaunch-\(UUID().uuidString).sh")
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [url.path]
            try process.run()
        } catch {
            NSLog("Headroom: Wiederöffnen-Skript nicht gestartet — \(error.localizedDescription)")
        }
    }
}
