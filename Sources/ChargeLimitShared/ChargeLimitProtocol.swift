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
    /// Sucht den Schlüssel, mit dem sich der Netzteil-Eingang aussetzen lässt.
    ///
    /// **Gerüst, kein Merkmal.** Es gibt keinen allgemeinen SMC-Zugriff über diese
    /// Leitung: die Kandidaten stehen fest im Helfer, dieser Befehl nimmt keine
    /// Parameter, und er verschwindet wieder, sobald die Antwort feststeht. Jeder
    /// Versuch wird zurückgelesen und bedingungslos zurückgenommen; das Ergebnis landet
    /// in `/Library/Application Support/Headroom/adapter-probe.json`.
    func probeAdapterKeys(reply: @escaping ([String: NSNumber]) -> Void)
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
    /// Ob das Gatter gerade zu ist — also ob die Regel das Laden anhält.
    ///
    /// Nur ein Zustand, kein Schalter: gesetzt wird er ausschließlich von der Regel.
    /// **Überlebt bewusst keinen Neustart.** Der Daemon stellt bei jedem Start den
    /// Werkszustand her — ein Mac, der nach einem Neustart nicht mehr lädt und niemanden
    /// mehr hat, der es zurücknimmt, wäre die schlimmere Möglichkeit von beiden.
    public var paused = false
    /// Ob die Hardware dieses Geräts das Gatter überhaupt kennt. Fehlt der Schlüssel,
    /// sagt die Oberfläche das, statt einen wirkungslosen Regler zu zeigen.
    public var supported = false
    /// Ob das Gatter **am Ladestrom** bewiesen wurde. Getrennt von `supported`, weil es
    /// zwei verschiedene Aussagen sind: „der Schlüssel ist da" und „er wirkt". Ohne
    /// Beweis bleibt das Limit aus, aber die Oberfläche bietet die Prüfung an, statt
    /// das Gerät für untauglich zu erklären — beweisen lässt sie sich nur am Netzteil.
    public var proven = false
    /// Wahr, wenn eine einmalige Vollladung abgebrochen wurde, bevor sie 100 % erreicht
    /// hat — jemand hat vorher das Kabel gezogen.
    ///
    /// Der Owner wollte an dieser Stelle einen Hinweis: „beim nächsten Mal geht er wieder
    /// nur bis X %". Bisher merkte sich der Daemon das zwar, aber die Zahl blieb bei ihm
    /// und niemand las sie je — der Hinweis konnte gar nicht erscheinen.
    public var fullChargeInterrupted = false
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
        supported = dictionary["supported"]?.boolValue ?? false
        proven = dictionary["proven"]?.boolValue ?? false
        fullChargeInterrupted = dictionary["fullChargeInterrupted"]?.boolValue ?? false
        faultCode = dictionary["faultCode"]?.intValue ?? 0
        version = dictionary["version"]?.intValue ?? 0
    }

    public var dictionary: [String: NSNumber] {
        [
            "enabled": NSNumber(value: enabled),
            "limit": NSNumber(value: limit),
            "fullChargeOverride": NSNumber(value: fullChargeOverride),
            "paused": NSNumber(value: paused),
            "supported": NSNumber(value: supported),
            "proven": NSNumber(value: proven),
            "fullChargeInterrupted": NSNumber(value: fullChargeInterrupted),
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
    /// 6: Der Helfer prüft das Gatter beim nächsten Ladevorgang selbst.
    /// 7: Der Helfer nimmt auch Headroom Mini an (`com.headroom.mini`).
    /// 8: Der Helfer schaltet auf älterer Firmware über `CH0B`/`CH0C` (M1–M3).
    /// 9: Die Schlüsselsuche findet auch das Ladegatter (Ergebnis „LADESTOPP").
    public static let protocolVersion = 9

    /// **Die älteste Fassung, die alle Befehle dieses Programms kennt** — und damit die
    /// einzige Schwelle, an der die Oberfläche etwas verbergen darf.
    ///
    /// Vorher gab es nur *eine* Zahl für zwei verschiedene Fragen: „versteht der Helfer
    /// mich?" und „ist er auf dem neuesten Stand?". Beim Sprung auf 6 fielen sie
    /// auseinander: 6 ändert keinen einzigen Befehl, nur wer die Gatter-Prüfung
    /// anstößt. Mit einer Zahl für beides hätte der Sprung jedem laufenden Helfer die
    /// Regler entzogen — Schalter, Schieber, einmalige Vollladung, alles hinter einer
    /// Passwortabfrage —, obwohl er das Limit unverändert korrekt hält. Ein
    /// Verhaltensunterschied darf eine Aktualisierung **anbieten**, nicht erzwingen.
    ///
    /// Zu erhöhen also nur, wenn das Programm einen Befehl schickt, den ältere Helfer
    /// nicht kennen.
    public static let requiredVersion = 5

    /// Die Signaturkennungen, mit denen der Helfer spricht. Steht hier und nicht im
    /// Daemon, damit Programm und Helfer dieselbe Liste lesen.
    public static let clientIdentifiers = ["com.headroom.app", "com.headroom.mini"]

    public static let minimumLimit = 50
    public static let maximumLimit = 100

    public static func clamp(_ limit: Int) -> Int {
        min(max(limit, minimumLimit), maximumLimit)
    }
}
