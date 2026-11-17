import Darwin

public struct ClaudeLaunch: Equatable, Sendable {
    public let pid: pid_t?
    public let sessionID: String?

    public init(pid: pid_t?, sessionID: String?) {
        self.pid = pid
        self.sessionID = sessionID
    }
}

/// Liest ausschließlich die erlaubten Zuordnungswerte aus dem Startblock.
public enum LaunchEnvironment {
    public static let maxBlock = 4_194_304
    public static let maxArgc: Int32 = 4096
    public static let maxEnvironment = 8192

    /// nil bezeichnet einen Strukturfehler; fehlende Werte ergeben ein leeres Ergebnis.
    public static func parse(_ bytes: UnsafeRawBufferPointer) -> ClaudeLaunch? {
        guard bytes.count >= 4, bytes.count <= maxBlock else { return nil }
        let argc = bytes.loadUnaligned(as: Int32.self)
        guard argc >= 0, argc <= maxArgc else { return nil }
        if argc == 0 { return ClaudeLaunch(pid: nil, sessionID: nil) }
        var cursor = 4

        // Grenzen werden vor jedem Zugriff geprüft. Fremde Inhalte bleiben im Puffer.
        func terminator(from start: Int) -> Int? {
            var index = start
            while index < bytes.count {
                if bytes[index] == 0 { return index }
                index += 1
            }
            return nil
        }
        guard let pathEnd = terminator(from: cursor) else { return nil }
        cursor = pathEnd + 1
        // Bekanntes Limit: Leeres argv[0] wird als Füllung übersprungen;
        // dadurch geht der erste Umgebungseintrag als vermeintliches Argument verloren.
        while cursor < bytes.count, bytes[cursor] == 0 { cursor += 1 }
        for _ in 0..<argc {
            guard let end = terminator(from: cursor) else { return nil }
            cursor = end + 1
        }

        func matches(_ name: StaticString, start: Int, end: Int) -> Bool {
            name.withUTF8Buffer { prefix in
                guard end - start >= prefix.count else { return false }
                for index in prefix.indices {
                    if bytes[start + index] != prefix[index] { return false }
                }
                return true
            }
        }

        var pid: pid_t?
        var sessionID: String?
        var sawPID = false
        var sawSession = false
        var entries = 0
        while cursor < bytes.count {
            // Nach der leeren Trennzeichenkette bleibt der Apple-Teil unbeachtet.
            if bytes[cursor] == 0 { break }
            guard entries < maxEnvironment, let end = terminator(from: cursor) else { return nil }
            entries += 1
            if matches("CLAUDE_PID=", start: cursor, end: end), !sawPID {
                sawPID = true
                let start = cursor + 11
                if (1...7).contains(end - start), bytes[start] != 48 {
                    var value: pid_t = 0
                    var valid = true
                    for index in start..<end {
                        let byte = bytes[index]
                        guard byte >= 48, byte <= 57 else { valid = false; break }
                        value = value * 10 + pid_t(byte - 48)
                    }
                    if valid, value > 1 { pid = value }
                }
            } else if matches("CLAUDE_CODE_SESSION_ID=", start: cursor, end: end), !sawSession {
                sawSession = true
                let start = cursor + 23
                if (1...64).contains(end - start) {
                    var valid = true
                    for index in start..<end {
                        let byte = bytes[index]
                        guard (48...57).contains(byte) || (65...90).contains(byte) ||
                              (97...122).contains(byte) || byte == 45 else { valid = false; break }
                    }
                    if valid { sessionID = String(decoding: bytes[start..<end], as: UTF8.self) }
                }
            }
            cursor = end + 1
        }
        return ClaudeLaunch(pid: pid, sessionID: sessionID)
    }

    // Einmal dimensionieren; eine unbrauchbare Kernelgröße nutzt den festen Rückfall.
    private static let capacity: Int = {
        var mib: [Int32] = [CTL_KERN, KERN_ARGMAX]
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctl(&mib, 2, &value, &size, nil, 0) == 0,
              size == MemoryLayout<Int32>.size, value >= 4, value <= maxBlock else {
            return 1_048_576
        }
        return Int(value)
    }()

    /// Fehler bleiben wiederholbar (nil); der Block wird vor jeder Freigabe genullt.
    public static func read(pid: pid_t) -> ClaudeLaunch? {
        guard pid > 0 else { return nil }
        let allocated = capacity
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: allocated, alignment: 4)
        defer {
            _ = memset_s(buffer, allocated, 0, allocated)
            buffer.deallocate()
        }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = allocated
        guard sysctl(&mib, 3, buffer, &size, nil, 0) == 0, size <= allocated else { return nil }
        return parse(UnsafeRawBufferPointer(start: buffer, count: size))
    }
}
