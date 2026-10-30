import Foundation
import IOKit
import os

/// Die einzige Stelle im Programm, die in den SMC **schreibt**.
///
/// ## Die Allowlist ist die Wahrheit
///
/// Genau diese Schlüssel, jeder mit erwarteter Größe. Ein Schreibversuch
/// außerhalb dieser Liste ist ein Programmierfehler, kein Laufzeitfall: er bricht im
/// Debug-Build ab, statt still etwas anderes zu tun. Der Daemon läuft als Root — die
/// Liste ist das, was ihn davon abhält, mehr zu können, als er soll.
///
/// ## Jeder Write wird nachgelesen
///
/// Vorher lesen, schreiben, zurücklesen, vergleichen. Weicht der Wert ab, gilt der
/// Schreibvorgang als gescheitert und der Aufrufer stellt den Werkszustand her. Nie
/// in einem halben Zustand weitermachen — die Reihenfolge der Sicherheit ist Akku vor
/// Funktion.
///
/// ## Polarität von `CHTE` — am Gerät bewiesen (17. August 2026, M4)
///
/// `CHTE = 1` **sperrt** das Laden, `CHTE = 0` gibt es frei. Das ist die umgekehrte
/// Bedeutung dessen, was der Name nahelegt.
///
/// Zuerst war es nur abgelesen: mit laufendem Battery Toolkit („Charging On Hold")
/// stand der Schlüssel auf 1 und der Mac lud nicht, danach auf 0 und er lud. Eine
/// Beobachtung an fremder Software beweist aber nur eine Gleichzeitigkeit.
///
/// Der Beweis kam am 17. August 2026 mit dem **ersten überwachten Write**: bei laufender
/// Ladung `CHTE = 1` geschrieben — die Ladung hörte sichtbar auf —, drei Sekunden später
/// `CHTE = 0` — sie lief weiter. Danach standen `CHTE` und `CHIE` beide wieder auf 0 und
/// der Mac lud mit 2648 mA. Damit ist die Wirkung belegt, nicht nur das Register.
///
/// `CHIE = 1` schaltet den Netzteil-Eingang ab, `0` lässt ihn an — die Zahlen folgen
/// hier dem Namen. **Noch ungeprüft:** dieser Schlüssel ist bis heute nie geschrieben
/// worden, er gehört zu Schritt 4 (Entladen über dem Limit).
///
/// ## Ältere Firmware: `CH0B` + `CH0C` statt `CHTE`
///
/// Wer `CHTE` nicht führt — M1 bis M3 mit älterer Firmware, gemeldet an einem M1
/// MacBook Pro 13" am 30. Oktober 2026 —, schaltet das Laden über das Paar `CH0B` und
/// `CH0C`, je ein Byte: `02` sperrt, `00` gibt frei. Beide werden immer gemeinsam
/// gesetzt; so machen es batt und AlDente auf dieser Generation. **Am Gerät noch nicht
/// bewiesen** — deshalb bleibt das Limit dort aus, bis die Gatterprüfung am Ladestrom
/// es belegt hat, genau wie bei `CHTE` am M4.
///
/// Nach außen ändert sich nichts: `.chargeGate` heißt weiter „1 = gesperrt, 0 = frei",
/// und dieser Writer übersetzt es in den Schlüssel, den das Gerät führt. Die Regel im
/// Daemon war schon immer ein einfaches An/Aus und braucht keinen zweiten Pfad.
enum SMCKey: String, CaseIterable {
    /// Ladegatter. 1 = gesperrt, 0 = frei.
    case chargeGate = "CHTE"
    /// Netzteil-Eingang. 1 = aus, 0 = an.
    case adapterInput = "CHIE"
    /// Ladegatter älterer Firmware, immer paarweise. 2 = gesperrt, 0 = frei.
    case legacyGateB = "CH0B"
    case legacyGateC = "CH0C"

    /// Was der Schlüssel auf diesem Gerät melden muss, damit wir ihn anfassen.
    var expectedSize: UInt32 {
        switch self {
        case .chargeGate: return 4
        case .adapterInput, .legacyGateB, .legacyGateC: return 1
        }
    }
}

