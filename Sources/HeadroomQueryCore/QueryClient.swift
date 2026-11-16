// Client von `headroom-query` (M-C1, K2): ein Unix-Socket, eine Anfrage, eine Antwort auf stdout.
// Alle Grenzen und Exit-Codes stehen hier, damit sie ohne Prozess testbar sind. Kein Netzwerk, kein Process.
import Foundation

public enum QueryClient {
    public struct Outcome: Equatable {
        public var stdout: Data
        public var stderr: String
        public var exitCode: Int32
        public init(stdout: Data, stderr: String, exitCode: Int32) {
            self.stdout = stdout
            self.stderr = stderr
            self.exitCode = exitCode
        }
    }

    static let usageText = "usage: headroom-query [--agents] [--since <unix seconds>]"

    /// Argumente ohne argv[0]. nil = Aufruf falsch.
    public static func parseArguments(_ arguments: [String]) -> QueryRequest? {
        var request = QueryRequest()
        var sawAgents = false
        var sawSince = false
        var index = 0
        while index < arguments.count {
            switch arguments[index] {
            case "--agents":
                if sawAgents { return nil }
                sawAgents = true
                request.agents = true
                index += 1
            case "--since":
                if sawSince || index + 1 >= arguments.count { return nil }
                guard let seconds = seconds(arguments[index + 1]) else { return nil }
                sawSince = true
                request.since = seconds
                index += 2
            default:
                return nil
            }
        }
        return request
    }

    /// 1–12 ASCII-Ziffern, kein Vorzeichen, keine Unicode-Ziffern.
    private static func seconds(_ text: String) -> Int64? {
        let bytes = Array(text.utf8)
        guard (1...12).contains(bytes.count), bytes.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
        return Int64(text)
    }

