import AppKit

/// Resolve once per scan, before filtering for footprint, CPU, energy or GPU.
@MainActor
final class ProcessAttribution {
    static let systemRoles = [
        "WindowServer": "Window and display rendering",
        "kernel_task": "macOS kernel",
        "launchd": "System service manager",
        "coreaudiod": "Audio services",
        "mds": "Spotlight indexing",
        "mdworker_shared": "Spotlight indexing",
        "powerd": "Power management",
        "backupd": "Time Machine backups"
    ]

    // Only cache the OS lookup. Bundle membership of parents and responsible
    // processes must be resolved against the current process table, and cached
    // owners store ProcessIdentity so recycled PIDs can never inherit ownership.
    private var owners: [ProcessIdentity: (path: String, parent: pid_t, owner: ProcessIdentity?)] = [:]
    /// Zuordnung Pfad → Bundle-Angaben. Ein Bundle vom Datenträger zu lesen ist teuer,
    /// der Pfad eines Prozesses ändert sich aber nie.
    private var bundleCache: [String: (id: String, name: String, url: URL)] = [:]
    private var bundleIDsByPath: [String: String] = [:]
    private var customIconCache: [String: Bool] = [:]

    func groups(_ entries: [ProcessEntry], mergeByTeamID: Bool,
                include: (ProcessEntry) -> Bool = { _ in true },
                responsible: (pid_t) -> pid_t = { _ in 0 },
                teamID: (URL) -> String? = { _ in nil },
                icon: (URL) -> NSImage? = { _ in nil }) -> [AppGroup] {
        let processes = Dictionary(entries.map { ($0.pid, $0) }, uniquingKeysWith: { _, last in last })
        var byID: [String: AppGroup] = [:]
        owners = owners.filter { processes[$0.key.pid]?.identity == $0.key }

        func bundle(_ pid: pid_t) -> String? {
            guard let process = processes[pid] else { return nil }
            return bundleKey(forExecutablePath: process.path)
        }

        func groupID(_ entry: ProcessEntry) -> String {
            if let key = bundle(entry.pid) { return key }
            let fallback = "cmd:" + entry.rawName
            if entry.pid <= 1 || Self.systemRoles[entry.rawName] != nil { return fallback }
            let owner: pid_t
            if let cached = owners[entry.identity], cached.path == entry.path, cached.parent == entry.ppid {
                if let cachedOwner = cached.owner {
                    if processes[cachedOwner.pid]?.identity == cachedOwner {
                        owner = cachedOwner.pid
                    } else {
                        let resolved = responsible(entry.pid)
                        let resolvedIdentity = (resolved > 1 && resolved != entry.pid) ? processes[resolved]?.identity : nil
                        owners[entry.identity] = (entry.path, entry.ppid, resolvedIdentity)
                        owner = resolvedIdentity?.pid ?? 0
                    }
                } else {
                    owner = 0
                }
            } else {
                let resolved = responsible(entry.pid)
                let resolvedIdentity = (resolved > 1 && resolved != entry.pid) ? processes[resolved]?.identity : nil
                owners[entry.identity] = (entry.path, entry.ppid, resolvedIdentity)
                owner = resolvedIdentity?.pid ?? 0
            }
            if owner > 1, owner != entry.pid, let key = bundle(owner) { return key }
            var parent = entry.ppid
            for _ in 0..<12 {
                guard parent > 1, let ancestor = processes[parent] else { break }
                if let key = bundle(parent) { return key }
                guard parent != ancestor.ppid else { break }
                parent = ancestor.ppid
            }
            return fallback
        }

        for entry in entries where include(entry) {
            let key = groupID(entry)
            if byID[key] == nil {
                let info = bundleCache[key]
                let name = info?.name ?? Self.systemRoles[entry.rawName] ?? entry.name
                byID[key] = AppGroup(id: key, name: name, bundleURL: info?.url,
                                     processes: [], icon: info.flatMap { icon($0.url) })
            }
            byID[key]?.processes.append(entry)
        }
        var result = Array(byID.values)
        if mergeByTeamID { result = mergeByVendor(result, teamID: teamID) }
        for index in result.indices {
            result[index].processes.sort {
                $0.footprint == $1.footprint ? $0.pid < $1.pid : $0.footprint > $1.footprint
            }
            result[index].isSystem = !result[index].killable || isBackgroundService(result[index])
        }
        return result.sorted { $0.total == $1.total ? $0.id < $1.id : $0.total > $1.total }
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
        guard ProcessScanner.systemRoots.contains(where: { path.hasPrefix($0) }) else { return false }

        guard let lead = group.leadProcess,
              let running = NSRunningApplication(processIdentifier: lead.pid) else { return true }
        return running.activationPolicy != .regular
    }

    /// Läuft den Pfad von vorn ab und nimmt das **erste** `.app` — also das äußerste.
    /// Genau darin liegt der Trick: `Claude Helper (Renderer).app` ist selbst ein
    /// Bundle, gehört aber zu `Claude.app`. Und `Codex (Renderer).app` liegt
    /// innerhalb von `ChatGPT.app` und landet damit automatisch dort.
    private func bundleKey(forExecutablePath path: String) -> String? {
        guard path.contains(".app/") || path.hasSuffix(".app") else { return nil }
        var accumulated = ""
        for component in path.split(separator: "/") {
            accumulated += "/" + component
            guard component.hasSuffix(".app") else { continue }

            if let cached = bundleIDsByPath[accumulated] { return cached }
            let url = URL(fileURLWithPath: accumulated)
            let bundle = Bundle(url: url)
            let identifier = bundle?.bundleIdentifier ?? "path:" + accumulated
            let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? (component.hasSuffix(".app") ? String(component.dropLast(4)) : String(component))
            bundleIDsByPath[accumulated] = identifier
            bundleCache[identifier] = (identifier, name, url)
            return identifier
        }
        return nil
    }

    // MARK: Zusammenfassen nach Hersteller

    /// Optionale zweite Ebene: Apps mit identischer Team-ID aus der Code-Signatur
    /// gehören demselben Entwickler. Fasst z.B. getrennt installierte Programme
    /// desselben Anbieters zusammen — bewusst abschaltbar, weil es eine Heuristik ist.
    private func mergeByVendor(_ groups: [AppGroup], teamID: (URL) -> String?) -> [AppGroup] {
        var byVendor: [String: [AppGroup]] = [:]
        var untouched: [AppGroup] = []

        for group in groups {
            guard let url = group.bundleURL, let team = teamID(url) else {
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
                return first.total == second.total ? first.id > second.id : first.total < second.total
            }!
            var group = AppGroup(
                id: "team:" + team,
                name: anchor.name,
                bundleURL: anchor.bundleURL,
                processes: members.flatMap(\.processes),
                icon: anchor.icon
            )
            group.memberIDs = members.map(\.id).sorted()
            merged.append(group)
        }
        return merged
    }
}
