import XCTest
import HeadroomQueryCore
@testable import Headroom

// Pflichttests Socket (NETZ §5) und Angriffsfälle für den Server (M-C1, K1b). Rot, bis K3 den Server baut.
// Sockets nur in makeShortSocketDirectory(); jeder Test stoppt seine Server im Teardown.

/// Gemeinsamer Zustand eines Testservers: Antwort, Fremd-Peer-Schalter und gemerkte Anfragen hinter einem Lock.
private final class ServerFixture {
    static let okData = Data("{\"ok\":true}\n".utf8)

    private let lock = NSLock()
    private var storedRequests: [QueryRequest] = []
    private var storedResponse = ServerFixture.okData
    private var storedPeer: uid_t? = getuid()

    var requests: [QueryRequest] {
        lock.lock()
        defer { lock.unlock() }
        return storedRequests
    }

    var response: Data {
        get { lock.lock(); defer { lock.unlock() }; return storedResponse }
        set { lock.lock(); storedResponse = newValue; lock.unlock() }
    }

    var peer: uid_t? {
        get { lock.lock(); defer { lock.unlock() }; return storedPeer }
        set { lock.lock(); storedPeer = newValue; lock.unlock() }
    }

    func record(_ request: QueryRequest) -> Data {
        lock.lock()
        storedRequests.append(request)
        let data = storedResponse
        lock.unlock()
        return data
    }
}

final class QueryServerTests: XCTestCase {
    private static let valid = Data("{\"v\":1}\n".utf8)

    /// Baut einen Server mit fester Uhr; `realPeer` lässt das Standard-`peerUID` (echtes getpeereid) stehen.
    private func makeServer(path: String, fixture: ServerFixture, realPeer: Bool = false) -> QueryServer {
        let server: QueryServer
        if realPeer {
            server = QueryServer(socketPath: path, now: { 1_800_000_000 }, respond: { fixture.record($0) })
        } else {
            server = QueryServer(socketPath: path,
                                 peerUID: { _ in fixture.peer },
                                 now: { 1_800_000_000 },
                                 respond: { fixture.record($0) })
        }
        addTeardownBlock { server.stop() }
        return server
    }

    private func errorKey(_ data: Data?) -> String? {
        guard let data = data,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["error"] as? String
    }

    private func socketStat(_ path: String) -> stat? {
        var info = stat()
        return lstat(path, &info) == 0 ? info : nil
    }

    // MARK: Anlegen

