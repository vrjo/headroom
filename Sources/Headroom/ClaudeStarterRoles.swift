import Darwin
import Foundation

enum ClaudeStarterRoles {
    private static let maxMetadataBytes = 4096
    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    private static let runNameCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))

    private struct Stand: Decodable {
        let codex_pid: pid_t
        let sid: String
        let art: String
    }

    private struct Basis: Decodable {
        let art: String
    }

    /// Der Aufrufer prüft Codex-Prozess und Claude-Zuordnung vor dem Aufruf.
    static func label(outputPath: String?, pid: pid_t, sessionID: String?, home: String, uid: uid_t) -> String? {
        guard pid > 0, let sessionID, !sessionID.isEmpty,
              let outputPath, outputPath.utf8.count < Int(MAXPATHLEN),
              home.utf8.first == 47,
              !home.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return nil }

        let homeComponents = pathComponents(home).dropFirst()
        guard homeComponents.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        let root = home + "/.claude/solo-daten/codex/"
        guard outputPath.utf8.starts(with: root.utf8) else { return nil }
        let tail = outputPath.utf8.dropFirst(root.utf8.count).split(separator: 47, omittingEmptySubsequences: false)
        guard tail.count == 2, tail[1].elementsEqual("letzte.md".utf8),
              let name = String(bytes: tail[0], encoding: .utf8),
              (1...Int(NAME_MAX)).contains(tail[0].count), !name.hasPrefix("."),
              name.unicodeScalars.allSatisfy(runNameCharacters.contains)
        else { return nil }

        let directory = openDirectory(Array(homeComponents) + [".claude", "solo-daten", "codex", name])
        guard directory >= 0 else { return nil }
        defer { close(directory) }

        // Codex kann die Ausgabedatei erst am Ende anlegen. Ein vorhandener Symlink
        // ist unzulässig. Der Inhalt wird nie geöffnet.
        var output = stat()
        if fstatat(directory, "letzte.md", &output, AT_SYMLINK_NOFOLLOW) == 0 {
            guard output.st_mode & S_IFMT == S_IFREG else { return nil }
        } else {
            guard errno == ENOENT else { return nil }
        }

        guard let stand = metadata(Stand.self, named: "stand.json", in: directory, uid: uid),
              stand.codex_pid == pid, stand.sid.utf8.elementsEqual(sessionID.utf8)
        else { return nil }
        let art: String
        if stand.art == "weiter" {
            guard let basis = metadata(Basis.self, named: "basis.json", in: directory, uid: uid)
            else { return nil }
            art = basis.art
        } else {
            art = stand.art
        }
        switch art {
        case "lauf": return "Build"
        case "pruefen": return "Review"
        case "diagnose": return "Diagnosis"
        case "lesen": return "Research"
        default: return nil
        }
    }

    private static func pathComponents(_ path: String) -> [String] {
        path.utf8.split(separator: 47, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
    }

    private static func openDirectory(_ components: [String]) -> Int32 {
        var directory = Darwin.open("/", directoryFlags)
        for component in components {
            guard directory >= 0 else { break }
            let next = openat(directory, component, directoryFlags)
            close(directory)
            directory = next
        }
        return directory
    }

    private static func metadata<T: Decodable>(_ type: T.Type, named name: String, in directory: Int32,
                                                uid: uid_t) -> T? {
        let descriptor = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }

        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == uid, info.st_nlink == 1, info.st_size > 0, info.st_size <= maxMetadataBytes
        else { return nil }

        // Ein zusätzliches Byte erkennt Wachstum nach fstat auch bei kurzen Lesevorgängen.
        var bytes = Data(count: maxMetadataBytes + 1)
        var length = 0
        while length <= maxMetadataBytes {
            let count = bytes.withUnsafeMutableBytes { buffer in
                read(descriptor, buffer.baseAddress?.advanced(by: length), buffer.count - length)
            }
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { return nil }
            if count == 0 {
                bytes.count = length
                return try? JSONDecoder().decode(type, from: bytes)
            }
            length += count
        }
        return nil
    }
}
