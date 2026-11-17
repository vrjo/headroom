import Foundation
import Darwin

enum RunFileKind: Equatable { case codexRollout, agyTranscript }

/// Der Aufrufer übernimmt den Deskriptor und schließt ihn nach dem Lesen.
struct RunFileOpened {
    let descriptor: Int32
    let identity: FileIdentity
    let size: Int64
}

enum RunFileMatch: Equatable { case found(String), none, ambiguous }

enum RunFile {
    static let maxPathBytes = 1024

    static func root(for kind: RunFileKind, home: String) -> String {
        switch kind {
        case .codexRollout: return home + "/.codex/sessions"
        case .agyTranscript: return home + "/.gemini/antigravity-cli/brain"
        }
    }

    static func passesNameFilter(_ path: String, kind: RunFileKind) -> Bool {
        guard path.utf8.count <= maxPathBytes, path.hasPrefix("/") else { return false }
        let name = path.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
        switch kind {
        case .codexRollout: return name.hasPrefix("rollout-") && name.hasSuffix(".jsonl")
        case .agyTranscript: return name == "transcript.jsonl"
        }
    }

    static func open(_ path: String, kind: RunFileKind, root: String, uid: uid_t = getuid()) -> RunFileOpened? {
        guard passesNameFilter(path, kind: kind) else { return nil }
        var rootBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard realpath(root, &rootBuffer) != nil,
              let resolvedRoot = boundedString(rootBuffer) else { return nil }
        // Vorprüfung nur am String: Pfade außerhalb der Wurzel (z. B. hängende Netzlaufwerke)
        // werden gar nicht erst geöffnet. Entscheidend bleibt die Prüfung am Deskriptor.
        guard path.hasPrefix(resolvedRoot + "/") || path.hasPrefix(root + "/") else { return nil }
        let descriptor = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        var accepted = false
        defer { if !accepted { close(descriptor) } }

        var info = stat()
        guard fstat(descriptor, &info) == 0,
              info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == uid, info.st_nlink == 1 else { return nil }

        var actualBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &actualBuffer) == 0,
              let actualPath = boundedString(actualBuffer) else { return nil }
        guard actualPath.hasPrefix(resolvedRoot + "/"),
              actualPath.split(separator: "/", omittingEmptySubsequences: false).last ==
                path.split(separator: "/", omittingEmptySubsequences: false).last,
              let identity = FileIdentity.of(descriptor: descriptor) else { return nil }

        accepted = true
        return RunFileOpened(descriptor: descriptor, identity: identity.identity, size: Int64(info.st_size))
    }

    private static func boundedString(_ buffer: [CChar]) -> String? {
        guard let end = buffer.firstIndex(of: 0) else { return nil }
        return String(bytes: buffer.prefix(end).map { UInt8(bitPattern: $0) }, encoding: .utf8)
    }

    static func match(_ paths: [String], kind: RunFileKind, root: String, uid: uid_t = getuid()) -> RunFileMatch {
        var seen = Set<String>()
        var found: String?
        var ambiguous = false
        for path in paths {
            guard seen.insert(path).inserted, passesNameFilter(path, kind: kind),
                  let opened = open(path, kind: kind, root: root, uid: uid) else { continue }
            close(opened.descriptor)
            if found != nil { ambiguous = true } else { found = path }
        }
        if ambiguous { return .ambiguous }
        return found.map { .found($0) } ?? .none
    }
}

struct RunFileProbe: Equatable {
    enum State: Equatable { case searching, found(String), withoutFile }
    static let maxAttempts = 8
    private(set) var attempts = 0
    private(set) var state: State = .searching

    mutating func record(_ match: RunFileMatch) {
        guard state == .searching else { return }
        switch match {
        case .found(let path): state = .found(path)
        case .ambiguous: state = .withoutFile
        case .none:
            attempts += 1
            if attempts >= Self.maxAttempts { state = .withoutFile }
        }
    }

    mutating func giveUp() { state = .withoutFile }
}
