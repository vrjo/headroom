import Darwin
import Foundation

public struct ClaudeLaunch: Equatable, Sendable {
    public enum CodexMode: Equatable, Sendable {
        case appServer, cli
    }

    public let pid: pid_t?
    public let sessionID: String?
    public let codexModel: String?
    public let codexEffort: String?
    public let codexOutput: String?
    public let codexMode: CodexMode?
    public let isPrintMode: Bool

    public init(pid: pid_t?, sessionID: String?, codexModel: String? = nil,
                codexEffort: String? = nil, codexOutput: String? = nil,
                codexMode: CodexMode? = nil, isPrintMode: Bool = false) {
        self.pid = pid
        self.sessionID = sessionID
        self.codexModel = codexModel
        self.codexEffort = codexEffort
        self.codexOutput = codexOutput
        self.codexMode = codexMode
        self.isPrintMode = isPrintMode
    }
}

/// Liest ausschließlich die erlaubten Zuordnungswerte aus dem Startblock.
public enum LaunchEnvironment {
    public static let maxBlock = 4_194_304
    public static let maxArgc: Int32 = 4096
    public static let maxEnvironment = 8192
    private static let efforts: [StaticString] = ["low", "medium", "high", "xhigh", "max"]
    private static let optionsWithSkippedValues: [StaticString] = [
        "-a", "--ask-for-approval", "-C", "--cd", "-i", "--image", "-o",
        "-p", "--profile", "-s", "--sandbox", "--add-dir", "--color",
        "--disable", "--enable", "--local-provider", "--output-schema",
    ]

    private enum CodexOption {
        case model, config, output, skip
    }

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

        func matches(_ name: StaticString, start: Int, end: Int) -> Bool {
            name.withUTF8Buffer { prefix in
                guard end - start >= prefix.count else { return false }
                for index in prefix.indices {
                    if bytes[start + index] != prefix[index] { return false }
                }
                return true
            }
        }

        func isCodexExecutable(start: Int, end: Int) -> Bool {
            let name: StaticString = "codex"
            let basename = end - name.utf8CodeUnitCount
            return basename >= start && (basename == start || bytes[basename - 1] == 47)
                && matches(name, start: basename, end: end)
        }

        func modelValue(start: Int, end: Int) -> String? {
            guard (1...64).contains(end - start) else { return nil }
            for index in start..<end {
                let byte = bytes[index]
                guard (48...57).contains(byte) || (65...90).contains(byte) ||
                      (97...122).contains(byte) || byte == 46 || byte == 95 || byte == 45 else { return nil }
            }
            return String(decoding: bytes[start..<end], as: UTF8.self)
        }

        func effortValue(start: Int, end: Int) -> String? {
            let key: StaticString = "model_reasoning_effort="
            guard matches(key, start: start, end: end) else { return nil }
            let valueStart = start + key.utf8CodeUnitCount
            guard Self.efforts.contains(where: {
                end - valueStart == $0.utf8CodeUnitCount && matches($0, start: valueStart, end: end)
            }) else { return nil }
            return String(decoding: bytes[valueStart..<end], as: UTF8.self)
        }

        func outputValue(start: Int, end: Int) -> String? {
            guard (2..<Int(MAXPATHLEN)).contains(end - start), bytes[start] == 47,
                  let path = String(bytes: bytes[start..<end], encoding: .utf8),
                  !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else { return nil }
            return path
        }

        var codexModel: String?
        var codexEffort: String?
        var codexOutput: String?
        var isCodex = isCodexExecutable(start: 4, end: pathEnd)
        var codexMode: ClaudeLaunch.CodexMode?
        var sawModelOption = false
        var isPrintMode = false
        var outputOccurrences = 0
        var pending: CodexOption?
        var optionsEnded = false
        let modelPrefix: StaticString = "--model="
        let configPrefix: StaticString = "--config="
        let outputPrefix: StaticString = "--output-last-message="
        for index in 0..<argc {
            guard let end = terminator(from: cursor) else { return nil }
            defer { cursor = end + 1 }
            if index == 0 {
                isCodex = isCodex || isCodexExecutable(start: cursor, end: end)
                continue
            }
            guard !optionsEnded else { continue }

            func isOption(_ option: StaticString) -> Bool {
                end - cursor == option.utf8CodeUnitCount && matches(option, start: cursor, end: end)
            }

            if isOption("--") {
                optionsEnded = true
                continue
            }
            if let option = pending {
                pending = nil
                switch option {
                case .model: codexModel = modelValue(start: cursor, end: end) ?? codexModel
                case .config: codexEffort = effortValue(start: cursor, end: end) ?? codexEffort
                case .output: codexOutput = outputValue(start: cursor, end: end)
                case .skip: break
                }
                continue
            }

            if !isCodex && (isOption("-p") || isOption("--print")) {
                isPrintMode = true
            } else if isOption("--output-last-message") {
                outputOccurrences += 1
                pending = .output
            } else if matches(outputPrefix, start: cursor, end: end) {
                outputOccurrences += 1
                codexOutput = outputValue(start: cursor + outputPrefix.utf8CodeUnitCount, end: end)
            } else if isOption("-m") || isOption("--model") {
                sawModelOption = true
                pending = .model
            } else if isOption("-c") || isOption("--config") {
                pending = .config
            } else if matches(modelPrefix, start: cursor, end: end) {
                sawModelOption = true
                codexModel = modelValue(start: cursor + modelPrefix.utf8CodeUnitCount, end: end) ?? codexModel
            } else if matches(configPrefix, start: cursor, end: end) {
                codexEffort = effortValue(start: cursor + configPrefix.utf8CodeUnitCount, end: end) ?? codexEffort
            } else if Self.optionsWithSkippedValues.contains(where: isOption) {
                pending = .skip
            } else if isCodex, codexMode == nil, cursor < end, bytes[cursor] != 45 {
                // Only the first positional argument can select the server subcommand.
                codexMode = isOption("app-server") ? .appServer : .cli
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
        return ClaudeLaunch(pid: pid, sessionID: sessionID, codexModel: codexModel, codexEffort: codexEffort,
                            codexOutput: outputOccurrences == 1 ? codexOutput : nil,
                            codexMode: codexMode ?? (isCodex && sawModelOption ? .cli : nil),
                            isPrintMode: isPrintMode)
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
