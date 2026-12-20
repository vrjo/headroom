import Foundation

/// Liest die Leistungsaufnahme aus dem System Management Controller.
///
/// Leistung und Temperatur teilen sich einen `SMCReader`: eine Verbindung, ein
/// geprüfter Decoder. Die frühere Fassung hielt hier eine zweite Verbindung und eine
/// vollständige Kopie des 80-Byte-Protokolls — mehr Zustand und zwei Stellen, die bei
/// einer Treiberänderung auseinanderlaufen konnten.
///
/// Gemessen am 16. August 2026 (M4):
///
/// - `PDTR` — Leistung, die das Netzteil liefert
/// - `PSTR` — Leistung, die das System aufnimmt
/// - `PPBR` — Leistung an der Batterie
///
/// Prozessor- und Grafikleistung führt der SMC dieses Macs nicht getrennt. Fehlende
/// Werte bleiben deshalb optional; die Oberfläche erfindet weder Null noch Ersatzwert.
final class PowerSampler {
    struct Reading {
        var available = false
        /// Was das System aufnimmt.
        var systemTotal: Double?
        /// Was das Netzteil liefert.
        var dcIn: Double?
        /// Leistung am Akku.
        var battery: Double?

        // Nur erhoben, solange die Energie-Ansicht offen ist.
        var dcInVolts: Double?
        /// Die 12-V-Schiene.
        var railVolts: Double?
        var dcInAmps: Double?
    }

    private let smc: SMCReader
    /// Erfolgreich geprüfte Schlüssel. Größe und Typ sind auf einem Gerät konstant;
    /// Fehlschläge werden nicht gemerkt, weil Schlüssel im Akkubetrieb zeitweise
    /// verschwinden können.
    private var usable: Set<String> = []

    init(smc: SMCReader = SMCReader()) {
        self.smc = smc
    }

    var available: Bool { smc.available }

    func sample(detailed: Bool = false) -> Reading {
        var reading = Reading()
        guard available, let system = value(for: "PSTR") else { return reading }
        reading.available = true
        reading.systemTotal = system
        reading.dcIn = value(for: "PDTR")
        reading.battery = value(for: "PPBR")

        if detailed {
            reading.dcInVolts = value(for: "VD0R")
            reading.railVolts = value(for: "VP0R")
            reading.dcInAmps = value(for: "ID0R")
        }
        return reading
    }

    // Großzügige Obergrenzen einschließlich Desktop-Macs (PSTR) und
    // leistungsstarker Netzteile. Ausreißer verwerfen, nicht abschneiden.
    static func validated(_ value: Double?, for key: String) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        let limit: Double
        switch key {
        case "PSTR": limit = 2_000  // W, gesamtes System
        case "PDTR", "PPBR": limit = 300  // W, Netzteil bzw. Akku
        case "VD0R": limit = 60     // V
        case "VP0R": limit = 16     // V, 12-V-Schiene
        case "ID0R": limit = 15     // A
        default: return nil
        }
        return value <= limit ? value : nil
    }

    private func value(for key: String) -> Double? {
        if !usable.contains(key) {
            guard let info = smc.info(key), info.size == 4, info.type == "flt " else {
                return nil
            }
            usable.insert(key)
        }
        return Self.validated(smc.float(key), for: key)
    }
}
