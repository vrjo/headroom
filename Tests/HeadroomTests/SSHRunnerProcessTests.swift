import XCTest
import Darwin
import HeadroomQueryCore
@testable import Headroom

private final class ProcessProbe {
    private let lock = NSLock()
    private var signals: [(pid_t, Int32)] = []
    private var results: [TransportResult] = []
    private var runReturned = false
    private var completionBeforeReturn = false
    var completedBeforeReturn: Bool { lock.lock(); defer { lock.unlock() }; return completionBeforeReturn }
    func markRunReturned() { lock.lock(); runReturned = true; lock.unlock() }
    func recordDuringRun(_ result: TransportResult) {
        lock.lock()
        if runReturned == false { completionBeforeReturn = true }
        results.append(result)
        lock.unlock()
    }
    var sent: [(pid_t, Int32)] { lock.lock(); defer { lock.unlock() }; return signals }
    var received: [TransportResult] { lock.lock(); defer { lock.unlock() }; return results }
    func signal(_ pid: pid_t, _ number: Int32) -> Int32 {
        lock.lock(); signals.append((pid, number)); lock.unlock()
        return Darwin.kill(pid, number)
    }
    func record(_ result: TransportResult) {
        lock.lock(); results.append(result); lock.unlock()
    }
}

final class SSHRunnerProcessTests: XCTestCase {
    private var runners: [SSHRunner] = []
    // Abbruch beim ersten fehlenden Sollwert: genau ein roter Befund je Gerüst-Test.
    private func require(_ condition: Bool, _ message: String,
                         file: StaticString = #filePath, line: UInt = #line) throws {
        _ = try XCTUnwrap(condition ? true : nil, message, file: file, line: line)
    }

    private func run(_ script: String, timeout: TimeInterval = 1,
                     executable: String = "/bin/sh", probe: ProcessProbe = ProcessProbe()) throws -> TransportResult {
        let done = expectation(description: "Prozess abgeschlossen")
        done.assertForOverFulfill = false
        let runner = SSHRunner(killGrace: 0.5, signal: probe.signal)
        runners.append(runner)
        let invocation = SSHInvocation(executable: URL(fileURLWithPath: executable),
                                       arguments: ["-c", script], environment: [:])
        let handle = runner.run(invocation, timeout: timeout) { result in
            probe.record(result)
            done.fulfill()
        }
        // Auch bei einer späteren Regression nicht unbegrenzt auf einen Kindprozess warten.
        addTeardownBlock { handle.cancel() }
        try require(XCTWaiter.wait(for: [done], timeout: 6) == .completed, "Abschluss innerhalb der Erwartungsfrist")
        return try XCTUnwrap(probe.received.first, "Prozessergebnis fehlt")
    }

    private func after(_ delay: TimeInterval, _ body: @escaping () -> Void) throws {
        let done = expectation(description: "Nachkontrolle")
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { body(); done.fulfill() }
        try require(XCTWaiter.wait(for: [done], timeout: 6) == .completed, "Nachkontrolle abgeschlossen")
    }

    func testHangingProcessIsReaped() throws {
        let probe = ProcessProbe()
        let result = try run("exec /bin/sleep 30", probe: probe)
        try require(result.timedOut, "Frist muss den laufenden Prozess beenden")
        let pid = try XCTUnwrap(probe.sent.first?.0, "Signal-PID fehlt")
        try after(2) {}
        errno = 0
        try require(Darwin.kill(pid, 0) == -1 && errno == ESRCH, "Prozess muss eingesammelt sein")
        try require(result.exitCode == nil, "Signalende hat keinen Exit-Code")
    }

    func testIgnoresTermGetsKill() throws {
        let probe = ProcessProbe()
        let result = try run("trap '' TERM; while :; do :; done", probe: probe)
        try require(result.timedOut, "Frist muss greifen")
        try require(probe.sent.contains { $0.1 == SIGTERM }, "SIGTERM fehlt")
        try require(probe.sent.contains { $0.1 == SIGKILL }, "SIGKILL fehlt")
        let pid = try XCTUnwrap(probe.sent.first?.0)
        errno = 0
        try require(Darwin.kill(pid, 0) == -1 && errno == ESRCH, "Prozess muss eingesammelt sein")
        try require(result.exitCode == nil, "Signalende hat keinen Exit-Code")
    }

    func testStderrFloodDoesNotBlock() throws {
        let start = Date()
        let result = try run("/bin/dd if=/dev/zero bs=1024 count=1024 1>&2 2>/dev/null; echo '{\"v\":1}'")
        try require(result.exitCode == 0, "Prozess muss erfolgreich enden")
        try require(result.stdout == Data("{\"v\":1}\n".utf8), "stdout muss vollständig und unvermischt sein")
        try require(!result.timedOut && !result.truncated, "Keine Frist- oder Größenverletzung")
        try require(Date().timeIntervalSince(start) < 3, "stderr darf nicht blockieren")
    }

    func testStdoutOverLimit() throws {
        let positive = try run("echo ok")
        try require(positive.exitCode == 0 && positive.stdout == Data("ok\n".utf8) &&
                    positive.truncated == false && positive.timedOut == false,
                    "Positivkontrolle: begrenzte Ausgabe gelingt ohne Abbruch")
        let probe = ProcessProbe()
        let start = Date()
        let result = try run("/bin/dd if=/dev/zero bs=1048576 2>/dev/null", probe: probe)
        let elapsed = Date().timeIntervalSince(start)
        try require(result.truncated, "Größenlimit muss erkannt werden")
        try require(result.timedOut == false, "Größenabbruch ist kein Fristablauf")
        try require(probe.sent.filter { $0.1 == SIGTERM }.count >= 1, "Größenabbruch muss SIGTERM senden")
        try require(result.stdout.count > 0 && result.stdout.count <= QueryLimits.maxResponseBytes + 1,
                    "stdout muss vorhanden und begrenzt sein")
        try require(elapsed < 1, "Überlauf muss vor einer Sekunde enden")
    }

