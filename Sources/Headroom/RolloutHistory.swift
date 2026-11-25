import Foundation
import Darwin

struct RolloutCursor: Equatable {
    let identity: FileIdentity
    var readOffset: Int64
    var builder: RunTimelineBuilder
    var loaded: Bool

    // Nur Scannerzustand, geprüfte Builder-Werte und numerische Fortsetzungsstellen.
    fileprivate let processStart: TimeInterval
    fileprivate var scanner: RolloutScan?
    fileprivate var position: Int64?
    fileprivate var searchFrom: Int64?
    fileprivate var searchSize: Int64?
    fileprivate var searchPos: Int64?
    fileprivate var firstTime: TimeInterval?
    fileprivate var sawFirstRecord = false

    // Wie beim Vorbild: Vertragswerte und Fortsetzungsstellen, ohne Scanner-Inhaltsbytes.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identity == rhs.identity && lhs.readOffset == rhs.readOffset && lhs.builder == rhs.builder
            && lhs.loaded == rhs.loaded && lhs.processStart == rhs.processStart
            && lhs.position == rhs.position && lhs.searchFrom == rhs.searchFrom
            && lhs.searchSize == rhs.searchSize && lhs.searchPos == rhs.searchPos
            && lhs.firstTime == rhs.firstTime && lhs.sawFirstRecord == rhs.sawFirstRecord
    }

    func promptPreview(path: String, offset: Int64) -> String? {
        guard offset >= 0, offset < readOffset,
              builder.timeline.turns.contains(where: { $0.promptOffset == offset }) else { return nil }
        return PromptPeek.read(path: path, offset: offset, identity: identity, rollout: true)
    }

    fileprivate mutating func beginForward(at pos: Int64) {
        let start = pos > 0 ? pos - 1 : 0
        position = start
        readOffset = start
        let trackModelSwitches = builder.modelHistory != nil
        scanner = RolloutScan(startOffset: start, skipFirstPartial: pos > 0, trackModelSwitches: trackModelSwitches)
        builder = RunTimelineBuilder(processStart: processStart, openAtFirstRecord: pos > 0,
                                     trackModelSwitches: trackModelSwitches)
    }
}

/// Liest ausschließlich am übergebenen Deskriptor; der Aufrufer verwaltet dessen Lebensdauer.
enum RolloutReader {
    static let jump = 262_144, maxBack = 25_165_824
    private enum ReadError: Error { case failed }

