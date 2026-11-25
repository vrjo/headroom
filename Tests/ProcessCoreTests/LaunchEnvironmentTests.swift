import XCTest
import Darwin
@testable import ProcessCore

final class LaunchEnvironmentTests: XCTestCase {
    private let expected = ClaudeLaunch(pid: 4242, sessionID: "test-session-1")
    private let empty = ClaudeLaunch(pid: nil, sessionID: nil)

    // Ausschließlich erfundene Daten; kein Zugriff auf die Umgebung des Testlaufs.
    private func block(argc: Int32 = 1, path: String = "/fake/tool",
                       args: [String] = ["tool"], env: [String] = [],
                       apple: [String] = [], padding: Int = 3) -> [UInt8] {
        var count = argc
        var bytes = withUnsafeBytes(of: &count) { Array($0) }
        bytes += Array(path.utf8) + [0] + Array(repeating: 0, count: padding)
        for argument in args { bytes += Array(argument.utf8) + [0] }
        for entry in env { bytes += Array(entry.utf8) + [0] }
        bytes += [0]
        for entry in apple { bytes += Array(entry.utf8) + [0] }
        return bytes
    }

    private func parse(_ bytes: [UInt8]) -> ClaudeLaunch? {
        bytes.withUnsafeBytes { LaunchEnvironment.parse($0) }
    }

    func testCodexArgsModelAndEffort() throws {
        let args = ["codex", "exec", "-m", "gpt-6.1-sol", "-c", "model_reasoning_effort=low",
                    "--sandbox", "read-only", "-C", "/x", "-"]
        let launch = try XCTUnwrap(parse(block(argc: Int32(args.count), args: args,
                                               env: ["CLAUDE_PID=4242", "CLAUDE_CODE_SESSION_ID=test-session-1"])))
        XCTAssertEqual(launch.codexModel, "gpt-6.1-sol")
        XCTAssertEqual(launch.codexEffort, "low")
        XCTAssertEqual(launch.pid, expected.pid)
        XCTAssertEqual(launch.sessionID, expected.sessionID)
    }

    func testCodexArgsLongForms() throws {
        let separate = ["codex", "exec", "resume", "--model", "gpt-6.1-sol", "--config",
                        "model_reasoning_effort=medium"]
        let first = try XCTUnwrap(parse(block(argc: Int32(separate.count), args: separate)))
        XCTAssertEqual(first.codexModel, "gpt-6.1-sol")
        XCTAssertEqual(first.codexEffort, "medium")

        let args = separate + ["--model=gpt-6-astra", "--config=model_reasoning_effort=high",
                               "--model=a b", "--config=model_reasoning_effort=turbo"]
        let launch = try XCTUnwrap(parse(block(argc: Int32(args.count), args: args)))
        XCTAssertEqual(launch.codexModel, "gpt-6-astra")
        XCTAssertEqual(launch.codexEffort, "high")
    }

    func testCodexArgsRejectsBadValues() throws {
        for options in [["-m", String(repeating: "a", count: 65)], ["-m", "a b"],
                        ["-c", "model_reasoning_effort=turbo"], ["-m"], ["--config"]] {
            let args = ["codex", "exec"] + options
            let launch = try XCTUnwrap(parse(block(argc: Int32(args.count), args: args,
                                                   env: ["model_reasoning_effort=high"])))
            XCTAssertNil(launch.codexModel)
            XCTAssertNil(launch.codexEffort)
        }
    }

    func testCodexArgsIgnoresPrompt() throws {
        let prompt = String(repeating: "Erfundener Auftrag mit --model=synthetisch. ", count: 100)
        for tail in [[prompt], ["--", "--model=synthetisch"]] {
            let args = ["codex", "exec", "-m", "gpt-6.1-sol"] + tail
            let launch = try XCTUnwrap(parse(block(argc: Int32(args.count), args: args)))
            XCTAssertEqual(launch, ClaudeLaunch(pid: nil, sessionID: nil, codexModel: "gpt-6.1-sol", codexMode: .cli))
            XCTAssertFalse(String(reflecting: launch).contains("Erfundener Auftrag"))
        }
    }

