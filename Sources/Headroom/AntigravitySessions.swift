import Darwin
import Foundation
import SQLite3

/// Reads only the Desktop application's conversation store.
struct AntigravitySessions {
    private static let readLimit = 256 * 1024
    private static let transcriptPath = [".system_generated", "logs"]
    private let home: URL
    private var transcripts: [UUID: Transcript] = [:]
    private var projects: [UUID: ProjectEntry] = [:]
    private var summaries: SummaryEntry?
    private var childrenByParent: [UUID: [ChildConversation]] = [:]

    private struct Step {
        let kind: String
        let time: TimeInterval?
        let status: String?
        let hasToolCalls: Bool
        let model: ModelInfo?

        var final: Bool { kind == "PLANNER_RESPONSE" && status == "DONE" && !hasToolCalls }

        var working: Bool {
            kind == "USER_INPUT" || kind == "GENERIC" || (kind == "PLANNER_RESPONSE" && !final)
        }
    }

    private struct Transcript {
        let stamp: FileStamp
        let title: String
        let steps: [Step]
        let latestModel: ModelInfo?
        let hasUserInput: Bool
        let orchestratorTaskIDs: Set<String>
        let orchestratorWorktrees: Set<String>

        var lastTime: TimeInterval { steps.last?.time ?? stamp.modified.timeIntervalSince1970 }

        func history(now: TimeInterval) -> ChatHistory {
            var builder = RunTimelineBuilder(processStart: 0, openAtFirstRecord: true)
            for step in steps {
                guard let time = step.time, time <= now else { continue }
                if step.kind == "USER_INPUT" || (step.working && builder.timeline.turns.last?.end != nil) {
                    builder.add(RolloutRecord(kind: .taskStarted, time: time))
                }
                if let model = step.model {
                    builder.add(RolloutRecord(kind: .turnContext, time: time, model: model.model,
                                              effort: model.effort.flatMap(Effort.init(rawValue:))))
                }
                builder.add(RolloutRecord(kind: step.final ? .taskComplete : .other, time: time))
            }
            let left = now - HistoryBuilder.window
            let phases = builder.segments(now: now, alive: true, end: nil, interactive: true).compactMap { segment -> Phase? in
                let start = max(segment.start, left)
                let end = segment.end ?? now
                guard start < end else { return nil }
                let state: PhaseState
                switch segment.state {
                case .working: state = .working
                case .waiting: state = .waiting
                case .stale: state = .stale
                }
                return Phase(start: start, end: end, state: state, model: ModelAlias.of(display: segment.model),
                             effort: segment.effort, planning: false, promptOffset: nil, modelName: segment.model,
                             isOpen: segment.end == nil && state == .working)
            }
            return ChatHistory(phases: phases, lastEvent: min(lastTime, now),
                               lastEndedTurn: steps.last?.final == true,
                               lastModel: ModelAlias.of(display: latestModel?.model), lastModelName: latestModel?.model,
                               lastEffort: latestModel?.effort.flatMap(Effort.init(rawValue:)))
        }
    }

    private struct DatabaseStamp: Equatable {
        let dbStamp: FileStamp
        let walStamp: FileStamp?
    }

    private struct ProjectEntry {
        let stamp: DatabaseStamp
        let project: AgentProject?
    }

    private struct ConversationSummary {
        let title: String
        let parentConversationID: String
        let nestingDepth: Int64
        let workspaceURIs: String
        let agentName: String

        var isChild: Bool { !parentConversationID.isEmpty || nestingDepth > 0 }

        var project: AgentProject? {
            let fileScheme = "file://"
            guard let entries = try? JSONSerialization.jsonObject(with: Data(workspaceURIs.utf8)) as? [Any] else {
                return nil
            }
            for entry in entries {
                guard let uri = entry as? String, uri.hasPrefix(fileScheme + "/"),
                      uri.utf8.allSatisfy(AntigravitySessions.isURIByte),
                      let path = String(uri.dropFirst(fileScheme.count)).removingPercentEncoding,
                      path.rangeOfCharacter(from: .controlCharacters) == nil else { continue }
                return AntigravitySessions.project(atPath: path)
            }
            return nil
        }
    }

