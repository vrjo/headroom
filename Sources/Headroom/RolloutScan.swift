import Foundation

struct RolloutRecord: Equatable {
    enum Kind: Equatable { case taskStarted, taskComplete, turnAborted, turnContext, userMessage, other }
    var kind: Kind = .other
    var time: TimeInterval? = nil
    var model: String? = nil
    var effort: Effort? = nil
    var offset: Int64 = 0
    var modelID: String? = nil
    var turnID: UUID? = nil
    var isResponseItem = false
}

/// Eigene JSON-Grammatik mit einem festen Puffer für Modell und Turn-ID.
struct RolloutScan {
    static let maxValueBytes = 64, chunkBytes = 262_144
    private enum Field: Int { case none, type, timestamp, payload, model, effort, turnID, eventType }
    // Objekt: 0 Schlüssel/Ende, 1 Doppelpunkt, 2 Wert, 3 Komma/Ende, 4 Schlüssel.
    // Liste: 5 Wert/Ende, 6 Komma/Ende, 7 Wert (nach einem Komma kein Ende).
    private struct Frame {
        var state: Int
        var scope: Field
        var key: Field = .none
    }
    private static let keys: [StaticString] = ["", "type", "timestamp", "payload", "model", "effort", "turn_id"]
    private static let words: [StaticString] = ["turn_context", "event_msg", "task_started", "task_complete", "turn_aborted", "low", "medium", "high", "xhigh", "max", "response_item", "user_message"]
    private var frames: [Frame] = [] // Ausschließlich Grammatikzustände, keine Textpuffer.
    private var record = RolloutRecord()
    private var position: Int64
    private(set) var consumedOffset: Int64
    private var skipping: Bool
    private let trackModelSwitches: Bool
    private var bad = false {
        didSet {
            if bad {
                clearValue()
                record.model = nil; record.modelID = nil; record.turnID = nil
            }
        }
    }
    private var started = false, finished = false
    private var rootType = 0
    private var eventKind: RolloutRecord.Kind = .other
    // Immer genau 64 Plätze; weder Kapazität noch Länge folgen der Eingabe.
    private var valueBytes = [UInt8](repeating: 0, count: maxValueBytes)
    private var valueCount = 0
    private var valueAllowed = false
    // Token: 0 keines, 1 Schlüssel, 2 Zeichenkettenwert, 3 Literal, 4 Zahl.
    private var mode = 0, length = 0, escape = 0, unicode = 0, utfLeft = 0
    private var utfMin: UInt8 = 128, utfMax: UInt8 = 191
    private var escaped = false
    private var mask: UInt32 = 0 // Noch passende feste Wörter; enthält keine Eingabebytes.
    private var field: Field = .none
    private var literal: UInt8 = 0
    private var number = 0
    private var year = 0, month = 0, day = 0, hour = 0, minute = 0, second = 0
    private var fraction = 0.0, divisor = 1.0, stampValid = true, stampZ = false

