import Foundation

// M-A1d K2: Transkript-Leser und Abbildung. Aus fremden Dateien werden nur Strukturfelder gelesen
// und sofort auf Enum-Werte abgebildet (E12); Text aus Transkripten wird nie gespeichert oder angezeigt.

/// Tätigkeit eines Chats (E12): fester Wert, der Text kommt aus dem Code, nie aus dem Transkript.
enum AgentActivity: String, Equatable, CaseIterable {
    case waitingForUser, waitingForAgents, asking, delegating, testing, building, git, running,
         editing, reading, researching, planning, working, idle

    var text: String {
        switch self {
        case .waitingForUser: return "Wartet auf dich"
        case .waitingForAgents: return "Wartet auf Agenten"
        case .asking: return "Fragt dich"
        case .delegating: return "Delegiert"
        case .testing: return "Testet"
        case .building: return "Baut"
        case .git: return "Git"
        case .running: return "Führt Befehl aus"
        case .editing: return "Bearbeitet"
        case .reading: return "Liest"
        case .researching: return "Recherchiert"
        case .planning: return "Plant"
        case .working: return "Aktiv"
        case .idle: return "Leerlauf"
        }
    }
}

/// Rolle (E17). Nur „Hauptchat“ ist belegt unterscheidbar.
enum AgentRole: String, Equatable {
    case main

