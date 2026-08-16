import Foundation
import Darwin
import IOKit

// MARK: - CPU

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
    }

    private var previousTicks: [UInt32] = []

    private static func sysctlInt(_ name: String) -> Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return 0 }
        return Int(value)
    }

    private let performanceCores = CPUSampler.sysctlInt("hw.perflevel0.logicalcpu")
    private let efficiencyCores = CPUSampler.sysctlInt("hw.perflevel1.logicalcpu")

    func sample() -> Reading {
        var reading = Reading()
        reading.performanceCores = performanceCores
        reading.efficiencyCores = efficiencyCores

        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) > 0 { reading.load = loads[0] }

        var coreCount: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        guard host_processor_info(
            mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &coreCount, &info, &count
        ) == KERN_SUCCESS, let info else { return reading }

        reading.coreCount = Int(coreCount)

        // Die Zähler sind kumulativ; die Auslastung ist der Anteil der Nicht-Idle-Ticks
        // seit der letzten Messung, über alle Kerne zusammen (0–100).
        let ticks = UnsafeBufferPointer(start: info, count: Int(count)).map { UInt32(bitPattern: $0) }
        defer {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(bitPattern: info),
                vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.size)
            )
        }

        if previousTicks.count == ticks.count {
            var busy: UInt64 = 0
            var total: UInt64 = 0
            let states = Int(CPU_STATE_MAX)
            for core in 0..<Int(coreCount) {
                for state in 0..<states {
                    let index = core * states + state
                    let delta = UInt64(ticks[index] &- previousTicks[index])
                    total &+= delta
                    if state != Int(CPU_STATE_IDLE) { busy &+= delta }
                }
            }
            if total > 0 { reading.usagePercent = Double(busy) / Double(total) * 100 }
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
        var available = false
        var utilization: Double = 0
        var rendererUtilization: Double = 0
        var tilerUtilization: Double = 0
        /// Vom Grafiktreiber belegter Teil des gemeinsamen Speichers.
        var memoryUsed: UInt64 = 0
        var memoryAllocated: UInt64 = 0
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

            func number(_ key: String) -> Double {
                if let value = statistics[key] as? Double { return value }
                if let value = statistics[key] as? Int { return Double(value) }
                return 0
            }

            reading.available = true
            // Bei mehreren Beschleunigern zählt der ausgelastetste.
            reading.utilization = max(reading.utilization, number("Device Utilization %"))
            reading.rendererUtilization = max(reading.rendererUtilization, number("Renderer Utilization %"))
            reading.tilerUtilization = max(reading.tilerUtilization, number("Tiler Utilization %"))
            reading.memoryUsed &+= UInt64(max(number("In use system memory"), 0))
            reading.memoryAllocated &+= UInt64(max(number("Alloc system memory"), 0))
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
