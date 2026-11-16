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
        XCTAssertTrue(parse(block(argc: 3, args: ["tool", "CLAUDE_PID=4242",
                                                "CLAUDE_CODE_SESSION_ID=test-session-1"])) == empty,
                      "Argumente dürfen keine Zuordnung ergeben")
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
        XCTAssertTrue(parse(block(argc: 0, args: [], env: ["CLAUDE_PID=4242"])) ==
                      ClaudeLaunch(pid: 4242, sessionID: nil), "argc null muss erlaubt sein")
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
        positiveControl()
        var state: UInt64 = 0x512ABCD
        func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
        for _ in 0..<2000 {
            let count = Int(next() % 513)
            let bytes = (0..<count).map { _ in UInt8(truncatingIfNeeded: next() >> 32) }
            _ = parse(bytes)
        }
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
