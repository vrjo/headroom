import Foundation

/// Modell und Stufe (E20). Nur feste Formen, nie roher Text aus der Datei.
struct ModelInfo: Equatable {
    var model: String? = nil      // Anzeigename, z. B. "Opus 5.5"
    var effort: String? = nil     // genau eines von low, medium, high, xhigh, max
}

enum ModelName {
    /// "claude-<family>-<a>[-<b>][-<yyyymmdd>]" → "Family a[.b]" (family [a-z]{2,20}, a/b 1–2 Ziffern);
    /// Alias [a-z]{2,20} → "Family" (erster Buchstabe groß); "inherit", "default", "<synthetic>", alles andere → nil.
    static func display(_ raw: String?) -> String? {
        nil
    }

    /// Nur low|medium|high|xhigh|max (genau so, Kleinschrift); sonst nil.
    static func effort(_ raw: Any?) -> String? {
        nil
    }

    /// "Opus 5.5 · high" · "Opus 5.5" (ohne Stufe) · nil (ohne Modell, auch wenn Stufe da ist).
    static func text(_ info: ModelInfo?) -> String? {
        nil
    }
}

/// Laufender Subagent für die Anzeige (Ziel 3). Stabil: keine Zeitstempel.
struct SubagentInfo: Equatable, Identifiable {
    let id: String
    let type: String              // AgentActivityRules.agentName(agentType), ≤ 20
    let description: String       // AgentActivityRules.agentDescription, ≤ 40, nur Anzeige (E21)
    var model: ModelInfo? = nil
}

extension AgentActivityRules {
    /// Letzte assistant-Zeile (von hinten) mit message.model ≠ "<synthetic>" und nicht isSidechain:
    /// ModelInfo(model: display(message.model), effort: effort(object["effort"])). Erste Zeile verwerfen, wenn
    /// !fromFileStart. Keine solche Zeile oder display == nil → nil.
    static func model(tail data: Data, fromFileStart: Bool) -> ModelInfo? {
        nil
    }

    /// AgentText.clean, höchstens 40 Zeichen, getrimmt; nil/leer → "".
    static func agentDescription(_ raw: String?) -> String {
        ""
    }
}
