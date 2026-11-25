import Foundation
import Darwin
import HeadroomQueryCore

enum SecretRedaction {
    static let mark = "[redacted]"
    static let patterns: [(pattern: String, template: String)] = [
        (#"-----BEGIN [A-Z ]+-----[\s\S]*"#, mark),
        (#"(?i)bearer\s+\S+"#, mark),
        (#"sk-[A-Za-z0-9_-]{8,}"#, mark),
        (#"gh[pousr]_[A-Za-z0-9]{20,}"#, mark),
        (#"github_pat_[A-Za-z0-9_]{20,}"#, mark),
        (#"xox[abprs]-[A-Za-z0-9-]{10,}"#, mark),
        (#"AKIA[0-9A-Z]{16}"#, mark),
        // Der kürzeste Präfix erhält vollständige Schlüsselwörter wie api_key in Gruppe 1.
        (#"(?i)[A-Za-z0-9_]*?(token|key|secret|password|passwort|pwd|api[_-]?key)["']?\s*[:=]\s*(?:"[^"]*(?:"\S*|$)|'[^']*(?:'\S*|$)|\S+)"#, "$1=" + mark),
        (#"://[^\s:/@]+:[^\s@]+@"#, "://" + mark + "@"),
        (#"\b[A-Fa-f0-9]{32,}\b"#, mark),
        (#"[A-Za-z0-9+/_-]{40,}={0,2}"#, mark)
    ]
    private static let compiledPatterns: [(pattern: NSRegularExpression, template: String)] = patterns.compactMap { entry in
        guard let pattern = try? NSRegularExpression(pattern: entry.pattern) else { return nil }
        return (pattern, entry.template)
    }
    static let patternCount = patterns.count
    static let compiledCount = compiledPatterns.count

    static func redact(_ text: String) -> String {
        var result = text
        for (pattern, template) in compiledPatterns {
            result = pattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result),
                                                      withTemplate: template)
        }
        return result
    }
}

enum PromptPeek {
    static let maxBytes = 4096, maxCharacters = 80

    static func read(path: String, offset: Int64, identity: FileIdentity, rollout: Bool = false) -> String? {
        guard offset >= 0 else { return nil }
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        guard let info = FileIdentity.of(descriptor: descriptor), info.regular,
              info.identity == identity, offset < info.size else { return nil }
        if offset > 0 {
            var previous: UInt8 = 0
            guard pread(descriptor, &previous, 1, offset - 1) == 1, previous == 10 else { return nil }
        }
        var buffer = [UInt8](repeating: 0, count: maxBytes)
        let count = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, offset) }
        guard count > 0 else { return nil }
        return text(line: Data(buffer.prefix(count)), rollout: rollout)
    }

    /// Sämtliche Inhaltsbytes und dekodierten Texte bleiben lokal in diesem Aufruf.
    static func text(line bytes: Data, rollout: Bool = false) -> String? {
        let bytes = Array(bytes.prefix(maxBytes).prefix { $0 != 10 })
        var position = 0
        var selected: String?
        var valid = true
        func space() {
            while position < bytes.count && [9, 13, 32].contains(bytes[position]) { position += 1 }
        }
        func hex() -> UInt32? {
            guard position + 4 <= bytes.count else { return nil }
            var value: UInt32 = 0
            for _ in 0..<4 {
                let byte = bytes[position]
                let digit: UInt32
                switch byte {
                case 48...57: digit = UInt32(byte - 48)
                case 65...70: digit = UInt32(byte - 55)
                case 97...102: digit = UInt32(byte - 87)
                default: return nil
                }
                value = value * 16 + digit; position += 1
            }
            return value
        }
        // Ein ungültiges oder abgeschnittenes Zeichen beendet den dekodierbaren Anfang.
        func string() -> (text: String, closed: Bool) {
            position += 1
            var decoded = ""
            while position < bytes.count {
                let byte = bytes[position]; position += 1
                if byte == 34 { return (decoded, true) }
                if byte == 92 {
                    guard position < bytes.count else { break }
                    let escape = bytes[position]; position += 1
                    switch escape {
                    case 34, 92, 47: decoded.unicodeScalars.append(UnicodeScalar(escape))
                    case 98: decoded.append("\u{08}")
                    case 102: decoded.append("\u{0C}")
                    case 110: decoded.append("\n")
                    case 114: decoded.append("\r")
                    case 116: decoded.append("\t")
                    case 117:
                        guard var value = hex() else { return (decoded, false) }
                        if (0xD800...0xDBFF).contains(value) {
                            guard position + 2 <= bytes.count, bytes[position] == 92, bytes[position + 1] == 117 else {
                                return (decoded, false)
                            }
                            position += 2
                            guard let low = hex(), (0xDC00...0xDFFF).contains(low) else { return (decoded, false) }
                            value = 0x10000 + (value - 0xD800) * 1024 + low - 0xDC00
                        }
                        guard let scalar = UnicodeScalar(value) else { return (decoded, false) }
                        decoded.unicodeScalars.append(scalar)
                    default: return (decoded, false)
                    }
                } else {
                    guard byte >= 32 else { return (decoded, false) }
                    let length: Int
                    switch byte {
                    case 32...127: length = 1
                    case 194...223: length = 2
                    case 224...239: length = 3
                    case 240...244: length = 4
                    default: return (decoded, false)
                    }
                    let start = position - 1
                    guard start + length <= bytes.count,
                          let part = String(bytes: bytes[start..<(start + length)], encoding: .utf8) else { return (decoded, false) }
                    decoded.append(part); position = start + length
                }
            }
            return (decoded, false)
        }
        // Kontext: 0 überspringen, 1 Wurzel, 2 message, 3 content-Liste, 4 Textblock, 5 Inhalt.
        func value(_ context: Int, _ depth: Int) {
            space()
            guard valid, depth <= 64, position < bytes.count else { valid = false; return }
            let byte = bytes[position]
            let context = context == 5 && byte == 91 ? 3 : context
            if byte == 34 {
                let decoded = string()
                if context == 5 || context == 6 {
                    if decoded.closed {
                        selected = decoded.text
                    } else {
                        // Nur diese dekodierten Endzeichen bestätigen ein vollständiges Wort.
                        let endsAtWordBoundary = decoded.text.unicodeScalars.last.map {
                            $0 == " " || $0 == "\n" || $0 == "\t"
                        } ?? false
                        let clean = QueryText.clean(decoded.text, maxLength: Int.max)
                        if endsAtWordBoundary {
                            selected = clean
                        } else {
                            // Das letzte Token könnte ein abgeschnittenes Geheimnis sein.
                            let boundary = clean.lastIndex(of: " ") ?? clean.startIndex
                            selected = String(clean[..<boundary])
                        }
                    }
                }
                if !decoded.closed { valid = false }
            } else if byte == 123 || byte == 91 {
                let object = byte == 123
                let end: UInt8 = object ? 125 : 93
                position += 1; space()
                if position < bytes.count && bytes[position] == end { position += 1; return }
                while valid && position < bytes.count && selected == nil {
                    var next = !object && context == 3 && bytes[position] == 123 ? 4 : 0
                    if object {
                        guard bytes[position] == 34 else { valid = false; return }
                        let key = string()
                        space()
                        guard key.closed, position < bytes.count, bytes[position] == 58 else { valid = false; return }
                        position += 1
                        if context == 1 && key.text == (rollout ? "payload" : "message") { next = 2 }
                        if context == 2 && key.text == (rollout ? "message" : "content") { next = rollout ? 6 : 5 }
                        if context == 4 && key.text == "text" { next = 6 }
                    }
                    value(next, depth + 1)
                    if selected != nil { return }
                    space()
                    guard position < bytes.count else { valid = false; return }
                    if bytes[position] == end { position += 1; return }
                    guard bytes[position] == 44 else { valid = false; return }
                    position += 1; space()
                }
                valid = false
            } else {
                let start = position
                while position < bytes.count && ![9, 13, 32, 44, 93, 125].contains(bytes[position]) { position += 1 }
                let token = String(bytes: bytes[start..<position], encoding: .utf8) ?? ""
                valid = ["true", "false", "null"].contains(token) || token.range(of: #"^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$"#, options: .regularExpression) != nil
            }
        }
        // Nur ein Objekt an der Wurzel, message nur als Objekt, content nur als String/Liste.
        // Die Kontexte werden vor dem Abstieg an den tatsächlichen Behältertyp gebunden.
        func scan() {
            space()
            guard position < bytes.count, bytes[position] == 123 else { return }
            value(1, 0)
        }
        scan()
        guard let decoded = selected else { return nil }
        let unwrapped = unwrapStructuredPrompt(decoded)
        let clean = QueryText.clean(unwrapped, maxLength: Int.max)
        let redacted = SecretRedaction.redact(clean)
        let result = QueryText.clean(redacted, maxLength: maxCharacters)
        return result.isEmpty ? nil : result
    }

    /// Entpackt bekannte Claude-XML-Umschläge (`<task-notification>`, `<command-name>`) vor dem 80-Zeichen-Schnitt,
    /// damit im Hover die echte Zusammenfassung statt technischer IDs ankommt.
    private static func unwrapStructuredPrompt(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<task-notification>"),
           let summary = tagContent("summary", in: trimmed) {
            return summary
        }
        if trimmed.hasPrefix("<command-") {
            let name = tagContent("command-name", in: trimmed)
            let args = tagContent("command-args", in: trimmed)
            let parts = [name, args].compactMap { $0 }.filter { !$0.isEmpty }
            if !parts.isEmpty { return parts.joined(separator: " ") }
            if let message = tagContent("command-message", in: trimmed) { return message }
        }
        return raw
    }

    private static func tagContent(_ name: String, in text: String) -> String? {
        let open = "<\(name)>"
        let close = "</\(name)>"
        guard let start = text.range(of: open)?.upperBound,
              let end = text.range(of: close, range: start..<text.endIndex)?.lowerBound else { return nil }
        let inner = text[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        return inner.isEmpty ? nil : inner
    }
}
