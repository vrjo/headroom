import Foundation
import Darwin

// MARK: - Speicherdruck-Stufe

/// Die Werte entsprechen `kern.memorystatus_vm_pressure_level`. Das ist derselbe
/// Wert, den macOS selbst zur Ampel-Einstufung benutzt — nicht nachgebaut, sondern
/// direkt vom Kernel abgefragt.
enum PressureLevel: Int, Comparable, Codable {
    case normal = 1
    case warning = 2
    case critical = 4

    static func < (a: PressureLevel, b: PressureLevel) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "Elevated"
        case .critical: return "Critical"
        }
    }
}

// MARK: - Momentaufnahme

struct MemorySample: Identifiable, Codable {
    /// Nicht mitgespeichert — beim Laden wird eine neue vergeben.
    private enum CodingKeys: String, CodingKey {
        case time, total, appMemory, wired, compressed, cachedFiles, free
        case fileBacked, swapTotal, swapUsed, swapRate, level
        case cpuPercent, gpuPercent, thermal
        case fan1RPM, fan2RPM, fanBreakBefore
        case watts, dcInWatts, batteryPercent, cpuTemperature, gpuTemperature
    }

    let id = UUID()
    var time: Date

    var total: UInt64
    var appMemory: UInt64
    var wired: UInt64
    var compressed: UInt64
    var cachedFiles: UInt64
    var free: UInt64
    /// Dateigestützte Seiten. Wird für „belegt“ gebraucht, siehe unten.
    var fileBacked: UInt64

    var swapTotal: UInt64
    var swapUsed: UInt64
    /// Aktive Swap-Bewegung in Bytes/s (Ein- und Auslagerungen zusammen).
    var swapRate: Double

    var level: PressureLevel

    /// Vom Modell nach der Speichermessung eingetragen — Prozessor und Grafik teilen
    /// sich denselben Messpunkt, damit alle drei Diagramme dieselbe Zeitachse haben.
    var cpuPercent: Double = 0
    var gpuPercent: Double = 0
    /// Leistungsaufnahme, sofern der Mac sie hergibt. Optional und **nachträglich**
    /// eingeführt: eine ältere `pressure.json` lädt unverändert weiter, ihre Punkte
    /// tragen nur keinen Wert. Die Kurve beginnt dann ehrlich lückig, statt Nullen zu
    /// zeigen, die nie gemessen wurden.
    var watts: Double?
    var dcInWatts: Double?
    var batteryPercent: Double?
    /// Heißester Kern und heißeste Stelle der Grafik. Optional wie die übrigen
    /// Nachzügler — ältere Aufzeichnungen laden unverändert.
    var cpuTemperature: Double?
    var gpuTemperature: Double?
    var fan1RPM: Int? = nil
    var fan2RPM: Int? = nil
    /// First point after launch or wake, even if the interruption was short.
    var fanBreakBefore: Bool?

    var fanReading: FanReading {
        FanReading(time: time, first: fan1RPM, second: fan2RPM, breakBefore: fanBreakBefore == true)
    }
    /// Wärmezustand zum Messzeitpunkt — färbt die CPU- und GPU-Kurve rückwirkend,
    /// so wie `level` die Speicherkurve.
    var thermal: PressureLevel = .normal

