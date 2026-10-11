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
        let charging: Bool
        let externalConnected: Bool
        /// Ladestrom in mA, positiv beim Laden, negativ beim Entladen.
        let amperage: Int?
        /// Ladestand in Prozent.
        let percent: Int
    }

    func read() -> Reading? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault, IOServiceMatching("AppleSmartBattery")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        // **Nur die fünf Schlüssel, die gebraucht werden.** Die vollständige Tabelle
        // trägt die großen `BatteryData`- und `LifetimeData`-Blöcke mit, und die wurden
        // bei jeder Meldung kopiert.
        func value(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue()
        }

        guard let charging = value("IsCharging") as? Bool,
              let externalConnected = value("ExternalConnected") as? Bool,
              let percent = value("CurrentCapacity") as? Int,
              (0...100).contains(percent)
        else { return nil }
        // `InstantAmperage` ist der Momentanwert, `Amperage` das geglättete Mittel.
        // Für eine Prüfung, die drei Sekunden dauert, zählt der Momentanwert.
        let amperage = value("InstantAmperage") as? Int ?? value("Amperage") as? Int
        return Reading(
            charging: charging,
            externalConnected: externalConnected,
            amperage: amperage,
            percent: percent
        )
    }
}
