import Foundation
import AppKit
import Security
import Darwin
import Combine

// MARK: - Einzelprozess

/// Eine PID allein bezeichnet keinen Prozess dauerhaft: macOS vergibt sie nach dem
/// Beenden erneut. Für Anzeigen ist das nur unschön, beim Beenden wäre es gefährlich.
/// Deshalb gehört die Startzeit zu jeder Identität und wird unmittelbar vor einem
/// Signal noch einmal gegen den Kernel geprüft.
struct ProcessIdentity: Hashable, Sendable {
    let pid: pid_t
    let startedAtMicroseconds: Int64

    init(pid: pid_t, startedAtMicroseconds: Int64) {
        self.pid = pid
        self.startedAtMicroseconds = startedAtMicroseconds
    }

    init(record: kinfo_proc) {
        let started = record.kp_proc.p_starttime
        self.init(
            pid: record.kp_proc.p_pid,
            startedAtMicroseconds: Int64(started.tv_sec) * 1_000_000 + Int64(started.tv_usec)
        )
    }

    /// Prüft Identität und Besitzer in einem einzigen frischen Kernel-Schnappschuss.
    /// PIDs 0 und 1 werden unabhängig von allen übrigen Angaben nie als Ziel akzeptiert.
    func isCurrent(expectedUID: uid_t) -> Bool {
        guard pid > 1 else { return false }
        var record = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &record, &size, nil, 0) == 0,
              size >= MemoryLayout<kinfo_proc>.size,
              record.kp_proc.p_pid == pid,
              record.kp_eproc.e_ucred.cr_uid == expectedUID
        else { return false }
        return self == ProcessIdentity(record: record)
    }
}

struct ProcessEntry: Identifiable, Hashable {
    let identity: ProcessIdentity
    var pid: pid_t { identity.pid }
    let name: String
    let path: String
    let footprint: UInt64
    /// Prozessoranteil seit dem letzten Scan, wie in `top`: 100 je voll genutztem
    /// Kern, kann also über 100 liegen.
    let cpuPercent: Double
    let uid: uid_t
    let ppid: pid_t
    /// Nur eigene Prozesse dürfen beendet werden. Fremde (root) sind rein informativ.
    let killable: Bool
    var gpuTimeNS: UInt64? = nil
    var executableName: String? = nil
    var rawName: String { executableName ?? name }

    var id: ProcessIdentity { identity }
}

// MARK: - Gruppe

struct AppGroup: Identifiable {
    var id: String
    var name: String
    var bundleURL: URL?
    var processes: [ProcessEntry]
    /// Einmal beim Scan geholt statt bei jedem Zeichnen — `NSWorkspace.icon` geht
    /// sonst pro Bildaufbau und Zeile ans Dateisystem.
    var icon: NSImage?
    /// System- oder Hintergrunddienst. Bleibt in den Daten und wird je Ansicht
    /// gefiltert: die RAM-Liste blendet solche Gruppen standardmäßig aus, die
    /// CPU-Liste zeigt sie — WindowServer und kernel_task gehören dort hin.
    var isSystem = false
    /// Die Bundle-Kennungen, aus denen eine Herstellergruppe besteht. Der Schutz vor
    /// dem Beenden prüft auch sie: sonst ginge er verloren, sobald eine App aus der
    /// Herstellergruppe herausfällt oder in eine hineinwächst.
    var memberIDs: [String] = []

    /// Summe der Prozesse. Achtung: gemeinsam genutzte Seiten werden dabei mehrfach
    /// gezählt, die Gruppensumme liegt also etwas über dem tatsächlich freiwerdenden
    /// Speicher. Die Aktivitätsanzeige macht in ihrer Baumansicht dasselbe.
    var total: UInt64 { processes.reduce(0) { $0 &+ $1.footprint } }
    /// Prozessoranteil der Gruppe — anders als beim Speicher eine ehrliche Summe,
    /// CPU-Zeit wird nicht geteilt.
    var cpu: Double { processes.reduce(0) { $0 + $1.cpuPercent } }
    var gpuTimeNS: UInt64 { processes.reduce(0) { $0 + ($1.gpuTimeNS ?? 0) } }
    var highCPUSeconds: TimeInterval = 0
    var isRunaway: Bool { highCPUSeconds >= 180 }
    var largest: UInt64 { processes.map(\.footprint).max() ?? 0 }
    /// Ob **irgendein** Teil beendet werden kann.
    var killable: Bool { processes.contains { $0.killable } }
    /// Ob **alles** beendet werden kann.
    ///
    /// Der Unterschied ist der ganze Fehler: Citrix Workspace hat sechs Prozesse, drei
    /// gehören dem Benutzer und drei gehören root. Die Gruppe galt als beendbar, weil
    /// eines ihrer Teile es ist — der Knopf versprach also etwas, das er nie einlösen
    /// konnte. Die drei Prozesse von root überleben jedes Signal, und das Programm blieb
    /// in der Liste stehen, als hätte der Klick nichts getan.
    var fullyKillable: Bool { processes.allSatisfy(\.killable) }
    /// Wie viele Teile sich der Beendigung entziehen.
    var rootProcessCount: Int { processes.filter { !$0.killable }.count }

