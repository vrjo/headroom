import Darwin
import ProcessCore
import XCTest
@testable import Headroom

final class ClaudeStarterRolesTests: XCTestCase {
    private let pid: pid_t = 4242
    private let sid = "claude-test-session"
    private let runName = "20261121-142233-Auftrag_1.ä"
    private var home = FileManager.default.temporaryDirectory
    private var run: URL {
        home.appendingPathComponent(".claude/solo-daten/codex")
            .appendingPathComponent(runName)
    }
    private var output: URL { run.appendingPathComponent("letzte.md") }
    private var stand: URL { run.appendingPathComponent("stand.json") }
    private var basis: URL { run.appendingPathComponent("basis.json") }

    override func setUpWithError() throws {
        var canonical = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard realpath(FileManager.default.temporaryDirectory.path, &canonical) != nil else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        home = URL(fileURLWithPath: String(cString: canonical), isDirectory: true)
            .appendingPathComponent("ClaudeStarterRoles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
        addTeardownBlock { [home] in try FileManager.default.removeItem(at: home) }
    }

    private func label() -> String? {
        ClaudeStarterRoles.label(outputPath: output.path, pid: pid, sessionID: sid, home: home.path, uid: getuid())
    }

    private func writeStand(_ art: String) throws {
        try writeJSON(["art": art, "sid": sid, "codex_pid": pid], to: stand)
    }

    private func writeJSON(_ values: [String: Any], to url: URL) throws {
        try JSONSerialization.data(withJSONObject: values).write(to: url)
    }

    private func launch(_ arguments: [String]) -> ClaudeLaunch? {
        var argc = Int32(arguments.count)
        var block = withUnsafeBytes(of: &argc) { Array($0) }
        for value in ["/test/codex", ""] + arguments + ["CLAUDE_CODE_SESSION_ID=\(sid)", ""] {
            block.append(contentsOf: value.utf8)
            block.append(0)
        }
        return block.withUnsafeBytes { LaunchEnvironment.parse($0) }
    }

    func testParsesOutputInExecAndResume() throws {
        let exec = ["codex", "exec", "-m", "gpt-6.1-sol", "-c", "model_reasoning_effort=low",
                    "--sandbox", "read-only", "-C", "/project with spaces", "--json",
                    "--output-last-message", output.path, "-"]
        let launchInfo = try XCTUnwrap(launch(exec))
        XCTAssertEqual(launchInfo.codexOutput, output.path)
        XCTAssertEqual(launchInfo.codexModel, "gpt-6.1-sol")
        XCTAssertEqual(launchInfo.codexEffort, "low")
        XCTAssertEqual(launchInfo.sessionID, sid)

        let resume = ["codex", "exec", "resume", "--output-last-message=\(output.path)", "--", "thread-id"]
        XCTAssertEqual(try XCTUnwrap(launch(resume)).codexOutput, output.path)
        XCTAssertEqual(try XCTUnwrap(launch(["codex", "exec", "--output-last-message", "/with spaces/out"])).codexOutput,
                       "/with spaces/out")
    }

    func testIgnoresOtherOptionValuesAndArgumentsAfterSeparator() throws {
        let value = "--output-last-message=\(output.path)"
        for option in ["-m", "--model", "-c", "--config", "-C", "--cd", "--sandbox",
                       "--add-dir", "-i", "--image", "--output-schema", "-o"] {
            XCTAssertNil(try XCTUnwrap(launch(["codex", "exec", option, value])).codexOutput, option)
            XCTAssertNil(try XCTUnwrap(launch(["codex", "exec", option, "--output-last-message", output.path]))
                .codexOutput, option)
        }
        XCTAssertNil(try XCTUnwrap(launch(["codex", "exec", "--", value])).codexOutput)
        XCTAssertEqual(try XCTUnwrap(launch(["codex", "exec", value, "--", value])).codexOutput, output.path)
    }

    func testRejectsInvalidAndDuplicateOutputArguments() throws {
        let option = "--output-last-message"
        let equals = "\(option)=\(output.path)"
        let invalid = [[option], [option, "", output.path], [option, "relative", output.path],
                       [option, "/"], [option, "/control\npath"], [option, "/control\u{7F}path"],
                       [option + "="], [option + "=/control\u{85}path"], [option + "==" + output.path],
                       [option + "-extra", output.path], ["-o", output.path], [option, "--", output.path],
                       [option, "/" + String(repeating: "x", count: Int(MAXPATHLEN))],
                       [equals, equals], [equals, option], [equals, option, output.path],
                       [option + "=relative", equals], [option, output.path, equals]]
        for arguments in invalid {
            XCTAssertNil(try XCTUnwrap(launch(["codex", "exec"] + arguments)).codexOutput, "\(arguments.prefix(1))")
        }
    }

    func testLabelsStarterKindsWithoutOutputFileAndResolvesWeiter() throws {
        for (art, expected) in [("lauf", "Build"), ("pruefen", "Review"), ("diagnose", "Diagnosis"),
                                ("lesen", "Research")] {
            try writeStand(art)
            XCTAssertEqual(label(), expected)
            try writeStand("weiter")
            try writeJSON(["art": art], to: basis)
            XCTAssertEqual(label(), expected)
        }
        try writeJSON(["art": "weiter"], to: basis)
        XCTAssertNil(label())
        try FileManager.default.removeItem(at: basis)
        XCTAssertNil(label())
        try writeStand("unbekannt")
        XCTAssertNil(label())
    }

    func testRequiresMatchingCodexPIDAndSession() throws {
        let invalid: [[String: Any]] = [
            ["pid": pid, "sid": sid, "art": "lauf"],
            ["codex_pid": pid + 1, "sid": sid, "art": "lauf"],
            ["codex_pid": 0, "sid": sid, "art": "lauf"],
            ["codex_pid": "\(pid)", "sid": sid, "art": "lauf"],
            ["codex_pid": pid, "sid": "", "art": "lauf"],
            ["codex_pid": pid, "sid": sid.uppercased(), "art": "lauf"],
            ["codex_pid": pid, "art": "lauf"],
            ["codex_pid": pid, "sid": sid],
        ]
        for metadata in invalid {
            try writeJSON(metadata, to: stand)
            XCTAssertNil(label())
        }
        try writeStand("lauf")
        for wrongPID: pid_t in [-1, 0] {
            XCTAssertNil(ClaudeStarterRoles.label(outputPath: output.path, pid: wrongPID, sessionID: sid,
                                                  home: home.path, uid: getuid()))
        }
        for wrongSession in [nil, "", "other"] {
            XCTAssertNil(ClaudeStarterRoles.label(outputPath: output.path, pid: pid, sessionID: wrongSession,
                                                  home: home.path, uid: getuid()))
        }
        XCTAssertNil(ClaudeStarterRoles.label(outputPath: output.path, pid: pid, sessionID: sid,
                                              home: home.path, uid: getuid() ^ 1))
    }

    func testRejectsPathsOutsideExactLayout() throws {
        try writeStand("lauf")
        let root = run.deletingLastPathComponent().path
        let paths = [nil, "letzte.md", output.path + ".bak", run.path + "//letzte.md", run.path + "/./letzte.md",
                     root + "/../codex/\(runName)/letzte.md", root + "/x/../\(runName)/letzte.md",
                     root + "/bad run/letzte.md", root + "/.hidden/letzte.md", root + "2/\(runName)/letzte.md"]
        for path in paths {
            XCTAssertNil(ClaudeStarterRoles.label(outputPath: path, pid: pid, sessionID: sid,
                                                  home: home.path, uid: getuid()))
        }
    }

    func testRejectsSymlinkInEveryDirectoryComponent() throws {
        try writeStand("lauf")
        let fm = FileManager.default
        let codex = run.deletingLastPathComponent()
        let soloData = codex.deletingLastPathComponent()
        let claude = soloData.deletingLastPathComponent()
        for component in [run, codex, soloData, claude] {
            let moved = component.deletingLastPathComponent().appendingPathComponent("moved")
            try fm.moveItem(at: component, to: moved)
            try fm.createSymbolicLink(at: component, withDestinationURL: moved)
            XCTAssertNil(label(), component.path)
            try fm.removeItem(at: component)
            try fm.moveItem(at: moved, to: component)
        }
        XCTAssertEqual(label(), "Build")
    }

    func testRejectsSymlinkMetadataAndOutput() throws {
        try writeStand("weiter")
        try writeJSON(["art": "pruefen"], to: basis)
        let fm = FileManager.default
        for file in [stand, basis] {
            let moved = run.appendingPathComponent("moved.json")
            try fm.moveItem(at: file, to: moved)
            try fm.createSymbolicLink(at: file, withDestinationURL: moved)
            XCTAssertNil(label())
            try fm.removeItem(at: file)
            try fm.moveItem(at: moved, to: file)
        }
        try fm.createSymbolicLink(at: output, withDestinationURL: basis)
        XCTAssertNil(label())
        try fm.removeItem(at: output)
        XCTAssertEqual(label(), "Review")
    }

    func testReadsOnlyBoundedRegularMetadata() throws {
        try writeStand("lauf")
        try Data(repeating: 0x20, count: 8192).write(to: output)
        try Data(repeating: 0x20, count: 8192).write(to: basis)
        XCTAssertEqual(label(), "Build")
        try writeStand("weiter")
        XCTAssertNil(label())

        let validStand = try Data(contentsOf: stand)
        try (validStand + Data(repeating: 0x20, count: 8192)).write(to: stand)
        XCTAssertNil(label())
        let fm = FileManager.default
        try fm.removeItem(at: stand)
        XCTAssertEqual(mkfifo(stand.path, S_IRUSR | S_IWUSR), 0)
        XCTAssertNil(label())
        try fm.removeItem(at: stand)
        try fm.createDirectory(at: stand, withIntermediateDirectories: false)
        XCTAssertNil(label())
    }
}
