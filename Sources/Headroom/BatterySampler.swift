import Foundation
import IOKit
import IOKit.ps
import os

/// Liest den Akku aus zwei Quellen, weil keine allein reicht.
///
/// `IOPSCopyPowerSourcesInfo` kennt Ladung, Quelle und Restzeit und meldet sich von
/// selbst, wenn sich etwas ändert — **kein Abfragen im Takt**. Kapazitäten, Zyklen,
/// Temperatur und die Daten des Netzteils stehen dagegen nur in der IORegistry unter
/// `AppleSmartBattery`; die wird beim Melden gelesen und darüber hinaus nur, solange
/// die Energie-Ansicht offen ist. Strom und Leistung ändern sich laufend, aber niemand
/// sieht sie, wenn das Fenster zu ist.
///
/// Ohne Akku — jeder Desktop-Mac — bleibt `available` falsch und die beiden Abschnitte
/// verschwinden. Kein Sonderfall, keine Nullen.
@MainActor
final class BatterySampler {
    struct Reading {
        var available = false

        /// Ladung in Prozent.
        var charge: Double?
        var isCharging = false
        var isCharged = false
        var onAC = false
        /// Verbleibende Minuten; negativ oder fehlend heißt „wird noch berechnet".
        var minutesRemaining: Int?

        var maxCapacity: Int?
        var designCapacity: Int?
        var cycleCount: Int?
        /// In Grad Celsius.
        var temperature: Double?
        var voltage: Double?
        /// In Milliampere, **mit Vorzeichen**: positiv lädt, negativ entlädt. Gemessen am
        /// 10.10.2026 an einem 30-W-Netzteil unter Last: −173 bis −280 mA, während das
        /// SMC den Akku 1,3 bis 3 W zuschießen sah und IOPS weiter „lädt“ meldete.
        var amperage: Int?

        /// Die Nennwerte des Netzteils, nicht der aktuelle Fluss.
        var adapterMaxWatts: Double?
        var adapterVoltage: Double?
        var adapterAmperage: Double?
        var adapterName: String?

        /// Anteil der heutigen Maximal- an der Auslieferungskapazität.
        var health: Double? {
            guard let maxCapacity, let designCapacity, designCapacity > 0 else { return nil }
            return Double(maxCapacity) / Double(designCapacity) * 100
        }

        /// Was in der Zustandszeile steht. „On hold" ist der Fall, den macOS
        /// „optimiertes Laden" nennt: am Netz, nicht voll, und lädt trotzdem nicht.
        var state: String {
            if isCharged { return "Charged" }
            // IOPS meldet „lädt“ auch dann, wenn der Akku am Netzteil zuschießt — der
            // Strom sagt die Wahrheit.
            if onAC, let amperage, amperage < -50 { return "Battery assisting" }
            if isCharging { return "Charging" }
            if onAC { return "On hold" }
            return "Discharging"
        }

        /// Lädt der Akku wirklich? Nur dann gibt es eine Restzeit bis voll.
        var reallyCharging: Bool { isCharging && (amperage ?? 1) >= 0 }
    }

    // Auch bei ausgeblendeter Anzeige kann das Kabel zwischen zwei Aufrufen
    // des Trackers ab- und wieder angesteckt werden.
    struct SourceClock: Sendable {
        private let generation = OSAllocatedUnfairLock<UInt64?>(initialState: nil)

        func reset() { generation.withLock { $0 = ($0 ?? 0) &+ 1 } }

        func sample() -> (generation: UInt64, uptime: TimeInterval)? {
            guard let current = generation.withLock({ $0 }) else { return nil }
            return (current, ProcessInfo.processInfo.systemUptime)
        }
    }

    nonisolated static let sourceClock = SourceClock()

    private(set) var reading = Reading()
    typealias SourceFactory = (IOPowerSourceCallbackType, UnsafeMutableRawPointer) -> CFRunLoopSource?
    private let makeSource: SourceFactory
    private let readBattery: () -> Reading
    private var notificationSource: CFRunLoopSource?
    private var onChange: (() -> Void)?

    init(readBattery: @escaping () -> Reading = BatterySampler.readHardware,
         makeSource: @escaping SourceFactory = {
             IOPSNotificationCreateRunLoopSource($0, $1)?.takeRetainedValue()
         }) {
        self.readBattery = readBattery
        self.makeSource = makeSource
    }

    deinit {
        if let notificationSource { CFRunLoopSourceInvalidate(notificationSource) }
    }

