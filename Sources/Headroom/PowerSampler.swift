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

    private func value(for key: String) -> Double? {
        if !usable.contains(key) {
            guard let info = smc.info(key), info.size == 4, info.type == "flt " else {
                return nil
            }
            usable.insert(key)
        }
        return smc.float(key)
    }
}
