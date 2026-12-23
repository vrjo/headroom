import Foundation
@preconcurrency import UserNotifications
import AppKit
import Darwin

/// Meldet den Wechsel auf Gelb oder Rot — standardmäßig aus, in den Einstellungen
/// zuschaltbar. Die Mitteilung nennt den größten Verbraucher und bietet an, ihn
/// direkt zu beenden.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    nonisolated private static let categoryID = "de.rammonitor.pressure"
    nonisolated private static let terminateAction = "de.rammonitor.terminate"

    private var lastNotified = Date.distantPast
    var allowsTerminateActions: (() -> Bool)?
    /// Meldet dem Modell, warum nichts ankommen wird — oder `nil`, wenn alles stimmt.
    var onProblem: ((String?) -> Void)?
    /// Der letzte Fehler der Systemabfrage. Ein ad-hoc signiertes Programm wird von
    /// macOS mitunter schlicht abgewiesen; dann bleibt der Status „unbestimmt“, und
    /// nur der Fehler sagt, warum.
    private var requestFailed = false
    private var lastLevel: PressureLevel = .normal

    /// Nicht öfter als alle zehn Minuten stören, auch wenn der Druck pendelt.
    private let quietPeriod: TimeInterval = 600

    /// Mitteilungen gibt es nur für ein Programm in einem App-Bündel. Außerhalb davon —
    /// das nackte Binär aus `.build`, ein Testlauf — wirft `UNUserNotificationCenter`
    /// eine Ausnahme und reißt den Prozess mit.
    private let available = Bundle.main.bundleURL.pathExtension == "app"

    func activate() {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let action = UNNotificationAction(
            identifier: Self.terminateAction,
            title: "Quit",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [action],
            intentIdentifiers: []
        )
        center.setNotificationCategories([category])
        // **Keine Abfrage beim Start.** Die kommt erst, wenn jemand die Mitteilungen
        // einschaltet — siehe `requestAuthorization`.
    }

    /// Fragt macOS um Erlaubnis und meldet danach den tatsächlichen Stand.
    func requestAuthorization() {
        guard available else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error {
                NSLog("Headroom: Mitteilungen abgelehnt: \(error.localizedDescription)")
            }
            let failed = !granted && error != nil
            Task { @MainActor in
                self.requestFailed = failed
                self.refreshStatus()
            }
        }
    }

    /// Liest den Stand aus den Systemeinstellungen — er kann sich dort jederzeit ändern.
    func refreshStatus() {
        guard available else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status = settings.authorizationStatus
            Task { @MainActor in self.onProblem?(self.problem(for: status)) }
        }
    }

    private func problem(for status: UNAuthorizationStatus) -> String? {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return nil
        case .denied:
            return "Notifications are off for Headroom in System Settings → Notifications."
        case .notDetermined:
            return requestFailed ? "macOS did not allow notifications for this build of Headroom." : nil
        @unknown default:
            return nil
        }
    }

    /// Nur beim Übergang nach oben melden, nicht bei jeder Messung.
    ///
    /// `quittable`: ob die Mitteilung „Quit“ anbieten darf. Das entscheidet das Modell
    /// — dieselbe Regel wie für den Knopf in der Liste.
    func evaluate(level: PressureLevel, topGroup: AppGroup?, quittable: Bool, enabled: Bool) {
        defer { lastLevel = level }
        // Kein eigener Erlaubnis-Riegel mehr: der war eine Momentaufnahme vom Start
        // und wurde nie aufgefrischt. Was macOS nicht zustellen darf, verwirft es selbst.
        guard enabled, available else { return }
        guard level > .normal, level > lastLevel else { return }
        guard Date().timeIntervalSince(lastNotified) > quietPeriod else { return }

        let content = UNMutableNotificationContent()
        content.title = level == .critical
            ? "Memory pressure critical"
            : "Memory pressure elevated"

        if let topGroup {
            content.body = "Largest consumer: \(topGroup.name) at \(ByteFormat.string(topGroup.total))."
            if quittable, allowsTerminateActions?() == true,
               let lead = topGroup.leadProcess,
               lead.killable,
               lead.identity.isCurrent(expectedUID: getuid()) {
                content.categoryIdentifier = Self.categoryID
                // Der freundliche Weg gilt wie im Fenster nur der führenden App. Ihre
                // Helfer parallel zu beenden kann laufende Sicherungsdialoge zerstören.
                // Alte Mitteilungen ohne beide Identitätsfelder werden unten verworfen.
                content.userInfo = [
                    "pid": NSNumber(value: lead.pid),
                    "startedAtMicroseconds": NSNumber(value: lead.identity.startedAtMicroseconds),
                    "name": topGroup.name
                ]
            }
        } else {
            content.body = "Memory is running low."
        }

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error { NSLog("Headroom: Mitteilung nicht zugestellt: \(error.localizedDescription)") }
        }
        lastNotified = Date()
    }

    // MARK: Reaktion auf die Mitteilung

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }
        guard response.actionIdentifier == Self.terminateAction else { return }
        let info = response.notification.request.content.userInfo
        guard let pidNumber = info["pid"] as? NSNumber,
              let startedNumber = info["startedAtMicroseconds"] as? NSNumber else { return }
        let identity = ProcessIdentity(
            pid: pidNumber.int32Value,
            startedAtMicroseconds: startedNumber.int64Value
        )
        guard identity.isCurrent(expectedUID: getuid()) else { return }
        Task { @MainActor in
            // Zwischen dem Benachrichtigungs-Callback und dem Haupt-Actor kann Zeit
            // vergehen. Direkt vor der Aktion deshalb ein zweites Mal prüfen.
            guard self.allowsTerminateActions?() == true, identity.isCurrent(expectedUID: getuid()) else { return }
            let pid = identity.pid
            if let app = NSRunningApplication(processIdentifier: pid) {
                app.terminate()
            } else {
                kill(pid, SIGTERM)
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