    /// Von Hand, damit `pressure.json` aus der Zeit vor der CPU/GPU-Erweiterung
    /// lesbar bleibt — den fehlenden Feldern wird 0 unterstellt statt zu scheitern.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        time = try c.decode(Date.self, forKey: .time)
        total = try c.decode(UInt64.self, forKey: .total)
        appMemory = try c.decode(UInt64.self, forKey: .appMemory)
        wired = try c.decode(UInt64.self, forKey: .wired)
        compressed = try c.decode(UInt64.self, forKey: .compressed)
        cachedFiles = try c.decode(UInt64.self, forKey: .cachedFiles)
        free = try c.decode(UInt64.self, forKey: .free)
        fileBacked = try c.decode(UInt64.self, forKey: .fileBacked)
        swapTotal = try c.decode(UInt64.self, forKey: .swapTotal)
        swapUsed = try c.decode(UInt64.self, forKey: .swapUsed)
        swapRate = try c.decode(Double.self, forKey: .swapRate)
        level = try c.decode(PressureLevel.self, forKey: .level)
        cpuPercent = try c.decodeIfPresent(Double.self, forKey: .cpuPercent) ?? 0
        gpuPercent = try c.decodeIfPresent(Double.self, forKey: .gpuPercent) ?? 0
        thermal = try c.decodeIfPresent(PressureLevel.self, forKey: .thermal) ?? .normal
        // Diese fünf standen zwar in der Datei, wurden aber nie zurückgelesen — der
        // Decoder ist von Hand geschrieben, und beim Nachrüsten der Felder blieb er
        // stehen. Sichtbar war es als Loch: nach einem Neustart begann die Watt-Kurve
        // bei null, obwohl `pressure.json` die Werte enthielt.
        watts = try c.decodeIfPresent(Double.self, forKey: .watts)
        dcInWatts = try c.decodeIfPresent(Double.self, forKey: .dcInWatts)
        batteryPercent = try c.decodeIfPresent(Double.self, forKey: .batteryPercent)
        cpuTemperature = try c.decodeIfPresent(Double.self, forKey: .cpuTemperature)
        gpuTemperature = try c.decodeIfPresent(Double.self, forKey: .gpuTemperature)
        func rpm(_ key: CodingKeys) -> Int? {
            guard let value = try? c.decodeIfPresent(Int.self, forKey: key),
                  (0...20000).contains(value) else { return nil }
            return value
        }
        fan1RPM = rpm(.fan1RPM)
        fan2RPM = rpm(.fan2RPM)
        fanBreakBefore = try? c.decodeIfPresent(Bool.self, forKey: .fanBreakBefore)
    }

    init(time: Date, total: UInt64, appMemory: UInt64, wired: UInt64, compressed: UInt64,
         cachedFiles: UInt64, free: UInt64, fileBacked: UInt64, swapTotal: UInt64,
         swapUsed: UInt64, swapRate: Double, level: PressureLevel) {
        self.time = time; self.total = total; self.appMemory = appMemory
        self.wired = wired; self.compressed = compressed; self.cachedFiles = cachedFiles
        self.free = free; self.fileBacked = fileBacked; self.swapTotal = swapTotal
        self.swapUsed = swapUsed; self.swapRate = swapRate; self.level = level
    }

    /// „Speicher (belegt)“ der Aktivitätsanzeige. Gegen sie gemessen: die naheliegende
    /// Summe aus App-Speicher, nicht auslagerbarem und komprimiertem Speicher ergibt
    /// rund 0,8 GiB zu wenig. Die Aktivitätsanzeige rechnet stattdessen alles außer
    /// freien und dateigestützten Seiten als belegt — das trifft ihren Wert auf
    /// 0,1 % genau.
    var used: UInt64 {
        let reclaimable = free &+ fileBacked
        return total > reclaimable ? total - reclaimable : 0
    }

    /// Höhe des Druck-Graphen. Nicht auslagerbarer (wired) plus komprimierter
    /// Speicher im Verhältnis zum Gesamtspeicher — das ist der Anteil, den das
    /// System nicht mehr durch Wegwerfen von Datei-Caches zurückholen kann.
    var pressurePercent: Double {
        guard total > 0 else { return 0 }
        return Double(wired &+ compressed) / Double(total) * 100
    }

    /// Anteil des belegten Speichers. Liegt regelmäßig weit über dem Druck — 12 von
    /// 16 GB belegt sind 75 %, erzeugen aber nur rund 28 % Druck, weil der größte
    /// Teil davon komprimierbar oder als Datei-Zwischenspeicher wegwerfbar ist.
    var usedPercent: Double {
        guard total > 0 else { return 0 }
        return Double(used) / Double(total) * 100
    }
}

// MARK: - sysctl-Hilfen

/// Liest einen `sysctl`-Wert über einen **Byte-Puffer**, nicht über einen Zeiger auf
/// eine generische Variable.
///
/// Der Compiler beanstandet den generischen Weg zu Recht: `T` könnte eine Referenz
/// enthalten, und dann zeigt der Zeiger nicht auf das, was `sysctl` zu füllen glaubt.
/// Hier kommen ausschließlich Ganzzahlen fester Größe an; der Umweg über Bytes macht
/// genau das explizit — und der Release-Build ist wieder warnungsfrei.
private func sysctlValue<T: FixedWidthInteger>(_ name: String, _ fallback: T) -> T {
    var size = MemoryLayout<T>.size
    var buffer = [UInt8](repeating: 0, count: size)
    guard sysctlbyname(name, &buffer, &size, nil, 0) == 0, size == MemoryLayout<T>.size
    else { return fallback }
    return buffer.withUnsafeBytes { $0.loadUnaligned(as: T.self) }
}

// MARK: - Sampler

