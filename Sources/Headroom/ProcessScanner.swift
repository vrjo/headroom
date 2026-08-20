import Foundation
import AppKit
import Security
import Darwin

// MARK: - Einzelprozess

struct ProcessEntry: Identifiable, Hashable {
    let pid: pid_t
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

    var id: pid_t { pid }
}

// MARK: - Gruppe

struct AppGroup: Identifiable {
    let id: String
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

final class ProcessScanner {
    /// Zuordnung Pfad → Bundle-Angaben. Ein Bundle vom Datenträger zu lesen ist teuer,
    /// der Pfad eines Prozesses ändert sich aber nie.
    private var bundleCache: [String: (id: String, name: String, url: URL)] = [:]
    private var teamIDCache: [String: String?] = [:]
    private var groupKeyCache: [pid_t: String] = [:]
    /// Eltern-Zuordnung aus der letzten Aufzählung — Grundlage für Stufe 3 der Kaskade.
    private var parentMap: [pid_t: pid_t] = [:]
    private var displayNameCache: [pid_t: String] = [:]
    private var iconCache: [String: NSImage] = [:]
    private var customIconCache: [String: Bool] = [:]
    /// Kumulierte CPU-Zeit je Prozess beim letzten Scan — die Differenz geteilt durch
    /// die verstrichene Zeit ist der Prozentwert. Kein zusätzlicher Systemaufruf:
    /// `proc_pid_rusage` liefert die CPU-Zeit ohnehin mit der Speichermessung.
    private var previousCPUTime: [pid_t: (stamp: Date, nanoseconds: UInt64)] = [:]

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
    private static let responsiblePID: (@convention(c) (pid_t) -> pid_t)? = {
        guard let handle = dlopen(nil, RTLD_NOW) else { return nil }
        guard let symbol = dlsym(handle, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (pid_t) -> pid_t).self)
    }()

    // MARK: Öffentlich

    func scan(includeSystem: Bool, mergeByTeamID: Bool) -> [AppGroup] {
        var entries = liveProcesses()

        if includeSystem {
            enrichSystemProcesses(&entries)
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
        let systemRoots = [
            "/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/",
            "/bin/", "/sbin/", "/Library/Apple/"
        ]
        guard systemRoots.contains(where: { path.hasPrefix($0) }) else { return false }

        guard let lead = group.leadProcess,
              let running = NSRunningApplication(processIdentifier: lead.pid) else { return true }
        return running.activationPolicy != .regular
    }

    // MARK: Prozessliste

    /// Aufzählung über `KERN_PROC_ALL`. Bewusst nicht über `proc_pidinfo`: dessen
    /// BSD-Info verweigert bei fremden Prozessen den Dienst (WindowServer läuft
    /// unter uid 88), womit System-Prozesse komplett aus der Liste fielen. Der
    /// sysctl-Weg liefert pid, ppid und uid für ausnahmslos alle Prozesse.
    private func liveProcesses() -> [ProcessEntry] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }

