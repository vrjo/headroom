import Foundation
import Darwin
import IOKit

// MARK: - CPU

/// Zwei Leistungsstufen allein reichen nicht: Mac17,9 meldet „Super“ und
/// „Performance“. Dafür wären sowohl die E/P-Namen als auch die Zuordnung falsch.
struct ClusterTopology {
    let performance: Int
    let efficiency: Int

    init?(levels: Int, first: String?, second: String?, performance: Int, efficiency: Int, total: Int) {
        guard levels == 2, first == "Performance", second == "Efficiency",
              performance > 0, efficiency > 0, performance < total,
              efficiency == total - performance else { return nil }
        self.performance = performance
        self.efficiency = efficiency
    }

    static let current: ClusterTopology? = {
        func count(_ name: String) -> Int {
            var value: Int32 = 0
            var size = MemoryLayout<Int32>.size
            guard sysctlbyname(name, &value, &size, nil, 0) == 0,
                  size == MemoryLayout<Int32>.size else { return 0 }
            return Int(value)
        }
        func label(_ name: String) -> String? {
            var bytes = [UInt8](repeating: 0, count: 64)
            var size = bytes.count
            guard sysctlbyname(name, &bytes, &size, nil, 0) == 0,
                  size > 1, size <= bytes.count, bytes[size - 1] == 0 else { return nil }
            return String(bytes: bytes.prefix(size - 1), encoding: .utf8)
        }
        return ClusterTopology(levels: count("hw.nperflevels"),
                               first: label("hw.perflevel0.name"), second: label("hw.perflevel1.name"),
                               performance: count("hw.perflevel0.logicalcpu"),
                               efficiency: count("hw.perflevel1.logicalcpu"), total: count("hw.logicalcpu"))
    }()
}

/// Liest die Gesamtauslastung des Prozessors. Ein Aufruf von `host_processor_info`
/// je Messung — dieselbe Kostenklasse wie die Speicherabfrage, praktisch gratis.
final class CPUSampler {
    struct Reading {
        var usagePercent: Double = 0
        /// Mittlere Lastwarteschlange der letzten Minute.
        var load: Double = 0
        var coreCount: Int = 0
        /// Leistungs- und Effizienzkerne, auf Intel bleibt `efficiencyCores` 0.
        var performanceCores: Int = 0
        var efficiencyCores: Int = 0
        /// Auslastung je Cluster. Auf Intel bleiben beide 0 und die Ansicht lässt die
        /// Zeilen weg — ein Rechner ohne zwei Cluster soll nicht so tun, als hätte er sie.
        var pCoreUsagePercent: Double = 0
        var eCoreUsagePercent: Double = 0
        /// Falsch bei der allerersten Messung: Auslastung entsteht aus einer Differenz,
        /// und ohne Vorwert gibt es keine. Die Nullen darin sind dann nicht gemessen und
        /// dürfen weder in den Verlauf noch in die Glättung.
        var measured = false
    }

    private var previousTicks: [UInt32] = []

    /// **Gemessen, nicht angenommen** (16. August 2026, M4, 4 P- + 6 E-Kerne):
    /// Im Array von `host_processor_info` stehen die **E-Kerne vorn** — Indizes
    /// 0 … `efficiencyCores - 1` —, die P-Kerne dahinter.
    ///
    /// Belegt in beide Richtungen, jede Messung in einem eigenen Prozess: sechs
    /// Threads mit `.background` lasteten ausschließlich die Kerne 0–5 aus, vier
    /// Threads mit `.userInteractive` ausschließlich die Kerne 6–9. Kein Überlapp.
    ///
    /// Die Namen der sysctl-Schlüssel führen dabei in die Irre: `hw.perflevel0` ist
    /// die *schnellste* Ebene, also die P-Kerne — im Array liegen sie trotzdem hinten.
    /// Wer die Reihenfolge aus den Schlüsselnamen ableitet, vertauscht die Cluster.