    /// Der Prozess, der die App repräsentiert — an ihn geht das freundliche Beenden.
    var leadProcess: ProcessEntry? {
        guard let bundleURL else { return processes.max { $0.footprint < $1.footprint } }
        let executables = bundleURL.appendingPathComponent("Contents/MacOS").path
        return processes.first { $0.path.hasPrefix(executables) }
            ?? processes.max { $0.footprint < $1.footprint }
    }
}

struct RunawayTracker {
    private var starts: [String: (since: Double, identities: Set<ProcessIdentity>)] = [:]

    mutating func update(_ groups: inout [AppGroup], at now: Double) {
        let previous = starts
        starts = [:]
        for index in groups.indices {
            groups[index].highCPUSeconds = 0
            guard groups[index].killable, groups[index].cpu >= 95 else { continue }
            let key = groups[index].id
            let active = Set(groups[index].processes.filter { $0.cpuPercent > 0 }.map(\.identity))
            var since = now
            if let last = previous[key], !active.isDisjoint(with: last.identities) {
                since = min(last.since, now)
            }
            starts[key] = (since, active)
            groups[index].highCPUSeconds = now - since
        }
    }
}

/// A delayed top result can only enrich the exact executable sampled at launch.
struct ProcessExecution: Hashable, Sendable {
    let identity: ProcessIdentity
    let path: String
    let rawName: String
    let uid: uid_t

    init(_ entry: ProcessEntry) {
        identity = entry.identity
        path = entry.path
        rawName = entry.rawName
        uid = entry.uid
    }
}

struct SystemCPUObservation: Sendable {
    typealias Stats = (memory: UInt64, cpu: Double)

    struct Request: Sendable {
        let id = UUID()
        let epoch: UInt64
        let executions: [ProcessExecution]
    }

    static let backgroundHandover: TimeInterval = 30
    let requestID: UUID
    let epoch: UInt64
    let observedAt: Date
    let observedUptime: TimeInterval
    let stats: [ProcessExecution: Stats]

    init(request: Request, observedAt: Date, observedUptime: TimeInterval, parsed: [pid_t: Stats]) {
        requestID = request.id
        epoch = request.epoch
        self.observedAt = observedAt
        self.observedUptime = observedUptime
        var matches: [ProcessExecution: Stats] = [:]
        for execution in request.executions {
            matches[execution] = parsed[execution.identity.pid]
        }
        stats = matches
    }
}

// MARK: - Scanner

@MainActor
final class ProcessScanner {
    private let attribution = ProcessAttribution()
    private var runaways = RunawayTracker()
    private var energyTracker = ProcessEnergyTracker()
    private var gpuTracker = GPUActivityTracker()
    private let followUp = ProcessEnergyFollowUp()
    private var wakeObserver: AnyCancellable?
    private(set) var lastPowerSnapshot = ProcessPowerSnapshot()
    private(set) var lastGPUSnapshot = GPUActivitySnapshot()
    private(set) var lastMeasuredCPUFresh = false
    private(set) var lastMeasuredSystemCPUFresh = false
    private(set) var lastSystemCPUObservation: SystemCPUObservation?
    private(set) var lastHistoryGPUSnapshot = GPUActivitySnapshot()
    private(set) var lastHistoryPowerSnapshot = ProcessPowerSnapshot()
    private(set) var systemStatsRequestCount = 0
    private(set) var lastScanError: Int32?
    var uptime = { ProcessInfo.processInfo.systemUptime }
    var readGPU = GPUActivitySampler().read