    var text: String {
        switch self {
        case .main: return "Hauptchat"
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
struct SubagentMeta: Equatable {
    let stamp: FileStamp
    let name: String
    var description: String = ""
    var model: ModelInfo? = nil           // aus meta.json model/effort; beide fehlen → nil
}

/// Ergebnis von `scanSubagents`: laufende Subagenten und alles, was dabei gelesen wurde (Zähler für die Tests).
struct SubagentScan: Equatable {
    var running: [SubagentInfo] = []      // sortiert nach (type, id); model = SubagentMeta.model
    var expired: [String] = []            // jsonl regulär, Alter ≥ runningWindow (nicht in der Zukunft)
    var missing: [String] = []            // meta.json da, agent-<id>.jsonl fehlt (lstat scheitert)
    var expiredMeta: [String: FileStamp] = [:]   // meta.json-Stempel der abgelaufenen ids (fehlt die Datei: ohne Eintrag)
    var lstats = 0                        // lstat-Aufrufe auf agent-<id>.jsonl
    var metaReads = 0                     // gelesene meta.json (≤ maxMetaFiles)
}

/// Gedächtnis je Chat über Läufe hinweg (Sampler hält es im Zähl-Cache `agentCountCache`, E15/E16). Kein Transkript-Text.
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

    /// Test vor Build vor Dev-Server; exakter Namensvergleich (kein Teiltreffer, keine Groß-/Kleinschreibung).
    static func processActivity(names: [String]) -> ProcessActivity? {
        if names.contains(where: { testProcesses.contains($0) }) { return .testing }
        if names.contains(where: { buildProcesses.contains($0) }) { return .building }
        if names.contains(where: { devServerProcesses.contains($0) }) { return .devServer }
        return nil
    }

    /// Das Kommando lebt nur als Parameter bis hierher; zurück geht ein Enum-Wert, nie ein Text.
    static func bashActivity(_ command: String) -> AgentActivity {
        var found = AgentActivity.running
        let separators = ";|&\n".unicodeScalars
        for segment in command.unicodeScalars.split(whereSeparator: { separators.contains($0) }) {
            var words = String(String.UnicodeScalarView(segment)).split(whereSeparator: { $0.isWhitespace }).map(String.init)
            while let first = words.first, isAssignment(first) { words.removeFirst() }
            guard let head = words.first else { continue }
            let w = head.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? ""
            if w.isEmpty || w == "cd" { continue }
            let a1 = words.count > 1 ? words[1] : nil
            let a2 = words.count > 2 ? words[2] : nil
            var match: AgentActivity?
            switch w {
            case "swift", "cargo":
                if a1 == "test" { match = .testing } else if a1 == "build" { match = .building }
            case "xcodebuild":
                match = words.dropFirst().contains("test") ? .testing : .building
            case "pytest", "vitest", "jest":
                match = .testing
            case "npm", "pnpm", "yarn":
                if a1 == "test" || (a1 == "run" && a2 == "test") {
                    match = .testing
                } else if a1 == "run" && a2 == "build" {
                    match = .building
                } else if w != "npm" && a1 == "build" {
                    match = .building
                }
            case "make", "tsc", "build.sh":
                match = .building
            case "git", "gh":
                match = .git
            default:
                break
            }
            // Der letzte Treffer zählt: "swift build && swift test" testet am Ende.
            if let match { found = match }
        }
        return found
    }

    /// `NAME=…` am Wortanfang (Umgebungsvariable vor dem eigentlichen Kommando).
    private static func isAssignment(_ word: String) -> Bool {
        guard let equals = word.firstIndex(of: "=") else { return false }
        let name = word[word.startIndex..<equals]
        guard let first = name.unicodeScalars.first, isNameStart(first) else { return false }
        return name.unicodeScalars.allSatisfy { isNameStart($0) || ("0"..."9").contains($0) }
    }

    private static func isNameStart(_ scalar: Unicode.Scalar) -> Bool {
        ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar) || scalar == "_"
    }

    /// `open`: ob das Werkzeug noch auf sein Ergebnis wartet. Nur Fragen und Delegieren zeigen sich nur offen.
    static func toolActivity(name: String, command: String?, open: Bool) -> AgentActivity? {
        switch name {
        case "AskUserQuestion": return open ? .asking : nil
        case "Agent", "Task": return open ? .delegating : nil
        case "Bash": return bashActivity(command ?? "")
        case "Edit", "Write", "MultiEdit", "NotebookEdit": return .editing
        case "Read", "Grep", "Glob": return .reading
        case "WebSearch", "WebFetch": return .researching
        case "ExitPlanMode", "mcp__ccd_turn__update_plan": return .planning
        default: return nil
        }
    }

    /// nil = keine einzige verwertbare user/assistant-Zeile → Tätigkeit unbekannt (kein Nachlesen).
    ///
    /// Nur Strukturfelder (E12): `type`, `isSidechain`, `permissionMode`, `message.stop_reason`,
    /// `message.content[].type`, `tool_use.id`/`name`, `tool_use.input.command`, `tool_result.tool_use_id`.
    /// Gesprächstext ist privat; er wird nie in ein Feld, einen Cache oder eine Rückgabe übernommen. Das
    /// Kommando lebt nur als lokale Variable bis `toolActivity`. Es genügen die letzten 64 KB (E14): Was
    /// dort nicht entschieden werden kann, bleibt unbekannt, statt mehr von der Datei zu lesen.
    static func signals(tail data: Data, fromFileStart: Bool) -> TranscriptSignals? {
        var pieces = data.split(separator: 10, omittingEmptySubsequences: false)
        // Beginnt der Ausschnitt mitten in der Datei, ist das erste Stück eine abgeschnittene Zeile.
        if !fromFileStart, !pieces.isEmpty { pieces.removeFirst() }

        var result = TranscriptSignals()
        var sawLine = false
        var toolDecided = false
        var planDecided = false
        var resolved = Set<String>()

        for piece in pieces.reversed() {
            if piece.isEmpty { continue }
            guard let object = (try? JSONSerialization.jsonObject(with: Data(piece))) as? [String: Any] else { continue }
            if object["isSidechain"] as? Bool == true { continue }
            guard let type = object["type"] as? String, type == "user" || type == "assistant" else { continue }
            let message = object["message"] as? [String: Any]
            let stopReason = message?["stop_reason"] as? String

            if !sawLine {
                sawLine = true
                result.endedTurn = type == "assistant" && stopReason == "end_turn"
            }

            if type == "user" {
                if !planDecided, let mode = object["permissionMode"] as? String {
                    result.planMode = mode == "plan"
                    planDecided = true
                }
                if !toolDecided {
                    let content = message?["content"]
                    if content is String {
                        toolDecided = true
                    } else if let blocks = content as? [Any] {
                        for case let block as [String: Any] in blocks {
                            if block["type"] as? String == "tool_result" {
                                if let id = block["tool_use_id"] as? String { resolved.insert(id) }
                            } else {
                                toolDecided = true
                            }
                        }
                    }
                }
            } else if !toolDecided {
                if stopReason == "end_turn" {
                    toolDecided = true
                } else if let blocks = message?["content"] as? [Any] {
                    for case let block as [String: Any] in blocks.reversed() where block["type"] as? String == "tool_use" {
                        let id = block["id"] as? String
                        let input = block["input"] as? [String: Any]
                        let open = id.map { !resolved.contains($0) } ?? true
                        result.tool = toolActivity(name: block["name"] as? String ?? "",
                                                   command: input?["command"] as? String, open: open)
                        toolDecided = true
                        break
                    }
                }
            }

            // Ältere Zeilen nicht mehr parsen, sobald beides entschieden ist.
            if toolDecided && planDecided { break }
        }
        return sawLine ? result : nil
    }

    static func combine(status: AgentStatus?, transcript: TranscriptSignals?, process: ProcessActivity?) -> AgentActivity? {
        if transcript?.tool == .asking { return .asking }
        if status == .idle && transcript?.endedTurn == true { return .waitingForUser }
        if process == .testing { return .testing }
        if process == .building { return .building }
        if status != .idle {
            if let tool = transcript?.tool { return tool }
            if transcript?.planMode == true { return .planning }
        }
        if process == .devServer { return .running }
        switch status {
        case .busy: return .working
        case .idle: return .idle
        case nil: return nil
        }
    }

    /// AgentText.clean, dann höchstens 20 Zeichen, getrimmt; nil/leer → "agent".
    static func agentName(_ raw: String?) -> String {
        let name = String(AgentText.clean(raw ?? "").prefix(20)).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "agent" : name
    }
}

/// Zugriff auf ~/.claude/projects (E13, E14, E16). Injiziert wie SessionDirectory (E2).
/// Jede öffentliche Methode prüft ihre Pfadteile selbst (Pfadteile stammen aus fremden Dateien) und
/// folgt keinem Symlink: Ordner und Dateien werden per `lstat` bzw. `O_NOFOLLOW` geprüft.
struct TranscriptDirectory {
    static let tailBytes = 65_536
    static let maxMetaFiles = 32
    static let maxMetaBytes = 65_536
    static let maxSubagentListing = 16_384
    static let runningWindow: TimeInterval = 300
    let url: URL

