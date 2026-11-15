import XCTest
@testable import Headroom

final class AgentSessionTests: XCTestCase {
    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentSessionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func rawProcStart(pid: pid_t) throws -> String {
        let data = try Data(contentsOf: AgentFixtures.directory.fileURL(pid: pid))
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return try XCTUnwrap(object?["procStart"] as? String)
    }

    // MARK: Sitzungsdatei

    func testParsesRealFixture() throws {
        let session = try XCTUnwrap(AgentFixtures.directory.read(pid: 50001))
        XCTAssertEqual(session.pid, 50001)
        XCTAssertEqual(session.status, .idle)
        XCTAssertEqual(session.title, "Chat A")
        XCTAssertEqual(session.procStart, try rawProcStart(pid: 50001))
    }

    func testBusyStatus() throws {
        let session = try XCTUnwrap(AgentFixtures.directory.read(pid: 50002))
        XCTAssertEqual(session.status, .busy)
        XCTAssertEqual(session.title, "Chat B")
    }

    func testMissingBrokenAndMismatchedGiveNil() throws {
        XCTAssertNil(AgentFixtures.directory.read(pid: 59999))
        XCTAssertNil(AgentFixtures.directory.read(pid: 40001))

        let temp = try makeTempDirectory()
        let json = #"{"pid": 50006, "procStart": "Sun Nov 15 16:03:46 2026", "status": "idle"}"#
        try Data(json.utf8).write(to: temp.appendingPathComponent("50005.json"))
        XCTAssertNil(SessionDirectory(url: temp).read(pid: 50005))
    }

    func testOversizedFileIsIgnored() throws {
        let temp = try makeTempDirectory()
        let directory = SessionDirectory(url: temp)

        func write(pid: pid_t, bytes: Int) throws {
            let head = #"{"pid": \#(pid), "status": "idle", "name": ""#
            let tail = #""}"#
            let padding = String(repeating: "x", count: bytes - head.utf8.count - tail.utf8.count)
            let data = Data((head + padding + tail).utf8)
            XCTAssertEqual(data.count, bytes)
            try data.write(to: directory.fileURL(pid: pid))
        }

        try write(pid: 50007, bytes: 70_000)
        XCTAssertNil(directory.read(pid: 50007))

        try write(pid: 50008, bytes: 60_000)
        XCTAssertEqual(directory.read(pid: 50008)?.title?.count, 60)
    }

