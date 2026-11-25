import Foundation
import Darwin

struct HistoryCursor: Equatable {
    let identity: FileIdentity
    var readOffset: Int64
    var builder: HistoryBuilder
    var searchFrom: Int64?
    var loaded: Bool

    // Nur Parserzustand und Zahlen; weder Puffer noch Inhaltsbytes überleben einen Aufruf.
    fileprivate var scanner: TranscriptScan?
    fileprivate var position: Int64?
    fileprivate var searchSize: Int64?
    fileprivate var searchPos: Int64?
    fileprivate var firstTime: TimeInterval?
    fileprivate var markLoadedFrom = false
    private(set) var forwardStart: Int64 = 0

    init(identity: FileIdentity, readOffset: Int64, builder: HistoryBuilder,
         searchFrom: Int64?, loaded: Bool) {
        self.identity = identity
        self.readOffset = readOffset
        self.builder = builder
        self.searchFrom = searchFrom
        self.loaded = loaded
    }

    // Gleichheit des Cursorvertrags, ergänzt um die numerischen Fortsetzungsstellen.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identity == rhs.identity && lhs.readOffset == rhs.readOffset && lhs.builder == rhs.builder
            && lhs.searchFrom == rhs.searchFrom && lhs.loaded == rhs.loaded
            && lhs.position == rhs.position && lhs.searchSize == rhs.searchSize
            && lhs.searchPos == rhs.searchPos && lhs.firstTime == rhs.firstTime
            && lhs.markLoadedFrom == rhs.markLoadedFrom && lhs.forwardStart == rhs.forwardStart
    }

    fileprivate mutating func beginForward(at pos: Int64) {
        forwardStart = pos > 0 ? pos - 1 : 0
        position = forwardStart
        readOffset = forwardStart
        scanner = TranscriptScan(startOffset: forwardStart, skipFirstPartial: pos > 0)
    }
}

/// Begrenztes Lesen ohne Inhaltskopien; alle Zugriffe desselben Aufrufs teilen einen Puffer.
enum TranscriptHistoryReader {
    static let jump = 262_144, maxBack = 25_165_824, maxHead = 1_048_576
    private static let searchSlice = 16_384
    enum Advance: Equatable { case unchanged, advanced, rebuild }
    struct AgentStart: Equatable {
        let identity: FileIdentity
        let start: TimeInterval
    }
    private enum ReadError: Error { case failed }

