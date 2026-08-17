import Foundation
import IOKit

/// Liest den Ladestrom aus der Registry — **nur lesend**, und nur für die einmalige
/// Prüfung des Ladegatters.
///
/// Der Daemon misst sonst nichts: alles, was angezeigt wird, misst das Programm im
/// Benutzerkontext. Hier geht es nicht um Anzeige, sondern um den einzigen Beweis, den
/// es für die Wirkung eines SMC-Schlüssels gibt — fließt Strom oder fließt keiner.
struct BatteryProbe {
    struct Reading {
        var charging = false
        var externalConnected = false
        /// Ladestrom in mA, positiv beim Laden, negativ beim Entladen.
        var amperage = 0
        /// Ladestand in Prozent.
        var percent = 100
    }

    func read() -> Reading? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault, IOServiceMatching("AppleSmartBattery")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var raw: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &raw, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let properties = raw?.takeRetainedValue() as? [String: Any]
        else { return nil }

        var reading = Reading()
        reading.charging = properties["IsCharging"] as? Bool ?? false
        reading.externalConnected = properties["ExternalConnected"] as? Bool ?? false
        // `InstantAmperage` ist der Momentanwert, `Amperage` das geglättete Mittel.
        // Für eine Prüfung, die drei Sekunden dauert, zählt der Momentanwert.
        reading.amperage = properties["InstantAmperage"] as? Int
            ?? properties["Amperage"] as? Int ?? 0
        reading.percent = properties["CurrentCapacity"] as? Int ?? 100
        return reading
    }
}
