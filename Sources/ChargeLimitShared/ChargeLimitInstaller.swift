import Foundation

/// Installiert den Ladelimit-Helfer als klassischen LaunchDaemon — einmal mit
/// Administrator-Dialog, danach nie wieder.
///
/// ## Warum nicht `SMAppService`
///
/// Der moderne Weg wurde gebaut, registriert, vom Owner freigegeben — und **hat nie
/// gestartet**: launchd hat den Auftrag 1296-mal angenommen und jedes Mal mit
/// `EX_CONFIG` abgewiesen, bevor auch nur eine Protokollzeile entstand. Binär, Pfad,
/// Plist-Versiegelung und Freigabe waren nachweislich in Ordnung; auch der fehlende
/// `AssociatedBundleIdentifiers` hat es nicht gerettet. Übrig bleibt die Erklärung, die
/// das Konzept vorausgesehen hat: `SMAppService` verlangt für den Helfer dieselbe
/// Signaturidentität wie für die App, und eine **Ad-hoc-Signatur hat je Binär eine
/// eigene**. Ohne bezahltes Entwicklerprogramm ist dieser Weg für dieses Programm zu.
///
/// Der klassische Weg kennt diese Prüfung nicht: launchd startet, was als Root in
/// `/Library/LaunchDaemons` liegt. Owner-Entscheidung vom 17. August 2026 (Weg A des
/// Konzepts, Abschnitt 7.0).
///
/// ## Die Sicherheitsregel, die diesen Weg erst zulässig macht
///
/// Ein Root-Daemon darf **niemals** aus einem Verzeichnis laufen, in das der Benutzer
/// schreiben kann. Läge er im Programmbündel unter `~/Documents`, könnte jeder Prozess
/// dieses Benutzers das Binär austauschen und bekäme beim nächsten Start Root — eine
/// Rechteausweitung mit Ansage. Deshalb wird das Binär beim Einrichten nach
/// `/Library/Application Support/Headroom/` **kopiert** und dort `root:wheel 755`
/// gesetzt; die Plist ebenso `root:wheel 644`. Das ist der einzige Grund für das
/// Kopieren — bequemer wäre es andersherum.
///
/// ## Warum im gemeinsamen Ziel
///
/// Headroom und Headroom Mini richten denselben Helfer ein. Ein Skript, das als Root
/// läuft, in zwei Kopien zu pflegen, hieße, dass eine davon irgendwann den Fehler
/// behält, den die andere schon los ist. Der Daemon bindet das Ziel zwar auch ein,
/// ruft diese Funktionen aber nie auf.
public enum ChargeLimitInstaller {
    public static let directory = "/Library/Application Support/Headroom"
    public static let installedBinary = "/Library/Application Support/Headroom/HeadroomChargeDaemon"
    public static let plistPath = "/Library/LaunchDaemons/\(ChargeLimit.plistName)"

