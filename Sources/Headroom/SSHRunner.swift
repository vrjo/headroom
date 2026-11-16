import Foundation
import Darwin
import HeadroomQueryCore

struct SSHInvocation: Equatable {
    let executable: URL
    let arguments: [String]
    let environment: [String: String]
}

struct TransportResult: Equatable {
    var exitCode: Int32?
    var stdout: Data
    var truncated: Bool
    var timedOut: Bool
}

final class TransportHandle {
    /// Einhängepunkt für den Läufer (K3) und den Fake-Transport der Tests: `cancel()` ruft ihn auf.
    private let onCancel: (() -> Void)?

    init(onCancel: (() -> Void)? = nil) { self.onCancel = onCancel }

    func cancel() { onCancel?() }
}

protocol RemoteTransport: AnyObject {
    func run(_ invocation: SSHInvocation, timeout: TimeInterval,
             completion: @escaping (TransportResult) -> Void) -> TransportHandle
}

enum SSHCommand {
    static let executable = URL(fileURLWithPath: "/usr/bin/ssh")
    static let controlPathOption = "ControlPath=~/.ssh/hr-%C"

    static func connectionReuse(home: String) -> Bool {
        return home.utf8.count <= 103 - 9 - 40 - 17
    }

    static func remoteCommand(path: String, agents: Bool) -> String? {
        guard RemoteHostList.isValidRemotePath(path) else { return nil }
        return "'" + path + "'" + (agents ? " --agents" : "")
    }

    static func query(alias: String, remotePath: String, agents: Bool, home: String,
                      environment: [String: String]) -> SSHInvocation? {
        guard RemoteHostList.isValidAlias(alias),
              let command = remoteCommand(path: remotePath, agents: agents) else { return nil }
        var arguments = ["-T"]
        let options = ["BatchMode=yes", "ConnectTimeout=3", "ServerAliveInterval=2", "ServerAliveCountMax=2",
                       "StrictHostKeyChecking=yes", "UpdateHostKeys=no", "LogLevel=ERROR", "ClearAllForwardings=yes",
                       "ForwardAgent=no", "ForwardX11=no", "PermitLocalCommand=no", "RequestTTY=no"]
        for option in options { arguments += ["-o", option] }
        if connectionReuse(home: home) {
            arguments += ["-o", "ControlMaster=auto", "-o", "ControlPersist=10m", "-o", controlPathOption]
        } else {
            arguments += ["-o", "ControlMaster=no", "-o", "ControlPath=none"]
        }
        arguments += ["--", alias, command]
        return SSHInvocation(executable: executable, arguments: arguments,
                             environment: childEnvironment(parent: environment, home: home))
    }

    static func exitMaster(alias: String, home: String, environment: [String: String]) -> SSHInvocation? {
        guard RemoteHostList.isValidAlias(alias), connectionReuse(home: home) else { return nil }
        return SSHInvocation(executable: executable,
                             arguments: ["-o", "BatchMode=yes", "-o", controlPathOption, "-O", "exit", "--", alias],
                             environment: childEnvironment(parent: environment, home: home))
    }

    static func childEnvironment(parent: [String: String], home: String) -> [String: String] {
        var result = ["PATH": "/usr/bin:/bin", "HOME": home, "LANG": "C"]
        result["SSH_AUTH_SOCK"] = parent["SSH_AUTH_SOCK"]
        return result
    }
}

final class SSHRunner: RemoteTransport {
    private let killGrace: TimeInterval
    private let signal: (pid_t, Int32) -> Int32

    init(killGrace: TimeInterval = 1,
         signal: @escaping (pid_t, Int32) -> Int32 = { Darwin.kill($0, $1) }) {
        self.killGrace = killGrace.isNaN ? 0 : min(max(killGrace, 0), 3600)
        self.signal = signal
    }

    func run(_ invocation: SSHInvocation, timeout: TimeInterval,
             completion: @escaping (TransportResult) -> Void) -> TransportHandle {
        let state = Execution(killGrace: killGrace, signal: signal, completion: completion)
        state.start(invocation, timeout: timeout)
        return TransportHandle(onCancel: { state.cancel(timedOut: false) })
    }

    private final class Execution {
        private let lock = NSLock()
        private let process = Process()
        private let killGrace: TimeInterval
        private let signal: (pid_t, Int32) -> Int32
        private var completion: ((TransportResult) -> Void)?
        private var reaped = false
        private var completed = false
        private var stopping = false
        private var stopReading = false
        private var readersFinished = 0
        private var result = TransportResult(exitCode: nil, stdout: Data(), truncated: false, timedOut: false)

