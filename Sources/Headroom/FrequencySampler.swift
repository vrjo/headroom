import Foundation
import IOKit

/// Die mittlere Taktfrequenz beider Kern-Cluster.
///
/// ## Warum das eine Ausnahme ist
///
/// Dieses Programm benutzt sonst nur dokumentierte Schnittstellen — deshalb gibt es
/// keine Grafiklast je Prozess und keine getrennte CPU-/GPU-Leistung. `IOReport` ist
/// **undokumentiert**: keine Header, keine Zusicherung, ein macOS-Update kann sie
/// jederzeit ändern. Der Owner hat die Ausnahme ausdrücklich entschieden, nachdem der
/// SMC nachweislich keine Frequenzen führt (kein Schlüssel im GHz-Bereich unter 2158).
///
/// Abgesichert ist sie so weit es geht: schlägt irgendein Schritt fehl — Bibliothek,
/// Symbol, Kanal, Tabelle —, bleibt `available` falsch und die Zeilen verschwinden,
/// statt Nullen zu zeigen.
///
/// ## Wie aus Verweildauern eine Frequenz wird
///
/// `IOReport` zählt je Taktstufe, wie lange der Cluster dort verbracht hat. Die
/// Differenz zweier Messungen ergibt die Verteilung im Zeitraum dazwischen; gewichtet
/// mit der Frequenz jeder Stufe und durch die Gesamtzeit geteilt, ergibt das den
/// mittleren Takt. Genau das Verfahren, das auch `powermetrics` benutzt.
///
/// ## Die Stufentabelle — gemessen, nicht geraten (16. August 2026, M4)
///
/// Sie steht im Device Tree unter `pmgr`: `voltage-states1-sram` für die E-Kerne,
/// `voltage-states5-sram` für die P-Kerne. Je Eintrag acht Byte, und das erste Feld
/// ist **Kilohertz**, nicht Hertz — als Hertz gelesen kam überall null heraus.
/// `A0 BB 0D 00` sind 900 000 kHz, also 0,90 GHz, gefolgt von `16 03` = 790 mV.
/// Die Zahl der Einträge deckt sich exakt mit der Zahl der gemeldeten Zustände:
/// 8 für ECPU, 20 für PCPU.
final class FrequencySampler {
    struct Reading {
        var available = false
        /// Mittlerer Takt der Effizienzkerne, in GHz.
        var eCluster: Double?
        /// Mittlerer Takt der Leistungskerne, in GHz.
        var pCluster: Double?
    }

    // MARK: Symbole der Bibliothek

    private typealias CopyChannels = @convention(c)
        (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    private typealias CreateSubscription = @convention(c)
        (UnsafeMutableRawPointer?, CFMutableDictionary,
         UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?)
        -> UnsafeMutableRawPointer?
    private typealias CreateSamples = @convention(c)
        (UnsafeMutableRawPointer?, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias CreateDelta = @convention(c)
        (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias ChannelName = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias StateCount = @convention(c) (CFDictionary) -> Int32
    private typealias StateResidency = @convention(c) (CFDictionary, Int32) -> Int64

    private var handle: UnsafeMutableRawPointer?
    private var createSamples: CreateSamples?
    private var createDelta: CreateDelta?
    private var channelName: ChannelName?
    private var subGroupName: ChannelName?
    private var stateCount: StateCount?
    private var stateResidency: StateResidency?

    private var subscription: UnsafeMutableRawPointer?
    private var subscribedChannels: CFMutableDictionary?
    private var previousSample: CFDictionary?

    /// Stufe → GHz, je Cluster.
    private var eFrequencies: [Double] = []
    private var pFrequencies: [Double] = []

    private(set) var available = false

    /// Die höchste Stufe je Cluster. Bezugsgröße für die Kurven im Diagramm: dort
    /// steht nicht der absolute Takt, sondern wie nah er an seinem Anschlag liegt.
    var eMaximum: Double { eFrequencies.last ?? 0 }
    var pMaximum: Double { pFrequencies.last ?? 0 }

    init() {
        guard ClusterTopology.current != nil,
              let handle = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY) else { return }
        self.handle = handle

        func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            guard let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: type)
        }

        guard let copyChannels = symbol("IOReportCopyChannelsInGroup", CopyChannels.self),
              let createSubscription = symbol("IOReportCreateSubscription", CreateSubscription.self),
              let createSamples = symbol("IOReportCreateSamples", CreateSamples.self),
              let createDelta = symbol("IOReportCreateSamplesDelta", CreateDelta.self),
              let channelName = symbol("IOReportChannelGetChannelName", ChannelName.self),
              let subGroupName = symbol("IOReportChannelGetSubGroup", ChannelName.self),
              let stateCount = symbol("IOReportStateGetCount", StateCount.self),
              let stateResidency = symbol("IOReportStateGetResidency", StateResidency.self)
        else { return }

        self.createSamples = createSamples
        self.createDelta = createDelta
        self.channelName = channelName
        self.subGroupName = subGroupName
        self.stateCount = stateCount
        self.stateResidency = stateResidency

        eFrequencies = Self.frequencies(property: "voltage-states1-sram")
        pFrequencies = Self.frequencies(property: "voltage-states5-sram")
        guard !eFrequencies.isEmpty, !pFrequencies.isEmpty else { return }

        // Ein Abonnement für die ganze Laufzeit — es einmal je Messung anzulegen wäre
        // der teuerste Teil des Ganzen.
        guard let raw = copyChannels("CPU Stats" as CFString, nil, 0, 0, 0) else { return }
        let channels = raw.takeRetainedValue()
        var subscribed: Unmanaged<CFMutableDictionary>?
        guard let subscription = createSubscription(nil, channels, &subscribed, 0, nil),
              let subscribedChannels = subscribed?.takeRetainedValue()
        else { return }

        self.subscription = subscription
        self.subscribedChannels = subscribedChannels
        available = true
    }

