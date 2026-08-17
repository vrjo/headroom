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
    /// Hält das Laden an oder gibt es wieder frei — der Schlüssel `CHTE`, direkt.
    ///
    /// Bewusst getrennt von `setEnabled`: das ist die Regel („bis 80 % laden"), dies
    /// hier ist der Griff („jetzt nicht laden"). Die Regel kommt mit Schritt 3; der
    /// Griff ist das, was der bewiesene Schlüssel schon heute hergibt.
    func setChargingPaused(_ paused: Bool, reply: @escaping ([String: NSNumber]) -> Void)
    /// Setzt den **Netzteil-Eingang** aus: der Mac hängt am Kabel und läuft trotzdem
    /// aus dem Akku. Der Schlüssel `CHIE`.
    ///
    /// Anders als das Ladegatter ist das bei jedem Ladestand sichtbar — der Ladestand
    /// fällt. Und anders als jenes ist es gefährlich, wenn es jemand vergisst: deshalb
    /// hält der Daemon, solange es aktiv ist, ein Auge auf den Ladestand und schaltet
    /// den Eingang unterhalb der Untergrenze von selbst wieder an.
    func setAdapterSuspended(_ suspended: Bool, reply: @escaping ([String: NSNumber]) -> Void)
    /// Zurück in den Werkszustand: Ladegatter offen, Netzteil-Eingang aktiv.
    func restoreDefaults(reply: @escaping ([String: NSNumber]) -> Void)
    /// Prüft das Ladegatter noch einmal am Ladestrom. Antwortet erst, wenn die Messung
    /// durch ist — sie dauert je nach Trägheit der Batterieanzeige bis zu zwanzig
    /// Sekunden. Nötig, weil die Prüfung nur bei laufender Ladung etwas beweisen kann
    /// und der Daemon nicht neu gestartet werden soll, bloß um sie zu wiederholen.
    func verifyGate(reply: @escaping ([String: NSNumber]) -> Void)
}

/// Was der Daemon meldet. Als Struct auf beiden Seiten, als Wörterbuch auf der Leitung.
public struct ChargeLimitState: Equatable {
    public var enabled = false
    public var limit = 80
    public var fullChargeOverride = false
    /// Ob der Netzteil-Eingang gerade ausgesetzt ist — der Mac läuft dann am Kabel aus
    /// dem Akku.
    public var adapterSuspended = false
    /// Ob das Laden gerade von Hand angehalten ist.
    ///
    /// **Überlebt bewusst keinen Neustart.** Der Daemon stellt bei jedem Start den
    /// Werkszustand her — ein Mac, der nach einem Neustart nicht mehr lädt und niemanden
    /// mehr hat, der es zurücknimmt, wäre die schlimmere Möglichkeit von beiden.
    public var paused = false
    /// Ob sich der Netzteil-Eingang schreiben lässt. Auf diesem M4: nein — der
    /// Schlüssel existiert, jeder Schreibversuch wird abgewiesen. Ohne dieses Feld
    /// stünde in der Ansicht ein Schalter, der bei jedem Druck zurückspringt.
    public var canSuspendAdapter = false
    /// Ob die Hardware dieses Geräts das Gatter überhaupt kennt. Fehlt der Schlüssel,
    /// sagt die Oberfläche das, statt einen wirkungslosen Regler zu zeigen.
    public var supported = false
    /// Ob das Gatter **am Ladestrom** bewiesen wurde. Getrennt von `supported`, weil es
    /// zwei verschiedene Aussagen sind: „der Schlüssel ist da" und „er wirkt". Ohne
    /// Beweis bleibt das Limit aus, aber die Oberfläche bietet die Prüfung an, statt
    /// das Gerät für untauglich zu erklären — beweisen lässt sie sich nur am Netzteil.
    public var proven = false
    /// Letzter Fehler beim Schreiben oder Zurücklesen. 0 heißt in Ordnung.
    public var faultCode = 0
    /// Welche Fassung des Protokolls der laufende Helfer spricht.
    ///
    /// **Null heißt „älter als diese Zählung".** Ein Helfer, der das Feld noch nicht
    /// kennt, sendet es nicht, und genau daran erkennt ihn das Programm. Ohne diese Zahl
    /// merkt es den Unterschied erst, wenn es einen Befehl schickt, den der Helfer nicht
    /// kennt — und dann steht ein Fehler da, wo eine Aufforderung zum Aktualisieren
    /// stehen müsste.
    public var version = 0

    public init() {}

    public init(dictionary: [String: NSNumber]) {
        enabled = dictionary["enabled"]?.boolValue ?? false
        limit = dictionary["limit"]?.intValue ?? 80
        fullChargeOverride = dictionary["fullChargeOverride"]?.boolValue ?? false
        paused = dictionary["paused"]?.boolValue ?? false
        adapterSuspended = dictionary["adapterSuspended"]?.boolValue ?? false
        canSuspendAdapter = dictionary["canSuspendAdapter"]?.boolValue ?? false
        supported = dictionary["supported"]?.boolValue ?? false
        proven = dictionary["proven"]?.boolValue ?? false
        faultCode = dictionary["faultCode"]?.intValue ?? 0
        version = dictionary["version"]?.intValue ?? 0
    }

    public var dictionary: [String: NSNumber] {
        [
            "enabled": NSNumber(value: enabled),
            "limit": NSNumber(value: limit),
            "fullChargeOverride": NSNumber(value: fullChargeOverride),
            "paused": NSNumber(value: paused),
            "adapterSuspended": NSNumber(value: adapterSuspended),
            "canSuspendAdapter": NSNumber(value: canSuspendAdapter),
            "supported": NSNumber(value: supported),
            "proven": NSNumber(value: proven),
            "faultCode": NSNumber(value: faultCode),
            "version": NSNumber(value: version)
        ]
    }
}

public enum ChargeLimit {
    /// Der Mach-Dienstname. Muss mit `MachServices` in der Daemon-Plist übereinstimmen.
    ///
    /// **Bewusst nicht mehr `com.headroom.chargedaemon`.** Diesen Namen beansprucht auf
    /// diesem System noch eine Anmeldung, die macOS selbst angelegt hat, und solange sie
    /// dort steht, kann kein zweiter Auftrag denselben Namen belegen. Ein neuer Name ist
    /// billiger als der Versuch, einen fremden Eintrag zuverlässig loszuwerden.
    public static let machServiceName = "com.headroom.chargehelper"
    public static let plistName = "com.headroom.chargehelper.plist"
    /// Der alte Name. Wird beim Einrichten aufgeräumt, damit nicht ein Auftrag, der nie
    /// starten kann, für immer im Sekundentakt weiterversucht wird.
    public static let legacyServiceName = "com.headroom.chargedaemon"

    /// **Von Hand zu erhöhen**, sobald der Daemon einen Befehl bekommt, den ältere nicht
    /// kennen — oder sich sein Verhalten so ändert, dass die alte Fassung im Feld
    /// ersetzt werden muss. Bewusst nicht aus Zeitstempel oder Prüfsumme abgeleitet:
    /// beide ändern sich bei jedem Neubau, auch wenn der Helfer derselbe geblieben ist.
    public static let protocolVersion = 3

    /// Unter diesem Ladestand wird der Netzteil-Eingang bedingungslos wieder
    /// eingeschaltet. Ein vergessener Schalter darf keinen Mac leerlaufen lassen.
    public static let dischargeFloor = 20

    public static let minimumLimit = 50
    public static let maximumLimit = 100

    public static func clamp(_ limit: Int) -> Int {
        min(max(limit, minimumLimit), maximumLimit)
    }
}
