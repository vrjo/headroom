import Foundation

struct AgentProject: Hashable {
    let path: String
    let name: String
}

enum ProjectResolution: Equatable {
    case project(AgentProject)
    /// `/private/tmp/claude-<uid>/<slug>[/…]` – Claudes Arbeitsordner für ein Projekt,
    /// benannt nach dessen Pfad. Gehört fachlich zu diesem Projekt, nicht zu sich selbst.
    case scratchpad(slug: String)
}

/// Ordnet ein Arbeitsverzeichnis einem Projekt zu. Der Aufrufer reicht `fileExists` herein,
/// damit Tests ohne Dateisystem laufen.
final class ProjectResolver {
    /// Höchstens so viele Ebenen über dem Ordner wird nach `.git` gesucht – tiefer liegende
    /// Treffer sind meist ein fremdes Repository (z. B. ein Home-Ordner unter Versionskontrolle).
    private static let maxGitLevels = 6
    private static let worktreeMarker = "/.claude/worktrees/"

    let uid: uid_t
    private let fileExists: (String) -> Bool
    private var cache: [String: ProjectResolution] = [:]

    init(uid: uid_t = getuid(), fileExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        self.uid = uid
        self.fileExists = fileExists
    }

    func resolve(_ cwd: String) -> ProjectResolution {
        if let cached = cache[cwd] { return cached }
        let result = compute(cwd)
        cache[cwd] = result
        return result
    }

    /// Der Sampler ruft je Lauf – so wächst der Cache nicht mit jedem je gesehenen Ordner.
    func retain(cwds: Set<String>) {
        cache = cache.filter { cwds.contains($0.key) }
    }

    /// Wie Claude `~/.claude/projects` benennt: jedes Zeichen außer ASCII-Buchstabe/-Ziffer → "-".
    static func slug(_ path: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in path.unicodeScalars {
            let isAlphanumeric = scalar.isASCII
                && (CharacterSet.alphanumerics.contains(scalar))
            scalars.append(isAlphanumeric ? scalar : "-")
        }
        return String(scalars)
    }

    private func compute(_ cwd: String) -> ProjectResolution {
        // 1. Scratchpad: der Ordnername ist der Slug des Projekts, zu dem er gehört.
        let scratchPrefix = "/private/tmp/claude-\(uid)/"
        if cwd.hasPrefix(scratchPrefix) {
            let rest = cwd.dropFirst(scratchPrefix.count)
            if let slug = rest.split(separator: "/").first {
                return .scratchpad(slug: String(slug))
            }
        }

        // 2. Ein Worktree liegt im Projekt, gehört aber zu dessen Chat, nicht zu einem eigenen Projekt.
        var path = cwd
        if let range = path.range(of: Self.worktreeMarker) {
            path = String(path[..<range.lowerBound])
            if path.isEmpty { path = "/" }
        }

        // 3. Git-Wurzel suchen; "/" wird nie geprüft (dort ist kein Projekt).
        var directory = path
        for _ in 0...Self.maxGitLevels {
            if directory.isEmpty || directory == "/" { break }
            if fileExists(directory + "/.git") {
                return .project(AgentProject(path: directory, name: Self.name(of: directory)))
            }
            directory = (directory as NSString).deletingLastPathComponent
        }

        // 4. Ohne Git ist der Ordner selbst das Projekt.
        return .project(AgentProject(path: path, name: Self.name(of: path)))
    }

    private static func name(of path: String) -> String {
        AgentText.clean((path as NSString).lastPathComponent)
    }
}
