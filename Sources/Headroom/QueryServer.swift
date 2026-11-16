import Foundation
import HeadroomQueryCore

// Unix-Socket-Server für `headroom-query` (M-C1, K3). Nur AF_UNIX, Datei 0600, nur lesend, nichts wird geloggt.
// Verbindungen werden nacheinander bedient (je höchstens `serverDeadline`); der Server hat keinen Timer und
// hält im Leerlauf nur den Listener und eine DispatchSource. Er fasst `MonitorModel` nie an.
final class QueryServer {
    enum StartResult: Equatable {
        case serving, pathTooLong, unsafeDirectory, pathOccupied, otherServerRunning, failed(Int32)
    }

    static let backlog: Int32 = 16

    /// Zustand eines Laufs. Eigenes Flag je Lauf, damit ein `start()` nach einem abgelaufenen `stop()` einen noch
    /// auslaufenden alten Lauf nicht wieder scharf schaltet. `stopping` liegt hinter dem Lock des Servers.
    private final class Run {
        let semaphore = DispatchSemaphore(value: 0)
        var stopping = false
    }

    private let socketPath: String
    private let ownUID: uid_t
    private let peerUID: (Int32) -> uid_t?
    private let now: () -> Int64
    private let respond: (QueryRequest) -> Data
    private let queue = DispatchQueue(label: "com.headroom.query", qos: .utility)

    // Alles Folgende hinter `lock`.
    private let lock = NSLock()
    private var source: DispatchSourceRead?
    private var run: Run?
    private var identity: (device: dev_t, inode: ino_t)?

