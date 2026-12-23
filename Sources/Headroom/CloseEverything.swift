import AppKit
import Darwin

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

    /// Snapshot of a candidate app evaluated against fresh protection state.
    struct Candidate: Equatable {
        let pid: pid_t
        let identity: ProcessIdentity?
        let bundleIdentifier: String?
        let bundlePath: String?
        let activationPolicy: NSApplication.ActivationPolicy
        let responsiblePID: pid_t?
        let isTerminated: Bool
    }

    struct ProtectionContext: Equatable {
        let ownIdentifier: String
        let shieldedPIDs: Set<pid_t>
        let protectedBundleIDs: Set<String>
    }

    private struct CapturedTarget {
        let app: NSRunningApplication
        let bundleIdentifier: String
        let identity: ProcessIdentity?
    }

    /// Reads the live kernel identity (PID + start time) for `pid` owned by `expectedUID`.
    static func currentIdentity(for pid: pid_t, expectedUID: uid_t = getuid()) -> ProcessIdentity? {
        guard pid > 1 else { return nil }
        var record = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &record, &size, nil, 0) == 0,
              size >= MemoryLayout<kinfo_proc>.size,
              record.kp_proc.p_pid == pid,
              record.kp_eproc.e_ucred.cr_uid == expectedUID
        else { return nil }
        return ProcessIdentity(record: record)
    }

    static func isProtectedIdentifier(_ identifier: String, ownIdentifier: String) -> Bool {
        if identifier == ownIdentifier { return true }
        if protectedIdentifiers.contains(identifier) { return true }
        if identifier.hasPrefix("com.apple.dock") { return true }
        return false
    }

    static func isSystemComponentPath(_ path: String?) -> Bool {
        guard let path else { return true }
        if path.hasSuffix(".xpc") || path.contains("/XPCServices/") { return true }
        return ProcessScanner.systemRoots.contains { path.hasPrefix($0) }
    }

    static func isEligible(_ candidate: Candidate, protection: ProtectionContext) -> Bool {
        guard !candidate.isTerminated else { return false }
        guard candidate.activationPolicy != .prohibited else { return false }
        guard let identifier = candidate.bundleIdentifier else { return false }
        guard !isProtectedIdentifier(identifier, ownIdentifier: protection.ownIdentifier) else { return false }
        guard !protection.shieldedPIDs.contains(candidate.pid) else { return false }
        guard !protection.protectedBundleIDs.contains(identifier) else { return false }
        if let responsible = candidate.responsiblePID,
           responsible > 0, responsible != candidate.pid {
            return false
        }
        if candidate.activationPolicy != .regular, isSystemComponentPath(candidate.bundlePath) {
            return false
        }
        return true
    }

    /// Fresh revalidation immediately before escalating to `forceTerminate()`.
    /// Rejects terminated apps, apps that became protected during the grace window,
    /// and targets whose PID was recycled to a different process.
    static func shouldEscalate(
        pid: pid_t,
        bundleIdentifier: String?,
        capturedIdentity: ProcessIdentity?,
        isTerminated: Bool,
        freshProtection: ProtectionContext,
        isIdentityCurrent: (ProcessIdentity) -> Bool
    ) -> Bool {
        guard !isTerminated else { return false }
        guard let bundleIdentifier,
              !isProtectedIdentifier(bundleIdentifier, ownIdentifier: freshProtection.ownIdentifier) else {
            return false
        }
        guard !freshProtection.shieldedPIDs.contains(pid),
              !freshProtection.protectedBundleIDs.contains(bundleIdentifier) else {
            return false
        }
        guard let capturedIdentity else { return false }
        return isIdentityCurrent(capturedIdentity)
    }

    private static func freshProtectionContext() -> ProtectionContext {
        let model = MonitorModel.shared
        let protectedGroups = model.groups.filter(model.isProtected)
        let shieldedPIDs = Set(protectedGroups.flatMap(\.processes).map(\.pid))
        var protectedBundleIDs = model.protectedGroups
        for group in protectedGroups {
            protectedBundleIDs.insert(group.id)
            protectedBundleIDs.formUnion(group.memberIDs)
        }
        return ProtectionContext(
            ownIdentifier: ownIdentifier,
            shieldedPIDs: shieldedPIDs,
            protectedBundleIDs: protectedBundleIDs
        )
    }

    private static func targets() -> [NSRunningApplication] {
        let protection = freshProtectionContext()
        return NSWorkspace.shared.runningApplications.filter { app in
            let candidate = Candidate(
                pid: app.processIdentifier,
                identity: nil,
                bundleIdentifier: app.bundleIdentifier,
                bundlePath: app.bundleURL?.path,
                activationPolicy: app.activationPolicy,
                responsiblePID: ProcessScanner.responsiblePID?(app.processIdentifier),
                isTerminated: app.isTerminated
            )
            return isEligible(candidate, protection: protection)
        }
    }

    /// Beendet alles, startet das Wiederöffnen-Skript und geht dann selbst.
    static func run() {
        guard MonitorModel.shared.allowsProcessActions else { return }
        let apps = targets()
        let running = NSWorkspace.shared.runningApplications
        let reopen = [ownIdentifier] + extraRelaunchIdentifiers.filter { id in
            running.contains { $0.bundleIdentifier == id && !shieldedOrExcluded($0, from: apps) }
        }
        let expectedUID = getuid()
        var captured: [CapturedTarget] = []
        captured.reserveCapacity(apps.count)

        for app in apps {
            guard let identifier = app.bundleIdentifier else { continue }
            let identity = currentIdentity(for: app.processIdentifier, expectedUID: expectedUID)
            // Fresh protection check immediately before sending graceful terminate.
            let fresh = freshProtectionContext()
            guard shouldEscalate(
                pid: app.processIdentifier,
                bundleIdentifier: identifier,
                capturedIdentity: identity,
                isTerminated: app.isTerminated,
                freshProtection: fresh,
                isIdentityCurrent: { $0.isCurrent(expectedUID: expectedUID) }
            ) else { continue }
            captured.append(CapturedTarget(app: app, bundleIdentifier: identifier, identity: identity))
            app.terminate()
        }

        // Das Skript wird **vor** dem eigenen Ende gestartet und überlebt es: der
        // Kindprozess wird beim Beenden an launchd weitergereicht, nicht mitgenommen.
        // Anders ginge es nicht — wer sich selbst beendet, kann sich nicht selbst
        // wieder öffnen.
        launchRelaunchScript(reopen)

        DispatchQueue.main.asyncAfter(deadline: .now() + graceSeconds) {
            let fresh = freshProtectionContext()
            for target in captured {
                guard shouldEscalate(
                    pid: target.app.processIdentifier,
                    bundleIdentifier: target.bundleIdentifier,
                    capturedIdentity: target.identity,
                    isTerminated: target.app.isTerminated,
                    freshProtection: fresh,
                    isIdentityCurrent: { $0.isCurrent(expectedUID: expectedUID) }
                ) else { continue }
                target.app.forceTerminate()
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