    private func positiveControl(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(parse(block(env: ["CLAUDE_PID=4242",
                                      "CLAUDE_CODE_SESSION_ID=test-session-1"])) == expected,
                      "Positivkontrolle fehlgeschlagen", file: file, line: line)
    }

    func testReadsPidAndSessionFromEnvironment() {
        let entries = ["TOKEN=tok-FAKE-0000", "MAIL=nobody@example.invalid",
                       "CLAUDE_PID=4242", "CLAUDE_CODE_SESSION_ID=test-session-1"]
        XCTAssertTrue(parse(block(env: entries)) == expected, "Erlaubte Werte fehlen")
        XCTAssertTrue(parse(block(env: entries, padding: 0)) == expected, "Ohne Füllung ungültig")
        var unaligned = [UInt8(0)] + block(env: entries)
        unaligned.withUnsafeMutableBytes { raw in
            XCTAssertTrue(LaunchEnvironment.parse(UnsafeRawBufferPointer(rebasing: raw[1...])) == expected,
                          "Nicht ausgerichteter Block ungültig")
        }
    }

    func testWithoutVariablesGivesEmptyLaunch() {
        positiveControl()
        XCTAssertTrue(parse(block(env: ["PATH=/fake/bin"])) == empty, "Leeres Ergebnis erwartet")
        XCTAssertTrue(parse(block()) == empty, "Leere Umgebung erwartet")
    }

    func testIgnoresClaudePidInArguments() {
        positiveControl()
        var bytes = block(argc: 3, args: ["tool", "CLAUDE_PID=4242",
                                          "CLAUDE_CODE_SESSION_ID=test-session-1"])
        XCTAssertTrue(parse(bytes) == empty,
                      "Argumente dürfen keine Zuordnung ergeben")
        var argc: Int32 = 1
        withUnsafeBytes(of: &argc) { bytes.replaceSubrange(0..<4, with: $0) }
        XCTAssertTrue(parse(bytes) == expected, "Gleiche Zeichenketten als Umgebung müssen gelten")
    }

    func testZeroArgumentsGiveEmptyLaunch() {
        XCTAssertTrue(parse(block(argc: 0, args: [])) == empty, "argc null muss leer ergeben")
        for entries in [[], ["CLAUDE_PID=4242", "CLAUDE_CODE_SESSION_ID=test-session-1"]] {
            var bytes = block(argc: 0, env: entries,
                              apple: ["CLAUDE_PID=55", "CLAUDE_CODE_SESSION_ID=apple-fake"])
            XCTAssertTrue(parse(bytes) == empty, "Ohne Argumentgrenze dürfen keine Werte gelten")
            var argc: Int32 = 1
            withUnsafeBytes(of: &argc) { bytes.replaceSubrange(0..<4, with: $0) }
            XCTAssertTrue(parse(bytes) == (entries.isEmpty ? empty : expected),
                          "Mit Argumentgrenze muss allein die Umgebung entscheiden")
        }
        var argc: Int32 = 0
        XCTAssertTrue(parse(withUnsafeBytes(of: &argc) { Array($0) }) == empty,
                      "argc null muss sofort ein leeres Ergebnis liefern")
    }

    func testEmptyFirstArgumentLosesFirstEnvironmentEntry() {
        positiveControl()
        for padding in [0, 3] {
            for firstEntry in ["CLAUDE_PID=4242", "OTHER=fake"] {
                XCTAssertTrue(parse(block(argc: 2, args: ["", "x"], env: [firstEntry],
                                          apple: ["CLAUDE_PID=55"], padding: padding)) == empty,
                              "Leeres erstes Argument verliert den ersten Eintrag; Apple bleibt unbeachtet")
                XCTAssertTrue(parse(block(argc: 2, args: ["", "x"],
                                          env: [firstEntry, "CLAUDE_CODE_SESSION_ID=test-session-1"],
                                          apple: ["CLAUDE_PID=55"], padding: padding)) ==
                              ClaudeLaunch(pid: nil, sessionID: "test-session-1"),
                              "Nur der erste Umgebungseintrag darf verloren gehen")
            }
        }
    }