    func sample() -> Reading {
        var reading = Reading()

        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) > 0, loads[0].isFinite, loads[0] >= 0 { reading.load = loads[0] }

        var coreCount: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard host_processor_info(
            host, PROCESSOR_CPU_LOAD_INFO, &coreCount, &info, &count
        ) == KERN_SUCCESS, let info else { return reading }

        defer {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(bitPattern: info),
                vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.size)
            )
        }

        let states = Int(CPU_STATE_MAX)
        guard coreCount > 0, Int(count) == Int(coreCount) * states else {
            previousTicks = []
            return reading
        }
        reading.coreCount = Int(coreCount)
        let topology = ClusterTopology.current
        let efficiencyCores = topology?.efficiency ?? 0
        let ticks = UnsafeBufferPointer(start: info, count: Int(count)).map { UInt32(bitPattern: $0) }
        if previousTicks.count == ticks.count {
            var busy: UInt64 = 0
            var total: UInt64 = 0
            // Je Cluster getrennt mitgezählt — dieselben Deltas, nur zweimal summiert.
            // Ein zweiter `host_processor_info`-Aufruf käme nicht in Frage: er würde
            // die Deltas beider Aufrufer halbieren.
            var clusterBusy = (p: UInt64(0), e: UInt64(0))
            var clusterTotal = (p: UInt64(0), e: UInt64(0))
            for core in 0..<Int(coreCount) {
                for state in 0..<states {
                    let index = core * states + state
                    let delta = UInt64(ticks[index] &- previousTicks[index])
                    total &+= delta
                    if state != Int(CPU_STATE_IDLE) { busy &+= delta }

                    if core < efficiencyCores {
                        clusterTotal.e &+= delta
                        if state != Int(CPU_STATE_IDLE) { clusterBusy.e &+= delta }
                    } else {
                        clusterTotal.p &+= delta
                        if state != Int(CPU_STATE_IDLE) { clusterBusy.p &+= delta }
                    }
                }
            }
            reading.measured = total > 0
            if total > 0 { reading.usagePercent = Double(busy) / Double(total) * 100 }
            if let topology, topology.performance + topology.efficiency == reading.coreCount,
               clusterTotal.e > 0, clusterTotal.p > 0 {
                reading.performanceCores = topology.performance
                reading.efficiencyCores = topology.efficiency
                reading.eCoreUsagePercent = Double(clusterBusy.e) / Double(clusterTotal.e) * 100
                reading.pCoreUsagePercent = Double(clusterBusy.p) / Double(clusterTotal.p) * 100
            }
        }
        previousTicks = ticks
        return reading
    }
}

// MARK: - GPU

/// Liest die Auslastung der Grafikeinheit aus der IORegistry — die
/// `PerformanceStatistics` des `IOAccelerator`-Treibers, derselbe Ort, aus dem auch
/// andere Werkzeuge ohne Root schöpfen. Ein Registry-Zugriff je Messung.
///
/// Was es dort **nicht** gibt: GPU-Verbrauch je Prozess. Den zeigt die
/// Aktivitätsanzeige über private Schnittstellen; öffentlich ist er nicht zugänglich,
/// und die Oberfläche sagt das, statt Zahlen zu erfinden.
final class GPUSampler {
    struct Reading {
        // Bestehende Anzeigen benötigen endliche Doubles. Nur die optionalen
        // Rohwerte unterscheiden eine gemessene Null von einem fehlenden Kanal.
        var available = false
        var utilization: Double = 0
        var rendererUtilization: Double = 0
        var tilerUtilization: Double = 0
        var memoryUsed: UInt64 = 0
        var memoryAllocated: UInt64 = 0

        var memoryPercent: Double? {
            guard memoryAllocated > 0, memoryUsed <= memoryAllocated else { return nil }
            return Double(memoryUsed) / Double(memoryAllocated) * 100
        }

