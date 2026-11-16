import Foundation
import IOKit
import ProcessCore

// M-A1e K3: Last-Gruppen (E24, E25), GPU-Leser (R1), GPU-Rate und Gesamt-CPU des Rechners (Entscheidung 5).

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
    private var previous: [UInt32] = []

    /// Σ Δ(nicht idle) / Σ Δ(alle) · 100 über alle Kerne, Δ mit `&-` (Überlauf wie CPUSampler). Erster Lauf, andere
    /// Länge als zuvor, Länge kein Vielfaches von 4 oder Σ Δ == 0 → nil. Merkt sich immer den neuen Stand.
    mutating func share(ticks: [UInt32]) -> Double? {
        let before = previous
        previous = ticks
        let states = Int(CPU_STATE_MAX)
        guard before.count == ticks.count, ticks.count % states == 0 else { return nil }
        var busy: UInt64 = 0
        var total: UInt64 = 0
        for index in ticks.indices {
            let delta = UInt64(ticks[index] &- before[index])
            total &+= delta
            if index % states != Int(CPU_STATE_IDLE) { busy &+= delta }
        }
        guard total > 0 else { return nil }
        return Double(busy) / Double(total) * 100
    }
}

enum HostTicks {
    /// Ein host_processor_info-Aufruf, Werte kopieren, vm_deallocate; Fehler → nil. Kein Prozessstart.
    /// Ein zweiter Aufruf je Takt wäre kein Problem für den Kernel, aber die Zähler gehören dem Sampler allein:
    /// `CPUSampler` hat eigene `previousTicks` und einen anderen Takt.
    static func read() -> [UInt32]? {
        var coreCount: natural_t = 0
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        guard host_processor_info(
            mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &coreCount, &info, &count
        ) == KERN_SUCCESS, let info else { return nil }
        defer {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(bitPattern: info),
                vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.size)
            )
        }
        return UnsafeBufferPointer(start: info, count: Int(count)).map { UInt32(bitPattern: $0) }
    }
}

protocol GPUClientReading { func read() -> [GPUClientSample] }

/// R1: GPU-Zeit je Prozess aus der IORegistry – `IOAccelerator` → Kinder `AGXDeviceUserClient`. Je Client nur die
/// zwei Schlüssel `IOUserClientCreator` und `AppUsage` (nie `…CreateCFProperties`: das baut den ganzen Baum auf).
/// Anders als `GPUSampler` behält er die Beschleuniger nicht; er läuft nur bei offenem Dashboard im 3-s-Takt.
final class IOKitGPUClients: GPUClientReading {
    func read() -> [GPUClientSample] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator
        ) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var samples: [GPUClientSample] = []
        var accelerator = IOIteratorNext(iterator)
        while accelerator != 0 {
            var children: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &children) == KERN_SUCCESS {
                var child = IOIteratorNext(children)
                while child != 0 {
                    // Die CF-Objekte je Client sollen nicht bis zum Ende des Takts liegen bleiben.
                    autoreleasepool {
                        if IOObjectConformsTo(child, "AGXDeviceUserClient") != 0, let sample = Self.sample(of: child) {
                            samples.append(sample)
                        }
                    }
                    IOObjectRelease(child)
                    child = IOIteratorNext(children)
                }
                IOObjectRelease(children)
            }
            IOObjectRelease(accelerator)
            accelerator = IOIteratorNext(iterator)
        }
        return samples
    }

    private static func sample(of client: io_registry_entry_t) -> GPUClientSample? {
        guard let creatorRaw = IORegistryEntryCreateCFProperty(
                client, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0
              ),
              let creator = AgentLoadRules.parseCreator(creatorRaw.takeRetainedValue() as? String),
              let usageRaw = IORegistryEntryCreateCFProperty(
                client, "AppUsage" as CFString, kCFAllocatorDefault, 0
              ),
              let usage = usageRaw.takeRetainedValue() as? [[String: Any]]
        else { return nil }
        // accumulatedGPUTime ist in Nanosekunden; negative oder fremde Werte zählen nicht.
        var nanoseconds: UInt64 = 0
        for entry in usage {
            guard let value = (entry["accumulatedGPUTime"] as? NSNumber)?.int64Value, value > 0 else { continue }
            let (sum, overflow) = nanoseconds.addingReportingOverflow(UInt64(value))
            nanoseconds = overflow ? UInt64.max : sum
        }
        return GPUClientSample(pid: creator.pid, name: creator.name, nanoseconds: nanoseconds)
    }
}