        // Zwischen den beiden Aufrufen können Prozesse hinzukommen — Reserve einplanen.
        let capacity = size / MemoryLayout<kinfo_proc>.stride + 64
        var records = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
        size = capacity * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &records, &size, nil, 0) == 0 else { return [] }
        let count = min(size / MemoryLayout<kinfo_proc>.stride, capacity)

        let ownPID = getpid()
        var entries: [ProcessEntry] = []
        entries.reserveCapacity(count)
        parentMap.removeAll(keepingCapacity: true)

        for record in records.prefix(count) {
            let pid = record.kp_proc.p_pid
            guard pid >= 0, pid != ownPID else { continue }

            let uid = record.kp_eproc.e_ucred.cr_uid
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
            guard !executableName.isEmpty else { continue }
            let name = displayName(pid: pid, executableName: executableName)

            let mine = uid == ownUID
            let usage = mine ? resourceUsage(pid) : (footprint: UInt64(0), cpuPercent: 0.0)
            entries.append(ProcessEntry(
                pid: pid,
                name: name,
                path: path,
                footprint: usage.footprint,
                cpuPercent: usage.cpuPercent,
                uid: uid,
                ppid: record.kp_eproc.e_ppid,
                killable: mine
            ))
        }

        // Beendete Prozesse aus den Zwischenspeichern werfen, sonst wachsen sie
        // über Stunden mit jeder neuen PID weiter.
        let alive = Set(entries.map(\.pid))
        groupKeyCache = groupKeyCache.filter { alive.contains($0.key) }
        displayNameCache = displayNameCache.filter { alive.contains($0.key) }
        previousCPUTime = previousCPUTime.filter { alive.contains($0.key) }

        return entries
    }

    /// Prozesse mit umgedrehtem Domainnamen — `com.apple.WebKit.WebContent` — sagen
    /// als Zeile nichts aus; zehnmal dieselbe Zeichenkette hilft niemandem.
    /// LaunchServices kennt für solche XPC-Dienste einen sprechenden Namen und
    /// verrät damit, wem der Prozess dient: „Bitwarden-Weberweiterung“ statt
    /// „com.apple.WebKit.WebContent“. Für Electron-Helfer gibt es keinen Eintrag,
    /// deren eigener Name ist aber ohnehin brauchbar.
    private func displayName(pid: pid_t, executableName: String) -> String {
        if let cached = displayNameCache[pid] { return cached }

        var name = executableName
        if executableName.hasPrefix("com."),
           let friendly = NSRunningApplication(processIdentifier: pid)?.localizedName,
           !friendly.isEmpty {
            name = friendly
        }
        displayNameCache[pid] = name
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
    private func resourceUsage(_ pid: pid_t) -> (footprint: UInt64, cpuPercent: Double) {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { reboundPointer in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, reboundPointer)
            }
        }
        guard result == 0 else { return (0, 0) }

        let now = Date()
        let machTicks = usage.ri_user_time &+ usage.ri_system_time
        let nanoseconds = machTicks &* Self.timebase.numer / Self.timebase.denom

        var percent = 0.0
        if let previous = previousCPUTime[pid], nanoseconds >= previous.nanoseconds {
            let elapsed = now.timeIntervalSince(previous.stamp)
            if elapsed > 0.5 {
                percent = Double(nanoseconds - previous.nanoseconds) / (elapsed * 1e9) * 100
            }
        }
        previousCPUTime[pid] = (now, nanoseconds)
        return (usage.ri_phys_footprint, percent)
    }

    // MARK: Gruppierungs-Kaskade

    private func groupKey(for entry: ProcessEntry) -> String {
        if let cached = groupKeyCache[entry.pid] { return cached }
        let key = resolveGroupKey(for: entry)
        groupKeyCache[entry.pid] = key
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
            guard members.count > 1 else {
                merged.append(contentsOf: members)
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
            merged.append(AppGroup(
                id: "team:" + team,
                name: anchor.name,
                bundleURL: anchor.bundleURL,
                processes: members.flatMap(\.processes),
                icon: anchor.icon
            ))
        }
        return merged
    }

    private func teamID(for url: URL) -> String? {
        if let cached = teamIDCache[url.path] { return cached }

        var staticCode: SecStaticCode?
        var team: String?
        if SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess,
           let staticCode {
            var information: CFDictionary?
            let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
            if SecCodeCopySigningInformation(staticCode, flags, &information) == errSecSuccess,
               let dictionary = information as? [String: Any] {
                team = dictionary["teamid"] as? String
            }
        }
        teamIDCache[url.path] = team
        return team
    }

    // MARK: System-Prozesse nachreichen

    /// Fremde Prozesse (root) geben Speicher und CPU ohne Sonderrechte nicht preis.
    /// `/usr/bin/top` ist setuid root und darf beides — also holen wir die Werte dort
    /// ab. Der Aufruf läuft im Hintergrund: `top` braucht **zwei** Messrunden, weil
    /// die erste die CPU seit dem Systemstart mittelt statt sie zu messen, und gut
    /// eine Sekunde synchron im Scan würde die Oberfläche einfrieren. Bis die erste
    /// Antwort da ist, stehen Systemprozesse schlicht mit 0 in der Liste und
    /// erscheinen beim nächsten Scan.
    private func enrichSystemProcesses(_ entries: inout [ProcessEntry]) {
        guard entries.contains(where: { !$0.killable }) else { return }
        refreshSystemStatsIfDue()
        guard !systemStats.isEmpty else { return }

        for index in entries.indices where !entries[index].killable {
            guard let stats = systemStats[entries[index].pid] else { continue }
            let old = entries[index]
            entries[index] = ProcessEntry(
                pid: old.pid, name: old.name, path: old.path,
                footprint: stats.memory, cpuPercent: stats.cpu,
                uid: old.uid, ppid: old.ppid, killable: false
            )
        }
    }

    private func refreshSystemStatsIfDue() {
        guard Date().timeIntervalSince(systemStatsTime) > 10, !systemStatsFetchRunning else { return }
        systemStatsFetchRunning = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let parsed = Self.fetchTopStats()
            DispatchQueue.main.async {
                guard let self else { return }
                if let parsed { self.systemStats = parsed }
                self.systemStatsTime = Date()
                self.systemStatsFetchRunning = false
            }
        }
    }

    private static func fetchTopStats() -> [pid_t: (memory: UInt64, cpu: Double)]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        // **Ohne `-n 0`.** Die Option bedeutet „zeige null Prozesse", nicht „zeige alle
        // ohne Begrenzung" — der Aufruf lieferte dadurch ausschließlich Kopfzeilen, und
        // die Werte für System- und Hintergrundprozesse blieben leer. Ohne sie kommen
        // auf diesem Mac 1402 Zeilen zurück.
        process.arguments = ["-l", "2", "-s", "1", "-stats", "pid,mem,cpu"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do { try process.run() } catch { return nil }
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
                  let cpu = Double(fields[2]) else { continue }
            stats[pid] = (memory, cpu)
        }
        return stats.isEmpty ? nil : stats
    }

    private static func parseTopSize(_ raw: String) -> UInt64? {
        // top hängt an wachsende oder schrumpfende Werte ein +/- an.
        let text = raw.hasSuffix("+") || raw.hasSuffix("-") ? String(raw.dropLast()) : raw
        guard let unit = text.last else { return nil }
        let numberPart = String(text.dropLast())
        guard let value = Double(numberPart) else { return nil }
        switch unit {
        case "K": return UInt64(value * 1024)
        case "M": return UInt64(value * 1024 * 1024)
        case "G": return UInt64(value * 1024 * 1024 * 1024)
        case "T": return UInt64(value * 1024 * 1024 * 1024 * 1024)
        default: return Double(text).map { UInt64($0) }
        }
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
        let targets = group.processes.filter(\.killable)
        guard !targets.isEmpty else { return 0 }
        defer { targets.forEach { groupKeyCache.removeValue(forKey: $0.pid) } }

        if style == .graceful,
           let lead = group.leadProcess, lead.killable,
           let running = NSRunningApplication(processIdentifier: lead.pid) {
            // Nur die App selbst bitten aufzuhören — sie räumt ihre Helfer-Prozesse
            // eigenständig ab. Würden wir die Helfer parallel abschießen, stürben sie
            // der App unter den Händen weg, während sie womöglich noch einen
            // Sicherungsdialog zeigt.
            running.terminate()
            return 1
        }

        var killed = 0
        for entry in targets where kill(entry.pid, style == .graceful ? SIGTERM : SIGKILL) == 0 {
            killed += 1
        }
        return killed
    }

    @discardableResult
    func terminate(_ entry: ProcessEntry, style: TerminationStyle) -> Bool {
        guard entry.killable else { return false }
        defer { groupKeyCache.removeValue(forKey: entry.pid) }
        return kill(entry.pid, style == .graceful ? SIGTERM : SIGKILL) == 0
    }
}