    private struct SummaryEntry {
        let stamp: DatabaseStamp
        let conversations: [UUID: ConversationSummary]
    }

    private struct ChildConversation {
        let directory: String
        let workerName: String
        let transcript: Transcript

        func run(now: TimeInterval) -> AgentRun? {
            let history = transcript.history(now: now)
            let phases = history.phases.filter { $0.state == .working }
            guard let first = phases.first, let last = phases.last else { return nil }
            let running = last.isOpen
            return AgentRun(agentID: "agy-subagent:" + directory, start: first.start, end: running ? nil : last.end,
                            running: running, model: history.lastModel, effort: history.lastEffort, tool: .agy,
                            segments: phases.map(\.workingLaneSegment), modelName: history.lastModelName,
                            workerName: workerName, host: "local")
        }
    }

    private enum ProjectReadResult {
        case found(AgentProject)
        case missing
        case transientError
    }

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    static func isDesktopProcess(name: String, path: String) -> Bool {
        let name = name.lowercased()
        return name == "antigravity" || name == "language_server" || name.hasPrefix("language_server_")
            || path.lowercased().contains("/antigravity.app/contents/")
    }

    static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    func orchestratorHints(for chatID: String) -> (taskIDs: Set<String>, worktrees: Set<String>) {
        guard let transcript = transcript(for: chatID) else { return ([], []) }
        return (transcript.orchestratorTaskIDs, transcript.orchestratorWorktrees)
    }

    func history(for chatID: String, now: TimeInterval) -> ChatHistory? {
        transcript(for: chatID)?.history(now: now)
    }

    func childSubagentRuns(for chatID: String, now: TimeInterval) -> [AgentRun] {
        guard let uuid = Self.conversationID(for: chatID), let children = childrenByParent[uuid] else { return [] }
        return children.compactMap { $0.run(now: now) }
    }

    private func transcript(for chatID: String) -> Transcript? {
        Self.conversationID(for: chatID).flatMap { transcripts[$0] }
    }

    private static func conversationID(for chatID: String) -> UUID? {
        let prefix = "agy-desktop:"
        let id = chatID.hasPrefix(prefix) ? String(chatID.dropFirst(prefix.count)) : chatID
        return UUID(uuidString: id)
    }

