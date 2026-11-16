import XCTest
@testable import Headroom

/// Review Z zu M-A1d K2: Randfälle des Frische-Filters. Alles synthetisch im Temp-Ordner.
final class AgentTranscriptReviewTests: XCTestCase {
    func testFutureModificationTimeIsNotRunning() throws {
        let projects = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentTranscriptReviewTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: projects) }
        let slug = "-Users-test-Shooter"
        let subagents = projects.appendingPathComponent("\(slug)/s-001/subagents", isDirectory: true)
        try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
        let now = Date()
        try "{\"agentType\":\"umsetzer\"}".write(to: subagents.appendingPathComponent("agent-a1.meta.json"),
                                                atomically: true, encoding: .utf8)
        let jsonl = subagents.appendingPathComponent("agent-a1.jsonl")
        try "{\"type\":\"user\"}\n".write(to: jsonl, atomically: true, encoding: .utf8)
        let directory = TranscriptDirectory(url: projects)
        var memory = SubagentMemory()

        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: jsonl.path)
        XCTAssertEqual(directory.runningSubagents(slug: slug, sessionId: "s-001", ids: ["a1"], now: now,
                                                  memory: &memory), ["umsetzer"])

        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(3600)],
                                              ofItemAtPath: jsonl.path)
        XCTAssertEqual(directory.runningSubagents(slug: slug, sessionId: "s-001", ids: ["a1"], now: now,
                                                  memory: &memory), [])
    }
}