/// Welche Bauform des Ladegatters dieses Gerät führt.
enum GateKind: String {
    /// `CHTE`, ein Schlüssel.
    case modern
    /// `CH0B` + `CH0C`, immer gemeinsam.
    case legacy
}

/// **Gerüst zur Suche, kein Teil des Betriebs.**
///
/// Diese Schlüssel stehen nicht in `SMCKey` und werden im Regelbetrieb nie angefasst.
/// Sie existieren nur, solange die Frage offen ist, welcher Schlüssel den
/// Netzteil-Eingang aussetzt. Sobald die Antwort feststeht, wandert der eine Treffer in
/// `SMCKey` und diese Liste verschwindet.
///
/// ## Wie die Liste zustande kam
///
/// Aus den 2158 Schlüsseln dieses M4 alle, deren Name nach Netzteil (`AC…`) oder Laden
/// (`CH…`) klingt und die klein genug für einen Schalter sind. Ausgeschlossen bleibt
/// alles, was nach Messwert oder Aushandlung aussieht — `ACPW` etwa führt die Wattzahl
/// des Netzteils, und daran zu drehen hieße, die Versorgung neu zu verhandeln.
///
/// ## Beide Richtungen, nicht nur eine
///
/// Der erste Anlauf schrieb überall `1`. Das war die halbe Suche: mehrere dieser
/// Schlüssel stehen im Normalbetrieb bereits auf `1` — bei ihnen ist `0` die Frage, und
/// `1` bedeutet gar nichts. Getestet wird deshalb immer das **Gegenteil des aktuellen
/// Werts**; nur bei `CHIE` zusätzlich `2` und `3`, weil dort `1` nachweislich abgelehnt
/// wird, der Schlüssel selbst aber beschreibbar ist.
enum ProbeKey: String, CaseIterable {
    // Stehen normalerweise auf 0.
    case chie = "CHIE", acie = "ACIE", chil = "CHIL", chio = "CHIO"
    case chib = "CHIB", chic = "CHIC", chsc = "CHSC", chse = "CHSE"
    case chst = "CHST", chrt = "CHRT", chcf = "CHCF"
    // Stehen normalerweise auf 1 — hier ist das Abschalten die Frage.
    case chce = "CHCE", chcc = "CHCC", chcr = "CHCR"
    case acfp = "ACFP", acs = "AC-S", acap = "ACAP", accp = "ACCP"

    /// Was probiert wird, gemessen am aktuellen Wert: immer das Gegenteil. Steht er
    /// auf null, auch `2` — die alte Generation sperrte das Laden mit `02`, nicht `01`.
    func values(current: UInt32) -> [UInt32] {
        if self == .chie { return current == 0 ? [1, 2, 3] : [0] }
        return current == 0 ? [1, 2] : [0]
    }
}

final class SMCWriter {
    private let log = Logger(subsystem: "com.headroom.chargedaemon", category: "smc")
    private var connection: io_connect_t = 0
    /// **Ein Kanal, ein Zugriff nach dem anderen.** Die Prüfung läuft auf einer eigenen
    /// Warteschlange und schläft dabei sekundenlang; ein Befehl aus dem Fenster kommt
    /// währenddessen auf einer anderen an. Beide sprächen ohne diese Reihung gleichzeitig
    /// mit derselben `io_connect_t` — und ein halb geschriebener SMC-Befehl ist nichts,
    /// worauf man es ankommen lässt.
    private let access = DispatchQueue(label: "com.headroom.chargedaemon.smc")

    var available: Bool { connection != 0 }