struct GPURateMemory {
    private var previous: [pid_t: UInt64] = [:]
    private var previousTime: TimeInterval?

    /// Proben je PID summieren; Rate = Δns / (Δt · 1e9) · 100, je PID auf 100 gedeckelt. Erster Lauf, neue PID,
    /// Zähler kleiner als zuvor, Δt ≤ 0 → kein Eintrag. Merkt sich den neuen Stand.
    mutating func rates(_ samples: [GPUClientSample], at time: TimeInterval) -> [pid_t: Double] {
        var sums: [pid_t: UInt64] = [:]
        for sample in samples {
            let (sum, overflow) = (sums[sample.pid] ?? 0).addingReportingOverflow(sample.nanoseconds)
            sums[sample.pid] = overflow ? UInt64.max : sum
        }
        let before = previous
        let beforeTime = previousTime
        previous = sums
        previousTime = time
        guard let beforeTime, time > beforeTime else { return [:] }
        let seconds = time - beforeTime
        var result: [pid_t: Double] = [:]
        for (pid, now) in sums {
            guard let old = before[pid], now >= old else { continue }
            result[pid] = min(Double(now - old) / (seconds * 1e9) * 100, 100)
        }
        return result
    }
}

enum AgentLoadRules {
    static let claudeAppPrefix = "/Applications/Claude.app/"
    static let maxCreatorName = 30
    static let maxChatName = 20
    static let minOtherPercent = 2.0

    /// "pid 123, Claude Helper" → (123, "Claude Helper"); sonst nil. Name über AgentText.clean, ≤ 30.
    static func parseCreator(_ raw: String?) -> (pid: pid_t, name: String)? {
        guard let raw, raw.hasPrefix("pid "),
              let comma = raw.firstIndex(of: ",") else { return nil }
        let digits = raw[raw.index(raw.startIndex, offsetBy: 4)..<comma].trimmingCharacters(in: .whitespaces)
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let pid = Int32(digits), pid > 0 else { return nil }
        let name = String(AgentText.clean(String(raw[raw.index(after: comma)...])).prefix(maxCreatorName))
            .trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        return (pid, name)
    }