    init() {
        wakeObserver = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in self?.invalidateSamples() }
    }

    // MonitorModel calls this on every non-Power scan, even in the foreground.
    // Hide the published rows but retain the bounded, identity-keyed CPU window.
    func resetEnergyTracking() {
        followUp.cancel()
        lastPowerSnapshot = .init()
    }

    private func resetHistoryResults() {
        lastMeasuredCPUFresh = false
        lastMeasuredSystemCPUFresh = false
        lastSystemCPUObservation = nil
        lastHistoryGPUSnapshot = .init()
        lastHistoryPowerSnapshot = .init()
    }

    func invalidateSamples() {
        resetHistoryResults()
        resetEnergyTracking()
        energyTracker.reset()
        gpuTracker = .init()
        lastGPUSnapshot = .init()
        previousCPUTime.removeAll()
        runaways = .init()
        systemEpoch += 1
        pendingSystemRequest = nil
        systemCache = nil
    }

    // Austauschbar, damit auch auf Macs mit Energiezähler der V4-Rückfall prüfbar ist.
    var readV6: (pid_t) -> rusage_info_v6? = { pid in
        var usage = rusage_info_v6()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        return result == 0 ? usage : nil
    }

    private var teamIDCache: [String: String] = [:]
    /// Signaturprüfungen gehen an `securityd` und können Datenträgerzugriffe
    /// auslösen. AppKit meldet sie deshalb ausdrücklich als Fehler, wenn sie auf dem
    /// Hauptfaden laufen. Fehlende und gerade laufende Abfragen werden getrennt
    /// gemerkt, damit weder ein unsigniertes Bundle noch ein langsamer Dienst bei
    /// jedem Scan erneut Arbeit erzeugt.
    private var missingTeamIDs: Set<String> = []
    private var pendingTeamIDs: Set<String> = []
    private var displayNameCache: [ProcessIdentity: (raw: String, display: String)] = [:]
    private var iconCache: [String: NSImage] = [:]
    /// Kumulierte CPU-Zeit je Prozess beim letzten Scan — die Differenz geteilt durch
    /// die verstrichene Zeit ist der Prozentwert. Kein zusätzlicher Systemaufruf:
    /// `proc_pid_rusage` liefert die CPU-Zeit ohnehin mit der Speichermessung.
    private var previousCPUTime: [ProcessIdentity: (stamp: Double, nanoseconds: UInt64, percent: Double)] = [:]
    /// rusage-Zeiten kommen in Mach-Einheiten; einmal umgerechnet, nie wieder.
    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(info.numer), UInt64(info.denom))
    }()
    private struct SystemCache {
        let observation: SystemCPUObservation
        let receivedUptime: TimeInterval
        var pendingHistory = true
        var legacyFresh = true
    }
    private var systemEpoch: UInt64 = 0
    private var pendingSystemRequest: UUID?
    private var systemCache: SystemCache?
    private var handoverLimit: TimeInterval = 0
    var runSystemStats: (SystemCPUObservation.Request,
                         @escaping @MainActor @Sendable (SystemCPUObservation) -> Void) -> Void = { request, finish in
        Task.detached(priority: .utility) {
            let data = ProcessScanner.fetchTopOutput()
            // Stamp round two here, before parsing or waiting for the main actor.
            let date = Date()
            let uptime = ProcessInfo.processInfo.systemUptime
            let parsed = data.flatMap { String(data: $0, encoding: .utf8) }.map(ProcessScanner.parseTopRound2)
            await finish(SystemCPUObservation(request: request, observedAt: date,
                                              observedUptime: uptime, parsed: parsed ?? [:]))
        }
    }
    private let ownUID = getuid()

    /// macOS' eigene Zuordnung „welcher Prozess ist eigentlich verantwortlich“.
    /// Wird intern u.a. für Datenschutz-Dialoge benutzt und ist hier die zweite
    /// Stufe der Kaskade, wenn ein Prozess selbst nicht in einem App-Bundle liegt.
    static let responsiblePID: (@convention(c) (pid_t) -> pid_t)? = {
        guard let handle = dlopen(nil, RTLD_NOW) else { return nil }
        guard let symbol = dlsym(handle, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (pid_t) -> pid_t).self)
    }()

    /// Pfade, unter denen Apples eigene Programme und Dienste liegen. Eine Liste für
    /// alle, die danach fragen — die Hintergrunddienst-Erkennung und „Close all“
    /// dürfen nicht auseinanderlaufen.
    static let systemRoots = [
        "/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/",
        "/bin/", "/sbin/", "/Library/Apple/"
    ]

    /// Meldet sich einmal, wenn ausstehende Team-ID-Abfragen neue Ergebnisse gebracht
    /// haben. Ohne diesen Anstoß fasste erst der nächste Takt-Scan zusammen — bis zu
    /// 30 Sekunden stand eine neue App als eigene, ungeschützte Zeile da.
    var onTeamIDsResolved: (() -> Void)?
    private var resolvedNewTeamID = false

    // MARK: Öffentlich

    struct ScanContext {
        var foreground = false
        var showPower = false
        var showGPU = false
        var recordHistory = false
        var systemTotal: Double?
        var refresh: (() -> Void)?
    }

    func scan(includeSystem: Bool, mergeByTeamID: Bool, measureEnergy: Bool = false) -> [AppGroup] {
        scan(includeSystem: includeSystem, mergeByTeamID: mergeByTeamID,
             context: ScanContext(foreground: measureEnergy, showPower: measureEnergy))
    }

    // MonitorModel passes an explicit open/closed age on every scan. Consult
    // its existing SMC reading only on foreground scans, never during startup.
    func scan(includeSystem: Bool, mergeByTeamID: Bool, systemStatsMaxAge: TimeInterval,
              measureEnergy: Bool = false) -> [AppGroup] {
        var context = ScanContext(foreground: measureEnergy, showPower: measureEnergy)
        if systemStatsMaxAge == Tuning.systemStatsMaxAgeOpen {
            let model = MonitorModel.shared
            context.foreground = true
            context.showGPU = model.page == .main && model.metric == .gpu
            context.systemTotal = model.power.systemTotal
            context.refresh = { [weak model] in
                guard let model, model.isMeasuringProcessPower else { return }
                model.refreshProcesses()
            }
        }
        return scan(includeSystem: includeSystem, mergeByTeamID: mergeByTeamID,
                    systemStatsMaxAge: systemStatsMaxAge, context: context)
    }

    func scan(includeSystem: Bool, mergeByTeamID: Bool, systemStatsMaxAge: TimeInterval = 10,
              context: ScanContext) -> [AppGroup] {
        let power = context.foreground && context.showPower
        let gpu = context.foreground && (context.showGPU || power)
        let collectHistory = context.recordHistory
        let needV6 = context.foreground || collectHistory
        let needGPU = gpu || collectHistory
        resetHistoryResults()
        if !power { resetEnergyTracking() }
        if !needGPU { gpuTracker = .init() }
        lastGPUSnapshot = .init()
        lastScanError = nil
        let records = processRecords()
        guard lastScanError == nil else {
            invalidateSamples()
            if power { lastPowerSnapshot.status = .unavailable }
            if gpu { lastGPUSnapshot.status = .unavailable }
            return []
        }
        let now = uptime()
        var readings: [ProcessEnergyTracker.Reading] = []
        var entries = liveProcesses(records, measureEnergy: needV6, readings: &readings, at: now)
        if includeSystem {
            enrichSystemProcesses(&entries, maxAge: systemStatsMaxAge, foreground: context.foreground)
        }

        var activity = GPUActivitySnapshot()
        if needGPU {
            let clients = readGPU()
            let identities = Dictionary(entries.map { ($0.pid, $0.identity) }, uniquingKeysWith: { _, last in last })
            activity = gpuTracker.update(clients, identities: identities, at: uptime(),
                                         maxInterval: gpu ? ProcessEnergyTracker.maximumInterval
                                                          : ProcessEnergyTracker.historyMaximumInterval)
            for index in entries.indices {
                entries[index].gpuTimeNS = activity.nanoseconds[entries[index].identity]
            }
        }

        let ownPID = getpid()
        // Keep the entire parent table, but avoid signature/icon lookups for
        // protected services that contribute to none of the requested metrics.
        func hasUsage(_ entry: ProcessEntry) -> Bool {
            entry.pid != ownPID && (entry.killable || includeSystem)
                && (entry.footprint > 0 || entry.cpuPercent > 0)
        }
        let groups = attribution.groups(
            entries, mergeByTeamID: mergeByTeamID,
            include: { hasUsage($0) || ((power || collectHistory) && $0.uid == self.ownUID) || ($0.gpuTimeNS ?? 0) > 0 },
            responsible: { Self.responsiblePID?($0) ?? 0 }, teamID: teamID, icon: icon
        )
        if needGPU {
            activity.groups = groups.compactMap { group in
                var row = group
                row.processes.removeAll { ($0.gpuTimeNS ?? 0) == 0 }
                return row.processes.isEmpty ? nil : row
            }.sorted { $0.gpuTimeNS > $1.gpuTimeNS }
            if gpu { lastGPUSnapshot = activity }
            if activity.status == .ready, activity.isFresh { lastHistoryGPUSnapshot = activity }
        }
        if needV6 {
            let result = energyTracker.update(readings: readings, at: now,
                                              maxInterval: power ? ProcessEnergyTracker.maximumInterval
                                                                 : ProcessEnergyTracker.historyMaximumInterval)
            let fresh = result.status == .ready && result.isFresh
            if power || (collectHistory && fresh) {
                let snapshot = ProcessPowerSnapshot.decompose(result, groups: groups, gpu: activity,
                                                               systemTotal: context.systemTotal)
                if fresh { lastHistoryPowerSnapshot = snapshot }
                if power { lastPowerSnapshot = snapshot }
            }
            if power {
                if result.status == .measuring, let refresh = context.refresh {
                    followUp.schedule(refresh)
                } else {
                    followUp.cancel()
                }
            }
        }
        // Never expose Headroom itself as a termination target. Processes with
        // no footprint can still contribute to the power and GPU rows above.
        var result = groups.compactMap { group -> AppGroup? in
            var row = group
            row.processes.removeAll { !hasUsage($0) }
            return row.processes.isEmpty ? nil : row
        }.sorted { $0.total > $1.total }
        runaways.update(&result, at: now)
        return result
    }

    private func icon(for bundleURL: URL) -> NSImage? {
        if let cached = iconCache[bundleURL.path] { return cached }

        let source = NSWorkspace.shared.icon(forFile: bundleURL.path)
        // `source` trägt alle Auflösungen bis 1024×1024 mit sich; `size` zu setzen
        // ändert nur die Darstellung, nicht den Speicherbedarf. Deshalb einmal klein
        // neu zeichnen und das Original fallenlassen.
        let side: CGFloat = 20
        let small = NSImage(size: NSSize(width: side, height: side))
        small.lockFocus()
        source.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        small.unlockFocus()

        if iconCache.count >= 80, let oldest = iconCache.keys.first { iconCache.removeValue(forKey: oldest) }
        iconCache[bundleURL.path] = small
        return small
    }

    // MARK: Prozessliste

    /// Aufzählung über `KERN_PROC_ALL`. Bewusst nicht über `proc_pidinfo`: dessen
    /// BSD-Info verweigert bei fremden Prozessen den Dienst (WindowServer läuft
    /// unter uid 88), womit System-Prozesse komplett aus der Liste fielen. Der
    /// sysctl-Weg liefert pid, ppid und uid für ausnahmslos alle Prozesse.
    lazy var processRecords: () -> ArraySlice<kinfo_proc> = { [weak self] in
        guard let self else { return [] }
        do {
            self.lastScanError = nil
            return try self.readRecords()
        } catch {
            self.lastScanError = (error as? POSIXError)?.code.rawValue ?? EIO
            return []
        }
    }

    var readRecords: () throws -> ArraySlice<kinfo_proc> = {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        if size == 0 { return [] }
        let capacity = size / MemoryLayout<kinfo_proc>.stride + 64
        var records = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
        size = capacity * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &records, &size, nil, 0) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return records.prefix(size / MemoryLayout<kinfo_proc>.stride)
    }

    private func liveProcesses(_ records: ArraySlice<kinfo_proc>, measureEnergy: Bool,
                               readings: inout [ProcessEnergyTracker.Reading], at now: Double) -> [ProcessEntry] {
        let ownPID = getpid()
        var entries: [ProcessEntry] = []
        entries.reserveCapacity(records.count)

        for record in records {
            let pid = record.kp_proc.p_pid
            // kernel_task (0) und launchd (1) bleiben bewusst in der Liste — gerade
            // kernel_task ist oft die Antwort auf „warum dreht der Lüfter“. Vor Signalen
            // schützt `ProcessIdentity.isCurrent`, nicht dieser Filter.
            guard pid >= 0, measureEnergy || pid != ownPID else { continue }

            let uid = record.kp_eproc.e_ucred.cr_uid
            let identity = ProcessIdentity(record: record)
            let path = executablePath(pid)
            let executableName: String
            if path.isEmpty {
                executableName = withUnsafeBytes(of: record.kp_proc.p_comm) {
                    String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
                }
            } else {
                executableName = (path as NSString).lastPathComponent
            }
            let mine = uid == ownUID
            guard !executableName.isEmpty || (mine && measureEnergy) else { continue }
            let name = executableName.isEmpty ? "PID \(pid)" : displayName(identity: identity, executableName: executableName)
            var usage = (footprint: UInt64(0), cpuPercent: 0.0)
            if mine {
                let counters = resourceUsage(pid, measureEnergy: measureEnergy)
                if measureEnergy {
                    readings.append(.init(
                        identity: identity, energyNJ: counters.energyNJ,
                        cpuNanoseconds: counters.cpuNS, v6Supported: counters.energyNJ != nil
                    ))
                }
                if counters.valid {
                    usage = (counters.footprint, cpuPercent(identity, nanoseconds: counters.cpuNS, at: now))
                }
            }
            entries.append(ProcessEntry(
                identity: identity,
                name: name,
                path: path,
                footprint: usage.footprint,
                cpuPercent: usage.cpuPercent,
                uid: uid,
                ppid: record.kp_eproc.e_ppid,
                killable: mine && pid > 1 && pid != ownPID,
                executableName: executableName.isEmpty ? name : executableName
            ))
        }

        // Beendete Prozesse aus den Zwischenspeichern werfen, sonst wachsen sie
        // über Stunden mit jeder neuen PID weiter.
        let aliveIdentities = Set(entries.map(\.identity))
        displayNameCache = displayNameCache.filter { aliveIdentities.contains($0.key) }
        previousCPUTime = previousCPUTime.filter { aliveIdentities.contains($0.key) }
        return entries
    }

    /// Prozesse mit umgedrehtem Domainnamen — `com.apple.WebKit.WebContent` — sagen
    /// als Zeile nichts aus; zehnmal dieselbe Zeichenkette hilft niemandem.
    /// LaunchServices kennt für solche XPC-Dienste einen sprechenden Namen und
    /// verrät damit, wem der Prozess dient: „Bitwarden-Weberweiterung“ statt
    /// „com.apple.WebKit.WebContent“. Für Electron-Helfer gibt es keinen Eintrag,
    /// deren eigener Name ist aber ohnehin brauchbar.
    private func displayName(identity: ProcessIdentity, executableName: String) -> String {
        guard executableName.hasPrefix("com.") else { return executableName }
        if let cached = displayNameCache[identity], cached.raw == executableName { return cached.display }

        var name = executableName
        if let friendly = NSRunningApplication(processIdentifier: identity.pid)?.localizedName,
           !friendly.isEmpty {
            name = friendly
        }
        displayNameCache[identity] = (executableName, name)
        return name
    }

    private func executablePath(_ pid: pid_t) -> String {
        // PROC_PIDPATHINFO_MAXSIZE (4 * MAXPATHLEN) wird von Swift nicht importiert.
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return "" }
        return String(cString: buffer)
    }

    /// `phys_footprint` ist exakt die Größe, die die Aktivitätsanzeige in der Spalte
    /// „Speicher“ zeigt; die CPU-Zeit liegt im selben Aufruf gleich mit bei. Ohne
    /// Root nur für eigene Prozesse lesbar.
    private func resourceUsage(_ pid: pid_t, measureEnergy: Bool)
        -> (footprint: UInt64, cpuNS: UInt64, energyNJ: UInt64?, valid: Bool) {
        if measureEnergy, let usage = readV6(pid) {
            // XPC-Verrechnungen würden Arbeit doppelt zählen. Nur die eigene
            // Prozessorenergie verwenden, alle drei Werte aus demselben Aufruf.
            let ticks = usage.ri_user_time &+ usage.ri_system_time
            return (usage.ri_phys_footprint, ticks &* Self.timebase.numer / Self.timebase.denom,
                    usage.ri_energy_nj, true)
        }
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { reboundPointer in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, reboundPointer)
            }
        }
        guard result == 0 else { return (0, 0, nil, false) }
        let ticks = usage.ri_user_time &+ usage.ri_system_time
        return (usage.ri_phys_footprint, ticks &* Self.timebase.numer / Self.timebase.denom, nil, true)
    }

    func cpuPercent(_ identity: ProcessIdentity, nanoseconds: UInt64, at now: Double) -> Double {

        var percent = 0.0
        if let previous = previousCPUTime[identity], nanoseconds >= previous.nanoseconds {
            let elapsed = now - previous.stamp
            // **Zu kurz für eine Messung — dann den letzten Wert behalten und die
            // Basis nicht verschieben.** Zwei Scans kurz hintereinander sind Alltag
            // (Klick auf einen Punkt, Öffnen, nach jedem Beenden). Vorher meldete der
            // zweite für jeden eigenen Prozess 0 %: die CPU-Liste war beim Öffnen leer,
            // und ein seit Minuten gemeldeter Dauerläufer verschwand genau dann.
            if elapsed >= 0, elapsed <= 0.5 { return previous.percent }
            if elapsed.isFinite, elapsed > 0.5 {
                lastMeasuredCPUFresh = true
                percent = Double(nanoseconds - previous.nanoseconds) / (elapsed * 1e9) * 100
            }
        }
        previousCPUTime[identity] = (now, nanoseconds, percent)
        return percent
    }

    private func teamID(for url: URL) -> String? {
        let path = url.path
        if let cached = teamIDCache[path] { return cached }
        guard !missingTeamIDs.contains(path), !pendingTeamIDs.contains(path) else { return nil }

        pendingTeamIDs.insert(path)
        Task.detached(priority: .utility) { [weak self] in
            let team = Self.readTeamID(for: url)
            await self?.finishTeamIDLookup(path: path, team: team)
        }
        return nil
    }

    /// Nur dieser kleine, wertbasierte Teil verlässt den Haupt-Actor. `SecStaticCode`
    /// und sein Ergebnis bleiben vollständig innerhalb desselben Hintergrundtasks.
    nonisolated private static func readTeamID(for url: URL) -> String? {
        var staticCode: SecStaticCode?
        if SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess,
           let staticCode {
            var information: CFDictionary?
            let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
            if SecCodeCopySigningInformation(staticCode, flags, &information) == errSecSuccess,
               let dictionary = information as? [String: Any] {
                return dictionary["teamid"] as? String
            }
        }
        return nil
    }

    private func finishTeamIDLookup(path: String, team: String?) {
        pendingTeamIDs.remove(path)
        if let team {
            teamIDCache[path] = team
            resolvedNewTeamID = true
        } else {
            missingTeamIDs.insert(path)
        }
        // Einmal je Schwung, nicht je Ergebnis: beim Start sind es rund dreißig.
        if pendingTeamIDs.isEmpty, resolvedNewTeamID {
            resolvedNewTeamID = false
            onTeamIDsResolved?()
        }
    }

    // MARK: System-Prozesse nachreichen

    /// Fremde Prozesse (root) geben Speicher und CPU ohne Sonderrechte nicht preis.
    /// `/usr/bin/top` ist setuid root und darf beides — also holen wir die Werte dort
    /// ab. Der Aufruf läuft im Hintergrund: `top` braucht **zwei** Messrunden, weil
    /// die erste die CPU seit dem Systemstart mittelt statt sie zu messen, und gut
    /// eine Sekunde synchron im Scan würde die Oberfläche einfrieren. Bis die erste
    /// Antwort da ist, stehen Systemprozesse schlicht mit 0 in der Liste und
    /// erscheinen beim nächsten Scan.
    private func enrichSystemProcesses(_ entries: inout [ProcessEntry], maxAge: TimeInterval, foreground: Bool) {
        let ownPID = getpid()
        guard entries.contains(where: { !$0.killable && $0.pid != ownPID }) else { return }
        let now = uptime()
        // Keep the existing fetch cadence even if delivery was delayed.
        if pendingSystemRequest == nil, now - (systemCache?.receivedUptime ?? -.infinity) > maxAge {
            let executions = entries.filter { !$0.killable && $0.pid != ownPID }.map(ProcessExecution.init)
            let request = SystemCPUObservation.Request(epoch: systemEpoch, executions: executions)
            pendingSystemRequest = request.id
            systemStatsRequestCount += 1
            runSystemStats(request) { [weak self] in self?.finishSystemStats($0) }
        }
        guard let cache = systemCache else { return }
        let observation = cache.observation
        let age = now - observation.observedUptime
        handoverLimit = foreground ? Tuning.systemStatsMaxAgeOpen : SystemCPUObservation.backgroundHandover
        if !(0...handoverLimit).contains(age) { systemCache?.pendingHistory = false }
        guard age >= 0, age < maxAge + 60, !observation.stats.isEmpty else { return }
        var matched = false
        for index in entries.indices where !entries[index].killable {
            let old = entries[index]
            guard let stats = observation.stats[ProcessExecution(old)] else { continue }
            matched = true
            entries[index] = ProcessEntry(
                identity: old.identity, name: old.name, path: old.path,
                footprint: stats.memory, cpuPercent: stats.cpu,
                uid: old.uid, ppid: old.ppid, killable: false, executableName: old.executableName
            )
        }
        guard matched, systemCache?.pendingHistory == true else { return }
        lastSystemCPUObservation = observation
        // Preserve the old one-scan signal separately from history acknowledgement.
        lastMeasuredSystemCPUFresh = cache.legacyFresh
        systemCache?.legacyFresh = false
    }

    private func finishSystemStats(_ observation: SystemCPUObservation) {
        guard observation.epoch == systemEpoch, observation.requestID == pendingSystemRequest else { return }
        pendingSystemRequest = nil
        systemCache = SystemCache(observation: observation, receivedUptime: uptime())
    }

    func seedSystemStatsForTesting(_ parsed: [pid_t: SystemCPUObservation.Stats],
                                   executions: [ProcessExecution]) {
        let request = SystemCPUObservation.Request(epoch: systemEpoch, executions: executions)
        pendingSystemRequest = request.id
        finishSystemStats(.init(request: request, observedAt: Date(), observedUptime: uptime(), parsed: parsed))
    }

    /// Call after the regular user-only scan. A rejected insertion may be retried
    /// on the next scan while the same measurement is still eligible.
    @discardableResult
    func recordSystemCPU(in history: ActivityHistory, from scanned: [AppGroup],
                         at scanTime: Date, coreCount: Int) -> Bool {
        guard let observation = lastSystemCPUObservation,
              observation.requestID == systemCache?.observation.requestID,
              (0...handoverLimit).contains(uptime() - observation.observedUptime) else { return false }
        let rows = scanned.compactMap { group -> ActivityHistory.Row? in
            var percent = 0.0
            for entry in group.processes where !entry.killable {
                percent += observation.stats[ProcessExecution(entry)]?.cpu ?? 0
            }
            guard percent.isFinite, percent >= 0.5 else { return nil }
            return ActivityHistory.Row(id: group.id, name: group.name,
                                       value: LoadScale.machine(percent, cores: coreCount))
        }
        guard history.recordSystemCPU(at: observation.observedAt, rows: rows, now: scanTime) else { return false }
        systemCache?.pendingHistory = false
        lastSystemCPUObservation = nil
        return true
    }

    static func freshCPUGroups(from scanned: [AppGroup], userFresh: Bool,
                               systemFresh: Bool) -> [AppGroup]? {
        guard userFresh || systemFresh else { return nil }
        return scanned.compactMap { group in
            var copy = group
            copy.processes = group.processes.filter { entry in
                entry.killable ? userFresh : systemFresh
            }
            return copy.cpu >= 0.5 ? copy : nil
        }
    }

    nonisolated private static func fetchTopOutput() -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        // **Ohne `-n 0`.** Die Option bedeutet „zeige null Prozesse", nicht „zeige alle
        // ohne Begrenzung" — der Aufruf lieferte dadurch ausschließlich Kopfzeilen, und
        // die Werte für System- und Hintergrundprozesse blieben leer. Ohne sie kommen
        // auf diesem Mac 1402 Zeilen zurück.
        process.arguments = ["-l", "2", "-s", "1", "-stats", "pid,mem,cpu"]
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "C"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do { try process.run() } catch { return nil }
        // Ein hängendes `top` darf die Systemwerte nicht für immer blockieren: nach
        // zehn Sekunden wird es beendet, das Lesen endet mit dem geschlossenen Rohr.
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10, execute: watchdog)
        defer { watchdog.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }

    nonisolated static func parseTopRound2(_ text: String) -> [pid_t: SystemCPUObservation.Stats] {
        var round = 0
        var stats: [pid_t: SystemCPUObservation.Stats] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 3 else { continue }
            if fields[0] == "PID", fields[1] == "MEM", fields[2] == "%CPU" || fields[2] == "CPU" {
                round += 1
                if round > 2 { break }
                continue
            }
            guard round == 2, let pid = pid_t(fields[0]), pid >= 0,
                  let memory = parseTopSize(String(fields[1])),
                  let cpu = Double(fields[2]), cpu.isFinite, cpu >= 0 else { continue }
            stats[pid] = (memory, cpu)
        }
        return stats
    }

    nonisolated private static func parseTopSize(_ raw: String) -> UInt64? {
        // top hängt an wachsende oder schrumpfende Werte ein +/- an.
        let text = raw.hasSuffix("+") || raw.hasSuffix("-") ? String(raw.dropLast()) : raw
        guard let unit = text.last else { return nil }
        if unit.isNumber { return UInt64(text) }
        let numberPart = String(text.dropLast())
        guard let value = Double(numberPart), value.isFinite, value >= 0 else { return nil }
        let bytes: Double
        switch unit {
        case "B": bytes = value
        case "K": bytes = value * 1024
        case "M": bytes = value * 1024 * 1024
        case "G": bytes = value * 1024 * 1024 * 1024
        case "T": bytes = value * 1024 * 1024 * 1024 * 1024
        default: return nil
        }
        guard bytes.isFinite, bytes < Double(UInt64.max) else { return nil }
        return UInt64(bytes)
    }

    // MARK: Beenden

    enum TerminationStyle {
        /// Regulär beenden — die App darf noch Sicherungsdialoge zeigen.
        case graceful
        /// Sofort abschießen. Nicht gesicherte Änderungen gehen verloren.
        case forced
    }

    @discardableResult
    func terminate(_ group: AppGroup, style: TerminationStyle) -> Int {
        let targets = group.processes.filter {
            $0.killable && $0.identity.isCurrent(expectedUID: ownUID)
        }
        guard !targets.isEmpty else { return 0 }

        if style == .graceful {
            // Nur die **Apps** bitten aufzuhören — sie räumen ihre Helfer-Prozesse
            // eigenständig ab. Würden wir die Helfer parallel abschießen, stürben sie
            // der App unter den Händen weg, während sie womöglich noch einen
            // Sicherungsdialog zeigt.
            //
            // Aber **jede** App der Zeile, nicht nur die erste: eine Herstellergruppe
            // (Word neben Excel), eine App im Bundle einer anderen (Simulator in Xcode)
            // oder mehrere Instanzen sind keine Helfer. Vorher wurde nur eine gefragt,
            // scharfgeschaltet aber alle — der zweite Klick traf dann Apps, die nie
            // gefragt worden waren. Unabhängig ist eine App, deren Elternprozess nicht
            // in derselben Zeile steht; was eine App selbst gestartet hat, beendet sie
            // auch selbst.
            let rowPIDs = Set(group.processes.map(\.pid))
            var asked: Set<pid_t> = []
            var apps: [NSRunningApplication] = []
            if let lead = group.leadProcess,
               targets.contains(where: { $0.identity == lead.identity }),
               let running = NSRunningApplication(processIdentifier: lead.pid) {
                asked.insert(lead.pid)
                apps.append(running)
            }
            for entry in targets where !asked.contains(entry.pid) && !rowPIDs.contains(entry.ppid) {
                guard let running = NSRunningApplication(processIdentifier: entry.pid),
                      running.activationPolicy != .prohibited else { continue }
                asked.insert(entry.pid)
                apps.append(running)
            }
            if !apps.isEmpty {
                return apps.reduce(0) { count, app in count + (app.terminate() ? 1 : 0) }
            }
        }

        var killed = 0
        for entry in targets {
            if terminate(entry, style: style) { killed += 1 }
        }
        return killed
    }

    @discardableResult
    func terminate(_ entry: ProcessEntry, style: TerminationStyle) -> Bool {
        guard entry.killable, entry.identity.isCurrent(expectedUID: ownUID) else { return false }
        // Eine Programm-App bekommt die Bitte als Apple Event, nicht als SIGTERM.
        // AppKit fängt SIGTERM nicht ab: die App wäre sofort weg, ohne Sicherungsdialog
        // — gemessen, Exit 143, der Delegate wird nie gefragt. Helfer ohne eigene
        // Oberfläche bekommen weiter SIGTERM.
        if style == .graceful,
           let app = NSRunningApplication(processIdentifier: entry.pid),
           app.activationPolicy == .regular {
            return app.terminate()
        }
        return kill(entry.pid, style == .graceful ? SIGTERM : SIGKILL) == 0
    }
}
