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

    /// Startzeit eines Prozesses in Sekunden seit 1970. Null, wenn es ihn nicht mehr
    /// gibt — dann stimmt sie mit keiner gemerkten überein, und das ist richtig so.
    private static func startTime(of pid: pid_t) -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        let started = info.kp_proc.p_starttime
        return Double(started.tv_sec) + Double(started.tv_usec) / 1_000_000
    }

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
                // **Kennung plus Startzeit.** Eine Prozesskennung wird wiederverwendet,
                // und eine Meldung kann Stunden liegenbleiben. Ohne den zweiten Wert
                // beendet ein später Klick unter Umständen ein völlig fremdes Programm,
                // das inzwischen dieselbe Nummer bekommen hat.
                content.userInfo = ["pids": topGroup.processes.filter(\.killable).map(\.pid),
                                    "born": topGroup.processes.filter(\.killable).map { Self.startTime(of: $0.pid) },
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
        let born = response.notification.request.content.userInfo["born"] as? [Double] ?? []

        for (index, pid) in pids.enumerated() {
            // Läuft dort noch derselbe Prozess wie beim Verfassen der Meldung? Weicht die
            // Startzeit ab, ist die Nummer neu vergeben worden — dann passiert nichts.
            if index < born.count, abs(Self.startTime(of: pid) - born[index]) > 1 { continue }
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