    func testSymlinkAndFifoAreNotRead() throws {
        let temp = try makeTempDirectory()
        let directory = SessionDirectory(url: temp)

        // Symlink auf eine gültige Datei: wird nicht verfolgt.
        let target = temp.appendingPathComponent("target.json")
        try FileManager.default.copyItem(at: AgentFixtures.directory.fileURL(pid: 50001), to: target)
        XCTAssertNotNil(SessionFile.parse(try Data(contentsOf: target), expectedPID: 50001))
        try FileManager.default.createSymbolicLink(at: directory.fileURL(pid: 50001), withDestinationURL: target)
        XCTAssertNil(directory.read(pid: 50001))

        // FIFO: darf nicht blockieren.
        XCTAssertEqual(mkfifo(directory.fileURL(pid: 50002).path, 0o600), 0)
        let started = Date()
        XCTAssertNil(directory.read(pid: 50002))
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testOnlyPidJsonIsAddressed() throws {
        XCTAssertEqual(AgentFixtures.directory.fileURL(pid: 50001).lastPathComponent, "50001.json")
        // Neben der Fixture liegt eine .key-Datei; sie darf das Lesen nicht stören.
        XCTAssertNotNil(AgentFixtures.directory.read(pid: 50001))
    }

    // MARK: Startzeit

    func testProcStartIsUTC() {
        XCTAssertEqual(SessionFile.procStartSeconds("Sun Nov 15 16:03:46 2026"), 1794758626)
        XCTAssertEqual(SessionFile.procStartSeconds("Sun Nov  1 09:05:07 2026"), 1793523907)
        XCTAssertNil(SessionFile.procStartSeconds("garbage"))
        XCTAssertNil(SessionFile.procStartSeconds(""))
    }

    func testMatchesWithinOneSecond() throws {
        let with = try XCTUnwrap(SessionFile.parse(
            Data(#"{"pid": 50001, "procStart": "Sun Nov 15 16:03:46 2026"}"#.utf8), expectedPID: 50001))
        let without = try XCTUnwrap(SessionFile.parse(Data(#"{"pid": 50001}"#.utf8), expectedPID: 50001))
        let base: Int64 = 1_794_758_626_000_000

        XCTAssertTrue(with.matches(startedAtMicroseconds: base + 400_000))
        XCTAssertTrue(with.matches(startedAtMicroseconds: base + 1_000_000))
        XCTAssertTrue(with.matches(startedAtMicroseconds: base - 1_000_000))
        XCTAssertFalse(with.matches(startedAtMicroseconds: base + 2_000_000))
        XCTAssertFalse(with.matches(startedAtMicroseconds: base + 3_600_000_000))
        XCTAssertFalse(without.matches(startedAtMicroseconds: base))
    }

    func testRealProcStartMatchesPsLstart() throws {
        for pid: pid_t in [50001, 50002, 50003] {
            let session = try XCTUnwrap(AgentFixtures.directory.read(pid: pid))
            XCTAssertTrue(session.matches(startedAtMicroseconds: AgentFixtures.realStart(pid)), "pid \(pid)")
        }
    }

    // MARK: Text

    func testCleanText() {
        XCTAssertEqual(AgentText.clean("Fix\nbug\u{7}"), "Fix bug")
        XCTAssertEqual(AgentText.clean(" \t Title "), "Title")
        XCTAssertEqual(AgentText.clean(String(repeating: "x", count: 80)).count, 60)
        XCTAssertEqual(AgentText.clean("Café ✓"), "Café ✓")
        XCTAssertEqual(AgentText.clean("\u{202E}evil"), "evil")
    }

    // MARK: Projekte

    func testWorktreeBelongsToProject() {
        let resolution = AgentFixtures.resolver()
            .resolve("/Users/test/Projects/Sprachapp/.claude/worktrees/agent-abc/src")
        XCTAssertEqual(resolution, .project(AgentProject(path: "/Users/test/Projects/Sprachapp", name: "Sprachapp")))
    }

    func testGitRootSearchStopsAfterSixLevels() {
        let resolver = AgentFixtures.resolver()
        XCTAssertEqual(resolver.resolve("/Users/test/Projects/Shooter/a/b/c/d/e/f"),
                       .project(AgentProject(path: "/Users/test/Projects/Shooter", name: "Shooter")))
        let deep = "/Users/test/Projects/Shooter/a/b/c/d/e/f/g"
        XCTAssertEqual(resolver.resolve(deep), .project(AgentProject(path: deep, name: "g")))
    }

    func testWithoutGitTheCwdIsTheProject() {
        XCTAssertEqual(AgentFixtures.resolver().resolve("/Users/test/Downloads/tool"),
                       .project(AgentProject(path: "/Users/test/Downloads/tool", name: "tool")))
    }

    func testScratchpadSlug() {
        let resolver = AgentFixtures.resolver()
        XCTAssertEqual(resolver.resolve("/private/tmp/claude-501/-Users-test-Projects-Shooter/x"),
                       .scratchpad(slug: "-Users-test-Projects-Shooter"))
        let foreign = "/private/tmp/claude-502/-Users-test-Projects-Shooter/x"
        XCTAssertEqual(resolver.resolve(foreign), .project(AgentProject(path: foreign, name: "x")))
    }

    func testSlugEncoding() {
        XCTAssertEqual(ProjectResolver.slug("/Users/test/Projects/Ram Monitor Mac"),
                       "-Users-test-Projects-Ram-Monitor-Mac")
        XCTAssertEqual(ProjectResolver.slug("/Users/test/Projects/Sprachapp/.claude/worktrees/x"),
                       "-Users-test-Projects-Sprachapp--claude-worktrees-x")
    }

    func testResolverCachesPerCwd() {
        final class Counter { var calls = 0 }
        let counter = Counter()
        let resolver = ProjectResolver(uid: 501, fileExists: { path in
            counter.calls += 1
            return path == "/Users/test/Projects/Shooter/.git"
        })
        let cwd = "/Users/test/Projects/Shooter/src"
        let first = resolver.resolve(cwd)
        let callsAfterFirst = counter.calls
        XCTAssertGreaterThan(callsAfterFirst, 0)
        XCTAssertEqual(resolver.resolve(cwd), first)
        XCTAssertEqual(counter.calls, callsAfterFirst)
    }
}