    init(startOffset: Int64, skipFirstPartial: Bool, trackModelSwitches: Bool = false) {
        position = startOffset; consumedOffset = startOffset; skipping = skipFirstPartial
        self.trackModelSwitches = trackModelSwitches
        record.offset = startOffset
    }
    mutating func feed(_ bytes: UnsafeRawBufferPointer, _ emit: (RolloutRecord) -> Void) {
        for byte in bytes {
            position += 1
            if byte == 10 {
                if !skipping && !bad && finished && mode == 0 && frames.isEmpty {
                    var output = record
                    output.kind = rootType == 1 ? .turnContext : rootType == 2 ? eventKind : .other
                    output.isResponseItem = rootType == 3
                    if output.kind != .turnContext {
                        output.model = nil; output.modelID = nil; output.effort = nil
                    }
                    if output.kind == .other { output.turnID = nil }
                    emit(output)
                }
                self = Self(startOffset: position, skipFirstPartial: false, trackModelSwitches: trackModelSwitches)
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
            mode = 0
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
            // Auch nicht-stringförmige oder ungültige spätere Werte entwerten das Feld.
            switch field {
            case .type: rootType = 0
            case .eventType: eventKind = .other
            case .timestamp: record.time = nil
            case .effort: record.effort = nil
            case .model:
                record.model = nil; record.modelID = nil
                valueAllowed = b == 34
            case .turnID:
                record.turnID = nil
                valueAllowed = b == 34
            case .payload:
                eventKind = .other
                record.model = nil; record.modelID = nil; record.effort = nil; record.turnID = nil
            default: break
            }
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
        if frames.count == 1 {
            return key == .type || key == .timestamp || key == .payload ? key : .none
        }
        guard frames.count == 2, frames.last?.scope == .payload else { return .none }
        if key == .type { return .eventType }
        if key == .turnID && trackModelSwitches { return key }
        return key == .model || key == .effort ? key : .none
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
        mask = UInt32.max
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
            if mode == 2 && valueAllowed {
                if !escaped && length < Self.maxValueBytes {
                    valueBytes[length] = b; valueCount = length + 1
                } else { clearValue() }
            }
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
            case .type: rootType = word(0) ? 1 : word(1) ? 2 : word(10) ? 3 : 0
            case .eventType:
                eventKind = word(2) ? .taskStarted : word(3) ? .taskComplete : word(4) ? .turnAborted : word(11) ? .userMessage : .other
            case .effort: record.effort = (5...9).first(where: { word($0) }).map { Effort.allCases[$0 - 5] }
            case .timestamp: record.time = timestamp()
            case .model where valueAllowed:
                let value = String(decoding: valueBytes.prefix(valueCount), as: UTF8.self)
                record.model = ModelName.display(value)
                if trackModelSwitches {
                    record.modelID = ModelName.rolloutID(value, display: record.model)
                }
                clearValue()
            case .turnID where valueAllowed:
                if valueCount == 36 {
                    record.turnID = UUID(uuidString: String(decoding: valueBytes.prefix(valueCount), as: UTF8.self))
                }
                clearValue()
            default: break
            }
        }
        mode = 0
    }
    private mutating func clearValue() {
        for index in 0..<valueCount { valueBytes[index] = 0 }
        valueCount = 0; valueAllowed = false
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

struct RunTurn: Equatable {
    var start: TimeInterval
    var end: TimeInterval?
    var aborted = false
    var promptOffset: Int64? = nil
    var model: String? = nil
    var effort: Effort? = nil
}

struct RunTimeline: Equatable {
    var turns: [RunTurn] = []
    var lastLine: TimeInterval? = nil
    var lastWorkAt: TimeInterval? = nil
    static let maxTurns = 40
}

struct ModelSwitch: Equatable {
    let time: TimeInterval
    let from: String
    let to: String
}

/// Turn evidence stays independent of the display model inherited by activity segments.
struct RunModelHistory: Equatable {
    private enum Evidence: Equatable {
        case awaiting, unknown, confirmed(String, at: TimeInterval)
    }

    private var turnID: UUID?
    private var startedAt: TimeInterval?
    private var previous: Evidence = .unknown
    private var current: Evidence = .unknown
    private var finished: [ModelSwitch] = []

    private var currentSwitch: ModelSwitch? {
        guard case let .confirmed(from, earlier) = previous,
              case let .confirmed(to, later) = current,
              earlier < later, from != to else { return nil }
        return ModelSwitch(time: later, from: from, to: to)
    }

    mutating func add(_ record: RolloutRecord) {
        switch record.kind {
        case .taskStarted:
            if let id = record.turnID, id == turnID { return }
            if let change = currentSwitch {
                finished.removeAll { $0.time < change.time - HistoryBuilder.window }
                finished.append(change)
            }
            previous = current
            current = .awaiting
            turnID = record.turnID
            startedAt = record.time
        case .turnContext:
            guard let turnID, turnID == record.turnID, let startedAt else { return }
            guard let time = record.time, time >= startedAt, let model = record.modelID else {
                current = .unknown
                return
            }
            switch current {
            case .awaiting: current = .confirmed(model, at: time)
            case .confirmed(let existing, _) where existing != model: current = .unknown
            default: break
            }
        case .taskComplete, .turnAborted:
            if turnID == record.turnID { startedAt = nil }
        case .userMessage, .other: break
        }
    }

    func switches(now: TimeInterval) -> [ModelSwitch] {
        (finished + [currentSwitch].compactMap { $0 }).filter {
            $0.time >= now - HistoryBuilder.window && $0.time <= now
        }
    }
}

struct RunTimelineBuilder: Equatable {
    static let staleAfter: TimeInterval = 600, waitCap: TimeInterval = 300, startSlack: TimeInterval = 2
    private let processStart: TimeInterval
    private var openAtFirstRecord: Bool
    private var provisional = false
    private var currentModel: String? = nil
    private var currentEffort: Effort? = nil
    private var stored = RunTimeline()
    private(set) var modelHistory: RunModelHistory?

    init(processStart: TimeInterval, openAtFirstRecord: Bool = false, trackModelSwitches: Bool = false) {
        self.processStart = processStart
        self.openAtFirstRecord = openAtFirstRecord
        modelHistory = trackModelSwitches ? RunModelHistory() : nil
    }

    var timeline: RunTimeline { stored }

    mutating func add(_ record: RolloutRecord) {
        modelHistory?.add(record)
        guard let time = record.time else { return }
        let t = max(time, stored.lastLine ?? time)
        if stored.lastLine == nil && openAtFirstRecord {
            open(at: t)
            provisional = true
        }
        stored.lastLine = t
        if time >= processStart && (record.kind == .taskStarted || record.kind == .taskComplete
            || record.kind == .turnAborted || (record.isResponseItem && openIndex != nil)) {
            stored.lastWorkAt = max(time, stored.lastWorkAt ?? time)
        }
        switch record.kind {
        case .turnContext:
            currentModel = record.model; currentEffort = record.effort
            if let index = openIndex {
                stored.turns[index].model = currentModel
                stored.turns[index].effort = currentEffort
            }
        case .taskStarted:
            if provisional {
                if let index = openIndex { stored.turns.remove(at: index) }
            } else { close(at: t, aborted: false) }
            provisional = false
            open(at: t)
        case .taskComplete, .turnAborted:
            provisional = false
            close(at: t, aborted: record.kind == .turnAborted)
        case .userMessage:
            if !provisional, let index = openIndex, stored.turns[index].promptOffset == nil,
               time >= stored.turns[index].start {
                stored.turns[index].promptOffset = record.offset
            }
        case .other: break
        }
    }

    private var openIndex: Int? {
        guard let last = stored.turns.indices.last, stored.turns[last].end == nil else { return nil }
        return last
    }

    private mutating func open(at time: TimeInterval) {
        stored.turns.append(RunTurn(start: max(time, processStart), end: nil, model: currentModel, effort: currentEffort))
        if stored.turns.count > RunTimeline.maxTurns { stored.turns.removeFirst() }
    }

    private mutating func close(at time: TimeInterval, aborted: Bool) {
        guard let index = openIndex else { return }
        if time < processStart - Self.startSlack {
            stored.turns.remove(at: index)
            return
        }
        stored.turns[index].end = max(time, stored.turns[index].start)
        stored.turns[index].aborted = aborted
        stored.turns[index].model = currentModel
        stored.turns[index].effort = currentEffort
    }

    func segments(now: TimeInterval, alive: Bool, end: TimeInterval?, interactive: Bool) -> [LaneSegment] {
        var result: [LaneSegment] = []
        let limit = alive ? now : min(end ?? now, now)
        for (index, turn) in stored.turns.enumerated() {
            if !alive, let end, turn.start > end { continue }
            let start = min(turn.start, now)
            if let closed = turn.end {
                let stop = min(closed, limit)
                result.append(LaneSegment(start: start, end: stop, effort: turn.effort, model: turn.model, rolloutPromptOffset: turn.promptOffset))
                if interactive && !turn.aborted {
                    let next = index + 1 < stored.turns.count ? stored.turns[index + 1].start : alive ? now : closed
                    let waitEnd = min(next, closed + Self.waitCap, limit)
                    if waitEnd > stop { result.append(LaneSegment(start: stop, end: waitEnd, state: .waiting, effort: turn.effort, model: turn.model, rolloutPromptOffset: turn.promptOffset)) }
                }
            } else if alive {
                let lastLine = stored.lastLine ?? turn.start
                if now - lastLine > Self.staleAfter {
                    let staleStart = min(max(start, lastLine + Self.staleAfter), now)
                    result.append(LaneSegment(start: start, end: staleStart, effort: turn.effort, model: turn.model, rolloutPromptOffset: turn.promptOffset))
                    result.append(LaneSegment(start: staleStart, end: nil, state: .stale, effort: turn.effort, model: turn.model, rolloutPromptOffset: turn.promptOffset))
                } else {
                    result.append(LaneSegment(start: start, end: nil, effort: turn.effort, model: turn.model, rolloutPromptOffset: turn.promptOffset))
                }
            } else {
                let stop = min(max(start, end ?? stored.lastLine ?? turn.start), now)
                result.append(LaneSegment(start: start, end: stop, effort: turn.effort, model: turn.model, rolloutPromptOffset: turn.promptOffset))
            }
        }
        return result
    }
}
