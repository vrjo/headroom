import Foundation
import ProcessCore

/// Quit an einer „left running“-Zeile (DASH §2.2, E8). Beendet wird genau die Waisen-PID mit SIGTERM –
/// nie ein Kind, nie ein Chat. Die Prüfung läuft gegen eine frische Messung unmittelbar vor dem Signal;
/// `ProcessScanner.terminate` prüft danach noch einmal Identität und Besitzer gegen den Kernel.
enum LeftRunningQuit {
    enum Refusal: Equatable {
        case notLeftRunning, protectedPID, gone, restarted, foreignUser, partOfAgent, noLongerLeftRunning
    }

    enum Verdict: Equatable {
        case quit(ProcessEntry), refuse(Refusal)
    }

    /// Adapter E8: Startzeit-µs 1:1, killable = (uid == ownUID). Der Beenden-Pfad bleibt unverändert.
    static func entry(from snapshot: ProcessSnapshot, ownUID: uid_t) -> ProcessEntry {
        ProcessEntry(
            identity: .init(pid: snapshot.pid, startedAtMicroseconds: snapshot.identity.startedAtMicroseconds),
            name: snapshot.name, path: snapshot.path,
            footprint: snapshot.footprint, cpuPercent: snapshot.cpuPercent,
            uid: snapshot.uid, ppid: snapshot.ppid,
            killable: snapshot.uid == ownUID
        )
    }

    /// Die Reihenfolge der Verweigerungen ist Vertrag: die erste gewinnt.
    static func check(_ chat: AgentChat, fresh: AgentReport, processes: [ProcessSnapshot], ownUID: uid_t) -> Verdict {
        guard chat.kind == .leftRunning else { return .refuse(.notLeftRunning) }
        guard chat.rootPID > 1 else { return .refuse(.protectedPID) }
        let pid = chat.rootPID
        guard let snapshot = processes.first(where: { $0.pid == pid }) else { return .refuse(.gone) }
        guard snapshot.identity.startedAtMicroseconds == chat.rootStartMicroseconds else { return .refuse(.restarted) }
        guard snapshot.uid == ownUID else { return .refuse(.foreignUser) }

        // memberPIDs dienen hier nur der Prüfung: Wer inzwischen zu einem Agenten gehört, bleibt unberührt.
        let belongsToAgent = fresh.chats.contains {
            $0.kind != .leftRunning && ($0.rootPID == pid || $0.memberPIDs.contains(pid))
        } || fresh.apps.contains { $0.memberPIDs.contains(pid) }
        guard !belongsToAgent else { return .refuse(.partOfAgent) }

        let stillLeftRunning = fresh.chats.contains {
            $0.kind == .leftRunning && $0.id == chat.id && $0.rootPID == pid
        }
        guard stillLeftRunning else { return .refuse(.noLongerLeftRunning) }

        return .quit(entry(from: snapshot, ownUID: ownUID))
    }

    /// Zwei Klicks auf dieselbe Zeile innerhalb von `Tuning.forceArmWindow` (30 s) = bestätigt.
    struct Arming: Equatable {
        private(set) var id: String?
        private(set) var at: Date?

        /// true = zweiter Klick, bestätigt (Zustand danach leer). false = jetzt scharfgeschaltet.
        mutating func press(id: String, now: Date) -> Bool {
            if self.id == id, let at, now.timeIntervalSince(at) < Tuning.forceArmWindow {
                reset()
                return true
            }
            self.id = id
            self.at = now
            return false
        }

        mutating func reset() {
            id = nil
            at = nil
        }
    }
}
