import XCTest
import Darwin
@testable import ProcessCore

final class OpenFilesTests: XCTestCase {
    func testOwnOpenFileListed() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { XCTFail("OpenFilesTests.swift"); return }
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fixture.jsonl").path
        let descriptor = Darwin.open(path, O_CREAT | O_RDWR | O_CLOEXEC, mode_t(0o600))
        guard descriptor >= 0 else { XCTFail("OpenFilesTests.swift"); return }
        defer { close(descriptor) }
        var resolved = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard realpath(path, &resolved) != nil else { XCTFail("OpenFilesTests.swift"); return }
        let expected = String(cString: resolved)
        let paths = OpenFiles.vnodePaths(pid: getpid())
        XCTAssertTrue(paths?.contains(expected) == true, "OpenFilesTests.swift")
        XCTAssertTrue(OpenFiles.maxDescriptors == 4096, "OpenFilesTests.swift")
    }

    func testDeadPidIsNil() {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        do { try child.run() } catch { XCTFail("OpenFilesTests.swift"); return }
        child.waitUntilExit()
        let paths = OpenFiles.vnodePaths(pid: child.processIdentifier)
        XCTAssertTrue(paths == nil || paths?.isEmpty == true, "OpenFilesTests.swift")
    }
}
