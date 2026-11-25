import Foundation
import IOKit

/// Kurzbezeichnung des lokalen Macs für das Dashboard.
///
/// Der Produktname wird einmalig aus der IORegistry gelesen
/// (`IODeviceTree:/product`, Property `product-name`).
enum LocalDeviceIdentity {

    /// Neutrale Bezeichnung, falls das Modell nicht erkannt wird.
    static let neutralLabel = "This Mac"

    /// Anzeige-Label; wird beim ersten Zugriff genau einmal ermittelt.
    static let label: String = label(forProductName: readProductName())

    /// Reine Zuordnung des Produktnamens zu einem Label (testbar, ohne IOKit).
    static func label(forProductName productName: String?) -> String {
        guard let name = productName?
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        else {
            return neutralLabel
        }
        if name.range(of: "MacBook Air", options: .caseInsensitive) != nil {
            return "Air"
        }
        if name.range(of: "MacBook Pro", options: .caseInsensitive) != nil {
            return "Pro"
        }
        return neutralLabel
    }

    /// Dekodiert einen Property-Wert (CFData oder String) mit C-Nullterminierung.
    static func productName(fromProperty value: Any?) -> String? {
        if let data = value as? Data {
            let bytes = data.prefix(while: { $0 != 0 })
            guard !bytes.isEmpty else { return nil }
            return String(decoding: bytes, as: UTF8.self)
        }
        if let string = value as? String {
            let trimmed = string.prefix(while: { $0 != "\0" })
            guard !trimmed.isEmpty else { return nil }
            return String(trimmed)
        }
        return nil
    }

    /// Liest `product-name` einmalig aus `IODeviceTree:/product`.
    private static func readProductName() -> String? {
        // MACH_PORT_NULL entspricht dem Default-Port (kIOMainPortDefault / kIOMasterPortDefault).
        let entry = IORegistryEntryFromPath(mach_port_t(MACH_PORT_NULL), "IODeviceTree:/product")
        guard entry != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(entry) }

        guard let unmanaged = IORegistryEntryCreateCFProperty(
            entry,
            "product-name" as CFString,
            kCFAllocatorDefault,
            0
        ) else {
            return nil
        }
        let value = unmanaged.takeRetainedValue()
        return productName(fromProperty: value as Any)
    }
}