    mutating func sample(now: TimeInterval, appRunning: Bool, liveWorkers: [OrchestratorWorkerStatus] = [],
                         finishedWorkers: [OrchestratorWorkerStatus] = [], includeHistory: Bool = true) -> [AgentChat] {
        childrenByParent.removeAll(keepingCapacity: true)
        guard appRunning || !liveWorkers.isEmpty || !finishedWorkers.isEmpty else { return [] }

        let root = home.appendingPathComponent(".gemini/antigravity", isDirectory: true)
        let brainURL = root.appendingPathComponent("brain", isDirectory: true)
        let homeFD = open(home.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard homeFD >= 0 else { return [] }
        defer { close(homeFD) }
        let rootFD = Self.openDirectory(at: homeFD, components: [".gemini", "antigravity"])
        guard rootFD >= 0 else { return [] }
        defer { close(rootFD) }
        let brainFD = Self.openDirectory(at: rootFD, components: ["brain"])
        guard brainFD >= 0 else { return [] }
        defer { close(brainFD) }
        let conversationsFD = Self.openDirectory(at: rootFD, components: ["conversations"])
        defer { if conversationsFD >= 0 { close(conversationsFD) } }

        let summaries = conversationSummaries(rootFD: rootFD)
        let directories = (try? FileManager.default.contentsOfDirectory(atPath: brainURL.path)) ?? []
        let live = liveWorkers.filter { $0.endedAt == nil }
        let livePaths = Set(live.map { Self.canonicalPath($0.worktree) })
        let liveTaskIDs = Set(live.compactMap(\.taskID))
        var seen: Set<UUID> = []
        var retained: Set<UUID> = []
        var chats: [AgentChat] = []
        for directory in directories.sorted() {
            guard let id = UUID(uuidString: directory), !seen.contains(id) else { continue }
            let logs = Self.openDirectory(at: brainFD, components: [directory] + Self.transcriptPath)
            guard logs >= 0 else { continue }
            let fd = openat(logs, "transcript.jsonl", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            close(logs)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            guard let stamp = Self.fileStamp(fd) else { continue }
            seen.insert(id)

            let modified = stamp.modified.timeIntervalSince1970
            let recent = modified <= now && now - modified <= HistoryBuilder.window
            let summary = summaries[id]
            let parent: UUID?
            let project: AgentProject?
            if let summary, summary.isChild {
                // An unfinished turn can extend beyond the last transcript write.
                guard now - modified <= HistoryBuilder.window + RunTimelineBuilder.staleAfter,
                      let parentID = UUID(uuidString: summary.parentConversationID) else { continue }
                parent = parentID
                project = nil
            } else {
                guard recent || !livePaths.isEmpty else { continue }
                parent = nil
                project = self.project(id: id, directory: directory, conversationsFD: conversationsFD) ?? summary?.project
                let cachedTranscript = transcripts[id]
                guard recent || project.map({ livePaths.contains($0.path) }) == true
                    || cachedTranscript.map({
                        !$0.orchestratorTaskIDs.isDisjoint(with: liveTaskIDs)
                            || !$0.orchestratorWorktrees.isDisjoint(with: livePaths)
                    }) == true else { continue }
            }
            retained.insert(id)

            if transcripts[id]?.stamp != stamp {
                transcripts[id] = Self.readTranscript(fd, stamp: stamp)
            }
            guard let transcript = transcripts[id], let last = transcript.steps.last else { continue }
            if let parent, let summary {
                let child = ChildConversation(directory: directory,
                                              workerName: summary.agentName.isEmpty ? "Subagent" : summary.agentName,
                                              transcript: transcript)
                childrenByParent[parent, default: []].append(child)
                continue
            }
            let summaryTitle = summary?.title ?? ""
            if !transcript.hasUserInput && summaryTitle.isEmpty {
                guard summary != nil,
                      project.map({ livePaths.contains($0.path) }) == true
                        || !transcript.orchestratorTaskIDs.isDisjoint(with: liveTaskIDs)
                        || !transcript.orchestratorWorktrees.isDisjoint(with: livePaths) else { continue }
            }
            let age = now - transcript.lastTime
            let busy = last.working && age >= 0 && age <= RunTimelineBuilder.staleAfter
            let waiting = last.final && age >= 0 && age < AgentsCounting.waitingWindow
            var chat = AgentChat(id: "agy-desktop:" + directory, kind: .chat(.agy), project: project,
                                 title: summaryTitle.isEmpty ? transcript.title : summaryTitle, status: busy ? .busy : .idle,
                                 rootPID: 0, rootStartMicroseconds: 0, memberPIDs: [], footprint: 0, cpuPercent: 0)
            chat.role = .main
            chat.model = transcript.latestModel
            chat.waitingSince = waiting ? transcript.lastTime : nil
            chat.activity = busy ? .working : waiting ? .waitingForUser : .idle
            if includeHistory { chat.history = transcript.history(now: now) }
            chats.append(chat)
        }
        transcripts = transcripts.filter { retained.contains($0.key) }
        projects = projects.filter { seen.contains($0.key) }
        return chats
    }

    private static func openDirectory(at parent: Int32, components: [String]) -> Int32 {
        var fd = dup(parent)
        for component in components where fd >= 0 {
            let next = openat(fd, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(fd)
            fd = next
        }
        return fd
    }

    private static func fileStamp(_ fd: Int32) -> FileStamp? {
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        let timestamp = TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1e9
        return FileStamp(modified: Date(timeIntervalSince1970: timestamp), size: info.st_size)
    }

    private static func readTranscript(_ fd: Int32, stamp: FileStamp) -> Transcript? {
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        do {
            let head = try handle.read(upToCount: readLimit) ?? Data()
            let headLines = head.split(separator: 10)
            // Drop a line only when the read stopped inside it.
            let titleLines = stamp.size > head.count && head.last != 10 ? headLines.dropLast() : headLines[...]
            let lines: ArraySlice<Data>
            var earlierLines: ArraySlice<Data> = []
            if stamp.size > head.count {
                let offset = max(0, stamp.size - Int64(readLimit))
                try handle.seek(toOffset: UInt64(max(0, offset - 1)))
                let tail = try handle.read(upToCount: readLimit + 1) ?? Data()
                if offset <= head.count {
                    // The bounded reads overlap, so there is no gap in the timeline.
                    let contents = head.prefix(Int(offset)) + (offset > 0 ? tail.dropFirst() : tail[...])
                    lines = contents.split(separator: 10)[...]
                } else {
                    earlierLines = titleLines
                    lines = tail.split(separator: 10, omittingEmptySubsequences: false).dropFirst()
                }
            } else {
                lines = headLines[...]
            }
            let title = firstTitle(in: titleLines) ?? firstTitle(in: lines) ?? "Antigravity"
            let iso = ISO8601DateFormatter()
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var latestModel: ModelInfo?
            var hasUserInput = false
            var taskIDs: Set<String> = []
            var worktrees: Set<String> = []
            func collectOrchestratorHints(from calls: Any?) {
                for arguments in orchestratorArguments(from: calls) {
                    if let taskID = arguments["task_id"] as? String, !taskID.isEmpty {
                        taskIDs.insert(taskID)
                    }
                    if let cwd = arguments["cwd"] as? String, !cwd.isEmpty {
                        worktrees.insert(canonicalPath(cwd))
                    }
                }
            }
            for line in earlierLines {
                guard let object = object(line) else { continue }
                let kind = object["type"] as? String
                if kind == "USER_INPUT" { hasUserInput = true }
                if kind == "PLANNER_RESPONSE" { collectOrchestratorHints(from: object["tool_calls"]) }
            }
            let steps = lines.compactMap { line -> Step? in
                guard let object = object(line), let kind = object["type"] as? String else { return nil }
                if kind == "USER_INPUT" { hasUserInput = true }
                let model: ModelInfo?
                if kind == "PLANNER_RESPONSE", let raw = object["model"] as? String {
                    model = ModelInfo(model: ModelName.display(raw), effort: ModelName.trailingEffort(raw))
                    latestModel = model
                } else {
                    model = nil
                }
                let stamp = object["created_at"]
                let time = (stamp as? String).flatMap { (fractional.date(from: $0) ?? iso.date(from: $0))?.timeIntervalSince1970 }
                    ?? stamp as? TimeInterval
                let calls = object["tool_calls"]
                if kind == "PLANNER_RESPONSE" { collectOrchestratorHints(from: calls) }
                let hasToolCalls = (calls as? [Any])?.isEmpty == false || (calls as? [String: Any])?.isEmpty == false
                return Step(kind: kind, time: time?.isFinite == true ? time : nil,
                            status: object["status"] as? String, hasToolCalls: hasToolCalls, model: model)
            }
            return Transcript(stamp: stamp, title: title, steps: steps, latestModel: latestModel, hasUserInput: hasUserInput,
                              orchestratorTaskIDs: taskIDs, orchestratorWorktrees: worktrees)
        } catch {
            return nil
        }
    }

    private static func object(_ line: Data) -> [String: Any]? {
        guard !line.isEmpty else { return nil }
        return (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    }

    private static func toolArguments(_ value: Any?) -> [String: Any]? {
        if let json = value as? String { return object(Data(json.utf8)) }
        return value as? [String: Any]
    }

    private static func orchestratorArguments(from value: Any?) -> [[String: Any]] {
        let calls: [Any]
        if let call = value as? [String: Any] {
            calls = call["name"] != nil ? [call] : Array(call.values)
        } else {
            calls = value as? [Any] ?? []
        }
        return calls.compactMap { value in
            guard let call = value as? [String: Any], call["name"] as? String == "call_mcp_tool",
                  let args = toolArguments(call["args"]), let rawServer = args["ServerName"] as? String else { return nil }
            let server = rawServer.hasPrefix("\"") && rawServer.hasSuffix("\"") && rawServer.count >= 2
                ? String(rawServer.dropFirst().dropLast()) : rawServer
            guard server == "orchestrator-workers" else { return nil }
            return toolArguments(args["Arguments"])
        }
    }

    private static func firstTitle(in lines: ArraySlice<Data>) -> String? {
        for line in lines {
            guard let object = object(line), object["type"] as? String == "USER_INPUT" else { continue }
            return cleanTitle(object["content"] as? String ?? "")
        }
        return nil
    }

    private static func cleanTitle(_ raw: String) -> String {
        let withoutMetadata = raw.replacingOccurrences(
            of: #"(?s)<(ADDITIONAL_METADATA|USER_SETTINGS_CHANGE|SYSTEM_MESSAGE)>.*?</\1>"#,
            with: "", options: .regularExpression
        )
        let request: String
        if let opening = withoutMetadata.range(of: "<USER_REQUEST>"),
           let closing = withoutMetadata[opening.upperBound...].range(of: "</USER_REQUEST>") {
            request = String(withoutMetadata[opening.upperBound..<closing.lowerBound])
        } else {
            request = withoutMetadata
                .replacingOccurrences(of: "<USER_REQUEST>", with: "")
                .replacingOccurrences(of: "</USER_REQUEST>", with: "")
        }
        let title = AgentText.clean(request)
        return title.isEmpty ? "Antigravity" : title
    }

    private mutating func project(id: UUID, directory: String, conversationsFD: Int32) -> AgentProject? {
        guard conversationsFD >= 0 else { return nil }
        let name = directory + ".db"
        let fd = openat(conversationsFD, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard let stamp = Self.databaseStamp(fd, directoryFD: conversationsFD, name: name) else { return nil }
        if let cached = projects[id], cached.stamp == stamp {
            return cached.project
        }
        let project: AgentProject?
        switch Self.readProject(fd) {
        case .found(let found): project = found
        case .missing: project = nil
        case .transientError:
            projects.removeValue(forKey: id)
            return nil
        }
        projects[id] = ProjectEntry(stamp: stamp, project: project)
        return project
    }

    private mutating func conversationSummaries(rootFD: Int32) -> [UUID: ConversationSummary] {
        let name = "conversation_summaries.db"
        let fd = openat(rootFD, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        defer { if fd >= 0 { close(fd) } }
        guard fd >= 0, let stamp = Self.databaseStamp(fd, directoryFD: rootFD, name: name) else {
            summaries = nil
            return [:]
        }
        if let summaries, summaries.stamp == stamp { return summaries.conversations }
        guard let conversations = Self.readSummaries(fd) else {
            summaries = nil
            return [:]
        }
        summaries = SummaryEntry(stamp: stamp, conversations: conversations)
        return conversations
    }

    private static func databaseStamp(_ fd: Int32, directoryFD: Int32, name: String) -> DatabaseStamp? {
        guard let dbStamp = fileStamp(fd) else { return nil }
        let walFD = openat(directoryFD, name + "-wal", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        defer { if walFD >= 0 { close(walFD) } }
        return DatabaseStamp(dbStamp: dbStamp, walStamp: walFD >= 0 ? fileStamp(walFD) : nil)
    }

    private static func openReadOnlyDatabase(_ fd: Int32) -> OpaquePointer? {
        // SQLite's NOFOLLOW also rejects aliases such as /var in an otherwise verified path.
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &pathBuffer) == 0, let path = String(validatingCString: pathBuffer) else { return nil }
        var database: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW
        guard sqlite3_open_v2(path, &database, flags, nil) == SQLITE_OK else {
            sqlite3_close(database)
            return nil
        }
        sqlite3_busy_timeout(database, 100)
        return database
    }

    private static func readSummaries(_ fd: Int32) -> [UUID: ConversationSummary]? {
        guard let database = openReadOnlyDatabase(fd) else { return nil }
        defer { sqlite3_close(database) }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let query = """
            SELECT conversation_id, title, parent_conversation_id, nesting_depth, workspace_uris, agent_name
            FROM conversation_summaries
            """
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else { return nil }

        func columnText(_ column: Int32) -> String {
            guard let bytes = sqlite3_column_text(statement, column) else { return "" }
            return String(cString: bytes)
        }

        var conversations: [UUID: ConversationSummary] = [:]
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            if let id = UUID(uuidString: columnText(0)) {
                conversations[id] = ConversationSummary(title: AgentText.clean(columnText(1)),
                    parentConversationID: columnText(2), nestingDepth: sqlite3_column_int64(statement, 3),
                    workspaceURIs: columnText(4), agentName: columnText(5))
            }
            result = sqlite3_step(statement)
        }
        return result == SQLITE_DONE ? conversations : nil
    }

    private static func readProject(_ fd: Int32) -> ProjectReadResult {
        guard let database = openReadOnlyDatabase(fd) else { return .transientError }
        defer { sqlite3_close(database) }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let query = "SELECT data FROM trajectory_metadata_blob LIMIT 1"
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else { return .transientError }
        switch sqlite3_step(statement) {
        case SQLITE_DONE: return .missing
        case SQLITE_ROW: break
        default: return .transientError
        }
        guard let bytes = sqlite3_column_blob(statement, 0) else { return .missing }
        let data = Data(bytes: bytes, count: min(Int(sqlite3_column_bytes(statement, 0)), 1_048_576))
        guard let uri = data.range(of: Data("file:///".utf8)) else { return .missing }
        let pathStart = uri.upperBound - 1
        let pathBytes: Data
        if let boundedURI = lengthPrefixedURI(in: data, prefix: uri) {
            pathBytes = boundedURI.dropFirst(pathStart - uri.lowerBound)
        } else {
            pathBytes = data[pathStart...].prefix { byte in
                (33...126).contains(byte) && ![34, 35, 60, 62, 63, 92, 96, 123, 124, 125].contains(byte)
            }
        }
        guard let decoded = String(decoding: pathBytes, as: UTF8.self).removingPercentEncoding,
              decoded.rangeOfCharacter(from: .controlCharacters) == nil else { return .missing }
        return .found(project(atPath: decoded))
    }

    private static func project(atPath path: String) -> AgentProject {
        let canonical = canonicalPath(path)
        return AgentProject(path: canonical, name: URL(fileURLWithPath: canonical).lastPathComponent)
    }

    private static func lengthPrefixedURI(in data: Data, prefix: Range<Int>) -> Data? {
        let start = prefix.lowerBound
        guard start > data.startIndex, data[start - 1] < 0x80 else { return nil }
        let lastByte = Int(data[start - 1])
        var lengths: [Int] = []
        if start >= data.startIndex + 2, data[start - 2] >= 0x80, lastByte > 0 {
            lengths.append((lastByte << 7) | Int(data[start - 2] & 0x7f))
        }
        lengths.append(lastByte)
        for length in lengths where length >= prefix.count && length <= data.endIndex - start {
            let uri = data[start..<(start + length)]
            if uri.allSatisfy(isURIByte), String(decoding: uri, as: UTF8.self).removingPercentEncoding != nil {
                return uri
            }
        }
        return nil
    }

    private static func isURIByte(_ byte: UInt8) -> Bool {
        switch byte {
        case 48...57, 65...90, 97...122: return true
        default: return "-._~!$&'()*+,;=:@/%".utf8.contains(byte)
        }
    }
}