    func testIgnoresAppleStrings() {
        positiveControl()
        var bytes = block(apple: ["CLAUDE_PID=4242", "CLAUDE_CODE_SESSION_ID=test-session-1"])
        bytes += [255, 254] // Auch ein unvollständiger Apple-Teil wird nicht geprüft.
        XCTAssertTrue(parse(bytes) == empty, "Apple-Teil muss unbeachtet bleiben")
        XCTAssertTrue(parse(block(env: ["CLAUDE_PID=55"], apple: ["CLAUDE_PID=66"])) ==
                      ClaudeLaunch(pid: 55, sessionID: nil), "Umgebung muss entscheiden")
    }

    func testExactNameOnly() {
        positiveControl()
        XCTAssertTrue(parse(block(env: ["CLAUDE_PIDX=5", "XCLAUDE_PID=5", "claude_pid=5",
                                       "XCLAUDE_CODE_SESSION_ID=fake",
                                       "CLAUDE_CODE_SESSION_IDX=fake"])) == empty,
                      "Nur exakte Namen sind erlaubt")
    }

    func testFirstOccurrenceWins() {
        positiveControl()
        XCTAssertTrue(parse(block(env: ["CLAUDE_PID=abc", "CLAUDE_PID=55",
                                       "CLAUDE_CODE_SESSION_ID=a/b", "CLAUDE_CODE_SESSION_ID=valid"])) == empty,
                      "Ungültiger Ersttreffer muss entscheiden")
        XCTAssertTrue(parse(block(env: ["CLAUDE_PID=55", "CLAUDE_PID=66",
                                       "CLAUDE_CODE_SESSION_ID=first", "CLAUDE_CODE_SESSION_ID=second"])) ==
                      ClaudeLaunch(pid: 55, sessionID: "first"), "Ersttreffer muss entscheiden")
    }

    func testRejectsBadPidValues() {
        positiveControl()
        for value in ["0", "1", "", "12a", "-5", "+5", "0012", "12345678", " 42", "42 ", "１２"] {
            XCTAssertTrue(parse(block(env: ["CLAUDE_PID=" + value])) == empty, "Ungültige PID angenommen")
        }
        XCTAssertTrue(parse(block(env: ["CLAUDE_PID=2"])) == ClaudeLaunch(pid: 2, sessionID: nil),
                      "Kleinste erlaubte PID abgelehnt")
    }

    func testAcceptsSevenDigitPid() {
        XCTAssertTrue(parse(block(env: ["CLAUDE_PID=9999999"])) ==
                      ClaudeLaunch(pid: 9999999, sessionID: nil), "Größte erlaubte PID abgelehnt")
    }

    func testRejectsBadSessionIDs() {
        positiveControl()
        for value in ["a/b", String(repeating: "a", count: 65), "", "a b", "äöü", "a_b"] {
            XCTAssertTrue(parse(block(env: ["CLAUDE_CODE_SESSION_ID=" + value])) == empty,
                          "Ungültige Sitzungs-ID angenommen")
        }
        let longest = String(repeating: "A0z-", count: 16)
        XCTAssertTrue(parse(block(env: ["CLAUDE_CODE_SESSION_ID=" + longest])) ==
                      ClaudeLaunch(pid: nil, sessionID: longest), "Erlaubte Grenzlänge abgelehnt")
    }

