import Foundation
import IOKit.ps

/// Ladestand und Quelle — nur das, was das Menü braucht.
///
/// Gelesen wird **nur beim Öffnen des Menüs**, über die Power-Sources-Schnittstelle von
/// macOS. Kein Takt, keine Benachrichtigung, kein IORegistry-Zugriff: in der Menüleiste
/// steht der Ladestand nicht, macOS zeigt ihn daneben ohnehin selbst.
struct Battery {
    var available = false
    var charge = 0
    var charging = false
    var charged = false
    var onAC = false

    var stateText: String {
        if charged { return "charged" }
        if charging { return "charging" }
        if onAC { return "plugged in, not charging" }
        return "on battery"
    }

    static func read() -> Battery {
        var battery = Battery()
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return battery }

        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(snapshot, source)?
                .takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
            else { continue }

            battery.available = true
            if let current = description[kIOPSCurrentCapacityKey] as? Double,
               let max = description[kIOPSMaxCapacityKey] as? Double, max > 0 {
                battery.charge = Int((current / max * 100).rounded())
            }
            battery.charging = description[kIOPSIsChargingKey] as? Bool ?? false
            battery.charged = description[kIOPSIsChargedKey] as? Bool ?? false
            battery.onAC = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        }
        return battery
    }
}
