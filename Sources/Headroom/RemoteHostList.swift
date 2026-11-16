import Foundation
import Darwin

enum RemoteHostList {
    static let maxHosts = 3
    static let maxIncludeDepth = 3
    static let maxConfigBytes = 256 * 1024
    static let defaultRemotePath = "/Applications/Headroom.app/Contents/MacOS/headroom-query"

    static func isValidAlias(_ alias: String) -> Bool {
        let bytes = Array(alias.utf8)
        guard (1...63).contains(bytes.count), let first = bytes.first, alphanumeric(first) else { return false }
        return bytes.allSatisfy { alphanumeric($0) || [45, 46, 95].contains($0) }
    }

    private static func alphanumeric(_ byte: UInt8) -> Bool {
        return (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
    }

    static func isValidRemotePath(_ path: String) -> Bool {
        let bytes = Array(path.utf8)
        guard (2...201).contains(bytes.count), bytes.first == 47 else { return false }
        return bytes.allSatisfy { alphanumeric($0) || [46, 95, 47, 32, 43, 45].contains($0) }
            && !path.split(separator: "/").contains("..")
    }

    static func parse(_ text: String) -> (hosts: [String], includes: [String]) {
        var hosts: [String] = []
        var includes: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let content = line.prefix { $0 != "#" }
            let parts = content.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
            guard let keyword = parts.first else { continue }
            let arguments = parts.dropFirst().map(String.init)
            switch keyword.lowercased() {
            case "host": hosts.append(contentsOf: arguments.filter(isValidAlias))
            case "include": includes.append(contentsOf: arguments)
            default: break
            }
        }
        return (hosts, includes)
    }

    static func aliases(sshDirectory: URL, ownUID: uid_t = getuid()) -> [String] {
        guard sshDirectoryIsSafe(sshDirectory, ownUID: ownUID),
              let root = canonical(sshDirectory.path) else { return [] }
        var visited = Set<String>()
        var seen = Set<String>()
        var hosts: [String] = []

        func readConfig(_ path: String, depth: Int) {
            guard depth <= maxIncludeDepth, let resolved = canonical(path),
                  resolved.hasPrefix(root + "/"), visited.insert(resolved).inserted else { return }
            // Die geöffnete Datei nochmals prüfen: ein Pfadwechsel darf keine fremde Datei einschleusen.
            var info = stat()
            guard lstat(resolved, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                  info.st_uid == ownUID, info.st_size >= 0, info.st_size <= maxConfigBytes else { return }
            let fd = open(resolved, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { return }
            defer { close(fd) }
            guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                  info.st_uid == ownUID, info.st_size >= 0, info.st_size <= maxConfigBytes else { return }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 16384)
            while data.count <= maxConfigBytes {
                let count = Darwin.read(fd, &buffer, min(buffer.count, maxConfigBytes + 1 - data.count))
                if count < 0 {
                    if errno == EINTR { continue }
                    return
                }
                if count == 0 { break }
                data.append(buffer, count: count)
            }
            guard data.count <= maxConfigBytes, let text = String(data: data, encoding: .utf8) else { return }
            let parsed = parse(text)
            for host in parsed.hosts where seen.insert(host).inserted { hosts.append(host) }
            for include in parsed.includes {
                guard !include.split(separator: "/").contains(".."),
                      !include.contains("?"), !include.contains("[") else { continue }
                let target: String
                if include.hasPrefix("~/") {
                    target = sshDirectory.deletingLastPathComponent().appendingPathComponent(String(include.dropFirst(2))).path
                } else if include.hasPrefix("/") {
                    target = include
                } else {
                    target = root + "/" + include
                }
                let url = URL(fileURLWithPath: target)
                let directory = url.deletingLastPathComponent().path
                guard !directory.contains("*"), let realDirectory = canonical(directory),
                      realDirectory == root || realDirectory.hasPrefix(root + "/") else { continue }
                let pattern = url.lastPathComponent
                if pattern.contains("*") {
                    guard let names = try? FileManager.default.contentsOfDirectory(atPath: realDirectory) else { continue }
                    for name in names.sorted() where fnmatch(pattern, name, FNM_PERIOD) == 0 {
                        readConfig(realDirectory + "/" + name, depth: depth + 1)
                    }
                } else {
                    readConfig(target, depth: depth + 1)
                }
            }
        }
        readConfig(root + "/config", depth: 0)
        return hosts
    }

    private static func canonical(_ path: String) -> String? {
        guard let pointer = realpath(path, nil) else { return nil }
        defer { free(pointer) }
        return String(cString: pointer)
    }

    static func enabled(stored: Any?, available: [String]) -> [String] {
        guard let stored = stored as? [String] else { return [] }
        let available = Set(available)
        var seen = Set<String>()
        return Array(stored.filter { isValidAlias($0) && available.contains($0) && seen.insert($0).inserted }.prefix(maxHosts))
    }

    static func updatedStored(_ stored: [String], toggling alias: String, enabled: Bool,
                              available: [String]) -> [String]? {
        guard available.contains(alias) else { return nil }
        var updated = stored
        if enabled {
            let active = Self.enabled(stored: stored, available: available)
            guard !active.contains(alias), active.count < maxHosts else { return nil }
            if !updated.contains(alias) { updated.append(alias) }
            // Nur bei Platzmangel alte, derzeit fehlende Aliase in Speicherreihenfolge entfernen.
            let available = Set(available)
            while updated.count > maxHosts,
                  let index = updated.firstIndex(where: { !available.contains($0) }) {
                updated.remove(at: index)
            }
            guard updated.count <= maxHosts else { return nil }
        } else {
            updated.removeAll { $0 == alias }
        }
        return updated
    }

    static func paths(stored: Any?) -> [String: String] {
        guard let stored = stored as? [String: String] else { return [:] }
        return stored.filter { isValidAlias($0.key) && isValidRemotePath($0.value) }
    }

    static func sshDirectoryIsSafe(_ url: URL, ownUID: uid_t = getuid()) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
            && info.st_uid == ownUID && (info.st_mode & 0o022) == 0
    }
}
