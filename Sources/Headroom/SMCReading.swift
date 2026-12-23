import Foundation
import IOKit

/// Lesender Zugang zum System Management Controller.
///
/// Eine Klasse für alle Leser — `PowerSampler` und `ThermalSampler` teilen sie sich.
/// Die 80-Byte-Struktur mit ihren festen Offsets zweimal zu pflegen wäre die sichere
/// Art, sie auseinanderlaufen zu lassen.
///
/// ## Warum ein roher Puffer statt einer Swift-Struktur
///
/// Die Anfragestruktur des SMC ist 80 Byte groß. Als `struct` nachgebaut kam sie auf
/// 76 — Swift sagt nichts über sein Speicherlayout zu, und drei Byte Auffüllung hinter
/// `keyInfo` fehlten. Der Treiber quittierte daraufhin jeden Aufruf mit
/// `kIOReturnBadArgument`.
///
/// Diese Klasse liest ausschließlich SMC-Werte.
final class SMCReader {
    private var connection: io_connect_t = 0
    // Inject the same fixed-size buffer interface for transport and decoding tests.
    typealias Transport = ([UInt8], inout [UInt8], inout Int) -> kern_return_t
    private let transport: Transport?
    var available: Bool { connection != 0 || transport != nil }

    init(transport: Transport? = nil) {
        self.transport = transport
        guard transport == nil else { return }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        if IOServiceOpen(service, mach_task_self_, 0, &connection) != kIOReturnSuccess {
            connection = 0
        }
    }

    deinit { if connection != 0 { IOServiceClose(connection) } }

    /// Größe und Typ eines Schlüssels. Beides ändert sich auf einem Gerät nie, deshalb
    /// merken sich die Aufrufer das Ergebnis.
    struct Info {
        let size: UInt32
        let type: String
        var attributes: UInt8 = 0
        var isFloat4: Bool { size == 4 && type == "flt " }
        var isWritable: Bool { (attributes & 0x40) != 0 }
    }

    func info(_ key: String) -> Info? {
        guard let out = call(key: fourCC(key), selector: Selector.keyInfo) else { return nil }
        return Info(size: read32(out, Offset.keyInfoSize),
                    type: fourCCString(read32(out, Offset.keyInfoType)),
                    attributes: out[Offset.keyInfoAttributes])
    }

    /// Vierbyte-Fließkommawert — das Format aller Temperatur- und Leistungswerte.
    func float(_ key: String, size: UInt32 = 4) -> Double? {
        guard let out = call(key: fourCC(key), selector: Selector.readKey, size: size),
              size == 4 else { return nil }
        let bytes = Array(out[Offset.bytes..<(Offset.bytes + 4)])
        let value = Double(bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
        return value.isFinite ? value : nil
    }

    func uint8(_ key: String) -> UInt8? {
        guard let info = info(key), info.type == "ui8 ", info.size == 1,
              let out = call(key: fourCC(key), selector: Selector.readKey, size: 1) else { return nil }
        return out[Offset.bytes]
    }

    /// Big-endian unsigned fixed point with two fractional bits.
    func fpe2(_ key: String) -> Double? {
        guard let info = info(key) else { return nil }
        return fpe2(key, info: info)
    }

    func fpe2(_ key: String, info: Info) -> Double? {
        guard info.type == "fpe2", info.size == 2,
              let out = call(key: fourCC(key), selector: Selector.readKey, size: 2) else { return nil }
        return Double(Int(out[Offset.bytes]) * 256 + Int(out[Offset.bytes + 1])) / 4
    }

    /// Alle Schlüsselnamen. Teuer — nur beim Start aufrufen, nie im Takt.
    func allKeyNames() -> [String] {
        guard let raw = call(key: fourCC("#KEY"), selector: Selector.readKey, size: 4) else { return [] }
        let count = (0..<4).reduce(UInt32(0)) { $0 << 8 | UInt32(raw[Offset.bytes + $1]) }
        var names: [String] = []
        names.reserveCapacity(Int(count))
        for index in 0..<count {
            guard let out = call(key: 0, selector: Selector.keyFromIndex, index: index) else { continue }
            names.append(fourCCString(read32(out, Offset.key)))
        }
        return names
    }

    // MARK: Verkehr

    private enum Offset {
        static let key = 0, keyInfoSize = 28, keyInfoType = 32, keyInfoAttributes = 36
        static let result = 40, data8 = 42, data32 = 44, bytes = 48, total = 80
    }

    private enum Selector {
        static let readKey: UInt8 = 5
        static let keyFromIndex: UInt8 = 8
        static let keyInfo: UInt8 = 9
    }

    private func call(key: UInt32, selector: UInt8, size: UInt32 = 0, index: UInt32 = 0) -> [UInt8]? {
        guard available else { return nil }
        var input = [UInt8](repeating: 0, count: Offset.total)
        var output = [UInt8](repeating: 0, count: Offset.total)
        write32(&input, Offset.key, key)
        write32(&input, Offset.keyInfoSize, size)
        write32(&input, Offset.data32, index)
        input[Offset.data8] = selector

        var outputSize = Offset.total
        let result: kern_return_t
        if let transport {
            result = transport(input, &output, &outputSize)
        } else {
            result = input.withUnsafeBytes { inputPointer in
                output.withUnsafeMutableBytes { outputPointer in
                    IOConnectCallStructMethod(
                        connection, 2,
                        inputPointer.baseAddress!, Offset.total,
                        outputPointer.baseAddress!, &outputSize
                    )
                }
            }
        }
        guard result == kIOReturnSuccess, outputSize == Offset.total,
              output.count == Offset.total, output[Offset.result] == 0 else { return nil }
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