    /// Vor jedem pread Budget prüfen; kurze Lesungen einzeln abrechnen, EINTR wiederholen.
    private static func read(_ descriptor: Int32, at offset: Int64, until end: Int64,
                             buffer: inout [UInt8], budget: inout Int) throws -> Int {
        guard budget > 0, offset < end else { return 0 }
        let wanted = Int(min(Int64(jump), Int64(budget), end - offset))
        var count: Int
        repeat {
            guard budget > 0 else { return 0 }
            count = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, wanted, off_t(offset)) }
        } while count < 0 && errno == EINTR
        guard count > 0 else { throw ReadError.failed }
        budget -= count
        return count
    }

    static func build(descriptor: Int32, identity: FileIdentity, size: Int64, processStart: TimeInterval,
                      now: TimeInterval, budget: inout Int) -> RolloutCursor? {
        build(descriptor: descriptor, identity: identity, size: size, processStart: processStart,
              now: now, trackModelSwitches: false, budget: &budget)
    }

    static func build(descriptor: Int32, identity: FileIdentity, size: Int64, processStart: TimeInterval,
                      now: TimeInterval, trackModelSwitches: Bool, budget: inout Int) -> RolloutCursor? {
        guard size >= 0 else { return nil }
        var cursor = RolloutCursor(identity: identity, readOffset: size,
                                   builder: RunTimelineBuilder(processStart: processStart, trackModelSwitches: trackModelSwitches),
                                   loaded: size == 0,
                                   processStart: processStart, searchFrom: size == 0 ? nil : size)
        var buffer = [UInt8](repeating: 0, count: size > 0 && budget > 0 ? jump : 0)
        do {
            try resume(&cursor, descriptor: descriptor, size: size, now: now, buffer: &buffer, budget: &budget)
            return cursor
        } catch { return nil }
    }

    static func advance(_ cursor: inout RolloutCursor, descriptor: Int32, identity: FileIdentity, size: Int64,
                        now: TimeInterval, budget: inout Int) -> TranscriptHistoryReader.Advance {
        guard identity == cursor.identity, size >= cursor.readOffset,
              size >= (cursor.position ?? 0), size >= (cursor.searchSize ?? 0),
              !cursor.loaded || size - cursor.readOffset <= Int64(maxBack) else { return .rebuild }
        let position = cursor.position ?? max(0, cursor.readOffset - 1)
        var buffer: [UInt8] = budget > 0 && (cursor.searchFrom != nil || size > position)
            ? [UInt8](repeating: 0, count: jump) : []
        let before = budget
        var next = cursor
        do {
            try resume(&next, descriptor: descriptor, size: size, now: now, buffer: &buffer, budget: &budget)
            cursor = next
            return budget < before ? .advanced : .unchanged
        } catch { return .rebuild }
    }

    private static func resume(_ cursor: inout RolloutCursor, descriptor: Int32, size: Int64,
                               now: TimeInterval, buffer: inout [UInt8], budget: inout Int) throws {
        let boundary = max(now - 3600, cursor.processStart - RunTimelineBuilder.startSlack)
        while let end = cursor.searchFrom {
            if cursor.searchSize == nil { cursor.searchSize = end }
            if cursor.searchPos == nil {
                let pos = max(0, end - Int64(jump))
                cursor.searchPos = pos
                cursor.position = pos > 0 ? pos - 1 : 0
                cursor.scanner = RolloutScan(startOffset: cursor.position ?? 0, skipFirstPartial: pos > 0)
                cursor.firstTime = nil
                cursor.sawFirstRecord = false
            }
            guard budget > 0, let position = cursor.position, let pos = cursor.searchPos,
                  var scan = cursor.scanner else { return }
            let count = try read(descriptor, at: position, until: end, buffer: &buffer, budget: &budget)
            var first = cursor.firstTime
            var sawFirst = cursor.sawFirstRecord
            buffer.withUnsafeBytes { raw in
                scan.feed(UnsafeRawBufferPointer(rebasing: raw[..<count])) { record in
                    // Wie im Vorbild: nur ein Record mit Zeit entscheidet über den Stopp.
                    if !sawFirst, let time = record.time { first = time; sawFirst = true }
                }
            }
            cursor.firstTime = first
            cursor.sawFirstRecord = sawFirst
            cursor.scanner = scan
            cursor.position = position + Int64(count)
            if position + Int64(count) < end { continue }
            // At the inclusive window edge, also look for the preceding turn in the bounded search.
            let old = first.map { $0 < boundary } ?? false
            if old || pos == 0 || (cursor.searchSize ?? size) - pos >= Int64(maxBack) {
                cursor.searchFrom = nil
                cursor.searchPos = nil
                cursor.beginForward(at: pos)
            } else {
                cursor.searchFrom = pos
                cursor.searchPos = nil
                cursor.scanner = nil
                cursor.position = nil
            }
        }
        if cursor.scanner == nil { cursor.beginForward(at: cursor.readOffset) }
        guard var scan = cursor.scanner else { return }
        var position = cursor.position ?? cursor.readOffset
        while position < size && budget > 0 {
            let count = try read(descriptor, at: position, until: size, buffer: &buffer, budget: &budget)
            var builder = cursor.builder
            buffer.withUnsafeBytes { raw in
                scan.feed(UnsafeRawBufferPointer(rebasing: raw[..<count])) { builder.add($0) }
            }
            cursor.builder = builder
            position += Int64(count)
            cursor.readOffset = scan.consumedOffset
        }
        cursor.scanner = scan
        cursor.position = position
        if position == size { cursor.loaded = true }
    }
}
