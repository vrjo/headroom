import Foundation
import IOKit

/// Liest die Leistungsaufnahme aus dem System Management Controller.
///
/// Die Verbindung wird **einmal** geöffnet und gehalten; scheitert das, bleibt
/// `available` falsch und alles, was daran hängt, verschwindet aus der Oberfläche,
/// statt Nullen zu zeigen.
///
/// ## Warum ein roher Puffer statt einer Swift-Struktur
///
/// Die Anfragestruktur des SMC ist 80 Byte groß. Als `struct` nachgebaut kam sie auf
/// 76 — Swift sagt nichts über sein Speicherlayout zu, und drei Byte Auffüllung hinter
/// `keyInfo` fehlten. Der SMC quittierte daraufhin jeden Aufruf mit
/// `kIOReturnBadArgument`. Die Felder liegen deshalb an festen Offsets in einem
/// Bytefeld: das ist nicht hübsch, aber es ist das, was der Treiber erwartet.
///
/// ## Welcher Schlüssel was bedeutet — gemessen am 16. August 2026 (M4)
///
/// - `PDTR` — Leistung, die das Netzteil liefert
/// - `PSTR` — Leistung, die das System aufnimmt
/// - `PPBR` — Leistung an der Batterie
///
/// Belegt und nicht übernommen: `VD0R` (Spannung) × `ID0R` (Strom) ergab in **jeder**
/// Messung auf zwei Nachkommastellen genau `PDTR` — 19,61 × 0,913 = 17,91 = 17,90;
/// 19,69 × 0,565 = 11,12 = 11,12; und so fort über zwölf Messungen. Damit steht fest,
/// dass `PDTR` der Netzteilzweig ist. `PSTR` lag dabei ±1 W daneben und wechselte das
/// Vorzeichen — genau das erwartet man vom Systemverbrauch, wenn `pmset` „AC attached;
/// not charging" meldet, also kein Ladestrom dazwischenliegt. Stats zeigte zur selben
/// Zeit 11 W und 10 W.
///
/// `powermetrics` hätte Administratorrechte gebraucht und war für den Nachweis nicht
/// nötig; die Identität aus Spannung mal Strom ist das stärkere Argument.
///
/// **Was es hier nicht gibt:** Leistung je für Prozessor und Grafik. Auf diesem M4
/// führt der SMC keinen solchen Schlüssel — weder `PCPC` noch `PCPG` noch etwas
/// Vergleichbares in den 2158 vorhandenen. Erfundene Zahlen wären schlimmer als keine.
final class PowerSampler {
    /// Alles optional: **ein fehlender Schlüssel bedeutet keine Zeile**, keine Null und
    /// keinen Strich. Dasselbe Prinzip wie bei der fehlenden GPU-Liste — was dieser Mac
    /// nicht hergibt, wird nicht behauptet.
    struct Reading {
        var available = false
        /// Was das System aufnimmt.
        var systemTotal: Double?
        /// Was das Netzteil liefert.
        var dcIn: Double?
        /// Leistung am Akku.
        var battery: Double?

        // Nur erhoben, solange die Energie-Ansicht offen ist — sie erscheinen nirgends
        // sonst, und sechs Schlüssel je Sekunde wären doppelt so teuer wie drei.
        var dcInVolts: Double?
        /// Die 12-V-Schiene.
        var railVolts: Double?
        var dcInAmps: Double?
    }

    private var connection: io_connect_t = 0
    var available: Bool { connection != 0 }

