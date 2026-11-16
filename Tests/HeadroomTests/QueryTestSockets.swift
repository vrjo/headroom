import XCTest

// Hilfen für alle Query-Tests (M-C1). Rohe POSIX-Sockets, damit die Tests nichts von der Logik
// borgen, die sie prüfen. Sockets liegen nur in makeShortSocketDirectory(): sun_path fasst 104 Bytes.

enum QueryTestSocketError: Error {
    case pathTooLong
    case system(Int32)
}

extension XCTestCase {
    /// /private/tmp/hq-<8 Hex>, Rechte 0700; der Teardown löscht nur diesen Ordner.
    func makeShortSocketDirectory() throws -> String {
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
        let path = "/private/tmp/hq-\(suffix)"
        guard mkdir(path, 0o700) == 0 else { throw QueryTestSocketError.system(errno) }
        addTeardownBlock { try? FileManager.default.removeItem(atPath: path) }
        return path
    }
}

enum QueryTestSockets {
    private static func address(_ path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else { throw QueryTestSocketError.pathTooLong }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (index, byte) in bytes.enumerated() { raw[index] = byte }
            raw[bytes.count] = 0
        }
        return addr
    }

    private static func bindSocket(_ descriptor: Int32, path: String) throws {
        var addr = try address(path)
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, length) }
        }
        guard result == 0 else { throw QueryTestSocketError.system(errno) }
    }

    fileprivate static func makeSocket(timeout: TimeInterval) -> Int32? {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - Double(Int(timeout))) * 1_000_000))
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        return descriptor
    }

    private static func connectSocket(_ descriptor: Int32, path: String) -> Bool {
        guard var addr = try? address(path) else { return false }
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, length) }
        }
        return result == 0
    }

    fileprivate static func writeAll(_ descriptor: Int32, _ data: Data) -> Bool {
        var offset = 0
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            while offset < raw.count {
                let written = write(descriptor, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if written == 0 { return false }
                offset += written
            }
            return true
        }
    }

    /// connect, send schreiben, (closeAfterSend: sofort close ohne Lesen → Data()), sonst shutdown(SHUT_WR)
    /// und bis EOF lesen (≤ 4 MB, Zeitlimit). nil = connect fehlgeschlagen.
    /// `halfClose: false` lässt die Schreibseite offen (der Server muss die Anfrage von sich aus beenden).
    static func exchange(path: String, send: Data, closeAfterSend: Bool = false, halfClose: Bool = true,
                         timeout: TimeInterval = 3) -> Data? {
        guard let descriptor = makeSocket(timeout: timeout) else { return nil }
        defer { close(descriptor) }
        guard connectSocket(descriptor, path: path) else { return nil }
        _ = writeAll(descriptor, send)
        if closeAfterSend { return Data() }
        if halfClose { shutdown(descriptor, SHUT_WR) }
        var result = Data()
        let limit = 4 * 1024 * 1024
        let deadline = Date().addingTimeInterval(timeout)
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while result.count < limit && Date() < deadline {
            let count = read(descriptor, &buffer, buffer.count)
            if count > 0 {
                result.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if errno != EINTR {
                break   // Zeitlimit (EAGAIN) oder Fehler: behalten, was da ist
            }
        }
        return result
    }

    /// Offene Verbindung; der Aufrufer schließt.
    static func connectOnly(path: String) -> Int32? {
        guard let descriptor = makeSocket(timeout: 3) else { return nil }
        guard connectSocket(descriptor, path: path) else {
            close(descriptor)
            return nil
        }
        return descriptor
    }

    /// Verwaister Socket: bind, close, die Datei bleibt liegen.
    static func bindWithoutListen(path: String) throws {
        guard let descriptor = makeSocket(timeout: 3) else { throw QueryTestSocketError.system(errno) }
        defer { close(descriptor) }
        try bindSocket(descriptor, path: path)
    }

    /// Einträge in /dev/fd (zählt den Deskriptor des Verzeichnislesens mit, in jedem Aufruf gleich).
    static func openDescriptorCount() -> Int {
        return (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? 0
    }

    fileprivate static func bindAndListen(path: String) throws -> Int32 {
        guard let descriptor = makeSocket(timeout: 3) else { throw QueryTestSocketError.system(errno) }
        do {
            try bindSocket(descriptor, path: path)
            guard listen(descriptor, 4) == 0 else { throw QueryTestSocketError.system(errno) }
        } catch {
            close(descriptor)
            unlink(path)
            throw error
        }
        return descriptor
    }
}

/// Nur für Client-Tests: nimmt **eine** Verbindung an, liest die Anfrage, antwortet je nach `reply`.
final class TestSocketServer {
    /// `drip`: je 100 ms ein Byte, nie ein Ende (tropfender Server); `flood`: Daten ohne Ende, so schnell der Client liest.
    enum Reply { case data(Data), closeImmediately, silent, drip, flood }

    private let path: String
    private let reply: Reply
    private let listener: Int32
    private let lock = NSLock()
    private var requestBytes = Data()
    private var stopped = false
    private var finished = false

    init(path: String, reply: Reply) throws {
        self.path = path
        self.reply = reply
        self.listener = try QueryTestSockets.bindAndListen(path: path)
        let thread = Thread { [weak self] in self?.serve() }
        thread.stackSize = 512 * 1024
        thread.start()
    }

    /// Gelesene Anfrage (bis "\n"/EOF, ≤ 8 KB).
    var received: Data {
        lock.lock()
        defer { lock.unlock() }
        return requestBytes
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func waitReadable(_ descriptor: Int32) -> Bool {
        while !isStopped {
            var item = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&item, 1, 50)
            if ready > 0 { return true }
            if ready < 0 && errno != EINTR { return false }
        }
        return false
    }

    private func serve() {
        defer {
            lock.lock()
            finished = true
            lock.unlock()
        }
        guard waitReadable(listener) else { return }
        let connection = accept(listener, nil, nil)
        guard connection >= 0 else { return }
        defer { close(connection) }
        var on: Int32 = 1
        setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        // Anfrage lesen: bis "\n", EOF oder 8 KB (oder bis zum Ende des Tests).
        var buffer = [UInt8](repeating: 0, count: 1024)
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            guard waitReadable(connection) else { break }
            let count = read(connection, &buffer, buffer.count)
            if count <= 0 { break }
            lock.lock()
            requestBytes.append(buffer, count: count)
            let complete = requestBytes.contains(0x0A) || requestBytes.count >= 8192
            lock.unlock()
            if complete { break }
        }

        switch reply {
        case .data(let bytes):
            _ = QueryTestSockets.writeAll(connection, bytes)
        case .closeImmediately:
            break
        case .silent:
            while !isStopped { usleep(20_000) }
        case .drip:
            // Bricht ab, sobald der Client weg ist (SO_SNDTIMEO/EPIPE) oder der Test endet.
            while !isStopped {
                if !QueryTestSockets.writeAll(connection, Data("x".utf8)) { break }
                usleep(100_000)
            }
        case .flood:
            let chunk = Data(repeating: 0x78, count: 64 * 1024)
            while !isStopped {
                if !QueryTestSockets.writeAll(connection, chunk) { break }
            }
        }
    }

    /// Schließt alles und entfernt die Datei.
    func stop() {
        lock.lock()
        let alreadyStopped = stopped
        stopped = true
        lock.unlock()
        if alreadyStopped { return }
        // Der Faden endet selbst (Abfrage alle 50 ms); danach erst den Listener schließen.
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            lock.lock()
            let done = finished
            lock.unlock()
            if done { break }
            usleep(10_000)
        }
        close(listener)
        unlink(path)
    }

    deinit { stop() }
}
