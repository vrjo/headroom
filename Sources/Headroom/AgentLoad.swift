import Foundation
import IOKit
import ProcessCore

// M-A1e K1b: Gerüst der Last-Gruppen (E24, E25, R1, R2). Nur Typen und Stubs, die Logik kommt in K3.

struct LoadPart: Equatable { let label: String; let percent: Double }   // percent = Rechneranteil 0–100

struct AgentLoad: Equatable {
    var claudeCPU: Double = 0; var claudeGPU: Double? = nil; var claudeParts: [LoadPart] = []  // ≤ 2
    var chatsCPU: Double = 0; var chatParts: [LoadPart] = []                                 // ≤ 2
    var other: [LoadPart] = []                                                               // ≤ 3, je ≥ 2 %
    var system: Double? = nil      // Rechneranteil 0–100: Gesamt-CPU − eigene gemessene Prozesse, ≥ 0; nil ohne Gesamtwert
}

struct SystemLoad: Equatable { let pid: pid_t; let name: String; let cpuPercent: Double }   // roh wie top
struct GPUClientSample: Equatable { let pid: pid_t; let name: String; let nanoseconds: UInt64 }

/// Gesamt-CPU des Rechners aus Δ-Ticks (Entscheidung 5, Review 1). `ticks` im Aufbau von host_processor_info
/// (PROCESSOR_CPU_LOAD_INFO): je Kern CPU_STATE_MAX (= 4) Zähler user, system, idle, nice.
struct HostCPUMemory {
    /// Σ Δ(nicht idle) / Σ Δ(alle) · 100 über alle Kerne, Δ mit `&-` (Überlauf wie CPUSampler). Erster Lauf, andere
    /// Länge als zuvor, Länge kein Vielfaches von 4 oder Σ Δ == 0 → nil. Merkt sich immer den neuen Stand.
    mutating func share(ticks: [UInt32]) -> Double? { nil }
}

enum HostTicks {
    /// Ein host_processor_info-Aufruf, Werte kopieren, vm_deallocate; Fehler → nil. Kein Prozessstart.
    static func read() -> [UInt32]? { nil }
}

protocol GPUClientReading { func read() -> [GPUClientSample] }
final class IOKitGPUClients: GPUClientReading { func read() -> [GPUClientSample] { [] } }     // R1

struct GPURateMemory {
    /// Proben je PID summieren; Rate = Δns / (Δt · 1e9) · 100, je PID auf 100 gedeckelt. Erster Lauf, neue PID,
    /// Zähler kleiner als zuvor, Δt ≤ 0 → kein Eintrag. Merkt sich den neuen Stand.
    mutating func rates(_ samples: [GPUClientSample], at time: TimeInterval) -> [pid_t: Double] { [:] }
}

enum AgentLoadRules {
    static let claudeAppPrefix = "/Applications/Claude.app/"
    /// "pid 123, Claude Helper" → (123, "Claude Helper"); sonst nil. Name über AgentText.clean, ≤ 30.
    static func parseCreator(_ raw: String?) -> (pid: pid_t, name: String)? { nil }
    static func load(processes: [ProcessSnapshot], chats: [AgentChat], gpu: [pid_t: Double],
                     gpuNames: [pid_t: String], system: [SystemLoad], hostCPU: Double?, cores: Int) -> AgentLoad {
        AgentLoad()
    }
}
