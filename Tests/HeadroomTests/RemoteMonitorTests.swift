import AppKit
import XCTest
import HeadroomQueryCore
@testable import Headroom

private final class FakeTransport: RemoteTransport {
    final class Call {
        let invocation: SSHInvocation
        let timeout: TimeInterval
        let completion: (TransportResult) -> Void
        private let lock = NSLock()
        private var cancellations = 0
        var cancelCount: Int { lock.lock(); defer { lock.unlock() }; return cancellations }
        var isExit: Bool { return invocation.arguments.contains("-O") }
        init(_ invocation: SSHInvocation, _ timeout: TimeInterval, _ completion: @escaping (TransportResult) -> Void) {
            self.invocation = invocation
            self.timeout = timeout
            self.completion = completion
        }
        func cancel() { lock.lock(); cancellations += 1; lock.unlock() }
    }
    private(set) var calls: [Call] = []
    var queryResult: TransportResult?
    var answerExits = true
    var queries: [Call] { return calls.filter { !$0.isExit } }
    var exits: [Call] { return calls.filter { $0.isExit } }
    func run(_ invocation: SSHInvocation, timeout: TimeInterval,
             completion: @escaping (TransportResult) -> Void) -> TransportHandle {
        let call = Call(invocation, timeout, completion)
        calls.append(call)
        if call.isExit && answerExits {
            deliver(call, result: TransportResult(exitCode: 0, stdout: Data(), truncated: false, timedOut: false))
        } else if !call.isExit, let result = queryResult {
            deliver(call, result: result)
        }
        return TransportHandle(onCancel: { call.cancel() })
    }
    func deliver(_ call: Call, result: TransportResult, after: (() -> Void)? = nil) {
        DispatchQueue.global().async {
            call.completion(result)
            // Die Hauptfaden-Completion des Monitors steht vor dieser Barriere in der Queue.
            if let after = after { DispatchQueue.main.async(execute: after) }
        }
    }
}

// Private Zentren verhindern Zugriffe auf echte Schlaf-/Sperrereignisse.
private final class FakeNotificationCenter: NotificationCenter, @unchecked Sendable {}