        init(killGrace: TimeInterval, signal: @escaping (pid_t, Int32) -> Int32,
             completion: @escaping (TransportResult) -> Void) {
            self.killGrace = killGrace
            self.signal = signal
            self.completion = completion
        }

        func start(_ invocation: SSHInvocation, timeout: TimeInterval) {
            let output = Pipe()
            let errors = Pipe()
            process.executableURL = invocation.executable
            process.arguments = invocation.arguments
            // Auch leere Testumgebungen bleiben leer; Foundation darf nichts vom Vater erben.
            process.environment = invocation.environment
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = errors
            process.terminationHandler = { [self] child in
                lock.lock()
                reaped = true
                result.exitCode = child.terminationReason == .exit ? child.terminationStatus : nil
                lock.unlock()
                child.terminationHandler = nil
                finishIfReady()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.stopReaders()
                }
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                try? output.fileHandleForWriting.close()
                try? errors.fileHandleForWriting.close()
                try? output.fileHandleForReading.close()
                try? errors.fileHandleForReading.close()
                lock.lock()
                reaped = true
                readersFinished = 2
                lock.unlock()
                finishIfReady()
                return
            }
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
            DispatchQueue.global(qos: .utility).async { self.read(output.fileHandleForReading, stdout: true) }
            DispatchQueue.global(qos: .utility).async { self.read(errors.fileHandleForReading, stdout: false) }
            let bounded = timeout.isNaN ? 0 : min(max(timeout, 0), 3600)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + bounded) { [weak self] in
                self?.cancel(timedOut: true)
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + bounded + killGrace) { [weak self] in
                self?.stopReaders()
            }
        }

        func cancel(timedOut: Bool) {
            lock.lock()
            guard !reaped, !stopping else { lock.unlock(); return }
            stopping = true
            result.timedOut = timedOut
            _ = signal(process.processIdentifier, SIGTERM)
            lock.unlock()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + killGrace) { [weak self] in
                guard let self = self else { return }
                self.lock.lock()
                if !self.reaped { _ = self.signal(self.process.processIdentifier, SIGKILL) }
                self.stopReading = true
                self.lock.unlock()
                self.finishIfReady()
            }
        }

        private func stopReaders() {
            lock.lock()
            stopReading = true
            lock.unlock()
            finishIfReady()
        }

        private func read(_ handle: FileHandle, stdout: Bool) {
            // Ausschließlich dieser Lesefaden schließt seinen Deskriptor, auch beim Enkel-Pipe-Fall.
            defer {
                try? handle.close()
                lock.lock()
                readersFinished += 1
                lock.unlock()
                finishIfReady()
            }
            var buffer = [UInt8](repeating: 0, count: 16384)
            var retainedError = Data()
            while true {
                lock.lock()
                let stop = stopReading
                lock.unlock()
                if stop { return }
                var item = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
                let ready = poll(&item, 1, 100)
                if ready < 0 {
                    if errno == EINTR { continue }
                    return
                }
                if ready == 0 { continue }
                if item.revents & Int16(POLLNVAL) != 0 { return }
                let count = Darwin.read(handle.fileDescriptor, &buffer, buffer.count)
                if count < 0 {
                    if errno == EINTR { continue }
                    return
                }
                if count == 0 { return }
                if stdout {
                    lock.lock()
                    let remaining = QueryLimits.maxResponseBytes + 1 - result.stdout.count
                    result.stdout.append(buffer, count: min(count, remaining))
                    let overflow = result.stdout.count > QueryLimits.maxResponseBytes
                    if overflow { result.truncated = true }
                    lock.unlock()
                    if overflow {
                        cancel(timedOut: false)
                        return
                    }
                } else {
                    // Nur ein begrenzter lokaler Puffer; nichts davon gelangt ins Ergebnis.
                    retainedError.append(buffer, count: min(count, 4096 - retainedError.count))
                }
            }
        }

        private func finishIfReady() {
            lock.lock()
            guard reaped, readersFinished == 2, !completed else { lock.unlock(); return }
            completed = true
            let callback = completion
            completion = nil
            let value = result
            lock.unlock()
            DispatchQueue.global(qos: .utility).async { callback?(value) }
        }
    }
}