    init() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        if IOServiceOpen(service, mach_task_self_, 0, &connection) != kIOReturnSuccess {
            connection = 0
        }
    }

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    /// `detailed` erhebt zusätzlich Spannung und Strom. Die stehen nur in der
    /// Energie-Ansicht, also werden sie auch nur dann gelesen.
    func sample(detailed: Bool = false) -> Reading {
        var reading = Reading()
        guard available else { return reading }
        // Ein Fehlen von `PSTR` heißt: dieser Mac führt die Werte nicht. Dann bleibt
        // `available` falsch und alles Abhängige verschwindet.
        guard let system = value(for: "PSTR") else { return reading }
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

    // MARK: SMC-Zugriff

    private enum Offset {
        static let key = 0
        static let keyInfoSize = 28
        static let keyInfoType = 32
        static let result = 40
        static let data8 = 42
        static let data32 = 44
        static let bytes = 48
        static let total = 80
    }

    private enum Selector {
        static let readKey: UInt8 = 5
        static let keyInfo: UInt8 = 9
    }

    /// Ob ein Schlüssel taugt, wird **einmal** erfragt und gemerkt: Größe und Typ
    /// ändern sich auf einem Gerät nie. Ohne diesen Merker kostete jeder Wert zwei
    /// Treiberaufrufe statt einem — gemessen 1,46 ms für drei Werte gegenüber 0,91 ms
    /// mit. Bei einem Aufruf je Sekunde ist das der Unterschied zwischen 0,15 % und
    /// 0,09 % eines Kerns, und das Programm braucht im Leerlauf insgesamt 0,18 %.
    /// Der Rest sind die drei Lesevorgänge selbst; billiger geht es über diesen
    /// Treiber nicht.
    ///
    /// Gemerkt wird **nur der Erfolg**. Ein Schlüssel, der gerade nicht antwortet, darf
    /// nicht für immer als untauglich gelten: das Konzept nennt in §6.6 genau den Fall,
    /// dass Schlüssel im Akkubetrieb verschwinden und beim Anstecken zurückkommen. Als
    /// Fehlschlag zwischengespeichert bliebe die Anzeige dann für immer leer.
    private var usable: Set<String> = []

    /// Die Typen sind gemessen, nicht angenommen: alle drei tragen `flt ` und vier
    /// Byte. Andere Typen werden gar nicht erst gedeutet.
    private func value(for key: String) -> Double? {
        if !usable.contains(key) {
            guard let info = call(key: fourCC(key), selector: Selector.keyInfo),
                  read32(info, Offset.keyInfoSize) == 4,
                  fourCCString(read32(info, Offset.keyInfoType)) == "flt "
            else { return nil }
            usable.insert(key)
        }
        guard let output = call(key: fourCC(key), selector: Selector.readKey, size: 4)
        else { return nil }

        let bytes = Array(output[Offset.bytes..<(Offset.bytes + 4)])
        return Double(bytes.withUnsafeBytes { $0.load(as: Float.self) })
    }

    private func call(key: UInt32, selector: UInt8, size: UInt32 = 0) -> [UInt8]? {
        var input = [UInt8](repeating: 0, count: Offset.total)
        var output = [UInt8](repeating: 0, count: Offset.total)
        write32(&input, Offset.key, key)
        write32(&input, Offset.keyInfoSize, size)
        input[Offset.data8] = selector

        var outputSize = Offset.total
        let result = input.withUnsafeBytes { inputPointer in
            output.withUnsafeMutableBytes { outputPointer in
                IOConnectCallStructMethod(
                    connection, 2,
                    inputPointer.baseAddress!, Offset.total,
                    outputPointer.baseAddress!, &outputSize
                )
            }
        }
        guard result == kIOReturnSuccess, output[Offset.result] == 0 else { return nil }
        return output
    }

    private func write32(_ buffer: inout [UInt8], _ offset: Int, _ value: UInt32) {
        buffer[offset] = UInt8(value & 0xff)
        buffer[offset + 1] = UInt8((value >> 8) & 0xff)
        buffer[offset + 2] = UInt8((value >> 16) & 0xff)
        buffer[offset + 3] = UInt8((value >> 24) & 0xff)
    }

    private func read32(_ buffer: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(buffer[offset]) | UInt32(buffer[offset + 1]) << 8
            | UInt32(buffer[offset + 2]) << 16 | UInt32(buffer[offset + 3]) << 24
    }

    private func fourCC(_ text: String) -> UInt32 {
        text.utf8.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    private func fourCCString(_ value: UInt32) -> String {
        let bytes = [
            UInt8((value >> 24) & 0xff), UInt8((value >> 16) & 0xff),
            UInt8((value >> 8) & 0xff), UInt8(value & 0xff)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }
}