    /// [A-Za-z0-9_-]{1,64}, nur ASCII.
    static func isSafeID(_ text: String) -> Bool {
        let scalars = text.unicodeScalars
        guard !scalars.isEmpty, scalars.count <= 64 else { return false }
        return scalars.allSatisfy { isASCIIAlphanumeric($0) || $0 == "_" || $0 == "-" }
    }

    /// nicht leer, ≤ 255 Zeichen, nur ASCII [A-Za-z0-9-] (so baut ProjectResolver.slug).
    static func isSafeSlug(_ text: String) -> Bool {
        let scalars = text.unicodeScalars
        guard !scalars.isEmpty, scalars.count <= 255 else { return false }
        return scalars.allSatisfy { isASCIIAlphanumeric($0) || $0 == "-" }
    }

    private static func isASCIIAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
    }

    // MARK: Pfade und lstat

    private func slugFolder(_ slug: String) -> URL {
        url.appendingPathComponent(slug, isDirectory: true)
    }

    private func sessionFolder(slug: String, sessionId: String) -> URL {
        slugFolder(slug).appendingPathComponent(sessionId, isDirectory: true)
    }

    private func subagentsFolder(slug: String, sessionId: String) -> URL {
        sessionFolder(slug: slug, sessionId: sessionId).appendingPathComponent("subagents", isDirectory: true)
    }

