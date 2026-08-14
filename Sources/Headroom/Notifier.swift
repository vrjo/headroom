import Foundation
import UserNotifications
import AppKit
import Darwin

/// Meldet den Wechsel auf Gelb oder Rot — standardmäßig aus, in den Einstellungen
/// zuschaltbar. Die Mitteilung nennt den größten Verbraucher und bietet an, ihn
/// direkt zu beenden.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private static let categoryID = "de.rammonitor.pressure"
    private static let terminateAction = "de.rammonitor.terminate"

    private var authorized = false
    private var lastNotified = Date.distantPast
    private var lastLevel: PressureLevel = .normal

    /// Nicht öfter als alle zehn Minuten stören, auch wenn der Druck pendelt.
    private let quietPeriod: TimeInterval = 600

    func activate() {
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
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            self?.authorized = granted
        }
    }

    /// Nur beim Übergang nach oben melden, nicht bei jeder Messung.
    func evaluate(level: PressureLevel, topGroup: AppGroup?, enabled: Bool) {
        defer { lastLevel = level }
        guard enabled, authorized else { return }
        guard level > .normal, level > lastLevel else { return }
        guard Date().timeIntervalSince(lastNotified) > quietPeriod else { return }

        let content = UNMutableNotificationContent()
        content.title = level == .critical
            ? "Memory pressure critical"
            : "Memory pressure elevated"

        if let topGroup {
            content.body = "Largest consumer: \(topGroup.name) at \(ByteFormat.string(topGroup.total))."
            if topGroup.killable {
                content.categoryIdentifier = Self.categoryID
                content.userInfo = ["pids": topGroup.processes.filter(\.killable).map(\.pid),
                                    "name": topGroup.name]
            }
        } else {
            content.body = "Memory is running low."
        }

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
        lastNotified = Date()
    }

    // MARK: Reaktion auf die Mitteilung

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }
        guard response.actionIdentifier == Self.terminateAction else { return }
        guard let pids = response.notification.request.content.userInfo["pids"] as? [pid_t] else { return }

        for pid in pids {
            if let app = NSRunningApplication(processIdentifier: pid) {
                app.terminate()
            } else {
                kill(pid, SIGTERM)
            }
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
