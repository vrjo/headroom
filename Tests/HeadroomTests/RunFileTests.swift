import XCTest
import Darwin
@testable import Headroom

final class RunFileTests: XCTestCase {
    private var temporary: URL!
    private var root: String { temporary.appendingPathComponent("root").path }

    override func setUp() {
        super.setUp()
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(atPath: root + "/2026/11/17", withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: temporary.appendingPathComponent("outside"), withIntermediateDirectories: true)
        } catch { XCTFail("RunFileTests.swift") }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: temporary)
        super.tearDown()
    }

    @discardableResult private func file(_ name: String = "rollout-x-1.jsonl", outside: Bool = false) -> String {
        let parent = outside ? temporary.appendingPathComponent("outside").path : root + "/2026/11/17"
        let path = parent + "/" + name
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: Data("invented\n".utf8)), "RunFileTests.swift")
        return path
    }

    private func openFile(_ path: String, kind: RunFileKind = .codexRollout, uid: uid_t = getuid()) -> RunFileOpened? {
        RunFile.open(path, kind: kind, root: root, uid: uid)
    }

    private func rejected(_ path: String, uid: uid_t = getuid()) {
        let opened = openFile(path, uid: uid)
        if let opened { close(opened.descriptor) }
        XCTAssertTrue(opened == nil, "RunFileTests.swift")
    }

    func testValidFileOpens() {
        guard let opened = openFile(file()) else { XCTFail("RunFileTests.swift"); return }
        defer { close(opened.descriptor) }
        XCTAssertTrue(opened.size == 9, "RunFileTests.swift")
        var bytes = [UInt8](repeating: 0, count: 9)
        XCTAssertTrue(read(opened.descriptor, &bytes, bytes.count) == 9, "RunFileTests.swift")
        XCTAssertTrue(bytes == Array("invented\n".utf8), "RunFileTests.swift")
        XCTAssertTrue(fcntl(opened.descriptor, F_GETFD) & FD_CLOEXEC != 0, "RunFileTests.swift")
        XCTAssertTrue(fcntl(opened.descriptor, F_GETFL) & O_NONBLOCK != 0, "RunFileTests.swift")
    }

    func testSymlinkAsFile() {
        let target = file()
        let path = root + "/rollout-link.jsonl"
        XCTAssertTrue(symlink(target, path) == 0, "RunFileTests.swift")
        rejected(path)
    }

    func testSymlinkInParentOutside() {
        _ = file(outside: true)
        let parent = root + "/linked"
        XCTAssertTrue(symlink(temporary.appendingPathComponent("outside").path, parent) == 0, "RunFileTests.swift")
        rejected(parent + "/rollout-x-1.jsonl")
    }

    func testHardLink() {
        let path = file()
        XCTAssertTrue(link(path, root + "/rollout-hard.jsonl") == 0, "RunFileTests.swift")
        rejected(path)
        rejected(root + "/rollout-hard.jsonl")
    }

    func testOutsideRoot() { rejected(file(outside: true)) }
    func testForeignOwner() { rejected(file(), uid: getuid() + 1) }

    func testFifo() {
        let path = root + "/rollout-fifo.jsonl"
        XCTAssertTrue(mkfifo(path, mode_t(0o600)) == 0, "RunFileTests.swift")
        rejected(path)
    }

    func testWrongName() {
        let path = file("notes.jsonl")
        XCTAssertFalse(RunFile.passesNameFilter(path, kind: .codexRollout), "RunFileTests.swift")
        rejected(path)
        let long = "/" + String(repeating: "a", count: 1008) + "/rollout-x.jsonl"
        XCTAssertTrue(long.utf8.count == 1025, "RunFileTests.swift")
        XCTAssertFalse(RunFile.passesNameFilter(long, kind: .codexRollout), "RunFileTests.swift")
        rejected(long)
    }

    func testNameFilterAndRoots() {
        XCTAssertTrue(RunFile.maxPathBytes == 1024, "RunFileTests.swift")
        XCTAssertTrue(RunFile.root(for: .codexRollout, home: root) == root + "/.codex/sessions", "RunFileTests.swift")
        XCTAssertTrue(RunFile.root(for: .agyTranscript, home: root) == root + "/.gemini/antigravity-cli/brain", "RunFileTests.swift")
        for path in ["rollout-x.jsonl", "./rollout-x.jsonl", "/rollout-x.jsonl/", "/xrollout-x.jsonl", "/rollout-x.jsonl.bak"] {
            XCTAssertFalse(RunFile.passesNameFilter(path, kind: .codexRollout), "RunFileTests.swift")
        }
        let boundary = "/" + String(repeating: "a", count: 1007) + "/rollout-x.jsonl"
        XCTAssertTrue(boundary.utf8.count == 1024 && RunFile.passesNameFilter(boundary, kind: .codexRollout), "RunFileTests.swift")
        let multibyte = "/" + String(repeating: "ä", count: 505) + "/rollout-x.jsonl"
        XCTAssertFalse(RunFile.passesNameFilter(multibyte, kind: .codexRollout), "RunFileTests.swift")
        XCTAssertTrue(RunFile.passesNameFilter("/rollout-.jsonl", kind: .codexRollout), "RunFileTests.swift")
        XCTAssertFalse(RunFile.passesNameFilter("/rollout-x.jsonl", kind: .agyTranscript), "RunFileTests.swift")
        XCTAssertFalse(RunFile.passesNameFilter("/xtranscript.jsonl", kind: .agyTranscript), "RunFileTests.swift")
        guard let opened = openFile(file("transcript.jsonl"), kind: .agyTranscript) else { XCTFail("RunFileTests.swift"); return }
        close(opened.descriptor)
    }

    func testDirectoryIsRejected() {
        let path = root + "/rollout-directory.jsonl"
        do { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false) }
        catch { XCTFail("RunFileTests.swift"); return }
        rejected(path)
    }

    func testReplacedAfterOpenChangesIdentity() {
        let path = file()
        guard let first = openFile(path) else { XCTFail("RunFileTests.swift"); return }
        defer { close(first.descriptor) }
        let replacement = file("rollout-replacement.jsonl")
        XCTAssertTrue(rename(replacement, path) == 0, "RunFileTests.swift")
        guard let second = openFile(path) else { XCTFail("RunFileTests.swift"); return }
        defer { close(second.descriptor) }
        XCTAssertTrue(first.identity != second.identity, "RunFileTests.swift")
    }

    func testMatchNone() {
        XCTAssertTrue(RunFile.match([], kind: .codexRollout, root: root) == .none, "RunFileTests.swift")
        let paths = [file("notes.jsonl"), root + "/rollout-missing.jsonl", file(outside: true)]
        XCTAssertTrue(RunFile.match(paths, kind: .codexRollout, root: root) == .none, "RunFileTests.swift")
    }

    func testMatchAmbiguous() {
        let first = file()
        let second = file("rollout-x-2.jsonl")
        XCTAssertTrue(RunFile.match([first, second], kind: .codexRollout, root: root) == .ambiguous, "RunFileTests.swift")
        XCTAssertTrue(RunFile.match([first, first], kind: .codexRollout, root: root) == .found(first), "RunFileTests.swift")
    }

    func testProbeEightAttempts() {
        var probe = RunFileProbe()
        XCTAssertTrue(RunFileProbe.maxAttempts == 8, "RunFileTests.swift")
        for count in 1...7 {
            probe.record(.none)
            XCTAssertTrue(probe.state == .searching && probe.attempts == count, "RunFileTests.swift")
        }
        probe.record(.none)
        XCTAssertTrue(probe.state == .withoutFile && probe.attempts == 8, "RunFileTests.swift")
        let terminal = probe
        probe.record(.found("invented"))
        probe.record(.none)
        XCTAssertTrue(probe == terminal, "RunFileTests.swift")
        var ambiguous = RunFileProbe()
        ambiguous.record(.ambiguous)
        XCTAssertTrue(ambiguous.state == .withoutFile && ambiguous.attempts == 0, "RunFileTests.swift")
        ambiguous.record(.found("invented"))
        XCTAssertTrue(ambiguous.state == .withoutFile, "RunFileTests.swift")
    }

    func testProbeFoundAndGiveUp() {
        var probe = RunFileProbe()
        probe.record(.none)
        probe.record(.found("invented"))
        let found = probe
        for match: RunFileMatch in [.none, .ambiguous, .found("other")] { probe.record(match) }
        XCTAssertTrue(probe == found && probe.state == .found("invented") && probe.attempts == 1, "RunFileTests.swift")
        probe.giveUp()
        XCTAssertTrue(probe.state == .withoutFile, "RunFileTests.swift")
        var searching = RunFileProbe()
        searching.giveUp()
        XCTAssertTrue(searching.state == .withoutFile && searching.attempts == 0, "RunFileTests.swift")
    }
}