    static func load(processes: [ProcessSnapshot], chats: [AgentChat], gpu: [pid_t: Double],
                     gpuNames: [pid_t: String], system: [SystemLoad], hostCPU: Double?, cores: Int) -> AgentLoad {
        func share(_ cpu: Double) -> Double { Share.percent(cpuPercent: cpu, cores: cores) }
        var byPID: [pid_t: ProcessSnapshot] = [:]
        for process in processes { byPID[process.pid] = process }

        // Claude: die App selbst plus alle Mitglieder der Claude-Chats.
        let appPIDs = Set(processes.filter { $0.path.hasPrefix(claudeAppPrefix) }.map(\.pid))
        var claudePIDs = appPIDs
        let claudeChats = chats.filter { $0.kind == .chat(.claude) }
        for chat in claudeChats { claudePIDs.formUnion(chat.memberPIDs) }

        var result = AgentLoad()
        result.claudeCPU = claudePIDs.reduce(0) { $0 + share(byPID[$1]?.cpuPercent ?? 0) }
        var claudeParts: [LoadPart] = []
        if !appPIDs.isEmpty {
            claudeParts.append(LoadPart(label: "window", percent: appPIDs.reduce(0) { $0 + share(byPID[$1]?.cpuPercent ?? 0) }))
        }
        for chat in claudeChats {
            let children = chat.memberPIDs.filter { $0 != chat.rootPID }.compactMap { byPID[$0]?.name }
            let label = "\(activityLabel(AgentActivityRules.processActivity(names: children))) (\(chatName(chat)))"
            let percent = Set(chat.memberPIDs).reduce(0) { $0 + share(byPID[$1]?.cpuPercent ?? 0) }
            claudeParts.append(LoadPart(label: label, percent: percent))
        }
        result.claudeParts = largest(claudeParts, 2)
        let claudeRates = claudePIDs.compactMap { gpu[$0] }
        result.claudeGPU = claudeRates.isEmpty ? nil : min(claudeRates.reduce(0, +), 100)

        // Chats: Kinder aller Chats (alle Werkzeuge, nicht left running), je „Prozess · Chat“ zusammengefasst.
        var childPIDs = Set<pid_t>()
        var chatSums: [String: Double] = [:]
        for chat in chats where chat.kind != .leftRunning {
            for pid in chat.memberPIDs where pid != chat.rootPID {
                guard let process = byPID[pid], childPIDs.insert(pid).inserted else { continue }
                let label = "\(AgentText.clean(process.name)) · \(chatName(chat))"
                chatSums[label, default: 0] += share(process.cpuPercent)
            }
        }
        result.chatsCPU = childPIDs.reduce(0) { $0 + share(byPID[$1]?.cpuPercent ?? 0) }
        result.chatParts = largest(chatSums.map { LoadPart(label: $0.key, percent: $0.value) }, 2)

        // Other: eigene Prozesse außerhalb von Claude und den Chat-Kindern, nach App oder Prozessname.
        var otherSums: [String: Double] = [:]
        for process in processes where !claudePIDs.contains(process.pid) && !childPIDs.contains(process.pid) {
            otherSums[groupName(process), default: 0] += share(process.cpuPercent)
        }
        // Frische top-Werte (WindowServer, kernel_task); eine PID, die der Scan schon kennt, zählt nur dort.
        let freshSystem = system.filter { byPID[$0.pid] == nil }
        for entry in freshSystem {
            let label = entry.name == "kernel_task" ? "heat" : AgentText.clean(entry.name)
            otherSums[label, default: 0] += share(entry.cpuPercent)
        }
        var parts = otherSums.map { LoadPart(label: $0.key, percent: $0.value) }
        // PIDs nur mit GPU-Rate (weder im Scan noch in der Systemliste).
        let known = Set(byPID.keys).union(freshSystem.map(\.pid))
        for (pid, rate) in gpu where !known.contains(pid) {
            let name = gpuNames[pid].map { AgentText.clean($0) } ?? ""
            parts.append(LoadPart(label: "\(name.isEmpty ? "pid \(pid)" : name) GPU", percent: rate))
        }
        result.other = largest(parts.filter { $0.percent >= minOtherPercent }, 3)

        // System: Gesamt-CPU minus alles Gemessene, je PID einmal (Claude- und Chat-Gruppe überlappen).
        if let hostCPU {
            let own = processes.reduce(0) { $0 + share($1.cpuPercent) } + freshSystem.reduce(0) { $0 + share($1.cpuPercent) }
            result.system = max(0, hostCPU - own)
        }
        return result
    }

    private static func activityLabel(_ activity: ProcessActivity?) -> String {
        switch activity {
        case .testing: return "Testing"
        case .building: return "Building"
        case .devServer: return "Dev server"
        case nil: return "chat"
        }
    }

    /// `project?.name`, sonst Titel (≤ 20), sonst „chat“.
    private static func chatName(_ chat: AgentChat) -> String {
        if let name = chat.project?.name {
            let cleaned = AgentText.clean(name)
            if !cleaned.isEmpty { return cleaned }
        }
        let title = String(AgentText.clean(chat.title).prefix(maxChatName)).trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? "chat" : title
    }

    /// Erster `*.app`-Pfadteil ohne Endung, sonst der Prozessname.
    private static func groupName(_ process: ProcessSnapshot) -> String {
        if let app = process.path.split(separator: "/").first(where: { $0.hasSuffix(".app") }) {
            let name = AgentText.clean(String(app.dropLast(4)))
            if !name.isEmpty { return name }
        }
        return AgentText.clean(process.name)
    }

    /// Die größten `count` Teile; bei Gleichstand nach Name, damit die Reihenfolge nicht springt.
    private static func largest(_ parts: [LoadPart], _ count: Int) -> [LoadPart] {
        Array(parts.sorted { $0.percent != $1.percent ? $0.percent > $1.percent : $0.label < $1.label }.prefix(count))
    }
}