    func testStructureErrorsGiveNil() {
        positiveControl()
        var negativeCount: Int32 = -1
        let noPathEnd = withUnsafeBytes(of: &negativeCount) { Array($0) }
        var badEnvironment = block(env: ["CLAUDE_PID=4242"])
        badEnvironment.removeLast(2)
        var tooFewArguments = block(argc: 3)
        tooFewArguments.removeLast()
        let invalid: [[UInt8]] = [[], [0, 0, 0], noPathEnd + Array("/fake".utf8),
                       block(argc: -1), block(argc: 4097), tooFewArguments,
                       Array(block().prefix(4)) + Array("/fake".utf8), badEnvironment,
                       block(env: Array(repeating: "X=y", count: 8193)),
                       Array(repeating: UInt8(0), count: LaunchEnvironment.maxBlock + 1)]
        for bytes in invalid {
            XCTAssertTrue(parse(bytes) == nil, "Strukturfehler muss nil ergeben")
        }
        // argc null: kein verlässlicher Umgebungsanfang, Ergebnis leer
        XCTAssertTrue(parse(block(argc: 0, args: [], env: ["CLAUDE_PID=4242"])) == empty,
                      "argc null muss ein leeres Ergebnis liefern")
        XCTAssertTrue(parse(block(argc: 4096, args: Array(repeating: "x", count: 4096))) == empty,
                      "Argumentgrenze muss erlaubt sein")
        XCTAssertTrue(parse(block(env: Array(repeating: "X=y", count: 8192))) == empty,
                      "Umgebungsgrenze muss erlaubt sein")
        var atEnd = block(env: ["CLAUDE_PID=4242"])
        atEnd.removeLast()
        XCTAssertTrue(parse(atEnd) == ClaudeLaunch(pid: 4242, sessionID: nil), "Pufferende ist erlaubt")
        var maximum = block()
        maximum += Array(repeating: 0, count: LaunchEnvironment.maxBlock - maximum.count)
        XCTAssertTrue(parse(maximum) == empty, "Maximale Blockgröße muss erlaubt sein")
    }

    func testNoSecretInResult() {
        positiveControl()
        let result = parse(block(env: ["TOKEN=tok-FAKE-0000", "MAIL=nobody@example.invalid",
                                       "CLAUDE_PID=4242", "CLAUDE_CODE_SESSION_ID=test-session-1"]))
        XCTAssertTrue(result == expected, "Erlaubte Werte fehlen")
        let description = String(describing: result)
        XCTAssertFalse(description.contains("FAKE"), "Fremder Wert im Ergebnis")
        XCTAssertFalse(description.contains("example"), "Fremder Wert im Ergebnis")
    }

    func testRandomBlocksNeverCrash() {
        let started = ProcessInfo.processInfo.systemUptime
        positiveControl()
        var state: UInt64 = 0x512ABCD
        func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
        let fragments = ["CLAUDE_PID=", "CLAUDE_CODE_SESSION_ID=", "0123456789",
                         "AbcXYZxyz-", "="].map { Array($0.utf8) }
        var parsedBeyondArgc = 0
        var pidResults = 0
        var sessionResults = 0
        for index in 0..<3000 {
            var argc = Int32((next() >> 32) % 9)
            var bytes = withUnsafeBytes(of: &argc) { Array($0) }
            let count = 4 + index % 297
            while bytes.count < count {
                let fragment = fragments[Int((next() >> 32) % UInt64(fragments.count))]
                let choice = (next() >> 32) % 4
                // Gleich lange NUL-Folgen und Fragmente ergeben ungefähr zur Hälfte NULs.
                let addition = choice < 2 ? Array(repeating: UInt8(0), count: fragment.count) :
                    (choice == 2 ? fragment : fragment.map { _ in UInt8(truncatingIfNeeded: next() >> 32) })
                bytes += addition.prefix(count - bytes.count)
            }
            if index % 5 == 0 {
                // Gültige Köpfe und Umgebungen belegen den Weg bis zur Wertprüfung.
                argc = Int32(1 + index % 8)
                let head = block(argc: argc, args: Array(repeating: "x", count: Int(argc)),
                                 env: ["CLAUDE_PID=4242", "CLAUDE_CODE_SESSION_ID=test-session-1"])
                bytes = head + bytes.dropFirst(4).prefix(300 - head.count)
            }
            let result = parse(bytes)
            if argc > 0, result != nil { parsedBeyondArgc += 1 }
            if let pid = result?.pid {
                pidResults += 1
                XCTAssertTrue((2...9_999_999).contains(pid), "PID außerhalb des strengen Bereichs")
            }
            if let sessionID = result?.sessionID {
                sessionResults += 1
                let valid = (1...64).contains(sessionID.utf8.count) && sessionID.utf8.allSatisfy {
                    (48...57).contains($0) || (65...90).contains($0) ||
                    (97...122).contains($0) || $0 == 45
                }
                XCTAssertTrue(valid, "Sitzungs-ID außerhalb des strengen Musters")
            }
        }
        XCTAssertTrue(parsedBeyondArgc >= 200, "Zu wenige Blöcke jenseits der argc-Prüfung")
        XCTAssertTrue(pidResults >= 200 && sessionResults >= 200, "Wertprüfung zu selten erreicht")
        XCTAssertTrue(ProcessInfo.processInfo.systemUptime - started < 2,
                      "Blockprüfung muss unter zwei Sekunden bleiben")
    }

