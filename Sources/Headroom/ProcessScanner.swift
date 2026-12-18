import Foundation
import AppKit
import Security
import Darwin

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

// MARK: - Scanner

@MainActor
final class ProcessScanner {
    private var energyTracker = ProcessEnergyTracker()
    private(set) var lastPowerSnapshot = ProcessPowerSnapshot()

    func resetEnergyTracking() {
        energyTracker.reset()
        lastPowerSnapshot = ProcessPowerSnapshot()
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

    /// Zuordnung Pfad → Bundle-Angaben. Ein Bundle vom Datenträger zu lesen ist teuer,
    /// der Pfad eines Prozesses ändert sich aber nie.
    private var bundleCache: [String: (id: String, name: String, url: URL)] = [:]
    private var teamIDCache: [String: String] = [:]
    /// Signaturprüfungen gehen an `securityd` und können Datenträgerzugriffe
    /// auslösen. AppKit meldet sie deshalb ausdrücklich als Fehler, wenn sie auf dem
    /// Hauptfaden laufen. Fehlende und gerade laufende Abfragen werden getrennt
    /// gemerkt, damit weder ein unsigniertes Bundle noch ein langsamer Dienst bei
    /// jedem Scan erneut Arbeit erzeugt.
    private var missingTeamIDs: Set<String> = []
    private var pendingTeamIDs: Set<String> = []
    private var groupKeyCache: [ProcessIdentity: String] = [:]
    /// Eltern-Zuordnung aus der letzten Aufzählung — Grundlage für Stufe 3 der Kaskade.
    private var parentMap: [pid_t: pid_t] = [:]
    private var displayNameCache: [ProcessIdentity: String] = [:]
    private var iconCache: [String: NSImage] = [:]
    private var customIconCache: [String: Bool] = [:]
    /// Kumulierte CPU-Zeit je Prozess beim letzten Scan — die Differenz geteilt durch
    /// die verstrichene Zeit ist der Prozentwert. Kein zusätzlicher Systemaufruf:
    /// `proc_pid_rusage` liefert die CPU-Zeit ohnehin mit der Speichermessung.
    private var previousCPUTime: [ProcessIdentity: (stamp: Date, nanoseconds: UInt64, percent: Double)] = [:]
    /// Dient dazu, einen PID-Wechsel auch aus dem kurzlebigen `top`-Zwischenspeicher
    /// zu entfernen.
    private var knownIdentities: [pid_t: ProcessIdentity] = [:]

    /// rusage-Zeiten kommen in Mach-Einheiten; einmal umgerechnet, nie wieder.
    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(info.numer), UInt64(info.denom))
    }()
    private var systemStats: [pid_t: (memory: UInt64, cpu: Double)] = [:]
    private var systemStatsTime = Date.distantPast
    private var systemStatsFetchRunning = false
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

    /// `systemStatsMaxAge`: wie alt die Werte aus `top` höchstens sein dürfen, bevor
    /// ein neuer Lauf angestoßen wird. Bei geschlossenem Fenster deutlich länger — ein
    /// `top`-Lauf kostet knapp eine Sekunde Rechenzeit.
    func scan(includeSystem: Bool, mergeByTeamID: Bool, systemStatsMaxAge: TimeInterval = 10,
              measureEnergy: Bool = false) -> [AppGroup] {
        if !measureEnergy && lastPowerSnapshot.status != .inactive { resetEnergyTracking() }
        var entries = liveProcesses(measureEnergy: measureEnergy)

        if includeSystem {
            enrichSystemProcesses(&entries, maxAge: systemStatsMaxAge)
        } else {
            entries.removeAll { !$0.killable }
        }

        var groups: [String: AppGroup] = [:]
        for entry in entries where entry.footprint > 0 {
            let key = groupKey(for: entry)
            if groups[key] == nil {
                let bundle = bundleCache[key]
                groups[key] = AppGroup(
                    id: key,
                    name: bundle?.name ?? entry.name,
                    bundleURL: bundle?.url,
                    processes: [],
                    icon: bundle.flatMap { icon(for: $0.url) }
                )
            }
            groups[key]?.processes.append(entry)
        }

        var result = Array(groups.values)
        if mergeByTeamID {
            result = mergeByVendor(result)
        }
        // Nicht mehr entfernen, nur kennzeichnen — welche Ansicht Systemgruppen
        // zeigt, entscheidet das Modell.
        for index in result.indices {
            result[index].isSystem = !result[index].killable || isBackgroundService(result[index])
            result[index].processes.sort { $0.footprint > $1.footprint }
        }
        return result.sorted { $0.total > $1.total }
    }

    /// Bringt das Bundle ein eigenes Symbol mit, oder liefert macOS nur das generische
    /// Programmsymbol? Entscheidet, welches Mitglied einer verschmolzenen Gruppe Name
    /// und Symbol stellt.
    private func hasCustomIcon(_ bundleURL: URL) -> Bool {
        if let cached = customIconCache[bundleURL.path] { return cached }
        let bundle = Bundle(url: bundleURL)
        let result = bundle?.object(forInfoDictionaryKey: "CFBundleIconFile") != nil
            || bundle?.object(forInfoDictionaryKey: "CFBundleIconName") != nil
        customIconCache[bundleURL.path] = result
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

    /// Apples eigene Hintergrunddienste laufen unter der Benutzerkennung und sind
    /// deshalb nicht über die Rechte auszusortieren — `AppleSpell`, `mediaanalysisd`,
    /// `corespotlightd` und Dutzende mehr. Zwei Merkmale zusammen erwischen sie
    /// zuverlässig, ohne eine gepflegte Namensliste zu brauchen:
    ///
    /// 1. Die ausführbare Datei liegt unterhalb eines System-Pfads, und
    /// 2. der Prozess verhält sich nicht wie ein normales Programm — also kein
    ///    eigener Eintrag im Dock und keine eigene Menüleiste.
    ///
    /// Die Pfadbedingung ist der entscheidende Teil: ohne sie flögen auch Stats.app
    /// und Rectangle Pro raus, die als Menüleisten-Programme ebenfalls keinen
    /// Dock-Eintrag haben. Und unterhalb der Systempfade trennt die
    /// Aktivierungsregel sauber Finder, Vorschau und Terminal (alle `.regular`)
    /// von Dock, Spotlight und PressAndHold.
    private func isBackgroundService(_ group: AppGroup) -> Bool {
        let path = group.bundleURL?.path ?? group.processes.first?.path ?? ""
        guard Self.systemRoots.contains(where: { path.hasPrefix($0) }) else { return false }

        guard let lead = group.leadProcess,
              let running = NSRunningApplication(processIdentifier: lead.pid) else { return true }
        return running.activationPolicy != .regular
    }

    // MARK: Prozessliste

    /// Aufzählung über `KERN_PROC_ALL`. Bewusst nicht über `proc_pidinfo`: dessen
    /// BSD-Info verweigert bei fremden Prozessen den Dienst (WindowServer läuft
    /// unter uid 88), womit System-Prozesse komplett aus der Liste fielen. Der
    /// sysctl-Weg liefert pid, ppid und uid für ausnahmslos alle Prozesse.
    var processRecords: () -> ArraySlice<kinfo_proc> = {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }

        // Zwischen den beiden Aufrufen können Prozesse hinzukommen — Reserve einplanen.
        let capacity = size / MemoryLayout<kinfo_proc>.stride + 64
        var records = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
        size = capacity * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &records, &size, nil, 0) == 0 else { return [] }
        let count = min(size / MemoryLayout<kinfo_proc>.stride, capacity)

        return records.prefix(count)
    }

    private func liveProcesses(measureEnergy: Bool) -> [ProcessEntry] {
        let records = processRecords()
        var readings: [ProcessEnergyTracker.Reading] = []
        var labels: [ProcessIdentity: (name: String, path: String)] = [:]
        let ownPID = getpid()
        var entries: [ProcessEntry] = []
        entries.reserveCapacity(records.count)
        parentMap.removeAll(keepingCapacity: true)

        for record in records {
            let pid = record.kp_proc.p_pid
            // kernel_task (0) und launchd (1) bleiben bewusst in der Liste — gerade
            // kernel_task ist oft die Antwort auf „warum dreht der Lüfter“. Vor Signalen
            // schützt `ProcessIdentity.isCurrent`, nicht dieser Filter.
            guard pid >= 0, measureEnergy || pid != ownPID else { continue }

            let uid = record.kp_eproc.e_ucred.cr_uid
            let identity = ProcessIdentity(record: record)
            if let previous = knownIdentities[pid], previous != identity {
                systemStats.removeValue(forKey: pid)
            }
            knownIdentities[pid] = identity
            parentMap[pid] = record.kp_eproc.e_ppid

            let path = executablePath(pid)
            let executableName: String
            if path.isEmpty {
                executableName = withUnsafeBytes(of: record.kp_proc.p_comm) {
                    String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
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
                    labels[identity] = (name, path)
                }
                // Headroom darf sich selbst messen, aber nie zum Beenden anbieten.
                guard pid != ownPID, !executableName.isEmpty else { continue }
                if counters.valid {
                    usage = (counters.footprint, cpuPercent(identity, nanoseconds: counters.cpuNS))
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
                killable: mine
            ))
        }

        if measureEnergy { updatePower(readings, labels: labels) }

        // Beendete Prozesse aus den Zwischenspeichern werfen, sonst wachsen sie
        // über Stunden mit jeder neuen PID weiter.
        let aliveIdentities = Set(entries.map(\.identity))
        let alivePIDs = Set(entries.map(\.pid))
        groupKeyCache = groupKeyCache.filter { aliveIdentities.contains($0.key) }
        displayNameCache = displayNameCache.filter { aliveIdentities.contains($0.key) }
        previousCPUTime = previousCPUTime.filter { aliveIdentities.contains($0.key) }
        knownIdentities = knownIdentities.filter { alivePIDs.contains($0.key) }
        systemStats = systemStats.filter { alivePIDs.contains($0.key) }

        return entries
    }

    /// Prozesse mit umgedrehtem Domainnamen — `com.apple.WebKit.WebContent` — sagen
    /// als Zeile nichts aus; zehnmal dieselbe Zeichenkette hilft niemandem.
    /// LaunchServices kennt für solche XPC-Dienste einen sprechenden Namen und
    /// verrät damit, wem der Prozess dient: „Bitwarden-Weberweiterung“ statt
    /// „com.apple.WebKit.WebContent“. Für Electron-Helfer gibt es keinen Eintrag,
    /// deren eigener Name ist aber ohnehin brauchbar.
    private func displayName(identity: ProcessIdentity, executableName: String) -> String {
        if let cached = displayNameCache[identity] { return cached }

        var name = executableName
        if executableName.hasPrefix("com."),
           let friendly = NSRunningApplication(processIdentifier: identity.pid)?.localizedName,
           !friendly.isEmpty {
            name = friendly
        }
        displayNameCache[identity] = name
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

    private func cpuPercent(_ identity: ProcessIdentity, nanoseconds: UInt64) -> Double {
        let now = Date()

        var percent = 0.0
        if let previous = previousCPUTime[identity], nanoseconds >= previous.nanoseconds {
            let elapsed = now.timeIntervalSince(previous.stamp)
            // **Zu kurz für eine Messung — dann den letzten Wert behalten und die
            // Basis nicht verschieben.** Zwei Scans kurz hintereinander sind Alltag
            // (Klick auf einen Punkt, Öffnen, nach jedem Beenden). Vorher meldete der
            // zweite für jeden eigenen Prozess 0 %: die CPU-Liste war beim Öffnen leer,
            // und ein seit Minuten gemeldeter Dauerläufer verschwand genau dann.
            guard elapsed > 0.5 else { return previous.percent }
            percent = Double(nanoseconds - previous.nanoseconds) / (elapsed * 1e9) * 100
        }
        previousCPUTime[identity] = (now, nanoseconds, percent)
        return percent
    }

    private func updatePower(_ readings: [ProcessEnergyTracker.Reading],
                             labels: [ProcessIdentity: (name: String, path: String)]) {
        let result = energyTracker.update(readings: readings, at: ProcessInfo.processInfo.systemUptime)
        // Bundle und Symbol erst für sichtbare Einzelprozesse nachschlagen.
        var rows: [ProcessPowerRow] = []
        for (identity, watts) in result.rates where watts >= ProcessEnergyFormat.minimumVisibleWatts {
            guard let label = labels[identity] else { continue }
            let bundle = bundleKey(forExecutablePath: label.path).flatMap { bundleCache[$0] }
            rows.append(ProcessPowerRow(
                identity: identity, name: label.name,
                appName: bundle?.name == label.name ? nil : bundle?.name,
                watts: watts, icon: bundle.flatMap { icon(for: $0.url) }
            ))
        }
        rows.sort { $0.watts == $1.watts ? $0.pid < $1.pid : $0.watts > $1.watts }
        lastPowerSnapshot = ProcessPowerSnapshot(
            status: result.status, rows: rows, measuredIntervalSeconds: result.intervalSeconds
        )
    }

    // MARK: Gruppierungs-Kaskade

    private func groupKey(for entry: ProcessEntry) -> String {
        if let cached = groupKeyCache[entry.identity] { return cached }
        let key = resolveGroupKey(for: entry)
        groupKeyCache[entry.identity] = key
        return key
    }

    private func resolveGroupKey(for entry: ProcessEntry) -> String {
        // 1. Äußerstes App-Bundle im Pfad. Deckt praktisch alle GUI-Programme ab,
        //    inklusive Electron-Helfern, die selbst in .app-Bundles verpackt sind.
        if let key = bundleKey(forExecutablePath: entry.path) { return key }

        // 2. macOS' Verantwortlichkeits-Zuordnung.
        if let lookup = Self.responsiblePID {
            let responsible = lookup(entry.pid)
            if responsible > 0, responsible != entry.pid {
                if let key = bundleKey(forExecutablePath: executablePath(responsible)) { return key }
            }
        }

        // 3. Elternkette hochlaufen, bis ein App-Bundle auftaucht.
        var parent = entry.ppid
        var hops = 0
        while parent > 1, hops < 12 {
            if let key = bundleKey(forExecutablePath: executablePath(parent)) { return key }
            guard let next = parentMap[parent], next != parent else { break }
            parent = next
            hops += 1
        }

        // 4. Gleichnamige Kommandozeilen-Prozesse zusammenfassen (mehrere node, bun …).
        return "cmd:" + entry.name
    }

    /// Läuft den Pfad von vorn ab und nimmt das **erste** `.app` — also das äußerste.
    /// Genau darin liegt der Trick: `Claude Helper (Renderer).app` ist selbst ein
    /// Bundle, gehört aber zu `Claude.app`. Und `Codex (Renderer).app` liegt
    /// innerhalb von `ChatGPT.app` und landet damit automatisch dort.
    private func bundleKey(forExecutablePath path: String) -> String? {
        guard !path.isEmpty else { return nil }
        var accumulated = ""
        for component in path.split(separator: "/") {
            accumulated += "/" + component
            guard component.hasSuffix(".app") else { continue }

            if let cached = bundleCache.first(where: { $0.value.url.path == accumulated }) {
                return cached.key
            }
            let url = URL(fileURLWithPath: accumulated)
            let bundle = Bundle(url: url)
            let identifier = bundle?.bundleIdentifier ?? "path:" + accumulated
            let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? (component.hasSuffix(".app") ? String(component.dropLast(4)) : String(component))
            bundleCache[identifier] = (identifier, name, url)
            return identifier
        }
        return nil
    }

    // MARK: Zusammenfassen nach Hersteller

    /// Optionale zweite Ebene: Apps mit identischer Team-ID aus der Code-Signatur
    /// gehören demselben Entwickler. Fasst z.B. getrennt installierte Programme
    /// desselben Anbieters zusammen — bewusst abschaltbar, weil es eine Heuristik ist.
    private func mergeByVendor(_ groups: [AppGroup]) -> [AppGroup] {
        var byVendor: [String: [AppGroup]] = [:]
        var untouched: [AppGroup] = []

        for group in groups {
            guard let url = group.bundleURL, let team = teamID(for: url) else {
                untouched.append(group)
                continue
            }
            byVendor[team, default: []].append(group)
        }

        var merged = untouched
        for (team, members) in byVendor {
            // **Auch ein einzelnes Mitglied bekommt die Herstellerkennung.** Vorher
            // entstand `team:` erst ab der zweiten laufenden App desselben Herstellers.
            // Die Kennung einer Zeile kippte dadurch, sobald eine zweite startete oder
            // endete: ein falscher Sprung in der Zeitreise, ein neu beginnender
            // Leak-Verlauf und ein stillschweigend verlorener Schutz.
            guard members.count > 1 else {
                var single = members[0]
                single.memberIDs = [single.id]
                single.id = "team:" + team
                merged.append(single)
                continue
            }
            // Der Anker bestimmt Name und Symbol der verschmolzenen Gruppe. Ihn nach
            // Speichermenge zu wählen war falsch: Claude Code liegt in
            // „Application Support“, bringt kein eigenes Symbol mit und bekommt
            // deshalb das generische Programmsymbol — gewann aber gegen Claude.app,
            // weil es gerade mehr Speicher belegte. Ergebnis war eine Gruppe ohne
            // erkennbares Logo. Also zuerst nach echtem Symbol, erst dann nach Größe.
            let anchor = members.max { first, second in
                let firstHasIcon = first.bundleURL.map(hasCustomIcon) ?? false
                let secondHasIcon = second.bundleURL.map(hasCustomIcon) ?? false
                if firstHasIcon != secondHasIcon { return !firstHasIcon }
                return first.total < second.total
            }!
            var group = AppGroup(
                id: "team:" + team,
                name: anchor.name,
                bundleURL: anchor.bundleURL,
                processes: members.flatMap(\.processes),
                icon: anchor.icon
            )
            group.memberIDs = members.map(\.id)
            merged.append(group)
        }
        return merged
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
    private func enrichSystemProcesses(_ entries: inout [ProcessEntry], maxAge: TimeInterval) {
        guard entries.contains(where: { !$0.killable }) else { return }
        refreshSystemStatsIfDue(maxAge: maxAge)
        // Zu alte Werte gelten als nicht vorhanden. Ohne diese Grenze erschienen beim
        // Öffnen der CPU-Ansicht die Zahlen von gestern als aktuell, und ein hängendes
        // `top` hätte die Liste für immer eingefroren. Großzügig über dem Abfrageabstand,
        // sonst fielen die Systemzeilen bei jedem Hintergrundscan heraus.
        guard !systemStats.isEmpty,
              Date().timeIntervalSince(systemStatsTime) < maxAge + 60 else { return }

        for index in entries.indices where !entries[index].killable {
            guard let stats = systemStats[entries[index].pid] else { continue }
            let old = entries[index]
            entries[index] = ProcessEntry(
                identity: old.identity, name: old.name, path: old.path,
                footprint: stats.memory, cpuPercent: stats.cpu,
                uid: old.uid, ppid: old.ppid, killable: false
            )
        }
    }

    private func refreshSystemStatsIfDue(maxAge: TimeInterval) {
        guard Date().timeIntervalSince(systemStatsTime) > maxAge, !systemStatsFetchRunning else { return }
        systemStatsFetchRunning = true
        Task.detached(priority: .utility) { [weak self] in
            let parsed = Self.fetchTopStats()
            await self?.finishSystemStats(parsed)
        }
    }

    private func finishSystemStats(_ parsed: [pid_t: (memory: UInt64, cpu: Double)]?) {
        // Ein misslungener Lauf löscht die alten Werte, statt sie weiter als frisch
        // auszugeben — der Zeitstempel sagt dann wirklich, wie alt die Daten sind.
        systemStats = parsed ?? [:]
        systemStatsTime = Date()
        systemStatsFetchRunning = false
    }

    nonisolated private static func fetchTopStats() -> [pid_t: (memory: UInt64, cpu: Double)]? {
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
        guard let text = String(data: data, encoding: .utf8) else { return nil }

        // Beide Runden liegen hintereinander im Text; späteres Vorkommen einer PID
        // überschreibt das frühere — damit gewinnt automatisch die zweite, echte.
        var stats: [pid_t: (memory: UInt64, cpu: Double)] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count >= 3, let pid = pid_t(fields[0]),
                  let memory = parseTopSize(String(fields[1])),
                  let cpu = Double(fields[2]), cpu.isFinite, cpu >= 0 else { continue }
            stats[pid] = (memory, cpu)
        }
        return stats.isEmpty ? nil : stats
    }

    nonisolated private static func parseTopSize(_ raw: String) -> UInt64? {
        // top hängt an wachsende oder schrumpfende Werte ein +/- an.
        let text = raw.hasSuffix("+") || raw.hasSuffix("-") ? String(raw.dropLast()) : raw
        guard let unit = text.last else { return nil }
        let numberPart = String(text.dropLast())
        guard let value = Double(numberPart), value.isFinite, value >= 0 else { return nil }
        let bytes: Double
        switch unit {
        case "K": bytes = value * 1024
        case "M": bytes = value * 1024 * 1024
        case "G": bytes = value * 1024 * 1024 * 1024
        case "T": bytes = value * 1024 * 1024 * 1024 * 1024
        default:
            guard let raw = Double(text), raw.isFinite, raw >= 0 else { return nil }
            bytes = raw
        }
        guard bytes.isFinite, bytes <= Double(UInt64.max) else { return nil }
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
        defer { groupKeyCache.removeValue(forKey: entry.identity) }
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