    deinit { if let handle { dlclose(handle) } }

    /// Vergisst die vorige Messung.
    ///
    /// Der Takt entsteht aus der **Differenz** zweier Proben. Wird nach einer Pause
    /// weitergemessen, spannt die erste Differenz über die ganze Pause — ein Mittel
    /// über Minuten, ausgegeben als wäre es von jetzt. Nach einem Schnitt fehlt der
    /// erste Wert stattdessen ehrlich, und ab dem zweiten stimmt er wieder.
    func reset() { previousSample = nil }

    /// Der Takt seit der vorigen Messung. Beim ersten Aufruf gibt es noch keine
    /// Differenz — dann bleibt das Ergebnis leer, und ab dem zweiten steht es.
    func sample() -> Reading {
        guard available, let createSamples, let createDelta, let stateCount, let stateResidency,
              let subscribedChannels,
              let current = createSamples(subscription, subscribedChannels, nil)?.takeRetainedValue()
        else { reset(); return Reading() }

        defer { previousSample = current }
        guard let previous = previousSample,
              let delta = createDelta(previous, current, nil)?.takeRetainedValue(),
              let items = (delta as NSDictionary)["IOReportChannels"] as? [Any]
        else { return Reading() }

        var eChannel: CFDictionary?
        var pChannel: CFDictionary?
        for item in items {
            guard let dictionary = item as? NSDictionary else { continue }
            let channel = dictionary as CFDictionary
            guard subGroupName?(channel)?.takeUnretainedValue() as String? == "CPU Complex Voltage States"
            else { continue }

            switch channelName?(channel)?.takeUnretainedValue() as String? {
            case "ECPU":
                guard eChannel == nil else { return Reading() }
                eChannel = channel
            case "PCPU":
                guard pChannel == nil else { return Reading() }
                pChannel = channel
            default: continue
            }
        }
        guard let eChannel, let pChannel else { return Reading() }
        return Self.reading(e: eFrequencies, p: pFrequencies,
                            eCount: Int(stateCount(eChannel)), pCount: Int(stateCount(pChannel)),
                            eResidency: { stateResidency(eChannel, Int32($0)) },
                            pResidency: { stateResidency(pChannel, Int32($0)) })
    }

    /// Eine verkürzte Zustandstabelle kann um eine Stufe versetzt sein.
    /// Vor dem ersten Zugriff müssen beide Längen exakt stimmen.
    static func reading(e: [Double], p: [Double], eCount: Int, pCount: Int,
                        eResidency: (Int) -> Int64, pResidency: (Int) -> Int64) -> Reading {
        guard eCount == e.count, pCount == p.count, eCount > 0, pCount > 0 else { return Reading() }
        let eGHz = average(over: e, residency: eResidency)
        let pGHz = average(over: p, residency: pResidency)
        return Reading(available: eGHz != nil || pGHz != nil, eCluster: eGHz, pCluster: pGHz)
    }

    private static func average(over frequencies: [Double], residency: (Int) -> Int64) -> Double? {
        var weighted = 0.0
        var total = 0.0
        for index in frequencies.indices {
            let duration = Double(residency(index))
            guard duration >= 0 else { return nil }
            weighted += duration * frequencies[index]
            total += duration
        }
        guard total > 0 else { return nil }
        let result = weighted / total
        return result.isFinite && (0.3...10).contains(result) ? result : nil
    }

    /// Die Einheit der Tabelle steht nirgends. Gemessen auf M4: Kilohertz — als Hertz
    /// gelesen ergaben sich Nullen. M1 bis M3 legen dagegen Hertz ab (so auch macmon),
    /// und dort stand ohne diese Prüfung „3204.00 GHz“. Also aus den Werten selbst
    /// entscheiden: kein Kern taktet über 100 GHz, ein Eintrag über 10⁸ ist folglich
    /// Hertz. Was danach nicht in 0,3 bis 10 GHz liegt, ist ein unbekanntes Format —
    /// dann lieber keine Taktkurve als eine erfundene.
    static func gigahertz(_ raw: [UInt32]) -> [Double] {
        guard let largest = raw.max(), largest > 0 else { return [] }
        let divisor: Double = largest > 100_000_000 ? 1_000_000_000 : 1_000_000
        let result = raw.map { Double($0) / divisor }
        guard result.allSatisfy({ (0.3...10).contains($0) }),
              zip(result, result.dropFirst()).allSatisfy(<) else { return [] }
        return result
    }

    /// Liest eine Stufentabelle aus dem Device Tree.
    private static func frequencies(property: String) -> [Double] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("AppleARMIODevice"), &iterator
        ) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        // Holen am Schleifenkopf, Freigeben im `defer`. Vorher holte das `defer` den
        // nächsten Eintrag — und bei einem frühen `return` wurde der nie freigegeben.
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var name = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(entry, &name)
            guard String(cString: name) == "pmgr" else { continue }

            guard let data = IORegistryEntryCreateCFProperty(
                entry, property as CFString, kCFAllocatorDefault, 0
            )?.takeRetainedValue() as? Data, data.count.isMultiple(of: 8) else { return [] }

            var raw: [UInt32] = []
            var offset = 0
            while offset + 8 <= data.count {
                raw.append(data.withUnsafeBytes {
                    $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                })
                offset += 8
            }
            return gigahertz(raw)
        }
        return []
    }
}
