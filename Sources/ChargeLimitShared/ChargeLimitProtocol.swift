import Foundation

/// Die Schnittstelle zwischen Programm und Ladelimit-Daemon.
///
/// **Der Zuschnitt ist die eigentliche Sicherheitsmaßnahme.** Es gibt bewusst keinen
/// allgemeinen SMC-Zugriff über XPC: der Daemon läuft als Root, und alles, was ein
/// lokaler Angreifer über diese Verbindung erreichen kann, ist das Ladeverhalten zu
/// verstellen. Kein Schlüssel, kein Wert, keine Adresse geht durch diese Leitung —
/// nur diese fünf Befehle mit geklemmten Zahlen.
@objc public protocol ChargeLimitDaemonProtocol {
    /// Der vollständige Zustand als Wörterbuch, weil XPC nur Standardtypen ohne
    /// eigenes Codieren durchlässt. Schlüssel siehe `ChargeLimitState`.
    func getState(reply: @escaping ([String: NSNumber]) -> Void)
    func setEnabled(_ enabled: Bool, reply: @escaping ([String: NSNumber]) -> Void)
    /// Werte außerhalb 50…100 werden im Daemon geklemmt, nicht abgelehnt: ein
    /// verrutschter Regler soll nichts kaputt machen und nichts verschlucken.
    func setLimit(_ limit: Int, reply: @escaping ([String: NSNumber]) -> Void)
    func setFullChargeOverride(_ active: Bool, reply: @escaping ([String: NSNumber]) -> Void)
    /// Zurück in den Werkszustand: Ladegatter offen, Netzteil-Eingang aktiv.
    func restoreDefaults(reply: @escaping ([String: NSNumber]) -> Void)
}

/// Was der Daemon meldet. Als Struct auf beiden Seiten, als Wörterbuch auf der Leitung.
public struct ChargeLimitState: Equatable {
    public var enabled = false
    public var limit = 80
    public var fullChargeOverride = false
    /// Ob die Hardware dieses Geräts das Gatter überhaupt kennt. Fehlt der Schlüssel,
    /// sagt die Oberfläche das, statt einen wirkungslosen Regler zu zeigen.
    public var supported = false
    /// Letzter Fehler beim Schreiben oder Zurücklesen. 0 heißt in Ordnung.
    public var faultCode = 0

    public init() {}

    public init(dictionary: [String: NSNumber]) {
        enabled = dictionary["enabled"]?.boolValue ?? false
        limit = dictionary["limit"]?.intValue ?? 80
        fullChargeOverride = dictionary["fullChargeOverride"]?.boolValue ?? false
        supported = dictionary["supported"]?.boolValue ?? false
        faultCode = dictionary["faultCode"]?.intValue ?? 0
    }

    public var dictionary: [String: NSNumber] {
        [
            "enabled": NSNumber(value: enabled),
            "limit": NSNumber(value: limit),
            "fullChargeOverride": NSNumber(value: fullChargeOverride),
            "supported": NSNumber(value: supported),
            "faultCode": NSNumber(value: faultCode)
        ]
    }
}

public enum ChargeLimit {
    /// Der Mach-Dienstname. Muss mit `MachServices` in der Daemon-Plist übereinstimmen.
    public static let machServiceName = "com.headroom.chargedaemon"
    /// Dateiname der Plist im Bundle unter `Contents/Library/LaunchDaemons/`.
    public static let plistName = "com.headroom.chargedaemon.plist"

    public static let minimumLimit = 50
    public static let maximumLimit = 100

    public static func clamp(_ limit: Int) -> Int {
        min(max(limit, minimumLimit), maximumLimit)
    }
}
