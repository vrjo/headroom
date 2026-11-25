import Foundation

/// Modell und Stufe (E20). Nur feste Formen, nie roher Text aus der Datei.
struct ModelInfo: Equatable {
    var model: String? = nil      // Anzeigename, z. B. "Opus 5.5"
    var effort: String? = nil     // genau eines von low, medium, high, xhigh, max
}

enum ModelName {
    /// Preserve the validated identifier for comparing rollout models that share a display name.
    static func rolloutID(_ raw: String, display: String?) -> String? {
        let parts = raw.split(omittingEmptySubsequences: false) { $0 == "-" || $0 == "." || $0 == "_" }
        guard parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) } }),
              !["auto", "none", "null", "unknown"].contains(raw) else { return nil }
        if display != nil || raw.hasPrefix("codex-") { return raw }
        if raw.hasPrefix("gpt-"), parts.dropFirst().first?.utf8.first.map({ (48...57).contains($0) }) == true { return raw }
        if let first = parts.first, first.hasPrefix("o"), isDigits(String(first.dropFirst()), count: 1...2) { return raw }
        return nil
    }

    /// "claude-<family>-<a>[-<b>][-<yyyymmdd>]" → "Family a[.b]" (family [a-z]{2,20}, a/b 1–2 Ziffern);
    /// Alias [a-z]{2,20} → "Family" (erster Buchstabe groß); "inherit", "default", "<synthetic>", alles andere → nil.
    static func display(_ raw: String?) -> String? {
        // Der Rohtext stammt aus fremden Dateien: nur ASCII-Bytes prüfen, zurück geht nie der Rohtext,
        // sondern ein aus den geprüften Teilen neu gebauter Name.
        guard let raw, !raw.isEmpty, raw.utf8.count <= 80 else { return nil }
        let parts = raw.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 1 {
            guard !reserved.contains(raw), isFamily(raw) else { return nil }
            return capitalized(raw)
        }
        if parts[0] == "gpt" {
            guard parts.count == 3, isRunFamily(parts[2]) else { return nil }
            let version = parts[1].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard (1...2).contains(version.count), version.allSatisfy({ isDigits($0, count: 1...2) }) else { return nil }
            return capitalized(parts[2])
        }
        if parts[0] == "gemini" {
            guard validGemini(parts) else { return nil }
            return capitalized(parts[2])
        }
        guard parts.count >= 3, parts.count <= 5, parts[0] == "claude", isFamily(parts[1]) else { return nil }
        var numbers = Array(parts.dropFirst(2))
        // Ein achtstelliges Datum am Ende ist nur Beiwerk der Modell-ID.
        if numbers.count > 1, let last = numbers.last, isDigits(last, count: 8...8) { numbers.removeLast() }
        guard numbers.count <= 2, numbers.allSatisfy({ isDigits($0, count: 1...2) }) else { return nil }
        let version = numbers.joined(separator: ".")
        return "\(capitalized(parts[1])) \(version)"
    }

    /// Nur die geprüfte Endstufe eines gültigen Gemini-Namens.
    static func trailingEffort(_ raw: String?) -> String? {
        guard let raw, raw.utf8.count <= 80 else { return nil }
        let parts = raw.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count > 3, validGemini(parts) else { return nil }
        return parts.last.flatMap { effort($0) }
    }

    private static func validGemini(_ parts: [String]) -> Bool {
        guard (3...5).contains(parts.count), parts[0] == "gemini",
              isDigits(parts[1], count: 1...2), isRunFamily(parts[2]) else { return false }
        if parts.count == 3 { return true }
        return (parts.count == 4 || parts[3] == "tiered") && effort(parts[parts.count - 1]) != nil
    }

    private static func isRunFamily(_ text: String) -> Bool {
        isFamily(text) && text.utf8.count <= 12
    }

    private static let reserved: Set<String> = ["inherit", "default"]

    private static func isFamily(_ text: String) -> Bool {
        let bytes = text.utf8
        return (2...20).contains(bytes.count) && bytes.allSatisfy { $0 >= 97 && $0 <= 122 }
    }

    private static func isDigits(_ text: String, count: ClosedRange<Int>) -> Bool {
        let bytes = text.utf8
        return count.contains(bytes.count) && bytes.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    private static func capitalized(_ family: String) -> String {
        family.prefix(1).uppercased() + family.dropFirst()
    }

    /// Nur low|medium|high|xhigh|max (genau so, Kleinschrift); sonst nil.
    static func effort(_ raw: Any?) -> String? {
        guard let text = raw as? String else { return nil }
        return levels.contains(text) ? text : nil
    }

    private static let levels: Set<String> = ["low", "medium", "high", "xhigh", "max"]

    /// "Opus 5.5 · high" · "Opus 5.5" (ohne Stufe) · nil (ohne Modell, auch wenn Stufe da ist).
    static func text(_ info: ModelInfo?) -> String? {
        guard let model = info?.model else { return nil }
        guard let effort = info?.effort else { return model }
        return "\(model) · \(effort)"
    }
}

/// Laufender Subagent für die Anzeige (Ziel 3). Stabil: keine Zeitstempel.
struct SubagentInfo: Equatable, Identifiable {
    let id: String
    let type: String              // AgentActivityRules.agentName(agentType), ≤ 20
    let description: String       // AgentActivityRules.agentDescription, ≤ 40, nur Anzeige (E21)
    var model: ModelInfo? = nil
    var tool: AgentTool = .claude
    var host: String? = nil
    var finishedAt: TimeInterval? = nil
    var workerRole: String? = nil
}

extension AgentActivityRules {
    /// Letzte assistant-Zeile (von hinten) mit message.model ≠ "<synthetic>":
    /// ModelInfo(model: display(message.model), effort: effort(object["effort"])). Erste Zeile verwerfen, wenn
    /// !fromFileStart. Keine solche Zeile oder display == nil → nil.
    /// `sidechain`: false (Hauptchat) überspringt Zeilen mit isSidechain == true; true (Agent-Transkript, in dem
    /// alle Zeilen isSidechain:true tragen) zählt sie mit.
    static func model(tail data: Data, fromFileStart: Bool, sidechain: Bool = false) -> ModelInfo? {
        var pieces = data.split(separator: 10, omittingEmptySubsequences: false)
        // Beginnt der Ausschnitt mitten in der Datei, ist das erste Stück eine abgeschnittene Zeile.
        if !fromFileStart, !pieces.isEmpty { pieces.removeFirst() }

        // Nur message.model und effort werden gelesen und sofort auf feste Formen gebracht (E12, E21).
        for piece in pieces.reversed() {
            if piece.isEmpty { continue }
            guard let object = (try? JSONSerialization.jsonObject(with: Data(piece))) as? [String: Any],
                  object["type"] as? String == "assistant",
                  sidechain || object["isSidechain"] as? Bool != true,
                  let message = object["message"] as? [String: Any],
                  let raw = message["model"] as? String, raw != "<synthetic>" else { continue }
            // Erster Treffer entscheidet; ein unlesbarer Modellname heißt „unbekannt“, nicht „weiter suchen“.
            guard let name = ModelName.display(raw) else { return nil }
            return ModelInfo(model: name, effort: ModelName.effort(object["effort"]))
        }
        return nil
    }

    /// AgentText.clean, höchstens 40 Zeichen, getrimmt; nil/leer → "".
    static func agentDescription(_ raw: String?) -> String {
        String(AgentText.clean(raw ?? "").prefix(40)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
