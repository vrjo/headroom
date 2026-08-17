import Foundation
import ChargeLimitShared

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
enum ChargeLimitInstaller {
    static let directory = "/Library/Application Support/Headroom"
    static let installedBinary = "/Library/Application Support/Headroom/HeadroomChargeDaemon"
    static let plistPath = "/Library/LaunchDaemons/\(ChargeLimit.plistName)"

    /// Quelle im Bündel. Wird nur gelesen und kopiert, nie von Root ausgeführt.
    static var source: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/HeadroomChargeDaemon")
    }

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: plistPath)
            && FileManager.default.fileExists(atPath: installedBinary)
    }

    /// Ob im Bündel eine neuere Fassung liegt als die installierte.
    ///
    /// Der Helfer liegt als Kopie unter Root und lässt sich nur mit Passwort ersetzen.
    /// Ohne diesen Vergleich merkt niemand, dass der laufende Daemon älter ist als das
    /// Programm, das mit ihm spricht — und man sucht den Fehler in der Logik statt in
    /// der Fassung.
    static var updateAvailable: Bool {
        guard isInstalled else { return false }
        let attributes = try? FileManager.default.attributesOfItem(atPath: installedBinary)
        guard let installed = attributes?[.modificationDate] as? Date,
              let bundled = (try? source.resourceValues(forKeys: [.contentModificationDateKey]))?
                  .contentModificationDate
        else { return false }
        return bundled > installed.addingTimeInterval(1)
    }

    /// Die Plist des klassischen Daemons.
    ///
    /// Bewusst ohne `RunAtLoad` und ohne `KeepAlive`: der Dienst startet auf Anfrage.
    /// `KeepAlive` hat schon einmal aus einem Startfehler eine Endlosschleife gemacht,
    /// und `RunAtLoad` kommt erst mit Schritt 3, wenn das Limit schon vor der Anmeldung
    /// stehen muss.
    private static var plist: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>    <string>\(ChargeLimit.machServiceName)</string>
            <key>Program</key>  <string>\(installedBinary)</string>
            <key>MachServices</key>
            <dict><key>\(ChargeLimit.machServiceName)</key><true/></dict>
        </dict>
        </plist>
        """
    }

    // MARK: Einrichten und Entfernen

    static func install() throws {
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
            /bin/launchctl bootout system/\(ChargeLimit.machServiceName) 2>/dev/null || true
            /bin/launchctl bootstrap system '\(plistPath)'
            """)
    }

    static func remove() throws {
        try runAsAdministrator("""
            /bin/launchctl bootout system/\(ChargeLimit.machServiceName) 2>/dev/null || true
            /bin/rm -f '\(plistPath)'
            /bin/rm -f '\(installedBinary)'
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

    enum InstallerError: LocalizedError {
        case cancelled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .cancelled: return "Cancelled — nothing was installed."
            case .failed(let message): return message
            }
        }
    }
}