    /// Meldet sich, wenn macOS eine Änderung schickt. Der Aufrufer bekommt Bescheid und
    /// kann die Anzeige auffrischen.
    func start(onChange: @escaping () -> Void) {
        let needsInitialReading = notificationSource == nil
        stop()
        self.onChange = onChange
        if needsInitialReading {
            Self.sourceClock.reset()
            refresh()
        }

        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = makeSource({ context in
            guard let context else { return }
            // This source is installed exclusively on the main run loop.
            MainActor.assumeIsolated {
                Unmanaged<BatterySampler>.fromOpaque(context).takeUnretainedValue().handleNotification()
            }
        }, context) else { return }

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        notificationSource = source
    }

    func stop() {
        onChange = nil
        guard let source = notificationSource else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFRunLoopSourceInvalidate(source)
        notificationSource = nil
    }

    private func handleNotification() {
        refresh()
        onChange?()
    }

    /// Vollständig neu lesen. Beim Melden ohnehin, sonst nur bei offener Ansicht.
    func refresh() {
        let fresh = readBattery()
        if onChange != nil, reading.available != fresh.available || reading.onAC != fresh.onAC {
            Self.sourceClock.reset()
        }
        reading = fresh
    }

    nonisolated private static func readHardware() -> Reading {
        var fresh = Reading()
        readPowerSources(into: &fresh)
        if fresh.available { readSmartBattery(into: &fresh) }
        return fresh
    }

    // MARK: IOPS — Ladung, Quelle, Restzeit

    nonisolated private static func readPowerSources(into reading: inout Reading) {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return }

        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(snapshot, source)?
                .takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
            else { continue }

            reading.available = true

            if let current = description[kIOPSCurrentCapacityKey] as? Double,
               let max = description[kIOPSMaxCapacityKey] as? Double, max > 0 {
                let percent = current / max * 100
                if percent.isFinite, (0...100).contains(percent) {
                    reading.charge = percent
                }
            }
            reading.isCharging = description[kIOPSIsChargingKey] as? Bool ?? false
            reading.isCharged = description[kIOPSIsChargedKey] as? Bool ?? false
            reading.onAC = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue

            // macOS meldet -1, solange es rechnet, und 0, wenn es nichts zu rechnen
            // gibt — am Netz etwa, wo keine Restzeit existiert. Beides heißt „keine
            // Angabe" und nicht „in null Minuten leer"; angezeigt wurde sonst
            // „82 % · 0:00 h" neben einem vollen Akku am Netzteil.
            let key = reading.isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
            if let minutes = description[key] as? Int, minutes > 0 {
                reading.minutesRemaining = minutes
            }
        }
    }

    // MARK: IORegistry — Kapazität, Zyklen, Temperatur, Netzteil

    nonisolated private static func readSmartBattery(into reading: inout Reading) {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault, IOServiceMatching("AppleSmartBattery")
        )
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }

        var raw: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &raw, kCFAllocatorDefault, 0)
                == KERN_SUCCESS,
              let properties = raw?.takeRetainedValue() as? [String: Any]
        else { return }

        // **Nicht** `MaxCapacity`: der Schlüssel führt auf diesem Mac eine Prozentzahl
        // (100), nicht Milliamperestunden — als Kapazität gelesen ergäbe er 100 mAh
        // neben 5760 mAh Auslieferungskapazität und eine Gesundheit von 1,7 %.
        reading.maxCapacity = properties["AppleRawMaxCapacity"] as? Int
        reading.designCapacity = properties["DesignCapacity"] as? Int
        reading.cycleCount = properties["CycleCount"] as? Int
        reading.voltage = (properties["Voltage"] as? Int).map { Double($0) / 1000 }
        reading.amperage = properties["Amperage"] as? Int

        // Hundertstel Grad: der Rohwert lag bei 3057, und von den drei denkbaren
        // Deutungen — 3057 °C, 305,7 °C, 30,57 °C — bleibt genau eine übrig.
        if let hundredths = properties["Temperature"] as? Int {
            reading.temperature = Double(hundredths) / 100
        }

        if let adapter = properties["AdapterDetails"] as? [String: Any] {
            // `Watts` ist die **Nennleistung** des Netzteils (hier 34 für ein 35-W-Gerät),
            // und Spannung mal Strom ergibt genau dieselbe Zahl: 20 V × 1,7 A. Das ist
            // der ausgehandelte Vertrag, nicht der aktuelle Fluss. Was gerade wirklich
            // fließt, sagt der SMC — deshalb steht die Momentanleistung dort und nicht
            // hier.
            reading.adapterMaxWatts = (adapter["Watts"] as? Int).map(Double.init)
            reading.adapterVoltage = (adapter["AdapterVoltage"] as? Int).map { Double($0) / 1000 }
            reading.adapterAmperage = (adapter["Current"] as? Int).map { Double($0) / 1000 }
            reading.adapterName = adapter["Name"] as? String
        }
    }
}
