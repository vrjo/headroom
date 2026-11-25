import Foundation
import HeadroomQueryCore

enum HistoryTaskLabel {
    private static let actions: [String: String] = [
        "review": "Review", "prüfe": "Prüfung", "prüfen": "Prüfung", "prüfung": "Prüfung",
        "check": "Prüfung", "verify": "Prüfung", "test": "Test", "teste": "Test", "testen": "Test",
        "plane": "Planung", "planen": "Planung", "planung": "Planung", "plan": "Planung",
        "implement": "Umsetzung", "implementiere": "Umsetzung", "implementieren": "Umsetzung",
        "baue": "Umsetzung", "build": "Umsetzung", "umsetzung": "Umsetzung",
        "fix": "Korrektur", "korrigiere": "Korrektur", "korrektur": "Korrektur",
        "ändere": "Anpassung", "change": "Anpassung", "anpassung": "Anpassung", "überarbeite": "Überarbeitung",
        "überarbeitung": "Überarbeitung", "ergänze": "Ergänzung", "ergänzung": "Ergänzung",
        "analysiere": "Analyse", "analyze": "Analyse", "analyse": "Analyse",
        "dokumentiere": "Dokumentation", "document": "Dokumentation", "dokumentation": "Dokumentation"
    ]

    private static let articles: Set<String> = ["den", "die", "das", "der", "des", "dem", "ein", "eine", "the", "a", "an"]
    private static let ambiguous: Set<String> = ["und", "oder", "and", "or", "alles", "everything"]
    private static let wordPattern = #"\A[\p{L}\p{N}]+(?:-[\p{L}\p{N}]+)*\z"#
    private static let filenamePattern = #"\A[A-Za-z][A-Za-z_-]{0,20}\.[a-z]{1,8}\z"#
    private static let privateSubject = #"(?i)password|passwd|passwort|credential|secret|token|api[-_ ]?key|oauth|(?:private|ssh)[-_ ]?key|anmeldedaten|zugangsdaten|schlüssel|kundendaten|personendaten|\.(?:env|pem|key|p12|pfx)\z"#
    private static let clauseBoundary = #"(?i)[:,]\s|\s+(?:auf|for)\s+|\s+(?:mit|with)\s+\w+=\[redacted\]"#
    private static let terminalPunctuation = CharacterSet(charactersIn: ".!?,:")

    private static let pathPattern = #"(?:^|\s)(?:/(?:Users|home|var|tmp|private|opt|etc|Applications)/\S+|~/\S+)"#
    private static let emailPattern = #"\S+@\S+\.\S+"#

    private static let summaryTagPattern = #"<summary>\s*([^<]+?)\s*</summary>"#

    /// Kurzer, bereinigter Auszug für die Live-Hover-Anzeige: erst normalisiertes Kurzlabel,
    /// sonst die erste brauchbare Textzeile ohne Geheimnisse, Rohpfade oder E-Mail-Adressen.
    static func hoverExcerpt(_ text: String?) -> String? {
        guard let text else { return nil }
        if let label = fromTask(text) { return label }
        var candidate: String?
        if let match = text.range(of: summaryTagPattern, options: .regularExpression) {
            let inner = text[match]
                .replacingOccurrences(of: "<summary>", with: "")
                .replacingOccurrences(of: "</summary>", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if inner.contains(where: \.isLetter) { candidate = inner }
        }
        if candidate == nil {
            let lines = text.split(whereSeparator: \.isNewline).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            candidate = lines.first(where: { line in
                !line.isEmpty && !line.hasPrefix("<") && line.contains(where: \.isLetter)
            })
        }
        guard let rawLine = candidate else { return nil }
        let redacted = SecretRedaction.redact(rawLine)
        var cleaned = QueryText.clean(redacted, maxLength: Int.max)
        if cleaned.range(of: privateSubject, options: .regularExpression) != nil { return nil }
        cleaned = cleaned.replacingOccurrences(of: pathPattern, with: " ", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: emailPattern, with: " ", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"^[\s#>\-\*•]+"#, with: "", options: .regularExpression)
        cleaned = cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !cleaned.isEmpty, cleaned != SecretRedaction.mark,
              cleaned.contains(where: \.isLetter) else { return nil }
        let limit = 78
        guard cleaned.count > limit else { return cleaned }
        let prefix = String(cleaned.prefix(limit))
        if let space = prefix.lastIndex(of: " "), prefix.distance(from: prefix.startIndex, to: space) >= 24 {
            return String(prefix[..<space]) + "…"
        }
        return prefix + "…"
    }

    static func fromTask(_ text: String?) -> String? {
        guard let text, !text.contains("\n"), !text.contains("\r") else { return nil }
        let cleaned = QueryText.clean(SecretRedaction.redact(text), maxLength: Int.max)
        let tokens = cleaned.split(whereSeparator: \.isWhitespace).drop(while: { $0.hasPrefix("@") })
        guard let verb = tokens.first?.lowercased() else { return nil }
        var subject = tokens.dropFirst().drop(while: { articles.contains($0.lowercased()) }).joined(separator: " ")
        let action: String
        if verb == "setze", stripTerminalPunctuation(subject).hasSuffix(" um") {
            action = "Umsetzung"
            subject = String(stripTerminalPunctuation(subject).dropLast(3))
        } else if let normalized = actions[verb] {
            action = normalized
        } else {
            return nil
        }
        if let boundary = subject.range(of: clauseBoundary, options: .regularExpression) {
            subject = String(subject[..<boundary.lowerBound])
        }
        guard let topic = safeSubject(stripTerminalPunctuation(subject)) else { return nil }
        return "\(action) \(topic)"
    }

    static func fromFeed(_ text: String?, card: String, project: String) -> String? {
        if let text, text.count <= 48 {
            let parts = text.split(separator: " ", maxSplits: 1)
            if parts.count == 2, let action = actions[parts[0].lowercased()],
               let subject = safeSubject(String(parts[1])) {
                return "\(action) \(subject)"
            }
        }
        let action: String
        switch card.split(separator: "/").last {
        case "@reviews": action = "Review"
        case "@plan": action = "Planung"
        case "@arbeit": action = "Umsetzung"
        default: return nil
        }
        guard let topic = safeSubject(project, allowsFilename: false) else { return nil }
        return "\(action) \(topic)"
    }

    private static func stripTerminalPunctuation(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex,
              text[text.index(before: end)].unicodeScalars.allSatisfy(terminalPunctuation.contains) {
            end = text.index(before: end)
        }
        return String(text[..<end])
    }

    private static func safeSubject(_ text: String, allowsFilename: Bool = true) -> String? {
        guard text.count <= 38, SecretRedaction.redact(text) == text,
              text.range(of: privateSubject, options: .regularExpression) == nil else { return nil }
        if allowsFilename, text.range(of: filenamePattern, options: .regularExpression) != nil { return text }
        let words = text.split(separator: " ")
        guard (1...2).contains(words.count), words.allSatisfy({
            !ambiguous.contains($0.lowercased()) && $0.range(of: wordPattern, options: .regularExpression) != nil
        }) else { return nil }
        return words.joined(separator: " ")
    }
}
