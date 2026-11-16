import Foundation

enum AgentStatus: String, Equatable {
    case busy, idle
}

/// Texte aus fremden Quellen (Sitzungstitel, Prozess- und Ordnernamen) landen später in der
/// Oberfläche. Darum immer hierdurch: keine Steuer- oder Umlenkzeichen (U+202E dreht sonst
/// die Leserichtung), und eine feste Obergrenze.
enum AgentText {
    static let maxLength = 60

    static func clean(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            if scalar == "\n" || scalar == "\r" || scalar == "\t" {
                // Zeilenumbruch und Tab sollen Wörter trennen, nicht verkleben.
                scalars.append(" ")
            } else if !CharacterSet.controlCharacters.contains(scalar) {
                scalars.append(scalar)
            }
        }
        let trimmed = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        // Ohne Auslassungszeichen: Wie viel sichtbar ist, entscheidet die Ansicht.
        return String(trimmed.prefix(maxLength))
    }
}

/// Nur die Felder, die Headroom braucht. `cwd` der Datei wird bewusst nicht übernommen (Plan §3):
/// Das Arbeitsverzeichnis kommt vom Prozess selbst, die Datei kann veraltet sein.
struct SessionFile: Equatable {
    let pid: pid_t
    let procStart: String?
    let status: AgentStatus?
    let title: String?
    /// Nur wenn TranscriptDirectory.isSafeID – sonst nil. Wird nie angezeigt.
    var sessionId: String? = nil

    /// Einmal angelegt: ein DateFormatter kostet bei jeder Erzeugung merklich.
    private static let procStartFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return formatter
    }()

    /// nil: kein JSON-Objekt, "pid" fehlt oder ≠ expectedPID. Der Dateiname allein beweist
    /// nichts – eine fremde oder kopierte Datei darf keinem anderen Prozess Titel geben.
    static func parse(_ data: Data, expectedPID: pid_t) -> SessionFile? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let number = object["pid"] as? NSNumber,
              number.int64Value == Int64(expectedPID) else { return nil }
        let status = (object["status"] as? String).flatMap { AgentStatus(rawValue: $0) }
        var title: String?
        if let name = object["name"] as? String {
            let cleaned = AgentText.clean(name)
            title = cleaned.isEmpty ? nil : cleaned
        }
        // Wird später zum Pfadteil; unsichere Werte (../, Schrägstrich, zu lang) gelten als fehlend.
        let sessionId = (object["sessionId"] as? String).flatMap { TranscriptDirectory.isSafeID($0) ? $0 : nil }
        return SessionFile(pid: expectedPID, procStart: object["procStart"] as? String,
                           status: status, title: title, sessionId: sessionId)
    }

    /// E5: `procStart` ist `ps -o lstart` in UTC. Bei einstelligem Tag steht ein doppeltes
    /// Leerzeichen im Text – darum Leerraum zusammenziehen. Unlesbar → nil.
    static func procStartSeconds(_ text: String) -> Int64? {
        let normalized = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !normalized.isEmpty,
              let date = procStartFormatter.date(from: normalized) else { return nil }
        return Int64(date.timeIntervalSince1970.rounded())
    }

    /// Die PID kann wiederverwendet worden sein: Nur wenn die Startzeit der Datei zum Prozess
    /// passt (±1 s, die Datei kennt nur ganze Sekunden), gehört die Datei zu ihm. `startedAt`
    /// (ms) der Datei wird nie benutzt – es misst eine andere Uhr.
    func matches(startedAtMicroseconds: Int64) -> Bool {
        guard let procStart, let seconds = Self.procStartSeconds(procStart) else { return false }
        return abs(seconds - startedAtMicroseconds / 1_000_000) <= 1
    }
}

/// Zugriff auf ein Sitzungsverzeichnis (E2: injiziert, Tests zeigen auf Fixtures).
/// Es wird nie aufgelistet und nie etwas anderes als `<pid>.json` angefasst – daneben liegen
/// Schlüsseldateien mit Geheimnissen.
struct SessionDirectory {
    static let maxFileBytes = 65_536
    let url: URL

    static var live: SessionDirectory {
        SessionDirectory(url: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/sessions", isDirectory: true))
    }

    func fileURL(pid: pid_t) -> URL {
        url.appendingPathComponent("\(pid).json", isDirectory: false)
    }

    func modificationDate(pid: pid_t) -> Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL(pid: pid).path)
        return attributes?[.modificationDate] as? Date
    }

    /// nil: fehlt, zu groß, unlesbar oder nicht passend. Die Datei wird ohne Symlink-Folgen
    /// und ohne Blockieren geöffnet (ein Symlink auf `/dev/zero` oder eine FIFO würde sonst den
    /// Hauptfaden anhalten); nur reguläre Dateien, höchstens `maxFileBytes` – eine Spur mehr
    /// gelesen als erlaubt zeigt, dass die Datei zu groß ist, ohne sie ganz zu laden.
    func read(pid: pid_t) -> SessionFile? {
        let descriptor = open(fileURL(pid: pid).path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }

        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size <= off_t(Self.maxFileBytes) else { return nil }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while data.count <= Self.maxFileBytes {
            let count = Darwin.read(descriptor, &buffer, min(buffer.count, Self.maxFileBytes + 1 - data.count))
            if count < 0 { return nil }
            if count == 0 { break }
            data.append(buffer, count: count)
        }
        guard data.count <= Self.maxFileBytes else { return nil }
        return SessionFile.parse(data, expectedPID: pid)
    }
}