    private static func modificationDate(_ info: stat) -> Date {
        Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)
             + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000)
    }

    /// lstat folgt keinem Symlink: Ein Link auf einen Ordner ist hier kein Ordner.
    private static func lstatInfo(_ path: String, kind: mode_t) -> stat? {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == kind else { return nil }
        return info
    }

    private static func realDirectory(_ path: String) -> Bool {
        lstatInfo(path, kind: S_IFDIR) != nil
    }

    private static func fileStamp(_ path: String) -> FileStamp? {
        guard let info = lstatInfo(path, kind: S_IFREG) else { return nil }
        return FileStamp(modified: modificationDate(info), size: Int64(info.st_size))
    }

    // MARK: Transkript

    /// url/<slug>/<sessionId>.jsonl; nil, wenn slug oder sessionId nicht sicher.
    func transcriptURL(slug: String, sessionId: String) -> URL? {
        guard Self.isSafeSlug(slug), Self.isSafeID(sessionId) else { return nil }
        return slugFolder(slug).appendingPathComponent("\(sessionId).jsonl", isDirectory: false)
    }

    func stamp(slug: String, sessionId: String) -> FileStamp? {
        guard Self.isSafeSlug(slug), Self.isSafeID(sessionId),
              Self.realDirectory(slugFolder(slug).path),
              let file = transcriptURL(slug: slug, sessionId: sessionId) else { return nil }
        return Self.fileStamp(file.path)
    }

    /// Nur die letzten 64 KB (E14): Der Zustand eines Chats steht am Ende, und eine Obergrenze hält den
    /// Zugriff auf eine fremde, beliebig große Datei klein. Geöffnet wird wie bei `SessionDirectory.read`
    /// (ohne Symlink-Folgen, ohne Blockieren, nur reguläre Dateien).
    func readTail(slug: String, sessionId: String) -> TranscriptTail? {
        guard Self.isSafeSlug(slug), Self.isSafeID(sessionId),
              Self.realDirectory(slugFolder(slug).path),
              let file = transcriptURL(slug: slug, sessionId: sessionId) else { return nil }
        return Self.tail(of: file.path)
    }

    /// Die letzten `tailBytes` einer regulären Datei; die Pfadteile hat der Aufrufer schon geprüft.
    private static func tail(of path: String) -> TranscriptTail? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }

        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        let size = Int(info.st_size)
        let offset = max(0, size - Self.tailBytes)
        let wanted = size - offset
        var buffer = [UInt8](repeating: 0, count: wanted)
        var filled = 0
        while filled < wanted {
            let count = buffer.withUnsafeMutableBytes { raw in
                pread(descriptor, raw.baseAddress! + filled, wanted - filled, off_t(offset + filled))
            }
            if count < 0 { return nil }
            if count == 0 { break }
            filled += count
        }
        return TranscriptTail(data: Data(buffer[0..<filled]), fromFileStart: offset == 0)
    }

    // MARK: Subagenten

    /// Wie runningSubagents, aber ids aus `skip` ohne lstat überspringen und alles Gelesene zurückgeben.
    func scanSubagents(slug: String, sessionId: String, ids: [String], skip: Set<String>, now: Date,
                       memory: inout SubagentMemory) -> SubagentScan {
        var scan = SubagentScan()
        guard Self.isSafeSlug(slug), Self.isSafeID(sessionId),
              subagentsStamp(slug: slug, sessionId: sessionId) != nil else { return scan }
        let folder = subagentsFolder(slug: slug, sessionId: sessionId)

        // a) + b) Unsichere, übersprungene und beendete ids ohne lstat auslassen, übrige nach jsonl-Alter einteilen.
        var fresh: [(id: String, modified: Date)] = []
        var seen = Set<String>()
        for id in ids where Self.isSafeID(id) && !skip.contains(id) && !memory.finished.contains(id)
            && seen.insert(id).inserted {
            let path = folder.appendingPathComponent("agent-\(id).jsonl", isDirectory: false).path
            scan.lstats += 1
            guard let info = Self.lstatInfo(path, kind: S_IFREG) else {
                // Die Datei fehlt (oder ist keine reguläre): Der Aufrufer darf die id vergessen.
                scan.missing.append(id)
                continue
            }
            let modified = Self.modificationDate(info)
            // Eine mtime in der Zukunft (Uhr, touch) darf nicht dauerhaft „laufend“ machen: nur ab -5 s Toleranz.
            let age = now.timeIntervalSince(modified)
            if age > -5 && age < Self.runningWindow {
                fresh.append((id, modified))
            } else if age > -5 {
                scan.expired.append(id)
                scan.expiredMeta[id] = metaStamp(slug: slug, sessionId: sessionId, id: id)
            }
        }
        fresh.sort { $0.modified != $1.modified ? $0.modified > $1.modified : $0.id < $1.id }

        // c) meta.json: Gedächtnis vor Lesen, Lesevorgänge begrenzt.
        var running: [SubagentInfo] = []
        for entry in fresh {
            let path = folder.appendingPathComponent("agent-\(entry.id).meta.json", isDirectory: false).path
            guard let stamp = Self.fileStamp(path) else { continue }
            if let known = memory.metas[entry.id], known.stamp == stamp {
                running.append(SubagentInfo(id: entry.id, type: known.name, description: known.description,
                                            model: known.model))
                continue
            }
            guard scan.metaReads < Self.maxMetaFiles else { continue }
            scan.metaReads += 1
            guard let result = Self.meta(path: path, stamp: stamp) else { continue }
            if result.finished {
                memory.finished.insert(entry.id)
                memory.metas[entry.id] = nil
                continue
            }
            let meta = result.meta
            memory.metas[entry.id] = meta
            running.append(SubagentInfo(id: entry.id, type: meta.name, description: meta.description,
                                        model: meta.model))
        }

        // d) Das Gedächtnis wächst nicht über die Ordnerliste hinaus.
        let known = Set(ids)
        memory.finished = memory.finished.filter { known.contains($0) }
        memory.metas = memory.metas.filter { known.contains($0.key) }
        scan.running = running.sorted { $0.type != $1.type ? $0.type < $1.type : $0.id < $1.id }
        return scan
    }

    /// Kleine Metadatei lesen, ohne das Gedächtnis des Aufrufers zu verändern.
    func meta(slug: String, sessionId: String, id: String) -> (meta: SubagentMeta, finished: Bool)? {
        guard Self.isSafeSlug(slug), Self.isSafeID(sessionId), Self.isSafeID(id),
              subagentsStamp(slug: slug, sessionId: sessionId) != nil else { return nil }
        let path = subagentsFolder(slug: slug, sessionId: sessionId)
            .appendingPathComponent("agent-\(id).meta.json", isDirectory: false).path
        guard let stamp = Self.fileStamp(path) else { return nil }
        return Self.meta(path: path, stamp: stamp)
    }

    /// Pfadteile und Dateistempel sind bereits geprüft; keine erneuten lstat-Aufrufe.
    private static func meta(path: String, stamp: FileStamp) -> (meta: SubagentMeta, finished: Bool)? {
        guard let data = Self.readSmallFile(path, limit: Self.maxMetaBytes),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        // Nur Strukturfelder; Modell und Stufe sofort auf feste Formen (E20, E21).
        let model = ModelInfo(model: ModelName.display(object["model"] as? String),
                              effort: ModelName.effort(object["effort"]))
        let meta = SubagentMeta(stamp: stamp,
                                name: AgentActivityRules.agentName(object["agentType"] as? String),
                                description: AgentActivityRules.agentDescription(object["description"] as? String),
                                model: model.model == nil && model.effort == nil ? nil : model)
        return (meta, object["finished"] as? Bool == true)
    }

    /// lstat url/<slug>/<sessionId>/subagents/agent-<id>.meta.json, regulär → Stempel (mtime, Größe).
    func metaStamp(slug: String, sessionId: String, id: String) -> FileStamp? {
        guard Self.isSafeSlug(slug), Self.isSafeID(sessionId), Self.isSafeID(id) else { return nil }
        return Self.fileStamp(subagentsFolder(slug: slug, sessionId: sessionId)
            .appendingPathComponent("agent-\(id).meta.json", isDirectory: false).path)
    }

    /// lstat url/<slug>/<sessionId>/subagents/agent-<id>.jsonl, regulär → Stempel.
    func agentStamp(slug: String, sessionId: String, id: String) -> FileStamp? {
        guard let path = agentFilePath(slug: slug, sessionId: sessionId, id: id) else { return nil }
        return Self.fileStamp(path)
    }

    /// Letzte tailBytes von agent-<id>.jsonl, gleiche Regeln wie readTail.
    func agentTail(slug: String, sessionId: String, id: String) -> TranscriptTail? {
        guard let path = agentFilePath(slug: slug, sessionId: sessionId, id: id) else { return nil }
        return Self.tail(of: path)
    }

    /// Pfad der Agent-Datei, wenn slug, sessionId und id sicher sind und alle drei Ordnerebenen echte Ordner.
    func agentFilePath(slug: String, sessionId: String, id: String) -> String? {
        guard Self.isSafeSlug(slug), Self.isSafeID(sessionId), Self.isSafeID(id),
              subagentsStamp(slug: slug, sessionId: sessionId) != nil else { return nil }
        return subagentsFolder(slug: slug, sessionId: sessionId)
            .appendingPathComponent("agent-\(id).jsonl", isDirectory: false).path
    }

    /// lstat url/<slug>/<sessionId>/subagents: alle drei Ebenen echte Ordner → mtime; sonst nil.
    func subagentsStamp(slug: String, sessionId: String) -> Date? {
        guard Self.isSafeSlug(slug), Self.isSafeID(sessionId),
              Self.realDirectory(slugFolder(slug).path),
              Self.realDirectory(sessionFolder(slug: slug, sessionId: sessionId).path),
              let info = Self.lstatInfo(subagentsFolder(slug: slug, sessionId: sessionId).path, kind: S_IFDIR)
        else { return nil }
        return Self.modificationDate(info)
    }

    /// Namen "agent-<id>.meta.json" im subagents-Ordner, id sicher; aufsteigend sortiert.
    func subagentIDs(slug: String, sessionId: String) -> [String] {
        guard Self.isSafeSlug(slug), Self.isSafeID(sessionId),
              subagentsStamp(slug: slug, sessionId: sessionId) != nil,
              let directory = opendir(subagentsFolder(slug: slug, sessionId: sessionId).path) else { return [] }
        defer { closedir(directory) }
        var ids: [String] = []
        // maxSubagentListing ist reiner Sicherheitsdeckel gegen eine endlose Ordnerliste, kein fachlicher
        // Schnitt (der liegt in runningSubagents hinter dem Frische-Filter). Gelesen wird deshalb nur, bis
        // so viele passende Namen da sind – nicht erst die ganze Liste und dann abschneiden.
        while ids.count < Self.maxSubagentListing, let entry = readdir(directory) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            guard name.hasPrefix("agent-") && name.hasSuffix(".meta.json") && name.count > 16 else { continue }
            let id = String(name.dropFirst(6).dropLast(10))
            if Self.isSafeID(id) { ids.append(id) }
        }
        return ids.sorted()
    }

    /// Läuft = agent-<id>.jsonl regulär und frisch UND meta.json regulär ohne finished == true.
    /// Beendete ids und unveränderte meta.json kosten danach nichts mehr (Gedächtnis), neue höchstens
    /// maxMetaFiles Lesevorgänge je Aufruf.
    func runningSubagents(slug: String, sessionId: String, ids: [String], now: Date,
                          memory: inout SubagentMemory) -> [String] {
        scanSubagents(slug: slug, sessionId: sessionId, ids: ids, skip: [], now: now, memory: &memory)
            .running.map(\.type).sorted()
    }

    /// Wie `SessionDirectory.read`: ohne Symlink-Folgen und ohne Blockieren, nur reguläre Dateien;
    /// eine Spur mehr als `limit` gelesen zeigt, dass die Datei zu groß ist.
    private static func readSmallFile(_ path: String, limit: Int) -> Data? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }

        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size <= off_t(limit) else { return nil }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while data.count <= limit {
            let count = Darwin.read(descriptor, &buffer, min(buffer.count, limit + 1 - data.count))
            if count < 0 { return nil }
            if count == 0 { break }
            data.append(buffer, count: count)
        }
        guard data.count <= limit else { return nil }
        return data
    }
}
