import AppKit
import os
import ProcessCore

/// Eine Claude-Code-Sitzung: Wurzelprozess `claude` mit Datei in `~/.claude/sessions`.
struct ClaudeSession {
    let pid: pid_t
    let title: String
    let footprint: UInt64
    let cpuPercent: Double
}

/// Misst die Claude-Code-Bäume. Eigene Klasse, damit der Menü-Code schlank bleibt.
final class AgentsMeter {
    private let table = ProcessTable()
    private let sessionsDirectory = NSHomeDirectory() + "/.claude/sessions"
    /// Titel je Identität samt mtime der Datei — neu gelesen nur bei geänderter mtime.
    private var titleCache: [ProcessIdentity: (mtime: Date, title: String?)] = [:]

    /// Ein Lauf. Rückgabe: Sitzungen (absteigend nach RAM) und die Summe aller Bäume.
    func measure() -> (sessions: [ClaudeSession], total: UInt64) {
        let processes = table.scan(includeCwd: true, cwdFilter: ["claude"])
        var roots: [ProcessSnapshot] = []
        var aliveRoots = Set<ProcessIdentity>()
        for process in processes where process.name == "claude" {
            let file = "\(sessionsDirectory)/\(process.pid).json"
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: file),
                  let mtime = attributes[.modificationDate] as? Date else { continue }
            roots.append(process)
            aliveRoots.insert(process.identity)
            if titleCache[process.identity]?.mtime != mtime {
                titleCache[process.identity] = (mtime, Self.title(inFile: file))
            }
        }
        titleCache = titleCache.filter { aliveRoots.contains($0.key) }

        let nodes = processes.map(\.node)
        var sessions: [ClaudeSession] = []
        for root in roots {
            let sum = ProcessTree.total(of: [root.pid], in: nodes)
            let fallback = root.cwd.map { ($0 as NSString).lastPathComponent } ?? "claude \(root.pid)"
            sessions.append(ClaudeSession(
                pid: root.pid,
                title: titleCache[root.identity]?.title ?? fallback,
                footprint: sum.footprint,
                cpuPercent: sum.cpuPercent
            ))
        }
        sessions.sort { ($0.footprint, $1.pid) > ($1.footprint, $0.pid) }
        let total = ProcessTree.total(of: roots.map(\.pid), in: nodes).footprint
        return (sessions, total)
    }

    private static func title(inFile path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = object["name"] as? String, !name.isEmpty else { return nil }
        return name
    }
}

/// Menüleistentext und Menü. Takt nach Konzept §5: zu 15 s (Toleranz 5 s), offen 2 s.
final class AgentsController: NSObject, NSMenuDelegate {
    private static let log = Logger(subsystem: "com.headroom.app.agents", category: "run")

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let meter = AgentsMeter()
    private var timer: Timer?
    private var shownPIDs: [pid_t] = []

    func start() {
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        statusItem.button?.title = "AI …"
        run()
        schedule(interval: 15, tolerance: 5)
    }

    private func schedule(interval: TimeInterval, tolerance: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.run() }
        timer.tolerance = tolerance
        // `.common`: bei offenem Menü läuft die Schleife im Tracking-Modus.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Messlauf auf dem Hauptfaden; soll unter 15 ms bleiben, die Dauer geht ins Log.
    private func run() {
        let begin = DispatchTime.now().uptimeNanoseconds
        let result = meter.measure()
        let measured = DispatchTime.now().uptimeNanoseconds
        update(result.sessions, total: result.total)
        let end = DispatchTime.now().uptimeNanoseconds
        Self.log.info("run: measure \(Double(measured - begin) / 1e6, format: .fixed(precision: 2), privacy: .public) ms, ui \(Double(end - measured) / 1e6, format: .fixed(precision: 2), privacy: .public) ms, sessions \(result.sessions.count, privacy: .public), total \(result.total, privacy: .public) bytes")
    }

    private func update(_ sessions: [ClaudeSession], total: UInt64) {
        statusItem.button?.title = "AI \(ByteFormat.string(total))"

        let lines = sessions.map { "\($0.title) — \(ByteFormat.string($0.footprint)) — \(Int($0.cpuPercent.rounded())) %" }
        let pids = sessions.map(\.pid)
        // Gleiche Sitzungen in gleicher Reihenfolge: Titel in-place setzen, nichts neu bauen.
        if pids == shownPIDs, menu.items.count == lines.count + 2 {
            for (index, line) in lines.enumerated() { menu.items[index].title = line }
            return
        }
        shownPIDs = pids
        menu.removeAllItems()
        for line in lines {
            let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Headroom Agents", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    func menuWillOpen(_ menu: NSMenu) {
        run()
        schedule(interval: 2, tolerance: 0.2)
    }

    func menuDidClose(_ menu: NSMenu) {
        schedule(interval: 15, tolerance: 5)
    }
}
