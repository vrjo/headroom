import Foundation
import Darwin

enum ModelAlias: String, Equatable, CaseIterable {
    case fable, opus, sonnet, haiku, other
    var display: String { rawValue.capitalized }
    static func of(raw: String) -> ModelAlias? {
        raw == "<synthetic>" ? nil : QueryState.modelAlias(ModelName.display(raw)).flatMap(Self.init(rawValue:)) ?? .other
    }
}
enum Effort: String, Equatable, CaseIterable, Comparable {
    case low, medium, high, xhigh, max
    static func < (lhs: Self, rhs: Self) -> Bool {
        (allCases.firstIndex(of: lhs) ?? 0) < (allCases.firstIndex(of: rhs) ?? 0)
    }
}
struct FileIdentity: Equatable {
    let device: UInt64
    let inode: UInt64
    static func of(descriptor: Int32) -> (identity: FileIdentity, size: Int64, regular: Bool)? {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return nil }
        return (Self(device: UInt64(UInt32(bitPattern: info.st_dev)), inode: UInt64(info.st_ino)),
                Int64(info.st_size), info.st_mode & S_IFMT == S_IFREG)
    }
}
struct ScanRecord: Equatable {
    enum Kind: Equatable { case user, assistant, other }
    var kind: Kind = .other
    var time: TimeInterval? = nil
    var sidechain = false, meta = false, toolResult = false, origin = false, human = false, compact = false
    var model: ModelAlias? = nil
    var synthetic = false
    var effort: Effort? = nil
    var plan: Bool? = nil
    var endTurn = false
    var offset: Int64 = 0
    var isInput: Bool { kind == .user && !meta && !toolResult && !compact && (human || !origin) }
}

/// Ein Byte-Durchlauf; auch über Stückgrenzen werden keine Inhaltsbytes gehalten.
struct TranscriptScan {
    static let maxValueBytes = 64, chunkBytes = 262_144
    private enum Field: Int { case none, type, timestamp, sidechain, meta, compact, effort, plan, tool, origin, message, model, stop, kind }
    // Objekt: 0 Schlüssel/Ende, 1 Doppelpunkt, 2 Wert, 3 Komma/Ende, 4 Schlüssel.
    // Liste: 5 Wert/Ende, 6 Komma/Ende, 7 Wert (nach einem Komma kein Ende).
    private struct Frame {
        var state: Int
        var scope: Field
        var key: Field = .none
    }
    private static let keys: [StaticString] = ["", "type", "timestamp", "isSidechain", "isMeta", "isCompactSummary", "effort", "permissionMode", "toolUseResult", "origin", "message", "model", "stop_reason", "kind"]
    private static let words: [StaticString] = ["user", "assistant", "human", "end_turn", "plan", "low", "medium", "high", "xhigh", "max", "<synthetic>", "fable", "opus", "sonnet", "haiku", "claude-fable", "claude-opus", "claude-sonnet", "claude-haiku"]
    private var frames: [Frame] = [] // Ausschließlich Grammatikzustände, keine Textpuffer.
    private var record = ScanRecord()
    private var position: Int64
    private(set) var consumedOffset: Int64
    private var skipping: Bool
    private var bad = false, started = false, finished = false
    // Token: 0 keines, 1 Schlüssel, 2 Zeichenkettenwert, 3 Literal, 4 Zahl.
    private var mode = 0, length = 0, escape = 0, unicode = 0, utfLeft = 0
    private var utfMin: UInt8 = 128, utfMax: UInt8 = 191
    private var escaped = false
    private var mask: UInt32 = 0 // Noch passende feste Wörter; enthält keine Eingabebytes.
    private var field: Field = .none
    private var literal: UInt8 = 0
    private var number = 0
    private var family: ModelAlias? = nil
    private var group = 0, digits = 0, modelValid = true
    private var year = 0, month = 0, day = 0, hour = 0, minute = 0, second = 0
    private var fraction = 0.0, divisor = 1.0, stampValid = true, stampZ = false