    private func copiedSleep() -> URL? {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("sleep")
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: false)
            // Systemprogramme unter SIP geben keine Umgebung heraus; deshalb eine Kopie
            try manager.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: executable)
        } catch {
            XCTFail("Testprogramm konnte nicht vorbereitet werden")
            return nil
        }
        return executable
    }

    private func sleepProcess(executable: URL, environment: [String: String]) -> Process? {
        let child = Process()
        child.executableURL = executable
        child.arguments = ["30"]
        child.environment = environment
        do { try child.run() } catch {
            XCTFail("Testprozess konnte nicht starten")
            return nil
        }
        return child
    }

    func testReadsSpawnedProcess() {
        guard let executable = copiedSleep(),
              let child = sleepProcess(executable: executable, environment: ["CLAUDE_PID": "4242",
            "CLAUDE_CODE_SESSION_ID": "test-session-1", "PATH": "/usr/bin:/bin"]) else { return }
        defer { child.terminate(); child.waitUntilExit() }
        let result = LaunchEnvironment.read(pid: child.processIdentifier)
        let errorNumber = errno
        XCTAssertTrue(result == expected, "Kindprozess nicht vertragsgemäß gelesen; errno=\(errorNumber)")
    }

    func testSpawnedProcessWithoutVariables() {
        positiveControl()
        guard let executable = copiedSleep(),
              let child = sleepProcess(executable: executable,
                                       environment: ["PATH": "/usr/bin:/bin", "HOME": "/nonexistent"]) else { return }
        defer { child.terminate(); child.waitUntilExit() }
        let result = LaunchEnvironment.read(pid: child.processIdentifier)
        let errorNumber = errno
        XCTAssertTrue(result == empty, "Kindprozess nicht vertragsgemäß gelesen; errno=\(errorNumber)")
    }

    func testSystemProgramGivesEmptyLaunch() {
        positiveControl()
        guard let child = sleepProcess(executable: URL(fileURLWithPath: "/bin/sleep"),
                                       environment: ["CLAUDE_PID": "4242",
                                           "CLAUDE_CODE_SESSION_ID": "test-session-1",
                                           "PATH": "/usr/bin:/bin"]) else { return }
        defer { child.terminate(); child.waitUntilExit() }
        XCTAssertTrue(LaunchEnvironment.read(pid: child.processIdentifier) == empty,
                      "Systemprogramm muss ein gültiges leeres Ergebnis liefern")
    }

    func testReadFailsForBadOrGonePID() {
        positiveControl()
        XCTAssertTrue(LaunchEnvironment.read(pid: 0) == nil, "Ungültige PID angenommen")
        XCTAssertTrue(LaunchEnvironment.read(pid: -1) == nil, "Ungültige PID angenommen")
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        child.environment = ["PATH": "/usr/bin:/bin"]
        do { try child.run() } catch { XCTFail("Testprozess konnte nicht starten"); return }
        child.waitUntilExit()
        XCTAssertTrue(LaunchEnvironment.read(pid: child.processIdentifier) == nil, "Beendeter Prozess angenommen")
    }
}