    func testCancelEndsLikeDeadlineWithoutTimedOut() throws {
        let probe = ProcessProbe()
        let runner = SSHRunner(killGrace: 0.5, signal: probe.signal)
        runners.append(runner)
        let done = expectation(description: "Abgebrochener Prozess abgeschlossen")
        done.assertForOverFulfill = false
        let invocation = SSHInvocation(executable: URL(fileURLWithPath: "/bin/sh"),
                                       arguments: ["-c", "/bin/sleep 4 & wait"], environment: [:])
        let handle = runner.run(invocation, timeout: 5) { result in
            probe.record(result)
            done.fulfill()
        }
        addTeardownBlock { handle.cancel() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { handle.cancel() }
        try require(XCTWaiter.wait(for: [done], timeout: 2) == .completed,
                    "Cancel muss vor der Fünf-Sekunden-Frist abschließen")
        try require(probe.received.count == 1, "Cancel schließt genau einmal ab")
        let result = try XCTUnwrap(probe.received.first)
        try require(result.timedOut == false, "Cancel ist kein Fristablauf")
        try require(result.exitCode == nil, "Abbruch hat keinen Exit-Code")
        let pid = try XCTUnwrap(probe.sent.first?.0, "Abbruch muss ein Signal senden")
        errno = 0
        try require(Darwin.kill(pid, 0) == -1 && errno == ESRCH, "Abgebrochener Prozess muss eingesammelt sein")
        try after(0.5) {}
        try require(probe.received.count == 1, "Auch nach Cancel kein zweiter Abschluss")
        let positive = try run("exit 0")
        try require(positive.exitCode == 0 && positive.timedOut == false,
                    "Positivkontrolle: ohne Cancel gelingt regulärer Exit")
    }

    func testDeadlineWakesReadersWhenGrandchildStillHoldsBothPipes() throws {
        let start = Date()
        let result = try run("/bin/sleep 4 & echo ready; wait", timeout: 0.5)
        XCTAssertTrue(result.timedOut)
        XCTAssertNil(result.exitCode)
        XCTAssertEqual(result.stdout, Data("ready\n".utf8))
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func testCompletionNeverSynchronousInRun() throws {
        let probe = ProcessProbe()
        let runner = SSHRunner(killGrace: 0.5, signal: probe.signal)
        runners.append(runner)
        let done = expectation(description: "Asynchroner Prozessabschluss")
        done.assertForOverFulfill = false
        let invocation = SSHInvocation(executable: URL(fileURLWithPath: "/bin/sh"),
                                       arguments: ["-c", "exec /bin/sleep 0.2"], environment: [:])
        let handle = runner.run(invocation, timeout: 5) { result in
            probe.recordDuringRun(result)
            done.fulfill()
        }
        probe.markRunReturned()
        addTeardownBlock { handle.cancel() }
        let completedBeforeReturn = probe.completedBeforeReturn
        try require(XCTWaiter.wait(for: [done], timeout: 2) == .completed,
                    "Positivkontrolle: Completion kommt nach Rückkehr")
        try require(completedBeforeReturn == false, "Completion darf nicht vor Rückkehr von run kommen")
        try after(0.5) {}
        try require(probe.received.count == 1, "Positivkontrolle: genau ein Abschluss")
        try require(probe.received.first?.exitCode == 0, "Positivkontrolle: Prozess erfolgreich beendet")
    }

    func testNoSignalAfterExit() throws {
        let probe = ProcessProbe()
        let result = try run("exit 0", probe: probe)
        try require(result.exitCode == 0, "Positivkontrolle: regulärer Exit")
        try after(2) {}
        try require(probe.sent.isEmpty, "Nach Einsammeln darf kein Signal folgen")
        try require(probe.received.count == 1, "Genau ein Abschluss")
    }

    func testStdinIsDevNull() throws {
        let result = try run("/bin/cat")
        try require(result.exitCode == 0, "EOF muss regulären Exit erlauben")
        try require(result.stdout.isEmpty && !result.timedOut, "stdin muss sofort EOF liefern")
    }

    func testGrandchildHoldingPipeStillCompletes() throws {
        let probe = ProcessProbe()
        let start = Date()
        let result = try run("(/bin/sleep 5 &); echo ok", timeout: 5, probe: probe)
        try require(result.exitCode == 0, "Direkter Kindprozess muss erfolgreich enden")
        try require(Date().timeIntervalSince(start) < 3, "Offene Enkel-Pipe darf Abschluss nicht verzögern")
        try require(result.stdout == Data("ok\n".utf8) && !result.timedOut, "Antwort trotz offener Pipe erhalten")
        try after(1) {}
        try require(probe.received.count == 1, "Genau ein Abschluss")
    }

    func testLaunchFailureCompletesOnce() throws {
        let probe = ProcessProbe()
        let result = try run("", executable: "/nonexistent/headroom-test", probe: probe)
        try require(result.exitCode == nil && !result.timedOut, "Startfehler ohne Exit-Code")
        try after(1) {}
        try require(probe.received.count == 1, "Startfehler genau einmal abschließen")
        let valid = try run("exit 0")
        try require(valid.exitCode == 0, "Positivkontrolle: startbarer Prozess gelingt")
    }

    func testSignalEndIsNil() throws {
        let result = try run("kill -QUIT $$")
        try require(result.exitCode == nil, "Signal ist kein Exit-Code")
        let regular = try run("exit 3")
        try require(regular.exitCode == 3, "Positivkontrolle: regulärer Exit 3 bleibt erhalten")
    }
}
