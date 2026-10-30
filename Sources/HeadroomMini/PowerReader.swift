import Foundation
import IOKit

/// Liest genau zwei Werte aus dem SMC: was das Netzteil liefert (`PDTR`) und was das
/// System aufnimmt (`PSTR`).
///
/// Die verkürzte Fassung von `PowerSampler` aus Headroom. Dort steht, woher die
/// Bedeutung der Schlüssel kommt — gemessen am 16. August 2026 auf dem M4, belegt über
/// Spannung mal Strom. Hier gibt es nur diese zwei, keine Spannung, keinen Strom, keine
/// Batterieleistung und keinen Schreibzugriff.
///
/// **Sparsamer als das Original an einer Stelle:** die beiden 80-Byte-Puffer werden
/// einmal angelegt und wiederverwendet, statt je Aufruf zwei Felder zu erzeugen. Bei
/// zwei Werten je Takt sind das vier Speicheranforderungen weniger, jedes Mal.
final class PowerReader {
    struct Reading {
        var systemTotal: Double?
        var dcIn: Double?
    }

    private var connection: io_connect_t = 0
    private var input = [UInt8](repeating: 0, count: Offset.total)
    private var output = [UInt8](repeating: 0, count: Offset.total)

    /// Wie in `PowerSampler`: nur der **Erfolg** der Typprüfung wird gemerkt. Schlüssel
    /// können im Akkubetrieb verschwinden und beim Anstecken zurückkommen.
    private var usable: Set<UInt32> = []

    private static let systemKey = fourCC("PSTR")
    private static let dcInKey = fourCC("PDTR")
    private static let floatType = fourCC("flt ")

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

    func read() -> Reading {
        // Fehlt `PSTR`, führt dieser Mac die Werte nicht — dann wird auch `PDTR` nicht
        // erst gefragt.
        guard let system = value(for: Self.systemKey) else { return Reading() }
        return Reading(systemTotal: system, dcIn: value(for: Self.dcInKey))
    }

    // MARK: SMC-Zugriff — Offsets und Selektoren wie in `SMCReader`

    private enum Offset {
        static let key = 0, keyInfoSize = 28, keyInfoType = 32
        static let result = 40, data8 = 42, bytes = 48, total = 80
    }

    private enum Selector {
        static let readKey: UInt8 = 5
        static let keyInfo: UInt8 = 9
    }

    private func value(for key: UInt32) -> Double? {
        if !usable.contains(key) {
            guard call(key, selector: Selector.keyInfo),
                  read32(Offset.keyInfoSize) == 4,
                  read32(Offset.keyInfoType) == Self.floatType
            else { return nil }
            usable.insert(key)
        }
        guard call(key, selector: Selector.readKey, size: 4) else { return nil }
        let value = output.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: Offset.bytes, as: Float.self) }
        return Double(value)
    }

    private func call(_ key: UInt32, selector: UInt8, size: UInt32 = 0) -> Bool {
        guard connection != 0 else { return false }
        for index in input.indices { input[index] = 0 }
        write32(Offset.key, key)
        write32(Offset.keyInfoSize, size)
        input[Offset.data8] = selector

        var outputSize = Offset.total
        let connection = self.connection
        let result = input.withUnsafeBytes { inputPointer in
            output.withUnsafeMutableBytes { outputPointer in
                IOConnectCallStructMethod(
                    connection, 2,
                    inputPointer.baseAddress!, Offset.total,
                    outputPointer.baseAddress!, &outputSize
                )
            }
        }
        return result == kIOReturnSuccess && output[Offset.result] == 0
    }

    private func write32(_ offset: Int, _ value: UInt32) {
        input[offset] = UInt8(value & 0xff)
        input[offset + 1] = UInt8((value >> 8) & 0xff)
        input[offset + 2] = UInt8((value >> 16) & 0xff)
        input[offset + 3] = UInt8((value >> 24) & 0xff)
    }

    private func read32(_ offset: Int) -> UInt32 {
        UInt32(output[offset]) | UInt32(output[offset + 1]) << 8
            | UInt32(output[offset + 2]) << 16 | UInt32(output[offset + 3]) << 24
    }

    private static func fourCC(_ text: String) -> UInt32 {
        text.utf8.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }
}