    private static func opened(_ path: String) -> (descriptor: Int32, identity: FileIdentity, size: Int64)? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        guard let info = FileIdentity.of(descriptor: descriptor), info.regular else {
            close(descriptor)
            return nil
        }
        return (descriptor, info.identity, info.size)
    }

    /// Vor jedem pread wird das gemeinsame Budget geprüft; auch kurze Lesungen werden einzeln verbucht.
    private static func read(_ descriptor: Int32, at offset: Int64, until end: Int64,
                             maxBytes: Int = jump, buffer: inout [UInt8], budget: inout Int) throws -> Int {
        guard budget > 0, offset < end else { return 0 }
        let wanted = min(maxBytes, buffer.count, budget, Int(end - offset))
        var count: Int
        repeat {
            count = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, wanted, off_t(offset)) }
        } while count < 0 && errno == EINTR
        guard count > 0 else { throw ReadError.failed }
        budget -= count
        return count
    }

    static func build(path: String, now: TimeInterval, budget: inout Int) -> HistoryCursor? {
        guard let file = opened(path) else { return nil }
        defer { close(file.descriptor) }
        var cursor = HistoryCursor(identity: file.identity, readOffset: file.size, builder: HistoryBuilder(),
                                   searchFrom: file.size == 0 ? nil : file.size, loaded: file.size == 0)
        var buffer = [UInt8](repeating: 0, count: jump)
        do {
            try resume(&cursor, descriptor: file.descriptor, size: file.size, now: now, buffer: &buffer, budget: &budget)
            return cursor
        } catch { return nil }
    }

    static func build(path: String, now: TimeInterval) -> HistoryCursor? {
        var budget = Int.max
        return build(path: path, now: now, budget: &budget)
    }

    static func advance(_ cursor: inout HistoryCursor, path: String, now: TimeInterval,
                        budget: inout Int) -> Advance {
        guard let file = opened(path) else { return .rebuild }
        defer { close(file.descriptor) }
        // Aufholen bis loaded ist bewusst unbegrenzt; Verteilung des Budgets regelt der Sampler reihum, K4.
        guard file.identity == cursor.identity, file.size >= cursor.readOffset,
              file.size >= (cursor.position ?? 0), file.size >= (cursor.searchSize ?? 0),
              !cursor.loaded || file.size - cursor.readOffset <= Int64(maxBack) else { return .rebuild }
        // Ohne Scanner beginnt der Vorwärtslauf wie in beginForward beim Vorgängerbyte.
        let position = cursor.position ?? max(0, cursor.readOffset - 1)
        // Ohne offene Bytes bleibt der Puffer leer und benötigt keine 256-KB-Allokation.
        var buffer: [UInt8] = cursor.searchFrom != nil || file.size > position
            ? [UInt8](repeating: 0, count: jump) : []
        let before = budget
        var next = cursor
        do {
            try resume(&next, descriptor: file.descriptor, size: file.size, now: now, buffer: &buffer, budget: &budget)
            cursor = next
            // Auch bei offenen Bytes und Budget 0: K4 wertet `!loaded` als lädt.
            return budget < before ? .advanced : .unchanged
        } catch { return .rebuild }
    }

    private static func resume(_ cursor: inout HistoryCursor, descriptor: Int32, size: Int64,
                               now: TimeInterval, buffer: inout [UInt8], budget: inout Int) throws {
        while let end = cursor.searchFrom {
            if cursor.searchSize == nil { cursor.searchSize = end }
            if cursor.searchPos == nil {
                let pos = max(0, end - Int64(jump))
                cursor.searchPos = pos
                cursor.position = pos > 0 ? pos - 1 : 0
                cursor.scanner = TranscriptScan(startOffset: cursor.position ?? 0, skipFirstPartial: pos > 0)
                cursor.firstTime = nil
            }
            guard budget > 0, let position = cursor.position, let pos = cursor.searchPos,
                  var scan = cursor.scanner else { return }
            let count = try read(descriptor, at: position, until: end, maxBytes: searchSlice, buffer: &buffer, budget: &budget)
            var first = cursor.firstTime
            buffer.withUnsafeBytes { raw in
                scan.feed(UnsafeRawBufferPointer(rebasing: raw[..<count])) { record in
                    if first == nil { first = record.time }
                }
            }
            cursor.firstTime = first
            cursor.scanner = scan
            cursor.position = position + Int64(count)
            if first == nil && position + Int64(count) < end { continue }
            let old = first.map { $0 < now - HistoryBuilder.window } ?? false
            if old || pos == 0 || (cursor.searchSize ?? size) - pos >= Int64(maxBack) {
                cursor.searchFrom = nil
                cursor.searchPos = nil
                cursor.markLoadedFrom = !old && pos > 0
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
            var mark = cursor.markLoadedFrom
            buffer.withUnsafeBytes { raw in
                scan.feed(UnsafeRawBufferPointer(rebasing: raw[..<count])) { record in
                    if mark, let time = record.time {
                        builder.loadedFrom = time
                        mark = false
                    }
                    builder.add(record, now: now)
                }
            }
            cursor.builder = builder
            cursor.markLoadedFrom = mark
            position += Int64(count)
            cursor.readOffset = scan.consumedOffset
        }
        cursor.scanner = scan
        cursor.position = position
        if position == size { cursor.loaded = true }
    }

    static func agentStart(path: String, budget: inout Int) -> AgentStart? {
        guard let file = opened(path) else { return nil }
        defer { close(file.descriptor) }
        var buffer = [UInt8](repeating: 0, count: jump)
        var scan = TranscriptScan(startOffset: 0, skipFirstPartial: false)
        var position: Int64 = 0
        let end = min(file.size, Int64(maxHead))
        do {
            while position < end && budget > 0 {
                let count = try read(file.descriptor, at: position, until: end, buffer: &buffer, budget: &budget)
                var first: TimeInterval?
                buffer.withUnsafeBytes { raw in
                    scan.feed(UnsafeRawBufferPointer(rebasing: raw[..<count])) { if first == nil { first = $0.time } }
                }
                if let first { return AgentStart(identity: file.identity, start: first) }
                position += Int64(count)
            }
        } catch { return nil }
        return nil
    }

    static func agentRun(path: String, id: String, start: AgentStart, budget: inout Int) -> AgentRun? {
        guard let file = opened(path) else { return nil }
        defer { close(file.descriptor) }
        guard file.identity == start.identity else { return nil }
        var buffer = [UInt8](repeating: 0, count: jump)
        var position = max(0, file.size - Int64(TranscriptDirectory.tailBytes))
        var skipFirstPartial = position > 0
        if position > 0 {
            // Das Prüfbyte bestätigt den Zeilenanfang und zählt nicht zum Tail-Budget.
            var previous: UInt8 = 0
            if pread(file.descriptor, &previous, 1, off_t(position - 1)) == 1, previous == 10 {
                skipFirstPartial = false
            }
        }
        var scan = TranscriptScan(startOffset: position, skipFirstPartial: skipFirstPartial)
        var end: TimeInterval?
        var model: ModelAlias?
        var effort: Effort?
        do {
            while position < file.size && budget > 0 {
                let count = try read(file.descriptor, at: position, until: file.size, buffer: &buffer, budget: &budget)
                buffer.withUnsafeBytes { raw in
                    scan.feed(UnsafeRawBufferPointer(rebasing: raw[..<count])) { record in
                        if let time = record.time { end = time }
                        if record.kind == .assistant, let alias = record.model {
                            model = alias
                            effort = record.effort
                        }
                    }
                }
                position += Int64(count)
            }
        } catch { return nil }
        guard position == file.size, let end else { return nil }
        return AgentRun(agentID: id, start: start.start, end: end, running: false, model: model, effort: effort,
                        host: "local")
    }
}