final class RemoteMonitorTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private let workspace = FakeNotificationCenter()
    private let distributed = FakeNotificationCenter()

    private func require(_ condition: Bool, _ message: String,
                         file: StaticString = #filePath, line: UInt = #line) throws {
        _ = try XCTUnwrap(condition ? true : nil, message, file: file, line: line)
    }
    private func make(_ fake: FakeTransport, safe: Bool = true) -> RemoteMonitor {
        let monitor = RemoteMonitor(transport: fake, home: "/Users/test", environment: [:],
                                    sshDirectorySafe: { safe }, workspaceCenter: workspace,
                                    distributedCenter: distributed, clock: { self.now }, startsTimer: false)
        addTeardownBlock { monitor.shutdown() }
        return monitor
    }
    private func activate(_ monitor: RemoteMonitor, hosts: [String] = ["mac"], paths: [String: String] = [:]) {
        monitor.configure(hosts: hosts, paths: paths)
        monitor.setDemand(itemsShown: true, dashboardOpen: false)
    }
    private func snapshot() -> RemoteSnapshot {
        return RemoteSnapshot(host: "mac", receivedAt: t0, clockDiffers: false,
                              system: nil, agents: nil, apps: nil)
    }
    private func validResult(remoteAt: Int64 = 1_800_000_000) -> TransportResult {
        let data = QueryResponse(host: "mac", at: remoteAt, system: nil, agents: [], apps: []).encoded()
        return TransportResult(exitCode: 0, stdout: data, truncated: false, timedOut: false)
    }
    private func succeed() throws -> RemoteHostState {
        let value = snapshot()
        let state = RemoteMonitor.reduce(RemoteHostState(alias: "mac"), .success(value))
        try require(state.status == .ok, "Positivkontrolle: Erfolg setzt ok")
        try require(state.snapshot == value && state.everSucceeded, "Erfolg übernimmt Snapshot und Erfolgsmerker")
        return state
    }
    private func firstQuery(_ fake: FakeTransport) throws -> FakeTransport.Call {
        return try XCTUnwrap(fake.queries.first, "Positivkontrolle: gültiger Host startet Abfrage")
    }

    func testGrayOnlyAfterTwoFailures() throws {
        let good = try succeed()
        let stale = RemoteMonitor.reduce(good, .failure(.unreachable))
        try require(stale.status == .stale && stale.consecutiveFailures == 1, "Erster Fehler ist stale")
        try require(stale.snapshot == good.snapshot && stale.failure == .unreachable && stale.everSucceeded,
                    "Erster Fehler bewahrt letzte Werte")
        let offline = RemoteMonitor.reduce(stale, .failure(.timeout))
        try require(offline.status == .offline && offline.consecutiveFailures == 2, "Zweiter Fehler ist offline")
        try require(offline.snapshot == good.snapshot && offline.failure == .timeout, "Snapshot bleibt erhalten")
    }

    func testSuccessResets() throws {
        var state = RemoteHostState(alias: "mac")
        state.status = .offline
        state.consecutiveFailures = 4
        state.failure = .timeout
        state.reuseOff = true
        let value = snapshot()
        let good = RemoteMonitor.reduce(state, .success(value))
        try require(good.status == .ok, "Erfolg setzt sofort ok")
        try require(good.consecutiveFailures == 0 && good.failure == nil && good.everSucceeded,
                    "Erfolg setzt Fehler zurück")
        try require(good.snapshot == value && good.alias == state.alias && good.reuseOff,
                    "Erfolg übernimmt Snapshot und bewahrt Konfiguration")
    }

    func testCauseMapping() throws {
        _ = try succeed()
        let cases: [(Int32?, Bool, RemoteFailure, String)] = [
            (3, false, .notRunning, "Headroom läuft nicht auf Air"),
            (127, false, .notInstalled, "headroom-query nicht gefunden – Pfad prüfen"),
            (255, false, .unreachable, "Air nicht erreichbar – einmal ssh mac im Terminal ausführen"),
            (0, true, .timeout, "Air hat nicht rechtzeitig geantwortet")
        ]
        for (exit, timedOut, failure, text) in cases {
            let outcome = QueryDecode.outcome(exitCode: exit, timedOut: timedOut, truncated: false,
                                               stdout: Data(), receivedAt: t0)
            try require(outcome == .failure(failure), "Exit-Code muss feste Ursache liefern")
            try require(RemoteMonitor.causeText(failure, alias: "mac", everSucceeded: false) == text,
                        "Ursachentext muss Vertrag entsprechen")
        }
        try require(RemoteMonitor.causeText(.unreachable, alias: "mac", everSucceeded: true) == "Air nicht erreichbar",
                    "Trust-Zusatz entfällt nach Erfolg")
        let remaining: [(RemoteFailure, String)] = [
            (.badResponse, "Antwort von Air konnte nicht gelesen werden"),
            (.badVersion, "Headroom auf Air aktualisieren"),
            (.serverError(.unknown), "Air hat die Anfrage abgelehnt"),
            (.failed, "Abfrage fehlgeschlagen"),
            (.unsafeSSHDirectory, "~/.ssh muss dir gehören und darf für andere nicht schreibbar sein")
        ]
        for (failure, text) in remaining {
            try require(RemoteMonitor.causeText(failure, alias: "mac", everSucceeded: true) == text,
                        "Ursachentext muss Vertrag entsprechen")
        }
    }

    func testOneRunningPerHost() throws {
        let fake = FakeTransport()
        let monitor = make(fake)
        activate(monitor)
        monitor.tick()
        let call = try firstQuery(fake)
        try require(call.timeout == 5, "Abfragefrist ist fünf Sekunden")
        monitor.tick()
        try require(fake.queries.count == 1 && call.cancelCount == 0, "Laufende Abfrage wird weder dupliziert noch abgebrochen")
    }

    func testCadence() throws {
        let fake = FakeTransport()
        let monitor = make(fake)
        monitor.setDemand(itemsShown: true, dashboardOpen: false)
        monitor.tick()
        try require(monitor.interval == nil && fake.calls.isEmpty, "Ohne Hosts bleibt alles ruhig")
        activate(monitor)
        try require(monitor.interval == 15 && !monitor.wantsAgents, "Items verwenden 15 Sekunden ohne Agenten")
        monitor.tick()
        let plain = try firstQuery(fake)
        try require(!plain.invocation.arguments.contains { $0.contains("--agents") }, "Items fragen keine Agenten ab")
        let done = expectation(description: "Erste Abfrage abgeschlossen")
        fake.deliver(plain, result: validResult()) { done.fulfill() }
        try require(XCTWaiter.wait(for: [done], timeout: 2) == .completed, "Transportantwort verarbeitet")
        monitor.setDemand(itemsShown: true, dashboardOpen: true)
        try require(monitor.interval == 5 && monitor.wantsAgents, "Dashboard verwendet fünf Sekunden mit Agenten")
        monitor.tick()
        try require(fake.queries.count == 2, "Dashboard startet nächste Abfrage")
        let full = try XCTUnwrap(fake.queries.last)
        try require(full.invocation.arguments.contains { $0.contains("--agents") }, "Dashboard fragt Agenten ab")
        monitor.setDemand(itemsShown: false, dashboardOpen: false)
        let count = fake.queries.count
        monitor.tick()
        try require(monitor.interval == nil && fake.queries.count == count, "Ohne Nachfrage keine Abfrage")
    }

    func testPinnedCadence() throws {
        let fake = FakeTransport()
        let monitor = make(fake)
        monitor.setDemand(itemsShown: false, dashboardOpen: false, pinned: true)
        try require(monitor.interval == nil, "Ohne Hosts bleibt auch das Board ruhig")
        monitor.configure(hosts: ["mac"], paths: [:])
        try require(RemoteMonitor.pinnedInterval == 15 && monitor.interval == 15 && monitor.wantsAgents,
                    "Board verwendet 15 Sekunden mit Agenten, auch ohne Items")
        monitor.tick()
        let query = try firstQuery(fake)
        try require(query.invocation.arguments.contains { $0.contains("--agents") }, "Board fragt Agenten ab")
        monitor.setDemand(itemsShown: true, dashboardOpen: true, pinned: true)
        try require(monitor.interval == 5 && monitor.wantsAgents, "Dashboard hat Vorrang vor Board")
        monitor.setDemand(itemsShown: true, dashboardOpen: false, pinned: true)
        try require(monitor.interval == 15 && monitor.wantsAgents, "Board bleibt mit Items angeheftet")
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        try require(monitor.isPaused && monitor.interval == nil, "Pause hält auch das Board an")
        let count = fake.queries.count
        monitor.tick()
        try require(fake.queries.count == count, "Während Pause startet keine Abfrage")
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        try require(!monitor.isPaused && monitor.interval == 15 && fake.queries.count > count,
                    "Nach Aufwachen fragt das Board wieder ab")
        monitor.setDemand(itemsShown: true, dashboardOpen: false)
        try require(monitor.interval == 15 && !monitor.wantsAgents, "Ohne Board gilt wieder der Item-Takt")
        monitor.setDemand(itemsShown: false, dashboardOpen: false)
        try require(monitor.interval == nil, "Ohne Nachfrage endet der Takt")
    }

    func testPauseAndResume() throws {
        let pairs: [(NotificationCenter, Notification.Name, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
            (workspace, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
            (distributed, Notification.Name("com.apple.screenIsLocked"), Notification.Name("com.apple.screenIsUnlocked"))
        ]
        for (center, pause, resume) in pairs {
            let fake = FakeTransport()
            let monitor = make(fake)
            activate(monitor)
            center.post(name: pause, object: nil)
            monitor.tick()
            try require(monitor.isPaused && monitor.interval == nil && fake.calls.isEmpty, "Pause verhindert Abfragen")
            center.post(name: resume, object: nil)
            try require(!monitor.isPaused && fake.queries.count == 1, "Gegenstück startet sofort eine Abfrage")
            monitor.shutdown()
        }
        // Verschachtelte Gründe: erst nach dem letzten Gegenstück wieder starten.
        let fake = FakeTransport()
        let monitor = make(fake)
        activate(monitor)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        distributed.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        monitor.tick()
        try require(monitor.isPaused && fake.queries.isEmpty, "Sperre bleibt nach Aufwachen wirksam")
        distributed.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        try require(!monitor.isPaused && fake.queries.count == 1, "Letztes Gegenstück gibt Monitor frei")
    }

    func testDeselectCancelsAndExitsMaster() throws {
        let fake = FakeTransport()
        let monitor = make(fake)
        activate(monitor)
        monitor.tick()
        let call = try firstQuery(fake)
        monitor.configure(hosts: [], paths: [:])
        try require(monitor.interval == nil, "Ohne letzten Host muss der Timer aus sein")
        try require(call.cancelCount == 1 && fake.exits.count == 1, "Abwählen beendet Abfrage und eigenen Master")
        try require(monitor.states.isEmpty && fake.exits.first?.timeout == 2, "Abgewählter Host entfernt, Exit-Frist zwei Sekunden")
        let untouched = FakeTransport()
        let other = make(untouched)
        other.configure(hosts: ["mac"], paths: [:])
        other.configure(hosts: [], paths: [:])
        try require(untouched.exits.isEmpty, "Ohne gestartete Abfrage keinen fremden Master beenden")
    }

    func testShutdownExitsEveryHost() throws {
        for answers in [true, false] {
            let fake = FakeTransport()
            fake.answerExits = answers
            let monitor = make(fake)
            activate(monitor, hosts: ["mac", "other"])
            monitor.tick()
            try require(fake.queries.count == 2, "Positivkontrolle: beide Hosts gestartet")
            let start = Date()
            monitor.shutdown()
            let elapsed = Date().timeIntervalSince(start)
            if answers {
                try require(elapsed < 1, "Antwortender Fake muss Shutdown vor einer Sekunde freigeben")
            } else {
                try require(elapsed <= 2.5, "Shutdown muss begrenzt zurückkehren")
            }
            try require(fake.exits.count == 2 && fake.queries.allSatisfy { $0.cancelCount == 1 },
                        "Shutdown beendet jeden gestarteten Host einmal")
            for host in ["mac", "other"] {
                try require(fake.exits.filter { $0.invocation.arguments.last == host }.count == 1,
                            "Genau ein Master-Exit je Host")
            }
            try require(fake.exits.allSatisfy { $0.timeout == 2 }, "Master-Exit-Frist zwei Sekunden")
        }
        let unused = FakeTransport()
        let monitor = make(unused)
        monitor.configure(hosts: ["mac"], paths: [:])
        monitor.shutdown()
        try require(unused.exits.isEmpty, "Ohne eigene Abfrage kein Master-Exit")
    }

    func testUnsafeSSHDirectoryNoQuery() throws {
        let good = FakeTransport()
        let positive = make(good)
        activate(positive)
        positive.tick()
        _ = try firstQuery(good)
        let fake = FakeTransport()
        let monitor = make(fake, safe: false)
        activate(monitor)
        monitor.tick()
        try require(fake.calls.isEmpty, "Unsicheres Verzeichnis verhindert Transport")
        let state = try XCTUnwrap(monitor.states.first)
        try require(state.failure == .unsafeSSHDirectory, "Verzeichnisfehler wird sichtbar")
    }

    func testReceivedTimeIsLocal() throws {
        let fake = FakeTransport()
        fake.queryResult = validResult(remoteAt: 1_800_000_000 + 365 * 24 * 3600)
        let monitor = make(fake)
        let done = expectation(description: "Snapshot mit lokaler Empfangszeit")
        var fulfilled = false
        monitor.onUpdate = { states in
            if states.first?.snapshot != nil && !fulfilled { fulfilled = true; done.fulfill() }
        }
        activate(monitor)
        monitor.tick()
        try require(XCTWaiter.wait(for: [done], timeout: 2) == .completed, "Gültige Antwort muss Snapshot liefern")
        let value = try XCTUnwrap(monitor.states.first?.snapshot)
        try require(value.receivedAt == now && value.clockDiffers, "Empfangszeit ist lokal trotz ferner Uhrabweichung")
    }

    func testInvalidPathFallsBackOrFails() throws {
        let fake = FakeTransport()
        let monitor = make(fake)
        activate(monitor, paths: ["mac": "/tmp/../unsafe"])
        monitor.tick()
        let call = try firstQuery(fake)
        try require(call.invocation.arguments.last == "'\(RemoteHostList.defaultRemotePath)'",
                    "Ungültiger Pfad verwendet den Standardpfad")
        let valid = FakeTransport()
        let positive = make(valid)
        activate(positive, paths: ["mac": "/opt/headroom-query"])
        positive.tick()
        let accepted = try firstQuery(valid)
        try require(accepted.invocation.arguments.last == "'/opt/headroom-query'", "Gültiger Pfad wird übernommen")
    }

    func testWatchdogFreesHost() throws {
        let fake = FakeTransport()
        let monitor = make(fake)
        activate(monitor)
        monitor.tick()
        let first = try firstQuery(fake)
        try require(fake.queries.count == 1, "Eine erste Abfrage")
        now = t0.addingTimeInterval(7)
        monitor.tick()
        try require(fake.queries.count == 1 && first.cancelCount == 0, "Vor Wachhundfrist bleibt Abfrage aktiv")
        now = t0.addingTimeInterval(9)
        monitor.tick()
        try require(first.cancelCount == 1 && fake.queries.count == 2, "Wachhund bricht ab und startet neu")
        try require(monitor.states.first?.failure == .timeout, "Wachhund meldet Timeout")
        let before = monitor.states
        let done = expectation(description: "Alte Completion verarbeitet")
        fake.deliver(first, result: validResult()) { done.fulfill() }
        try require(XCTWaiter.wait(for: [done], timeout: 2) == .completed, "Alte Completion geliefert")
        try require(monitor.states == before, "Alte laufende Nummer darf Zustand nicht ändern")
    }

    func testPauseCancelsRunningWithoutFailure() throws {
        let pairs: [(NotificationCenter, Notification.Name, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
            (workspace, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
            (distributed, Notification.Name("com.apple.screenIsLocked"), Notification.Name("com.apple.screenIsUnlocked"))
        ]
        for (center, pause, resume) in pairs {
            now = t0
            let fake = FakeTransport()
            let monitor = make(fake)
            activate(monitor)
            monitor.tick()
            let first = try firstQuery(fake)
            let success = expectation(description: "Vorheriger Erfolg verarbeitet")
            fake.deliver(first, result: validResult()) { success.fulfill() }
            try require(XCTWaiter.wait(for: [success], timeout: 2) == .completed, "Positivkontrolle: Erfolg zugestellt")
            let before = monitor.states
            try require(before.first?.status == .ok, "Positivkontrolle: Host ist nach Erfolg ok")

            monitor.tick()
            XCTAssertEqual(fake.queries.count, 2)
            let pending = try XCTUnwrap(fake.queries.last)
            XCTAssertEqual(pending.cancelCount, 0)
            center.post(name: pause, object: nil)
            XCTAssertEqual(pending.cancelCount, 1, "Pause bricht laufende Abfrage genau einmal ab")
            XCTAssertTrue(monitor.states == before, "Pause bewahrt den vollständigen Hostzustand")
            XCTAssertTrue(monitor.states.first?.status == .ok)
            XCTAssertEqual(monitor.states.first?.consecutiveFailures, 0)

            now = t0.addingTimeInterval(RemoteMonitor.watchdogLimit + 1)
            center.post(name: resume, object: nil)
            XCTAssertEqual(fake.queries.count, 3, "Aufwachen startet sofort eine neue Abfrage")
            XCTAssertEqual(pending.cancelCount, 1)
            XCTAssertTrue(monitor.states == before, "Schlafdauer zählt nicht als Abfragefehler")

            let late = expectation(description: "Verspätete Antwort verworfen")
            let timeout = TransportResult(exitCode: nil, stdout: Data(), truncated: false, timedOut: true)
            fake.deliver(pending, result: timeout) { late.fulfill() }
            try require(XCTWaiter.wait(for: [late], timeout: 2) == .completed, "Verspätete Antwort zugestellt")
            XCTAssertTrue(monitor.states == before, "Alte Abfragenummer darf keinen Fehler setzen")
            monitor.tick()
            XCTAssertEqual(fake.queries.count, 3, "Alte Completion darf neue laufende Abfrage nicht entfernen")
            monitor.shutdown()
        }
    }
}
