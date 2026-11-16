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
    private func makeServer(path: String, fixture: ServerFixture, realPeer: Bool = false,
                            ownUID: uid_t = getuid()) -> QueryServer {
        let server: QueryServer
        if realPeer {
            server = QueryServer(socketPath: path, ownUID: ownUID, now: { 1_800_000_000 },
                                 respond: { fixture.record($0) })
        } else {
            server = QueryServer(socketPath: path,
                                 ownUID: ownUID,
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

    /// true, wenn die Gegenseite die Verbindung beendet hat (EOF oder Reset), spätestens nach `timeout` Sekunden.
    private func sawEnd(_ descriptor: Int32, within timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var buffer = [UInt8](repeating: 0, count: 256)
        while Date() < deadline {
            var item = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&item, 1, 100)
            if ready < 0 && errno != EINTR { return true }
            if ready <= 0 { continue }
            let count = read(descriptor, &buffer, buffer.count)
            if count == 0 { return true }
            if count < 0 && errno != EINTR && errno != EAGAIN { return true }
        }
        return false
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

        // Übergröße ohne shutdown: 1 MB ohne "\n". Der Server muss von sich aus abbrechen (nicht die 2 s abwarten).
        let started = Date()
        let answer = QueryTestSockets.exchange(path: path, send: Data(repeating: 0x61, count: 1024 * 1024),
                                               halfClose: false)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        if let answer = answer, !answer.isEmpty { XCTAssertEqual(errorKey(answer), "too-large") }
        XCTAssertEqual(fixture.requests.count, 1)  // nur die gültige Anfrage von oben, die Übergröße zählt nicht
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), ServerFixture.okData)

        // Genau 4096 Bytes inklusive "\n" sind erlaubt.
        let core = "{\"v\":1}"
        let exact = Data((core + String(repeating: " ", count: 4096 - core.utf8.count - 1) + "\n").utf8)
        XCTAssertEqual(exact.count, 4096)
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: exact), ServerFixture.okData)
        XCTAssertEqual(fixture.requests, [QueryRequest(), QueryRequest(), QueryRequest()])  // drei gültige Anfragen
    }

    func testSinceFollowsInjectedClock() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let fixture = ServerFixture()
        let server = makeServer(path: path, fixture: fixture)
        XCTAssertEqual(server.start(), .serving)
        // Feste Uhr 1800000000: bis now + 5 gilt, danach bad-since. Nur mit der eingespeisten Uhr richtig,
        // nicht mit der echten (die liegt vor 2027 bzw. später ganz woanders).
        for since in [1_800_000_004, 1_800_000_005] {
            let send = Data("{\"v\":1,\"since\":\(since)}\n".utf8)
            XCTAssertEqual(QueryTestSockets.exchange(path: path, send: send), ServerFixture.okData, "since \(since)")
        }
        let tooFar = Data("{\"v\":1,\"since\":1800000006}\n".utf8)
        XCTAssertEqual(errorKey(QueryTestSockets.exchange(path: path, send: tooFar)), "bad-since")
        XCTAssertEqual(fixture.requests, [QueryRequest(agents: false, since: 1_800_000_004),
                                          QueryRequest(agents: false, since: 1_800_000_005)])
    }

    func testForeignPeerRejected() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let fixture = ServerFixture()
        let server = makeServer(path: path, fixture: fixture)
        XCTAssertEqual(server.start(), .serving)
        fixture.peer = getuid() + 1
        var started = Date()
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), Data())
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        // Auch eine kaputte Anfrage bekommt von einem fremden Peer keine Antwort (keine not-json-Antwort).
        started = Date()
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: Data("hello\n".utf8)), Data())
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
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
        var started = Date()
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), Data())
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        started = Date()
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: Data("hello\n".utf8)), Data())
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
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

    func testSeveralSilentClientsDelayIsBounded() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .serving)
        // Der Server bedient nacheinander, je Verbindung höchstens 2 s: 3 stumme Clients kosten höchstens ~6 s.
        var silent: [Int32] = []
        defer { silent.forEach { close($0) } }
        for _ in 0..<3 { silent.append(try XCTUnwrap(QueryTestSockets.connectOnly(path: path))) }
        let started = Date()
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid, timeout: 9),
                       ServerFixture.okData)
        XCTAssertLessThanOrEqual(Date().timeIntervalSince(started), 8)
    }

    func testStopWithOpenConnections() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let server = makeServer(path: path, fixture: ServerFixture())
        XCTAssertEqual(server.start(), .serving)
        let silent = try XCTUnwrap(QueryTestSockets.connectOnly(path: path))
        defer { close(silent) }
        // Tropfend: ein halbes Anfrage-Stück, nie ein "\n".
        let partial = try XCTUnwrap(QueryTestSockets.connectOnly(path: path))
        defer { close(partial) }
        XCTAssertEqual(write(partial, "{\"v\":", 5), 5)
        usleep(100_000)
        let started = Date()
        server.stop()
        XCTAssertLessThanOrEqual(Date().timeIntervalSince(started), 3)
        XCTAssertTrue(sawEnd(silent, within: 1), "stumme Verbindung blieb nach stop() offen")
        XCTAssertTrue(sawEnd(partial, within: 1), "halbe Anfrage blieb nach stop() offen")
        XCTAssertNil(socketStat(path))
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
        // Ohne den Schutz des Servers (SO_NOSIGPIPE) würde SIGPIPE den Testprozess beenden.
        let previous = signal(SIGPIPE, SIG_DFL)
        defer { signal(SIGPIPE, previous) }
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

    func testOversizedResponseClosesConnection() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let fixture = ServerFixture()
        fixture.response = Data(repeating: 0x78, count: QueryLimits.maxResponseBytes + 1)
        let server = makeServer(path: path, fixture: fixture)
        XCTAssertEqual(server.start(), .serving)
        let client = try XCTUnwrap(QueryTestSockets.connectOnly(path: path))
        defer { close(client) }
        let sent = QueryServerTests.valid
        XCTAssertEqual(sent.withUnsafeBytes { write(client, $0.baseAddress!, $0.count) }, sent.count)
        // Keine Daten, nur Ende der Verbindung, deutlich vor der Serverfrist.
        var received = 0
        var ended = false
        let started = Date()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while Date().timeIntervalSince(started) < 1 {
            var item = pollfd(fd: client, events: Int16(POLLIN), revents: 0)
            let ready = poll(&item, 1, 100)
            if ready < 0 && errno != EINTR { ended = true; break }
            if ready <= 0 { continue }
            let count = read(client, &buffer, buffer.count)
            if count > 0 { received += count; continue }
            if count == 0 || (errno != EINTR && errno != EAGAIN) { ended = true; break }
        }
        XCTAssertEqual(received, 0)
        XCTAssertTrue(ended)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)

        fixture.response = ServerFixture.okData
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), ServerFixture.okData)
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
        // Bei laufendem Server hält nur der Listener einen Deskriptor mehr (vorher + 1); Verbindungen sind zu.
        let running = Date().addingTimeInterval(2)
        var during = QueryTestSockets.openDescriptorCount()
        while during != before + 1 && Date() < running {
            usleep(50_000)
            during = QueryTestSockets.openDescriptorCount()
        }
        XCTAssertEqual(during, before + 1)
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

        // Symlink auf einen verwaisten Socket: nicht verfolgen, nichts löschen.
        let orphan = dir + "/orphan.sock"
        try QueryTestSockets.bindWithoutListen(path: orphan)
        let toOrphan = dir + "/to-orphan.sock"
        XCTAssertEqual(symlink(orphan, toOrphan), 0)
        let second = makeServer(path: toOrphan, fixture: ServerFixture())
        XCTAssertEqual(second.start(), .pathOccupied)
        XCTAssertEqual(try XCTUnwrap(socketStat(toOrphan)).st_mode & S_IFMT, S_IFLNK)
        XCTAssertEqual(try XCTUnwrap(socketStat(orphan)).st_mode & S_IFMT, S_IFSOCK)

        // Symlink auf einen laufenden Server: ebenfalls .pathOccupied (kein "anderer Server läuft"), Dienst bleibt.
        let livePath = dir + "/live.sock"
        let live = makeServer(path: livePath, fixture: ServerFixture())
        XCTAssertEqual(live.start(), .serving)
        let toLive = dir + "/to-live.sock"
        XCTAssertEqual(symlink(livePath, toLive), 0)
        let third = makeServer(path: toLive, fixture: ServerFixture())
        XCTAssertEqual(third.start(), .pathOccupied)
        XCTAssertEqual(try XCTUnwrap(socketStat(toLive)).st_mode & S_IFMT, S_IFLNK)
        XCTAssertEqual(try XCTUnwrap(socketStat(livePath)).st_mode & S_IFMT, S_IFSOCK)
        XCTAssertEqual(QueryTestSockets.exchange(path: livePath, send: QueryServerTests.valid), ServerFixture.okData)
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
        // Der abgewiesene Server darf beim Beenden nichts löschen: A läuft weiter, die Datei ist da.
        serverB.stop()
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), ServerFixture.okData)
        XCTAssertEqual(try XCTUnwrap(socketStat(path)).st_mode & S_IFMT, S_IFSOCK)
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

    func testDirectoryWithExtendedACLIsUnsafe() throws {
        let dir = try makeShortSocketDirectory()
        let plain = dir + "/plain"
        XCTAssertEqual(mkdir(plain, 0o700), 0)
        let ok = makeServer(path: plain + "/s.sock", fixture: ServerFixture())
        XCTAssertEqual(ok.start(), .serving)

        let withACL = dir + "/acl"
        XCTAssertEqual(mkdir(withACL, 0o700), 0)
        let chmodACL = Process()
        chmodACL.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmodACL.arguments = ["+a", "everyone allow add_file", withACL]
        chmodACL.standardError = FileHandle.nullDevice
        do { try chmodACL.run() } catch { throw XCTSkip("chmod +a nicht startbar: \(error)") }
        chmodACL.waitUntilExit()
        guard chmodACL.terminationStatus == 0 else { throw XCTSkip("chmod +a im Testumfeld nicht möglich") }
        let server = makeServer(path: withACL + "/s.sock", fixture: ServerFixture())
        XCTAssertEqual(server.start(), .unsafeDirectory)
        XCTAssertNil(socketStat(withACL + "/s.sock"))
    }

    func testDirectoryModeRule() throws {
        let dir = try makeShortSocketDirectory()
        // Regel: Der Ordner gehört dem Nutzer und ist weder gruppen- noch welt-schreibbar (mode & 0o022 == 0).
        // 0755 ist der übliche Zustand von ~/Library/Application Support/Headroom/.
        for mode in [mode_t(0o700), mode_t(0o755)] {
            let folder = dir + "/ok" + String(mode, radix: 8)
            XCTAssertEqual(mkdir(folder, 0o700), 0)
            XCTAssertEqual(chmod(folder, mode), 0)
            let server = makeServer(path: folder + "/s.sock", fixture: ServerFixture())
            XCTAssertEqual(server.start(), .serving, "mode \(String(mode, radix: 8))")
            XCTAssertEqual(try XCTUnwrap(socketStat(folder + "/s.sock")).st_mode & 0o777, 0o600)
        }
        for mode in [mode_t(0o770), mode_t(0o775), mode_t(0o777), mode_t(0o720), mode_t(0o702)] {
            let folder = dir + "/bad" + String(mode, radix: 8)
            XCTAssertEqual(mkdir(folder, 0o700), 0)
            XCTAssertEqual(chmod(folder, mode), 0)
            let server = makeServer(path: folder + "/s.sock", fixture: ServerFixture())
            XCTAssertEqual(server.start(), .unsafeDirectory, "mode \(String(mode, radix: 8))")
            XCTAssertNil(socketStat(folder + "/s.sock"))
        }
        // Fehlender Ordner unter einem 0755-Elternordner: wird mit 0700 angelegt.
        let parent = dir + "/parent"
        XCTAssertEqual(mkdir(parent, 0o700), 0)
        XCTAssertEqual(chmod(parent, 0o755), 0)
        let created = makeServer(path: parent + "/Headroom/s.sock", fixture: ServerFixture())
        XCTAssertEqual(created.start(), .serving)
        XCTAssertEqual(try XCTUnwrap(socketStat(parent + "/Headroom")).st_mode & 0o777, 0o700)
    }

    func testForeignOwnerIsRefused() throws {
        let dir = try makeShortSocketDirectory()
        let other = getuid() + 1
        // Ein verwaister Socket am Pfad gehört uns, nicht dem "eigenen Nutzer" dieses Servers: nichts anfassen.
        let path = dir + "/s.sock"
        try QueryTestSockets.bindWithoutListen(path: path)
        let before = try XCTUnwrap(socketStat(path))
        let server = makeServer(path: path, fixture: ServerFixture(), ownUID: other)
        XCTAssertNotEqual(server.start(), .serving)
        let after = try XCTUnwrap(socketStat(path))
        XCTAssertEqual(after.st_mode & S_IFMT, S_IFSOCK)
        XCTAssertEqual(after.st_ino, before.st_ino)

        // Ein Ordner, der einem anderen Nutzer gehört, ist unsicher.
        let folder = dir + "/mine"
        XCTAssertEqual(mkdir(folder, 0o700), 0)
        let second = makeServer(path: folder + "/s.sock", fixture: ServerFixture(), ownUID: other)
        XCTAssertEqual(second.start(), .unsafeDirectory)
        XCTAssertNil(socketStat(folder + "/s.sock"))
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

        // Ein fremder Socket am Pfad (anderer Inode) bleibt ebenfalls liegen.
        XCTAssertEqual(unlink(path), 0)
        XCTAssertEqual(server.start(), .serving)
        XCTAssertEqual(unlink(path), 0)
        try QueryTestSockets.bindWithoutListen(path: path)
        let foreign = try XCTUnwrap(socketStat(path))
        server.stop()
        let after = try XCTUnwrap(socketStat(path))
        XCTAssertEqual(after.st_mode & S_IFMT, S_IFSOCK)
        XCTAssertEqual(after.st_ino, foreign.st_ino)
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

    func testRealPeerUID() throws {
        var fds: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        defer {
            if fds[0] >= 0 { close(fds[0]) }
            if fds[1] >= 0 { close(fds[1]) }
        }
        XCTAssertEqual(QueryServer.peerUID(of: fds[0]), getuid())
        XCTAssertNil(QueryServer.peerUID(of: -1))

        // Kein Ersatz "fd >= 0 → eigener Nutzer": Pipe, unverbundener Socket und reguläre Datei haben keinen Peer.
        var pipeFDs: [Int32] = [-1, -1]
        XCTAssertEqual(pipe(&pipeFDs), 0)
        defer {
            if pipeFDs[0] >= 0 { close(pipeFDs[0]) }
            if pipeFDs[1] >= 0 { close(pipeFDs[1]) }
        }
        XCTAssertNil(QueryServer.peerUID(of: pipeFDs[0]))
        XCTAssertNil(QueryServer.peerUID(of: pipeFDs[1]))

        let lonely = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(lonely, 0)
        defer { if lonely >= 0 { close(lonely) } }
        XCTAssertNil(QueryServer.peerUID(of: lonely))

        let file = open(try makeShortSocketDirectory() + "/plain", O_CREAT | O_RDWR, 0o600)
        XCTAssertGreaterThanOrEqual(file, 0)
        defer { if file >= 0 { close(file) } }
        XCTAssertNil(QueryServer.peerUID(of: file))
    }

    func testRealPeerUIDServerAnswers() throws {
        let dir = try makeShortSocketDirectory()
        let path = dir + "/s.sock"
        let server = makeServer(path: path, fixture: ServerFixture(), realPeer: true)
        XCTAssertEqual(server.start(), .serving)
        XCTAssertEqual(QueryTestSockets.exchange(path: path, send: QueryServerTests.valid), ServerFixture.okData)
    }
}