    init(socketPath: String,
         ownUID: uid_t = getuid(),
         peerUID: @escaping (Int32) -> uid_t? = QueryServer.peerUID(of:),
         now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970) },
         respond: @escaping (QueryRequest) -> Data) {
        self.socketPath = socketPath
        self.ownUID = ownUID
        self.peerUID = peerUID
        self.now = now
        self.respond = respond
    }

    // MARK: Start

    func start() -> StartResult {
        lock.lock()
        defer { lock.unlock() }
        if source != nil { return .serving }

        guard socketPath.utf8.count <= QueryLimits.maxPathBytes else { return .pathTooLong }

        // Elternordner: gehört dem Nutzer, kein Symlink, nicht gruppen-/welt-schreibbar (0700 und 0755 sind ok).
        // Ein fehlender letzter Ordner wird mit 0700 angelegt; die Großeltern müssen existieren.
        let directory = parentDirectory(of: socketPath)
        var info = stat()
        if lstat(directory, &info) != 0 {
            guard errno == ENOENT else { return .failed(errno) }
            if mkdir(directory, 0o700) != 0 && errno != EEXIST { return .failed(errno) }
            if lstat(directory, &info) != 0 { return .failed(errno) }
        }
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == ownUID, info.st_mode & 0o022 == 0 else {
            return .unsafeDirectory
        }
        // Erweiterte ACL (z. B. "everyone allow add_file") könnte anderen Schreibrechte geben: wie group-/welt-schreibbar.
        if hasExtendedACL(directory) { return .unsafeDirectory }

        // Pfad belegt? Nur ein verwaister eigener Socket wird ersetzt; alles andere (auch ein Symlink) bleibt.
        if lstat(socketPath, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == ownUID else { return .pathOccupied }
            let seen = (device: info.st_dev, inode: info.st_ino)
            // ECONNREFUSED kann unter macOS auch "Warteschlange eines lebenden Servers voll" heißen: zweimal prüfen.
            var outcome = probe()
            if outcome == ECONNREFUSED {
                usleep(100_000)
                outcome = probe()
            }
            if outcome == 0 { return .otherServerRunning }
            guard outcome == ECONNREFUSED else { return .failed(outcome) }
            removeIfOurs(seen)
        } else if errno != ENOENT {
            return .failed(errno)
        }

        // bind, chmod 0600 **vor** listen: bis dahin nimmt die Datei keine Verbindung an.
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        if listener < 0 { return .failed(errno) }
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        var address = QueryServer.address(for: socketPath)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if bound != 0 {
            let code = errno
            close(listener)
            return .failed(code)
        }
        var created = stat()
        var failure: Int32 = 0
        if lstat(socketPath, &created) != 0 {
            failure = errno
        } else if chmod(socketPath, 0o600) != 0 {
            failure = errno
        } else if lstat(socketPath, &created) != 0 {
            failure = errno
        } else if created.st_mode & S_IFMT != S_IFSOCK || created.st_uid != ownUID || created.st_mode & 0o777 != 0o600 {
            failure = EPERM
        }
        let mine = (device: created.st_dev, inode: created.st_ino)
        if failure == 0 && listen(listener, QueryServer.backlog) != 0 { failure = errno }
        if failure == 0 {
            let flags = fcntl(listener, F_GETFL)
            if flags < 0 || fcntl(listener, F_SETFL, flags | O_NONBLOCK) < 0 { failure = errno }
        }
        if failure != 0 {
            close(listener)
            removeIfOurs(mine)
            return .failed(failure)
        }

        let state = Run()
        let reader = DispatchSource.makeReadSource(fileDescriptor: listener, queue: queue)
        reader.setEventHandler { self.acceptPending(listener: listener, run: state) }
        reader.setCancelHandler {
            close(listener)
            state.semaphore.signal()
        }
        source = reader
        run = state
        identity = mine
        reader.resume()
        return .serving
    }

    // MARK: Stop

    func stop() {
        lock.lock()
        guard let reader = source, let state = run else {
            lock.unlock()
            return
        }
        state.stopping = true
        let mine = identity
        source = nil
        run = nil
        identity = nil
        lock.unlock()

        reader.cancel()
        // Begrenzt warten: der Cancel-Handler läuft erst, wenn die Queue die aktuelle Verbindung fertig hat.
        // Ein Zeitablauf ist kein Fehler (der Handler schließt später); Beenden hängt nie an einer Verbindung.
        _ = state.semaphore.wait(timeout: .now() + QueryLimits.serverDeadline + 0.5)
        if let mine = mine { removeIfOurs(mine) }
    }

    static func peerUID(of descriptor: Int32) -> uid_t? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        return getpeereid(descriptor, &uid, &gid) == 0 ? uid : nil
    }

    // MARK: Verbindungen (auf der Server-Queue)

    private func isStopping(_ state: Run) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.stopping
    }

    private func acceptPending(listener: Int32, run state: Run) {
        // Vor jedem accept prüfen: nach stop() keine weitere Verbindung mehr annehmen.
        while !isStopping(state) {
            let connection = accept(listener, nil, nil)
            if connection < 0 {
                switch errno {
                case EINTR, ECONNABORTED: continue
                case EMFILE, ENFILE: usleep(100_000); return   // sonst Dauerfeuer der Source
                default: return                                // EAGAIN: nichts mehr wartend
                }
            }
            serve(connection)
            close(connection)
        }
    }

    private func serve(_ connection: Int32) {
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(QueryLimits.serverDeadline * 1_000_000_000)
        _ = fcntl(connection, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        // Ohne SO_NOSIGPIPE könnte ein weggelaufener Client SIGPIPE auslösen: dann zu, ohne zu schreiben.
        guard setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else { return }
        // accept erbt unter macOS O_NONBLOCK vom lauschenden Socket: ausdrücklich blockierend, Zeitlimits per SO_*TIMEO.
        let flags = fcntl(connection, F_GETFL)
        if flags < 0 || fcntl(connection, F_SETFL, flags & ~O_NONBLOCK) < 0 { return }

        // Fremder oder unbekannter Peer: sofort zu, nichts senden (auch keine Fehlerantwort).
        guard let peer = peerUID(connection), peer == ownUID else { return }

        // Lesen bis "\n", EOF oder maxRequestBytes + 1 Bytes.
        var buffer = [UInt8](repeating: 0, count: QueryLimits.maxRequestBytes + 1)
        var filled = 0
        var lineEnd: Int?
        while lineEnd == nil && filled < buffer.count {
            guard setTimeout(connection, option: SO_RCVTIMEO, deadline: deadline) else { return }
            let count = buffer.withUnsafeMutableBytes { raw in
                read(connection, raw.baseAddress! + filled, raw.count - filled)
            }
            if count < 0 {
                if errno == EINTR { continue }
                return   // auch EAGAIN: Frist abgelaufen
            }
            if count == 0 { break }
            if let index = buffer[filled..<(filled + count)].firstIndex(of: 0x0A) { lineEnd = index }
            filled += count
        }

        // Nur der Teil bis einschließlich zum ersten "\n" geht an parse; Bytes danach werden verworfen.
        let reply: Data
        let used = lineEnd.map { $0 + 1 } ?? filled
        if used > QueryLimits.maxRequestBytes {
            reply = QueryResponse.error(.tooLarge)
        } else {
            switch QueryRequest.parse(Data(buffer[0..<used]), now: now()) {
            case .success(let request): reply = respond(request)
            case .failure(let error): reply = QueryResponse.error(error)
            }
        }
        buffer = []
        // Zu große Antwort: Verbindung ohne Antwort schließen (der Client würde sie ohnehin verwerfen).
        guard reply.count <= QueryLimits.maxResponseBytes else { return }
        write(reply, to: connection, deadline: deadline)
    }

    /// Setzt SO_RCVTIMEO/SO_SNDTIMEO auf die Restzeit; false, wenn sie abgelaufen ist.
    private func setTimeout(_ connection: Int32, option: Int32, deadline: UInt64) -> Bool {
        let current = DispatchTime.now().uptimeNanoseconds
        guard current < deadline else { return false }
        let micros = max(1_000, Int((deadline - current) / 1_000))   // 0 hieße "ohne Limit"
        var value = timeval(tv_sec: micros / 1_000_000, tv_usec: Int32(micros % 1_000_000))
        return setsockopt(connection, SOL_SOCKET, option, &value, socklen_t(MemoryLayout<timeval>.size)) == 0
    }

    /// Schreibt ganz (Teilschreiben werden fortgesetzt); Fehler, EPIPE oder Zeitlimit brechen still ab.
    private func write(_ data: Data, to connection: Int32, deadline: UInt64) {
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                guard setTimeout(connection, option: SO_SNDTIMEO, deadline: deadline) else { return }
                let count = Darwin.write(connection, raw.baseAddress! + offset, raw.count - offset)
                if count < 0 {
                    if errno == EINTR { continue }
                    return
                }
                offset += count
            }
        }
    }

    // MARK: Pfad-Hilfen

    private func hasExtendedACL(_ path: String) -> Bool {
        guard let acl = acl_get_link_np(path, ACL_TYPE_EXTENDED) else { return false }
        acl_free(UnsafeMutableRawPointer(acl))
        return true
    }

    private func parentDirectory(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "." }
        let parent = String(path[path.startIndex..<slash])
        return parent.isEmpty ? "/" : parent
    }

    private static func address(for path: String) -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (index, byte) in bytes.enumerated() { raw[index] = byte }
        }
        return address
    }

    /// Ein Probe-`connect` auf den Pfad: 0 = jemand nimmt an, sonst errno. Der Deskriptor wird immer geschlossen.
    private func probe() -> Int32 {
        let probeSocket = socket(AF_UNIX, SOCK_STREAM, 0)
        if probeSocket < 0 { return errno }
        defer { close(probeSocket) }
        _ = fcntl(probeSocket, F_SETFD, FD_CLOEXEC)
        var address = QueryServer.address(for: socketPath)
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(probeSocket, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return result == 0 ? 0 : errno
    }

    /// Entfernt die Datei am Pfad nur, wenn sie noch dieselbe ist (`st_dev`/`st_ino`), ein Socket und unser Eigen.
    private func removeIfOurs(_ expected: (device: dev_t, inode: ino_t)) {
        var info = stat()
        guard lstat(socketPath, &info) == 0,
              info.st_dev == expected.device, info.st_ino == expected.inode,
              info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == ownUID else { return }
        unlink(socketPath)
    }
}