        var devicePercent: Double? { available ? utilization : nil }
        private(set) var hasRenderer = false
        private(set) var hasTiler = false
        var rendererPercent: Double? { hasRenderer ? rendererUtilization : nil }
        var tilerPercent: Double? { hasTiler ? tilerUtilization : nil }

        mutating func include(_ statistics: [String: Any]) {
            func number(_ key: String) -> NSNumber? {
                guard let value = statistics[key] as? NSNumber,
                      CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
                return value
            }
            func percent(_ key: String) -> Double? {
                Band.validPercent(number(key)?.doubleValue)
            }
            // Keine Umwandlung über Double: UInt64.max würde zu 2^64 gerundet.
            func bytes(_ key: String) -> UInt64? {
                guard let value = number(key) else { return nil }
                return UInt64(exactly: value)
            }
            // Nur zusammengehörige Zähler summieren. Der Quotient wird in
            // der Ansicht als ganzzahliger Prozentwert ausgegeben.
            if let used = bytes("In use system memory"), let allocated = bytes("Alloc system memory"),
               used <= allocated {
                memoryUsed = saturatingAdd(memoryUsed, used)
                memoryAllocated = saturatingAdd(memoryAllocated, allocated)
            }
            guard let device = percent("Device Utilization %") else { return }
            available = true
            utilization = max(utilization, device)
            if let renderer = percent("Renderer Utilization %") {
                rendererUtilization = max(rendererUtilization, renderer)
                hasRenderer = true
            }
            if let tiler = percent("Tiler Utilization %") {
                tilerUtilization = max(tilerUtilization, tiler)
                hasTiler = true
            }
        }

        private func saturatingAdd(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
            let (sum, overflow) = lhs.addingReportingOverflow(rhs)
            return overflow ? UInt64.max : sum
        }
    }

    /// Die Beschleuniger werden **einmal** gesucht und behalten. Die Suche liefert bei
    /// jedem Aufruf dasselbe Ergebnis, und im Sekundentakt ist sie der teurere Teil.
    private var accelerators: [io_registry_entry_t] = []
    private var searched = false

    deinit {
        for entry in accelerators { IOObjectRelease(entry) }
    }

    private func entries() -> [io_registry_entry_t] {
        if searched { return accelerators }
        searched = true

        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator
        ) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            accelerators.append(entry)   // bewusst gehalten, nicht freigegeben
            entry = IOIteratorNext(iterator)
        }
        return accelerators
    }

    func sample() -> Reading {
        var reading = Reading()

        for entry in entries() {
            // Nur der eine gebrauchte Schlüssel. `IORegistryEntryCreateCFProperties`
            // baut den vollständigen Eigenschaftsbaum des Treibers auf — Hunderte
            // Einträge, von denen fünf gelesen werden. Das war der mit Abstand teuerste
            // Posten des Ticks.
            guard let raw = IORegistryEntryCreateCFProperty(
                    entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
                  ),
                  let statistics = raw.takeRetainedValue() as? [String: Any]
            else { continue }

            reading.include(statistics)
        }

        // War nichts lesbar, sind die gemerkten Einträge veraltet — etwa weil ein
        // externer Beschleuniger abgezogen wurde. Dann beim nächsten Mal neu suchen,
        // statt dauerhaft blind zu bleiben.
        if !reading.available && searched {
            for entry in accelerators { IOObjectRelease(entry) }
            accelerators = []
            searched = false
        }
        return reading
    }
}

// MARK: - Wärmezustand

extension PressureLevel {
    /// Der Wärmezustand ist für Prozessor und Grafik das, was der Speicherdruck für
    /// den Arbeitsspeicher ist: die Einschätzung des Systems selbst, nicht unsere.
    /// `.serious` heißt, macOS drosselt bereits — deshalb rot und nicht erst bei
    /// `.critical`.
    static func fromThermal(_ state: ProcessInfo.ThermalState) -> PressureLevel {
        switch state {
        case .nominal: return .normal
        case .fair: return .warning
        default: return .critical
        }
    }
}