    /// UID des Gegenübers eines verbundenen Unix-Sockets (`getpeereid`); nil bei Fehler.
    public static func peerUID(of descriptor: Int32) -> uid_t? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        return getpeereid(descriptor, &uid, &gid) == 0 ? uid : nil
    }

    /// `peerUID` ist nur für Tests austauschbar (eine fremde UID ist ohne root nicht herzustellen).
    public static func run(arguments: [String], socketPath: String,
                           timeout: TimeInterval = QueryLimits.clientTimeout,
                           peerUID: (Int32) -> uid_t? = QueryClient.peerUID(of:)) -> Outcome {
        guard let request = parseArguments(arguments) else {
            return fail(QueryExit.usage, usageText)
        }
        let clock = Deadline(timeout)

        // lstat statt stat: ein Symlink am Pfad wird nie verfolgt. Fehlt die Datei, läuft Headroom nicht;
        // jeder andere Fehler (Rechte, Pfad kaputt) ist ein Fehler, kein "läuft nicht".
        var info = stat()
        guard lstat(socketPath, &info) == 0 else {
            if errno == ENOENT { return fail(QueryExit.notRunning, "headroom-query: Headroom is not running or busy") }
            return fail(QueryExit.failed, "headroom-query: cannot access the socket")
        }
        guard (info.st_mode & S_IFMT) == S_IFSOCK, info.st_uid == getuid() else {
            return fail(QueryExit.failed, "headroom-query: the path is not a socket of this user")
        }
        guard socketPath.utf8.count <= QueryLimits.maxPathBytes else {
            return fail(QueryExit.failed, "headroom-query: socket path too long")
        }

        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return fail(QueryExit.failed, "headroom-query: cannot create a socket") }
        defer { close(descriptor) }

        // SO_NOSIGPIPE: ein weggelaufener Server soll einen Fehler liefern, nicht SIGPIPE.
        var on: Int32 = 1
        guard setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            return fail(QueryExit.failed, "headroom-query: cannot configure the socket")
        }

        // Frist für Senden/Empfangen = Restzeit. Nur einmal vorab: nach shutdown/Schließen durch die Gegenseite
        // lehnt macOS setsockopt ab (EINVAL), darum prüft der Lesepfad die Frist selbst mit poll.
        guard arm(descriptor, clock) else { return fail(QueryExit.failed, "headroom-query: timed out") }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let pathBytes = Array(socketPath.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { target in
            for (offset, byte) in pathBytes.enumerated() { target[offset] = byte }
        }
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            if errno == ENOENT || errno == ECONNREFUSED {
                return fail(QueryExit.notRunning, "headroom-query: Headroom is not running or busy")
            }
            return fail(QueryExit.failed, "headroom-query: cannot connect to Headroom")
        }

        // Auch nach dem Verbinden: nur ein Server desselben Benutzers bekommt eine Anfrage (nichts wird geloggt).
        guard peerUID(descriptor) == getuid() else {
            return fail(QueryExit.failed, "headroom-query: the server is not of this user")
        }

        guard write(all: request.encoded(), to: descriptor, clock: clock) else {
            return fail(QueryExit.failed, "headroom-query: could not send the request")
        }
        shutdown(descriptor, SHUT_WR)

        guard let answer = readAnswer(from: descriptor, clock: clock) else {
            return fail(QueryExit.failed, "headroom-query: no valid answer from Headroom")
        }
        guard !answer.isEmpty,
              let parsed = try? JSONSerialization.jsonObject(with: answer, options: []),
              let object = parsed as? [String: Any] else {
            return fail(QueryExit.failed, "headroom-query: the answer is not a JSON object")
        }
        // Eine Fehlerantwort des Servers geht unverändert auf stdout, der Exit-Code sagt: Fehler.
        if object["error"] != nil { return Outcome(stdout: answer, stderr: "", exitCode: QueryExit.failed) }
        return Outcome(stdout: answer, stderr: "", exitCode: QueryExit.ok)
    }

    private static func fail(_ code: Int32, _ message: String) -> Outcome {
        return Outcome(stdout: Data(), stderr: message, exitCode: code)
    }

    /// Gesamtfrist über alle Schritte, auf der monotonen Uhr (eine Systemuhr-Änderung verlängert sie nicht).
    private struct Deadline {
        let end: TimeInterval
        init(_ timeout: TimeInterval) {
            // Begrenzt (und NaN = 0), damit `Int(bounded)` in `arm` nie überläuft.
            end = ProcessInfo.processInfo.systemUptime + (timeout.isNaN ? 0 : min(max(timeout, 0), 3600))
        }
        var remaining: TimeInterval { return end - ProcessInfo.processInfo.systemUptime }
    }

    /// Setzt Sende- und Empfangsfrist (SO_SNDTIMEO/SO_RCVTIMEO) auf die Restzeit; false, wenn sie abgelaufen ist.
    private static func arm(_ descriptor: Int32, _ clock: Deadline) -> Bool {
        let left = clock.remaining
        guard left > 0 else { return false }
        // Nullzeit hieße "unbegrenzt": mindestens eine Millisekunde.
        let bounded = max(left, 0.001)
        var interval = timeval(tv_sec: Int(bounded), tv_usec: Int32((bounded - Double(Int(bounded))) * 1_000_000))
        let size = socklen_t(MemoryLayout<timeval>.size)
        return setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &interval, size) == 0
            && setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &interval, size) == 0
    }

    private static func write(all data: Data, to descriptor: Int32, clock: Deadline) -> Bool {
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            guard clock.remaining > 0 else { return false }
            let count = bytes.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress! + offset, bytes.count - offset) }
            if count < 0 {
                if errno == EINTR { continue }
                return false
            }
            offset += count
        }
        return true
    }

    /// Liest bis EOF, höchstens `maxResponseBytes + 1` Bytes (Vorbild `SessionDirectory.read(pid:)`).
    /// nil bei Fehler, Zeitüberschreitung oder zu großer Antwort.
    private static func readAnswer(from descriptor: Int32, clock: Deadline) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16384)
        while data.count <= QueryLimits.maxResponseBytes {
            // Uhr vor jeder Runde; poll begrenzt das Warten auf die Restzeit, danach blockiert read nicht mehr.
            let left = clock.remaining
            guard left > 0 else { return nil }
            var item = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&item, 1, Int32(min(left * 1000 + 1, 60_000)))
            if ready < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if ready == 0 { continue }
            let count = Darwin.read(descriptor, &buffer, min(buffer.count, QueryLimits.maxResponseBytes + 1 - data.count))
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if count == 0 { break }
            data.append(buffer, count: count)
        }
        guard data.count <= QueryLimits.maxResponseBytes else { return nil }
        return data
    }
}