    init() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        if IOServiceOpen(service, mach_task_self_, 0, &connection) != kIOReturnSuccess {
            connection = 0
            log.error("AppleSMC nicht zu öffnen")
        }
    }

    deinit { if connection != 0 { IOServiceClose(connection) } }

    /// Die Bauform des Gatters, einmal ermittelt. `CHTE` hat Vorrang: wo beide
    /// Generationen stehen, ist die neue die, die die Firmware tatsächlich auswertet.
    private lazy var gateKind: GateKind? = {
        if self.info(.chargeGate)?.size == SMCKey.chargeGate.expectedSize { return .modern }
        if self.info(.legacyGateB)?.size == SMCKey.legacyGateB.expectedSize,
           self.info(.legacyGateC)?.size == SMCKey.legacyGateC.expectedSize { return .legacy }
        return nil
    }()

    /// Welches Gatter dieses Gerät hat — `nil` heißt keines.
    var gate: GateKind? { access.sync { gateKind } }

    /// Ob dieses Gerät ein Ladegatter führt. Fehlt es, gibt es die Funktion nicht —
    /// die Oberfläche sagt das, statt einen wirkungslosen Regler zu zeigen.
    func supportsChargeLimiting() -> Bool { gate != nil }

    /// Ob sich der Netzteil-Eingang auf diesem Gerät **schreiben** lässt.
    ///
    /// Dass ein Schlüssel existiert, heißt nicht, dass man ihn setzen darf. `CHIE` steht
    /// auf diesem M4 in der Liste, mit der erwarteten Größe — und jeder Schreibversuch
    /// wird abgewiesen (gemessen am 17. August 2026). Ein Schalter, der darauf baut,
    /// springt beim Drücken zurück und sieht aus wie ein kaputtes Programm.
    ///
    /// Geprüft wird mit dem **eigenen aktuellen Wert**: der Schlüssel wird auf das
    /// gesetzt, was ohnehin schon dasteht. Geht das durch, ist er beschreibbar; geht es
    /// nicht, ist er es nicht. Nichts verändert sich dabei — die einzige Art, das ohne
    /// Nebenwirkung zu beantworten.
    func supportsDischarging() -> Bool {
        access.sync {
            guard let input = info(.adapterInput),
                  input.size == SMCKey.adapterInput.expectedSize,
                  let current = unsafeRead(.adapterInput)
            else { return false }
            return unsafeWrite(.adapterInput, current)
        }
    }

    // MARK: Lesen und Schreiben

    func read(_ key: SMCKey) -> UInt32? {
        access.sync { unsafeRead(key) }
    }

    private func unsafeRead(_ key: SMCKey) -> UInt32? {
        // Das alte Gatter liest sich wie das neue: gesperrt ist es, wenn `CH0B` nicht
        // auf null steht.
        if key == .chargeGate, gateKind == .legacy {
            return unsafeRead(.legacyGateB).map { $0 == 0 ? 0 : 1 }
        }
        guard let info = info(key), info.size == key.expectedSize,
              let output = call(key: fourCC(key.rawValue), selector: Selector.readKey, size: info.size)
        else { return nil }
        // Der SMC liefert die Bytes in der Reihenfolge, in der er sie führt; für die
        // ein- und vierbyte-Ganzzahlen hier genügt das erste Byte als Wahrheit.
        return UInt32(output[Offset.bytes])
    }

    /// Schreibt und liest zurück. Gibt zurück, ob der Wert danach wirklich dasteht.
    @discardableResult
    func write(_ key: SMCKey, _ value: UInt32) -> Bool {
        access.sync { unsafeWrite(key, value) }
    }

    private func unsafeWrite(_ key: SMCKey, _ value: UInt32) -> Bool {
        // Übersetzung für ältere Firmware: beide Schlüssel, `02` statt `1`. Gelingt der
        // zweite nicht, gilt das Ganze als gescheitert — der Aufrufer stellt dann den
        // Werkszustand her, und der schreibt wieder beide auf null.
        if key == .chargeGate, gateKind == .legacy {
            let raw: UInt32 = value == 0 ? 0 : 2
            let first = unsafeWrite(.legacyGateB, raw)
            let second = unsafeWrite(.legacyGateC, raw)
            return first && second
        }
        guard let info = info(key), info.size == key.expectedSize else {
            log.error("\(key.rawValue, privacy: .public): Schlüssel fehlt oder hat unerwartete Größe")
            return false
        }
        let previous = unsafeRead(key)

        var payload = [UInt8](repeating: 0, count: Int(info.size))
        payload[0] = UInt8(truncatingIfNeeded: value)

        guard call(key: fourCC(key.rawValue), selector: Selector.writeKey,
                   size: info.size, payload: payload) != nil else {
            log.error("\(key.rawValue, privacy: .public): Schreiben abgelehnt")
            return false
        }

        let readBack = unsafeRead(key)
        let ok = readBack == value
        log.notice("""
            \(key.rawValue, privacy: .public): \(previous.map(String.init) ?? "?", privacy: .public) \
            → \(value, privacy: .public), zurückgelesen \(readBack.map(String.init) ?? "?", privacy: .public) \
            \(ok ? "ok" : "ABWEICHUNG", privacy: .public)
            """)
        return ok
    }

    /// Werkszustand: Laden frei, Netzteil-Eingang an. Wird beim Start, beim Ende und
    /// bei jedem Fehler hergestellt.
    @discardableResult
    func restoreDefaults() -> Bool {
        access.sync {
            var ok = true
            if info(.adapterInput)?.size == SMCKey.adapterInput.expectedSize {
                ok = unsafeWrite(.adapterInput, 0) && ok
            }
            if gateKind != nil {
                ok = unsafeWrite(.chargeGate, 0) && ok
            }
            return ok
        }
    }

    // MARK: Suche nach dem Netzteil-Schlüssel

    /// Ein einzelner Versuch: schreiben, zurücklesen, melden. **Ohne** Zurücknahme — die
    /// besorgt der Aufrufer, weil nur er weiß, wann er gemessen hat.
    func probeWrite(_ key: ProbeKey, _ value: UInt32) -> (accepted: Bool, readBack: UInt32?) {
        access.sync {
            guard let info = rawInfo(key.rawValue), info.size <= 8 else { return (false, nil) }
            var payload = [UInt8](repeating: 0, count: Int(info.size))
            payload[0] = UInt8(truncatingIfNeeded: value)
            let accepted = call(key: fourCC(key.rawValue), selector: Selector.writeKey,
                                size: info.size, payload: payload) != nil
            return (accepted, rawRead(key.rawValue))
        }
    }

    func probeRead(_ key: ProbeKey) -> UInt32? {
        access.sync { rawRead(key.rawValue) }
    }

    private func rawInfo(_ key: String) -> Info? {
        guard let out = call(key: fourCC(key), selector: Selector.keyInfo) else { return nil }
        return Info(size: read32(out, Offset.keyInfoSize), type: fourCCString(read32(out, Offset.keyInfoType)))
    }

    private func rawRead(_ key: String) -> UInt32? {
        guard let info = rawInfo(key),
              let out = call(key: fourCC(key), selector: Selector.readKey, size: info.size)
        else { return nil }
        return UInt32(out[Offset.bytes])
    }

    // MARK: SMC-Verkehr

    private enum Offset {
        static let key = 0, keyInfoSize = 28, keyInfoType = 32
        static let result = 40, data8 = 42, data32 = 44, bytes = 48, total = 80
    }

    private enum Selector {
        static let readKey: UInt8 = 5
        static let writeKey: UInt8 = 6
        static let keyInfo: UInt8 = 9
    }

    private struct Info { let size: UInt32; let type: String }

    private func info(_ key: SMCKey) -> Info? {
        guard let out = call(key: fourCC(key.rawValue), selector: Selector.keyInfo) else { return nil }
        return Info(size: read32(out, Offset.keyInfoSize), type: fourCCString(read32(out, Offset.keyInfoType)))
    }

    private func call(
        key: UInt32, selector: UInt8, size: UInt32 = 0, payload: [UInt8]? = nil
    ) -> [UInt8]? {
        guard connection != 0 else { return nil }
        var input = [UInt8](repeating: 0, count: Offset.total)
        var output = [UInt8](repeating: 0, count: Offset.total)
        write32(&input, Offset.key, key)
        write32(&input, Offset.keyInfoSize, size)
        input[Offset.data8] = selector
        if let payload {
            for (index, byte) in payload.enumerated() where Offset.bytes + index < Offset.total {
                input[Offset.bytes + index] = byte
            }
        }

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