/// Liest die Speicherstatistik des Systems. Alle Aufrufe sind reine Kernel-Abfragen
/// ohne Prozessstart und kosten praktisch nichts.
final class MemorySampler {
    private var pageSize: UInt64
    private var lastSwapEvents: UInt64?
    private var lastSwapTime: Date?

    init() {
        var size: vm_size_t = 0
        host_page_size(mach_host_self(), &size)
        pageSize = UInt64(size)
    }

    func sample() -> MemorySample {
        let vm = vmStatistics()
        let total = sysctlValue("hw.memsize", UInt64(0))
        let now = Date()

        // Die Seitenzähler sind teils 32-, teils 64-bittig — daher generisch.
        func bytes<T: BinaryInteger>(_ pages: T) -> UInt64 { UInt64(pages) &* pageSize }

        // Aufteilung wie in der Aktivitätsanzeige:
        //   App-Speicher   = anonyme Seiten abzüglich verwerfbarer
        //   Zwischenspeicher = dateigestützte plus verwerfbare Seiten
        let purgeable = bytes(vm.purgeable_count)
        let internalPages = bytes(vm.internal_page_count)
        let externalPages = bytes(vm.external_page_count)

        let appMemory: UInt64 = internalPages > purgeable ? internalPages - purgeable : 0
        let cachedFiles = externalPages &+ purgeable
        let wired = bytes(vm.wire_count)
        let compressed = bytes(vm.compressor_page_count)
        let free = bytes(vm.free_count)

        // Swap-Bewegung: Differenz der kumulativen Zähler seit der letzten Messung.
        let swapEvents = UInt64(vm.swapins) &+ UInt64(vm.swapouts)
        var swapRate: Double = 0
        if let previous = lastSwapEvents, let previousTime = lastSwapTime {
            let elapsed = now.timeIntervalSince(previousTime)
            if elapsed > 0.1, swapEvents >= previous {
                swapRate = Double((swapEvents - previous) &* pageSize) / elapsed
            }
        }
        lastSwapEvents = swapEvents
        lastSwapTime = now

        let swap = swapUsage()
        let rawLevel = sysctlValue("kern.memorystatus_vm_pressure_level", Int32(1))

        return MemorySample(
            time: now,
            total: total,
            appMemory: appMemory,
            wired: wired,
            compressed: compressed,
            cachedFiles: cachedFiles,
            free: free,
            fileBacked: externalPages,
            swapTotal: swap.total,
            swapUsed: swap.used,
            swapRate: swapRate,
            level: PressureLevel(rawValue: Int(rawLevel)) ?? .normal
        )
    }

    private func vmStatistics() -> vm_statistics64 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, reboundPointer, &count)
            }
        }
        guard result == KERN_SUCCESS else { return vm_statistics64() }
        return stats
    }

    private func swapUsage() -> (total: UInt64, used: UInt64) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return (0, 0) }
        return (usage.xsu_total, usage.xsu_used)
    }
}

// MARK: - Formatierung

enum ByteFormat {
    // Die Aktivitätsanzeige rechnet in 1024er-Schritten und schreibt trotzdem „GB“:
    // 17.179.869.184 Byte zeigt sie als „16,00 GB“. Wer hier in 1000er-Schritten
    // rechnet, weicht bei jedem einzelnen Wert um 7 % ab.
    private static let kib = 1024.0
    private static let mib = 1024.0 * 1024
    private static let gib = 1024.0 * 1024 * 1024

    static func string(_ bytes: UInt64) -> String {
        let value = Double(bytes)
        if value >= gib { return String(format: "%.2f GB", locale: Locale(identifier: "en_US_POSIX"), value / gib) }
        if value >= mib { return String(format: "%.0f MB", locale: Locale(identifier: "en_US_POSIX"), value / mib) }
        return String(format: "%.0f KB", locale: Locale(identifier: "en_US_POSIX"), value / kib)
    }

    /// Für Diagramm-Beschriftungen: kürzer, ohne Nachkommastellen bei MB.
    static func compact(_ bytes: UInt64) -> String {
        let value = Double(bytes)
        if value >= gib { return String(format: "%.1f GB", locale: Locale(identifier: "en_US_POSIX"), value / gib) }
        return String(format: "%.0f MB", locale: Locale(identifier: "en_US_POSIX"), value / mib)
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        if bytesPerSecond < kib { return "0 MB/s" }
        if bytesPerSecond >= gib {
            return String(format: "%.1f GB/s", locale: Locale(identifier: "en_US_POSIX"), bytesPerSecond / gib)
        }
        return String(format: "%.1f MB/s", locale: Locale(identifier: "en_US_POSIX"), bytesPerSecond / mib)
    }
}
