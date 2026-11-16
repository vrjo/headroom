import Foundation

// Gerüst aus K1a, Inhalt in K2 (M-A1d). Hier steht noch keine Logik: Die Stubs liefern
// neutrale Werte, damit die Tests aus K1a rot laufen und alles andere baut.

/// Tätigkeit eines Chats (E12): fester Wert, der Text kommt aus dem Code, nie aus dem Transkript.
enum AgentActivity: String, Equatable, CaseIterable {
    case waitingForUser, asking, delegating, testing, building, git, running,
         editing, reading, researching, planning, working, idle

    var text: String {
        switch self {
        case .waitingForUser: return "Waiting for you"
        case .asking: return "Asks you"
        case .delegating: return "Delegating"
        case .testing: return "Testing"
        case .building: return "Building"
        case .git: return "Git"
        case .running: return "Running command"
        case .editing: return "Editing"
        case .reading: return "Reading"
        case .researching: return "Researching"
        case .planning: return "Planning"
        case .working: return "Working"
        case .idle: return "Idle"
        }
    }
}

/// Rolle (E17). Nur „Hauptchat“ ist belegt unterscheidbar.
enum AgentRole: String, Equatable {
    case main

    var text: String {
        switch self {
        case .main: return "Main chat"
        }
    }
}

/// Prozess-Tätigkeit (E18) aus den Namen der Mitgliedsprozesse.
enum ProcessActivity: Equatable { case testing, building, devServer }

/// Was das Transkript-Ende hergibt – nur Strukturwerte, kein Text (E12). Genau diese drei Felder.
struct TranscriptSignals: Equatable {
    var endedTurn = false
    var tool: AgentActivity? = nil
    var planMode = false
}

/// Cache-Schlüssel (E15).
struct FileStamp: Equatable { let modified: Date; let size: Int64 }

/// Ergebnis eines Tail-Lesens. fromFileStart = Lesebeginn bei Offset 0 (erste Zeile ist vollständig).
struct TranscriptTail: Equatable { let data: Data; let fromFileStart: Bool }

/// Gelesene meta.json eines laufenden (nicht beendeten) Subagenten; stamp = lstat (mtime, Größe) der meta.json.
struct SubagentMeta: Equatable { let stamp: FileStamp; let name: String }

/// Gedächtnis je Chat über Läufe hinweg (Sampler hält es in subagentCache, E15/E16). Kein Transkript-Text.
struct SubagentMemory: Equatable {
    var finished: Set<String> = []
    var metas: [String: SubagentMeta] = [:]
}

/// Reine Abbildungen (E12, E14, E18). Kein Dateizugriff.
enum AgentActivityRules {
    static let testProcesses: Set<String> = ["xctest", "swiftpm-testing-helper", "vitest", "jest", "pytest"]
    static let buildProcesses: Set<String> = ["swift-build", "swiftc", "swift-frontend", "clang",
                                              "xcodebuild", "tsc", "cargo", "make"]
    static let devServerProcesses: Set<String> = ["vite", "next", "webpack"]

    static func processActivity(names: [String]) -> ProcessActivity? { nil }
    static func bashActivity(_ command: String) -> AgentActivity { .running }
    static func toolActivity(name: String, command: String?, open: Bool) -> AgentActivity? { nil }
    /// nil = keine einzige verwertbare user/assistant-Zeile → Tätigkeit unbekannt (kein Nachlesen).
    static func signals(tail data: Data, fromFileStart: Bool) -> TranscriptSignals? { nil }
    static func combine(status: AgentStatus?, transcript: TranscriptSignals?, process: ProcessActivity?) -> AgentActivity? { nil }
    /// AgentText.clean, dann höchstens 20 Zeichen, getrimmt; nil/leer → "agent".
    static func agentName(_ raw: String?) -> String { "" }
}

/// Zugriff auf ~/.claude/projects (E13, E14, E16). Injiziert wie SessionDirectory (E2).
struct TranscriptDirectory {
    static let tailBytes = 65_536
    static let maxMetaFiles = 32
    static let maxMetaBytes = 65_536
    static let maxSubagentListing = 16_384
    static let runningWindow: TimeInterval = 120
    let url: URL

    /// [A-Za-z0-9_-]{1,64}, nur ASCII.
    static func isSafeID(_ text: String) -> Bool { false }
    /// nicht leer, ≤ 255 Zeichen, nur ASCII [A-Za-z0-9-] (so baut ProjectResolver.slug).
    static func isSafeSlug(_ text: String) -> Bool { false }

    func transcriptURL(slug: String, sessionId: String) -> URL? { nil }
    func stamp(slug: String, sessionId: String) -> FileStamp? { nil }
    func readTail(slug: String, sessionId: String) -> TranscriptTail? { nil }
    func subagentsStamp(slug: String, sessionId: String) -> Date? { nil }
    func subagentIDs(slug: String, sessionId: String) -> [String] { [] }
    func runningSubagents(slug: String, sessionId: String, ids: [String], now: Date,
                          memory: inout SubagentMemory) -> [String] { [] }
}