    init(startOffset: Int64, skipFirstPartial: Bool) {
        position = startOffset; consumedOffset = startOffset; skipping = skipFirstPartial
        record.offset = startOffset
    }
    mutating func feed(_ bytes: UnsafeRawBufferPointer, _ emit: (ScanRecord) -> Void) {
        for byte in bytes {
            position += 1
            if byte == 10 {
                if !skipping && !bad && finished && mode == 0 && frames.isEmpty { emit(record) }
                self = Self(startOffset: position, skipFirstPartial: false)
                continue
            }
            if !skipping && !bad { read(byte) }
        }
    }
    private static func whitespace(_ b: UInt8) -> Bool { b == 32 || b == 9 || b == 13 }
    private static func matches(_ text: StaticString, _ b: UInt8, _ index: Int) -> Bool {
        text.withUTF8Buffer { index < $0.count && $0[index] == b }
    }
    private mutating func read(_ b: UInt8) {
        if mode == 1 || mode == 2 { stringByte(b); return }
        if mode == 3 {
            let text: StaticString = literal == 116 ? "true" : literal == 102 ? "false" : "null"
            if length < text.utf8CodeUnitCount {
                if !Self.matches(text, b, length) { bad = true }; length += 1; return
            }
            applyLiteral(); mode = 0
        } else if mode == 4 {
            if numberByte(b) { return }
            guard [1, 2, 4, 7].contains(number) else { bad = true; return }
            mode = 0
        }
        if Self.whitespace(b) { return }
        if !started {
            guard b == 123 else { bad = true; return }
            started = true; frames.append(Frame(state: 0, scope: .none)); return
        }
        guard !finished, let top = frames.last else { bad = true; return }
        switch top.state {
        case 0, 4:
            if b == 125 && top.state == 0 { close(b); return }
            guard b == 34 else { bad = true; return }
            beginString(key: true)
        case 1:
            guard b == 58 else { bad = true; return }; frames[frames.count - 1].state = 2
        case 3, 6:
            if b == 44 { frames[frames.count - 1].state = top.state == 3 ? 4 : 7 }
            else { close(b) }
        default:
            if top.state == 5 && b == 93 { close(b); return }
            field = selected(top.key)
            frames[frames.count - 1].state = top.state == 2 ? 3 : 6
            if field == .tool { record.toolResult = b != 110 }
            if field == .origin { record.origin = b == 123; record.human = false }
            if b == 123 || b == 91 {
                guard frames.count < 64 else { bad = true; return }
                let scope: Field = frames.count == 1 && b == 123 ? field : .none
                frames.append(Frame(state: b == 123 ? 0 : 5, scope: scope))
            } else if b == 34 { beginString(key: false) }
            else if b == 116 || b == 102 || b == 110 { literal = b; length = 1; mode = 3 }
            else if b == 45 || (48...57).contains(b) {
                mode = 4; number = b == 45 ? 0 : b == 48 ? 1 : 2
            } else { bad = true }
        }
    }
    private func selected(_ key: Field) -> Field {
        if frames.count == 1 { return key.rawValue <= Field.message.rawValue ? key : .none }
        guard frames.count == 2 else { return .none }
        if frames.last?.scope == .message && (key == .model || key == .stop) { return key }
        return frames.last?.scope == .origin && key == .kind ? key : .none
    }
    private mutating func close(_ b: UInt8) {
        guard let top = frames.last, (b == 125 && [0, 3].contains(top.state)) ||
                (b == 93 && [5, 6].contains(top.state)) else { bad = true; return }
        frames.removeLast(); if frames.isEmpty { finished = true }
    }
    private mutating func numberByte(_ b: UInt8) -> Bool {
        // 0 nach Minus, 1 Null, 2 Ganzzahl, 3 Punkt, 4 Bruch, 5 e, 6 Vorzeichen, 7 Exponent.
        let digit = (48...57).contains(b)
        switch number {
        case 0: if digit { number = b == 48 ? 1 : 2; return true }
        case 1, 2:
            if digit && number == 2 { return true }
            if b == 46 { number = 3; return true }
            if b == 101 || b == 69 { number = 5; return true }
        case 3: if digit { number = 4; return true }
        case 4:
            if digit { return true }; if b == 101 || b == 69 { number = 5; return true }
        case 5:
            if b == 43 || b == 45 { number = 6; return true }
            if digit { number = 7; return true }
        case 6: if digit { number = 7; return true }
        case 7: if digit { return true }
        default: break
        }
        return false
    }
    private mutating func beginString(key: Bool) {
        mode = key ? 1 : 2; length = 0; escaped = false; escape = 0; unicode = 0; utfLeft = 0
        mask = UInt32.max; family = nil; group = 0; digits = 0; modelValid = true
        year = 0; month = 0; day = 0; hour = 0; minute = 0; second = 0
        fraction = 0; divisor = 1; stampValid = true; stampZ = false
    }
    private mutating func stringByte(_ b: UInt8) {
        if utfLeft > 0 {
            guard b >= utfMin && b <= utfMax else { bad = true; return }
            utfLeft -= 1; utfMin = 128; utfMax = 191
        } else if unicode > 0 {
            guard (48...57).contains(b) || (65...70).contains(b) || (97...102).contains(b) else { bad = true; return }
            unicode -= 1
        } else if escape > 0 {
            escape = 0
            if b == 117 { unicode = 4 }
            else if ![34, 92, 47, 98, 102, 110, 114, 116].contains(b) { bad = true }
        } else if b == 92 { escaped = true; escape = 1 }
        else if b == 34 { endString(); return }
        else if b < 32 { bad = true; return }
        else if b >= 128 {
            switch b {
            case 194...223: utfLeft = 1
            case 224...239: utfLeft = 2; utfMin = b == 224 ? 160 : 128; utfMax = b == 237 ? 159 : 191
            case 240...244: utfLeft = 3; utfMin = b == 240 ? 144 : 128; utfMax = b == 244 ? 143 : 191
            default: bad = true
            }
        }
        let limit = mode == 1 ? 16 : Self.maxValueBytes
        if length <= limit { // Sättigung bei Grenze + 1, auch bei beliebig langen Texten.
            let candidates = mode == 1 ? Self.keys : Self.words
            if mode == 2 && field == .model { modelByte(b) }
            for index in candidates.indices where mask & (1 << index) != 0 {
                if !Self.matches(candidates[index], b, length) { mask &= ~(1 << index) }
            }
            if mode == 2 && field == .timestamp { timestampByte(b) }
            length += 1
        }
    }
    private func word(_ index: Int) -> Bool {
        mask & (1 << index) != 0 && Self.words[index].utf8CodeUnitCount == length
    }
    private mutating func endString() {
        if mode == 1 {
            var key: Field = .none
            if !escaped && length <= 16 {
                for index in Self.keys.indices where mask & (1 << index) != 0 && Self.keys[index].utf8CodeUnitCount == length {
                    key = Field(rawValue: index) ?? .none
                }
            }
            frames[frames.count - 1].key = key; frames[frames.count - 1].state = 1
        } else if !escaped && length <= Self.maxValueBytes {
            switch field {
            case .type: record.kind = word(0) ? .user : word(1) ? .assistant : .other
            case .kind: record.human = word(2)
            case .stop: record.endTurn = word(3)
            case .plan: record.plan = word(4)
            case .effort: record.effort = (5...9).first(where: { word($0) }).map { Effort.allCases[$0 - 5] }
            case .model:
                record.synthetic = word(10)
                record.model = record.synthetic ? nil : modelAlias()
            case .timestamp: record.time = timestamp()
            default: break
            }
        }
        mode = 0
    }
    private mutating func applyLiteral() {
        let yes = literal == 116
        switch field {
        case .sidechain: record.sidechain = yes
        case .meta: record.meta = yes
        case .compact: record.compact = yes
        default: break
        }
    }
    // Dieselbe Grammatik wie ModelName.display, ohne einen Rohwert über Stückgrenzen zu halten.
    // Wörter 11–14 sind reine Familien, 15–18 deren Formen mit dem Präfix claude-.
    private mutating func modelByte(_ b: UInt8) {
        if group == 0 {
            if b == 45 {
                for index in 15...18 where word(index) { family = ModelAlias.allCases[index - 15]; group = 1 }
            }
        } else if (48...57).contains(b) { digits += 1; if digits > 8 { modelValid = false } }
        else if b == 45 && group < 3 && (1...2).contains(digits) { group += 1; digits = 0 }
        else { modelValid = false }
    }
    private func modelAlias() -> ModelAlias {
        for index in 11...14 where word(index) { return ModelAlias.allCases[index - 11] }
        guard modelValid, let family, group > 0,
              (group < 3 && (1...2).contains(digits)) || (group >= 2 && digits == 8) else { return .other }
        return family
    }
    private mutating func timestampByte(_ b: UInt8) {
        let digit = (48...57).contains(b)
        switch length {
        case 0...3: if digit { year = year * 10 + Int(b - 48) } else { stampValid = false }
        case 5...6: if digit { month = month * 10 + Int(b - 48) } else { stampValid = false }
        case 8...9: if digit { day = day * 10 + Int(b - 48) } else { stampValid = false }
        case 11...12: if digit { hour = hour * 10 + Int(b - 48) } else { stampValid = false }
        case 14...15: if digit { minute = minute * 10 + Int(b - 48) } else { stampValid = false }
        case 17...18: if digit { second = second * 10 + Int(b - 48) } else { stampValid = false }
        case 4, 7: if b != 45 { stampValid = false }
        case 10: if b != 84 { stampValid = false }
        case 13, 16: if b != 58 { stampValid = false }
        case 19: if b == 90 { stampZ = true } else if b != 46 { stampValid = false }
        default:
            if stampZ { stampValid = false }
            else if b == 90 && (21...29).contains(length) { stampZ = true }
            else if digit && (20...28).contains(length) { divisor *= 10; fraction += Double(b - 48) / divisor }
            else { stampValid = false }
        }
    }
    private func timestamp() -> TimeInterval? {
        guard stampValid, stampZ, (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 60 else { return nil }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard day <= days[month - 1] else { return nil }
        // März als Jahresanfang; vollständige gregorianische 400-Jahres-Zyklen.
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yo = y - era * 400, m = month + (month > 2 ? -3 : 9)
        let total = era * 146097 + yo * 365 + yo / 4 - yo / 100 + (153 * m + 2) / 5 + day - 1 - 719468
        return Double(total) * 86400 + Double(hour * 3600 + minute * 60 + second) + fraction
    }
}
