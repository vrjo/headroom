import Foundation
import ProcessCore
@testable import Headroom

/// Lade-Hilfe für die Agenten-Tests: Prozesslisten und Sitzungsdateien aus `Fixtures/`.
/// Der Ordner wird über den Quelldateipfad gefunden, nicht über `Bundle.module` – er ist im
/// Testziel ausgeschlossen (Package.swift), damit SwiftPM ihn nicht als Ressource verpackt.
enum AgentFixtures {
    private struct Entry: Decodable {
        let pid: Int32
        let ppid: Int32
        let start: Int64
        let name: String
        let path: String
        let cwd: String?
        let footprintMiB: UInt64
        let cpu: Double
    }

    private struct File: Decodable {
        let existing: [String]
        let projectSlugs: [String]
        let starts: [String: Int64]
        let scenarios: [String: [Entry]]
    }

    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures", isDirectory: true)

    private static let file: File = {
        let data = try! Data(contentsOf: folder.appendingPathComponent("agents.json"))
        return try! JSONDecoder().decode(File.self, from: data)
    }()

    static var projectSlugs: Set<String> { Set(file.projectSlugs) }

    static var directory: SessionDirectory {
        SessionDirectory(url: folder.appendingPathComponent("sessions", isDirectory: true))
    }

    static func snapshots(_ scenario: String) -> [ProcessSnapshot] {
        file.scenarios[scenario]!.map { entry in
            ProcessSnapshot(
                identity: ProcessCore.ProcessIdentity(pid: entry.pid, startedAtMicroseconds: entry.start),
                ppid: entry.ppid,
                uid: getuid(),
                name: entry.name,
                path: entry.path,
                cwd: entry.cwd,
                footprint: entry.footprintMiB * 1_048_576,
                cpuPercent: entry.cpu
            )
        }
    }

    static func start(_ scenario: String, pid: pid_t) -> Int64 {
        file.scenarios[scenario]!.first { $0.pid == pid }!.start
    }

    /// Echter Start (µs) der Prozesse hinter den Sitzungs-Fixtures, aus `ps -o lstart` abgeleitet.
    static func realStart(_ pid: pid_t) -> Int64 {
        file.starts[String(pid)]!
    }

    /// Liest für jede PID die Sitzungsdatei; nur Treffer bleiben (wie der Sampler es tun wird).
    static func sessions(for processes: [ProcessSnapshot]) -> [pid_t: SessionFile] {
        var result: [pid_t: SessionFile] = [:]
        for process in processes {
            if let session = directory.read(pid: process.pid) {
                result[process.pid] = session
            }
        }
        return result
    }

    static func resolver() -> ProjectResolver {
        let existing = Set(file.existing)
        return ProjectResolver(uid: 501, fileExists: { existing.contains($0) })
    }
}