    /// Quelle im Bündel. Wird nur gelesen und kopiert, nie von Root ausgeführt.
    public static var source: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/HeadroomChargeDaemon")
    }

    public static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: plistPath)
            && FileManager.default.fileExists(atPath: installedBinary)
    }

    /// Die Plist des klassischen Daemons.
    ///
    /// **Mit `RunAtLoad`, ohne `KeepAlive`.** Der Helfer muss beim Hochfahren von selbst
    /// starten: ein Ladelimit, das erst gilt, wenn sich jemand anmeldet und das Fenster
    /// öffnet, ist über Nacht am Netzteil genau dann nicht da, wenn es gebraucht wird.
    ///
    /// `KeepAlive` bleibt draußen. Es hat aus einem Startfehler schon einmal eine
    /// Endlosschleife gemacht — 1296 Starts, jeder mit `EX_CONFIG` —, und der Daemon
    /// beendet sich im Betrieb ohnehin nie von selbst.
    private static var plist: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>    <string>\(ChargeLimit.machServiceName)</string>
            <key>Program</key>  <string>\(installedBinary)</string>
            <key>RunAtLoad</key> <true/>
            <key>MachServices</key>
            <dict><key>\(ChargeLimit.machServiceName)</key><true/></dict>
        </dict>
        </plist>
        """
    }

    // MARK: Einrichten und Entfernen

    public static func install() throws {
        // Die Plist wandert als Base64 durch die Leitung. Sie enthält Anführungszeichen,
        // spitze Klammern und Zeilenumbrüche — jedes davon wäre eine Gelegenheit, sich
        // beim Verschachteln von AppleScript, Shell und Here-Doc zu vertun, und ein
        // Zitierfehler in einem Skript, das als Root läuft, ist keine Kleinigkeit.
        let encoded = Data(plist.utf8).base64EncodedString()
        try runAsAdministrator("""
            set -e
            /usr/bin/install -d -o root -g wheel -m 755 '\(directory)'
            /usr/bin/install -o root -g wheel -m 755 \(shellQuoted(source.path)) '\(installedBinary)'
            /bin/echo '\(encoded)' | /usr/bin/base64 -D -o '\(plistPath)'
            /usr/sbin/chown root:wheel '\(plistPath)'
            /bin/chmod 644 '\(plistPath)'
            /bin/launchctl bootout system/\(ChargeLimit.legacyServiceName) 2>/dev/null || true
            /bin/rm -f '/Library/LaunchDaemons/\(ChargeLimit.legacyServiceName).plist'
            /bin/launchctl bootout system/\(ChargeLimit.machServiceName) 2>/dev/null || true
            /bin/launchctl bootstrap system '\(plistPath)'
            """)
    }

    public static func remove() throws {
        // Der Suchbericht geht mit. Er blieb bisher liegen, und weil das Programm ihn
        // seit Neuestem schon beim Öffnen der Einstellungen liest, zeigte eine
        // Neuinstallation den Befund der vorigen als ihren eigenen. Die Konfiguration
        // bleibt dagegen bewusst stehen: sie trägt Limit und Beweis, und die will
        // niemand nach einer Neuinstallation von vorn einstellen.
        try runAsAdministrator("""
            /bin/launchctl bootout system/\(ChargeLimit.machServiceName) 2>/dev/null || true
            /bin/rm -f '\(plistPath)'
            /bin/rm -f '\(installedBinary)'
            /bin/rm -f '\(directory)/adapter-probe.json'
            """)
    }

    /// Der einzige Pfad, der nicht von uns stammt, ist der des Programmbündels — und
    /// der liegt dort, wohin der Benutzer es gelegt hat. Ein Apostroph darin würde das
    /// Skript aufbrechen, und dieses Skript läuft als Root.
    private static func shellQuoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: Der Dialog

    /// Führt ein Skript nach einmaliger Abfrage des Administrator-Passworts aus.
    ///
    /// Das Skript wird **eingebettet** übergeben, nicht als Datei. Eine Datei in einem
    /// beschreibbaren Verzeichnis ließe sich zwischen Schreiben und Ausführen austauschen
    /// — und sie würde als Root ausgeführt.
    private static func runAsAdministrator(_ script: String) throws {
        let quoted = script
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let apple = "do shell script \"\(quoted)\" with administrator privileges"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", apple]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = Pipe()
        try process.run()
        let message = String(
            data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8
        ) ?? ""
        process.waitUntilExit()

        guard process.terminationStatus != 0 else { return }
        // Abbruch im Passwortdialog ist kein Fehler, sondern eine Antwort.
        if message.contains("-128") {
            throw InstallerError.cancelled
        }
        throw InstallerError.failed(
            message.split(separator: "\n").last.map(String.init) ?? "Installation failed."
        )
    }

    public enum InstallerError: LocalizedError {
        case cancelled
        case failed(String)

        public var errorDescription: String? {
            switch self {
            case .cancelled: return "Cancelled — nothing was installed."
            case .failed(let message): return message
            }
        }
    }
}