    func testStartCreatesSocket0600() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .serving)
        let info = try XCTUnwrap(socketStat(path))
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFSOCK)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        XCTAssertEqual(info.st_uid, getuid())
    }

    func testCreatesMissingDirectory0700() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/sub/s.sock"
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .serving)
        let info = try XCTUnwrap(socketStat(dir + "/sub"))
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFDIR)
        XCTAssertEqual(info.st_mode & 0o777, 0o700)
    }

    // MARK: Anfragen

    func testValidRequestAnswered() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let fixture = ServerFixture()
        let server = makeServer(path: path, fixture: fixture)
        XCTAssertEqual(server.start(), .serving)
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), ServerFixture.okData)
        XCTAssertEqual(fixture.requests, [QueryRequest()])
    }

    func testErrorsAnsweredAndServerContinues() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let fixture = ServerFixture()
        let server = makeServer(path: path, fixture: fixture)
        XCTAssertEqual(server.start(), .serving)
        let cases: [(Data, String)] = [
            (Data(repeating: 0x61, count: 4097), "too-large"),
            (Data("hello\n".utf8), "not-json"),
            (Data("{\"v\":2}\n".utf8), "bad-version"),
            (Data("{\"v\":1,\"since\":-1}\n".utf8), "bad-since"),
            (Data("{\"v\":1,\"since\":1800003600}\n".utf8), "bad-since"),
            (Data("{\"v\":1,\"agents\":1}\n".utf8), "bad-agents")
        ]
        for (send, expected) in cases {
            XCTAssertEqual(errorKey(QueryTestSockets.exchange(path: path, send: send)), expected)
        }
        XCTAssertTrue(fixture.requests.isEmpty)
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), ServerFixture.okData)
    }

    func testForeignPeerRejected() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let fixture = ServerFixture()
        let server = makeServer(path: path, fixture: fixture)
        XCTAssertEqual(server.start(), .serving)
        fixture.peer = getuid() + 1
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), Data())
        XCTAssertTrue(fixture.requests.isEmpty)
        fixture.peer = getuid()
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), ServerFixture.okData)
    }

    func testUnknownPeerRejected() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let fixture = ServerFixture()
        let server = makeServer(path: path, fixture: fixture)
        XCTAssertEqual(server.start(), .serving)
        fixture.peer = nil
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), Data())
        XCTAssertTrue(fixture.requests.isEmpty)
    }

    // MARK: Langsame und weggelaufene Clients

    func testSilentClientDoesNotBlock() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .serving)
        let silent = try XCTUnwrap(QueryTestSockets.connectOnly(path: path))
        defer { close(silent) }
        let started = Date()
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), ServerFixture.okData)
        XCTAssertLessThanOrEqual(Date().timeIntervalSince(started), 3)
    }

    func testDripClientIsCut() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .serving)
        let client = try XCTUnwrap(QueryTestSockets.connectOnly(path: path))
        defer { close(client) }
        let bytes = Array("{\"v\":1}".utf8)
        let started = Date()
        var cutAfter: TimeInterval?
        var index = 0
        while cutAfter == nil && Date().timeIntervalSince(started) < 4 {
            if index < bytes.count {
                var byte = bytes[index]
                index += 1
                if write(client, &byte, 1) < 0 {
                    cutAfter = Date().timeIntervalSince(started)   // Schreiben scheitert: Server hat geschlossen
                    break
                }
            }
            // Statt zu schlafen auf EOF warten (0,4 s): read == 0 heißt, der Server hat geschlossen.
            var item = pollfd(fd: client, events: Int16(POLLIN), revents: 0)
            if poll(&item, 1, 400) > 0 {
                var buffer = [UInt8](repeating: 0, count: 256)
                let count = read(client, &buffer, buffer.count)
                if count == 0 || (count < 0 && errno != EINTR && errno != EAGAIN) {
                    cutAfter = Date().timeIntervalSince(started)
                }
            }
        }
        let elapsed = try XCTUnwrap(cutAfter, "Server hat den Tropf-Client nicht abgetrennt")
        XCTAssertLessThan(elapsed, 2.6)
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), ServerFixture.okData)
    }

    func testClientGoneBeforeAnswer() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let fixture = ServerFixture()
        let big = Data(repeating: 0x78, count: 1024 * 1024)
        fixture.response = big
        let server = makeServer(path: path, fixture: fixture)
        XCTAssertEqual(server.start(), .serving)
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid, closeAfterSend: true), Data())
        // Kein SIGPIPE: der Testprozess lebt, der nächste Client wird beantwortet.
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), big)
    }

    // MARK: Menge und Deskriptoren

    func testManySequentialRequests() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .serving)
        var wrong = 0
        for index in 0..<200 {
            if index % 2 == 0 {
                if QueryTestSockets.exchange(path: path, send: QueryServerTests.valid) != ServerFixture.okData { wrong += 1 }
            } else {
                if errorKey(QueryTestSockets.exchange(path: path, send: Data("x\n".utf8))) != "not-json" { wrong += 1 }
            }
        }
        XCTAssertEqual(wrong, 0)
    }

    func testParallelClients() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .serving)
        let lock = NSLock()
        var answers = [Data?](repeating: nil, count: 8)
        DispatchQueue.concurrentPerform(iterations: 8) { index in
            let answer = QueryTestSockets.exchange(path: path, send: QueryServerTests.valid)
            lock.lock()
            answers[index] = answer
            lock.unlock()
        }
        for answer in answers { XCTAssertEqual(answer, ServerFixture.okData) }
    }

    func testNoDescriptorLeak() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let fixture = ServerFixture()
        let before = QueryTestSockets.openDescriptorCount()
        let server = makeServer(path: path, fixture: fixture)
        XCTAssertEqual(server.start(), .serving)
        for index in 0..<50 {
            switch index % 3 {
            case 0:
                fixture.peer = getuid()
                _ = QueryTestSockets.exchange(path: path, send: QueryServerTests.valid)
            case 1:
                fixture.peer = getuid()
                _ = QueryTestSockets.exchange(path: path, send: Data("hello\n".utf8))
            default:
                fixture.peer = getuid() + 1
                _ = QueryTestSockets.exchange(path: path, send: QueryServerTests.valid)
            }
        }
        server.stop()
        // Der Cancel-Handler schließt auf der Server-Queue: kurz nachzählen.
        let deadline = Date().addingTimeInterval(2)
        var after = QueryTestSockets.openDescriptorCount()
        while after != before && Date() < deadline {
            usleep(50_000)
            after = QueryTestSockets.openDescriptorCount()
        }
        XCTAssertEqual(after, before)
    }

    // MARK: Pfad und Ordner

    func testRefusesRegularFileAtPath() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        try Data("keep".utf8).write(to: URL(fileURLWithPath: path))
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .pathOccupied)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data("keep".utf8))
    }

    func testRefusesSymlinkAtPath() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        XCTAssertEqual(symlink(dir + "/t", path), 0)
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .pathOccupied)
        let info = try XCTUnwrap(socketStat(path))
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFLNK)
        XCTAssertNil(socketStat(dir + "/t"))
    }

    func testReplacesStaleSocket() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        try QueryTestSockets.bindWithoutListen(path: path)
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .serving)
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), ServerFixture.okData)
    }

    func testOtherServerRunning() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let serverA = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(serverA.start(), .serving)
        let serverB = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(serverB.start(), .otherServerRunning)
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), ServerFixture.okData)
    }

    func testUnsafeDirectory() throws {
        let dir = try makeShortSocketDirectory()
        // Ordner mit 0777 (chmod, damit die umask nichts verschluckt)
        let open = dir + "/open"
        XCTAssertEqual(mkdir(open, 0o700), 0)
        XCTAssertEqual(chmod(open, 0o777), 0)
        let first = makeServer(path: open + "/s.sock", fixture: ServerFixture())
        XCTAssertEqual(first.start(), .unsafeDirectory)
        XCTAssertNil(socketStat(open + "/s.sock"))

        // Elternordner als Symlink auf einen echten Ordner
        let real = dir + "/real"
        XCTAssertEqual(mkdir(real, 0o700), 0)
        XCTAssertEqual(symlink(real, dir + "/link"), 0)
        let second = makeServer(path: dir + "/link/s.sock", fixture: ServerFixture())
        XCTAssertEqual(second.start(), .unsafeDirectory)
        XCTAssertNil(socketStat(real + "/s.sock"))
    }

    func testPathTooLong() throws {
        let dir = try makeShortSocketDirectory()
        let padding = String(repeating: "a", count: 120 - dir.utf8.count - 1)
        let path = dir + "/" + padding
        XCTAssertEqual(path.utf8.count, 120)
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .pathTooLong)
        XCTAssertNil(socketStat(path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir), [])
    }

    // MARK: Beenden und Neustart

    func testStopRemovesOwnSocketOnly() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .serving)
        server.stop()
        XCTAssertNil(socketStat(path))

        XCTAssertEqual(server.start(), .serving)
        XCTAssertEqual(unlink(path), 0)
        try Data("keep".utf8).write(to: URL(fileURLWithPath: path))
        server.stop()
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data("keep".utf8))
    }

    func testRestartAfterStop() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .serving)
        var durations: [TimeInterval] = []
        for _ in 0..<2 {
            let started = Date()
            server.stop()
            durations.append(Date().timeIntervalSince(started))
        }
        // Direkt danach, ohne Warten
        XCTAssertEqual(server.start(), .serving)
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), ServerFixture.okData)
        let started = Date()
        server.stop()
        durations.append(Date().timeIntervalSince(started))
        for duration in durations { XCTAssertLessThanOrEqual(duration, 3) }
    }

    // MARK: Echtes getpeereid (kein Ersatz)

    func testRealPeerUID() {
        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        defer {
            if fds[0] >= 0 { close(fds[0]) }
            if fds[1] >= 0 { close(fds[1]) }
        }
        XCTAssertEqual(QueryServer.peerUID(of: fds[0]), getuid())
        XCTAssertNil(QueryServer.peerUID(of: -1))
    }

    func testRealPeerUIDServerAnswers() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let server = makeServer(path: path, fixture: ServerFixture(), realPeer: true)
        XCTAssertEqual(server.start(), .serving)
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), ServerFixture.okData)
    }
}
