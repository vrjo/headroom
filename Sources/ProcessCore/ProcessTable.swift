import Foundation
import Darwin

/// Eine PID allein bezeichnet keinen Prozess dauerhaft: macOS vergibt sie nach dem
/// Beenden erneut. Deshalb gehört die Startzeit zur Identität (Kopie aus Headroom).
public struct ProcessIdentity: Hashable, Sendable {
    public let pid: pid_t
    public let startedAtMicroseconds: Int64

    public init(pid: pid_t, startedAtMicroseconds: Int64) {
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
}

/// Ein gemessener Prozess des eigenen Nutzers.
public struct ProcessSnapshot: Sendable {
    public let identity: ProcessIdentity
    public var pid: pid_t { identity.pid }
    public let ppid: pid_t
    public let uid: uid_t
    /// Programmname: letzter Pfadteil der Programmdatei, sonst `p_comm`.
    public let name: String
    public let path: String
    /// Nur gefüllt, wenn der Aufruf `includeCwd` verlangt hat (oder schon im Cache lag).
    public let cwd: String?
    public let footprint: UInt64
    /// Wie in `top`: 100 je voll genutztem Kern. Beim ersten Lauf einer Identität 0.
    public let cpuPercent: Double

    public var node: ProcessNode {
        ProcessNode(pid: pid, ppid: ppid, footprint: footprint, cpuPercent: cpuPercent)
    }

    /// Öffentlich, damit Headroom die Snapshots mit nachgetragenem cwd neu bauen und Tests
    /// feste Prozesslisten liefern können.
    public init(identity: ProcessIdentity, ppid: pid_t, uid: uid_t, name: String, path: String,
                cwd: String?, footprint: UInt64, cpuPercent: Double) {
        self.identity = identity
        self.ppid = ppid
        self.uid = uid
        self.name = name
        self.path = path
        self.cwd = cwd
        self.footprint = footprint
        self.cpuPercent = cpuPercent
    }
}

/// Aufzählung und Messung der eigenen Prozesse. Logik aus `ProcessScanner` übernommen
/// (kopiert, nicht verschoben). Nicht threadsicher: ein Besitzer, ein Faden.
public final class ProcessTable {
    private struct Static {
        let path: String
        let name: String
    }

    /// Pfad und Name ändern sich je Identität nie — einmal lesen.
    private var staticCache: [ProcessIdentity: Static] = [:]
    private var cwdCache: [ProcessIdentity: String] = [:]
    /// Kumulierte CPU-Zeit beim letzten Lauf. Die Differenz durch die verstrichene Zeit
    /// ist der Prozentwert.
    private var previousCPUTime: [ProcessIdentity: (stamp: Date, nanoseconds: UInt64, percent: Double)] = [:]
    private let ownUID = getuid()

    /// rusage-Zeiten kommen in Mach-Einheiten; einmal umgerechnet, nie wieder.
    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(info.numer), UInt64(info.denom))
    }()

    public init() {}

    /// Alle Prozesse der eigenen uid, einschließlich des eigenen. Fremde Prozesse
    /// werden nicht gemessen und nicht geliefert (`proc_pid_rusage` verweigert sie ohne
    /// Root ohnehin).
    ///
    /// `includeCwd`: cwd je Identität einmal holen. Aus, wenn niemand ihn braucht —
    /// `proc_pidinfo(PROC_PIDVNODEPATHINFO)` ist der teuerste Einzelaufruf.
    /// `cwdFilter`: nur für diese Programmnamen den cwd holen (nil = für alle).
    public func scan(includeCwd: Bool = false, cwdFilter: Set<String>? = nil) -> [ProcessSnapshot] {
        // Aufzählung über KERN_PROC_ALL. Bewusst nicht über `proc_pidinfo`: dessen
        // BSD-Info verweigert bei fremden Prozessen den Dienst. Der sysctl-Weg liefert
        // pid, ppid und uid für ausnahmslos alle Prozesse.
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }

        // Zwischen den beiden Aufrufen können Prozesse hinzukommen — Reserve einplanen.
        let capacity = size / MemoryLayout<kinfo_proc>.stride + 64
        var records = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
        size = capacity * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &records, &size, nil, 0) == 0 else { return [] }
        let count = min(size / MemoryLayout<kinfo_proc>.stride, capacity)

        var result: [ProcessSnapshot] = []
        result.reserveCapacity(count / 2)
        var alive = Set<ProcessIdentity>()
        let now = Date()

        for record in records.prefix(count) {
            let pid = record.kp_proc.p_pid
            let uid = record.kp_eproc.e_ucred.cr_uid
            guard pid > 0, uid == ownUID else { continue }

            let identity = ProcessIdentity(record: record)
            guard let usage = resourceUsage(identity, now: now) else { continue }
            alive.insert(identity)

            let info: Static
            if let cached = staticCache[identity] {
                info = cached
            } else {
                let path = Self.executablePath(pid)
                let name: String
                if path.isEmpty {
                    name = withUnsafeBytes(of: record.kp_proc.p_comm) {
                        String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
                    }
                } else {
                    name = (path as NSString).lastPathComponent
                }
                info = Static(path: path, name: name)
                staticCache[identity] = info
            }
            guard !info.name.isEmpty else { continue }

            var cwd = cwdCache[identity]
            if cwd == nil, includeCwd, cwdFilter?.contains(info.name) ?? true {
                cwd = Self.currentDirectory(pid)
                if let cwd { cwdCache[identity] = cwd }
            }

            result.append(ProcessSnapshot(
                identity: identity,
                ppid: record.kp_eproc.e_ppid,
                uid: uid,
                name: info.name,
                path: info.path,
                cwd: cwd,
                footprint: usage.footprint,
                cpuPercent: usage.cpuPercent
            ))
        }

        // Beendete Prozesse aus den Zwischenspeichern werfen, sonst wachsen sie
        // über Stunden mit jeder neuen PID weiter.
        staticCache = staticCache.filter { alive.contains($0.key) }
        cwdCache = cwdCache.filter { alive.contains($0.key) }
        previousCPUTime = previousCPUTime.filter { alive.contains($0.key) }
        return result
    }

    // MARK: Einzelabfragen

    public static func executablePath(_ pid: pid_t) -> String {
        // PROC_PIDPATHINFO_MAXSIZE (4 * MAXPATHLEN) wird von Swift nicht importiert.
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return "" }
        return String(cString: buffer)
    }

    /// Arbeitsverzeichnis eines eigenen Prozesses; ohne Rechte oder bei Fehler nil.
    public static func currentDirectory(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            let path = String(cString: raw.baseAddress!.assumingMemoryBound(to: CChar.self))
            return path.isEmpty ? nil : path
        }
    }

    /// `phys_footprint` ist exakt die Größe, die die Aktivitätsanzeige in der Spalte
    /// „Speicher“ zeigt; die CPU-Zeit liegt im selben Aufruf gleich mit bei.
    /// Gibt nil zurück, wenn der Kernel den Prozess nicht (mehr) herausgibt.
    private func resourceUsage(_ identity: ProcessIdentity, now: Date) -> (footprint: UInt64, cpuPercent: Double)? {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { reboundPointer in
                proc_pid_rusage(identity.pid, RUSAGE_INFO_V4, reboundPointer)
            }
        }
        guard result == 0 else { return nil }

        let machTicks = usage.ri_user_time &+ usage.ri_system_time
        let nanoseconds = machTicks &* Self.timebase.numer / Self.timebase.denom

        var percent = 0.0
        if let previous = previousCPUTime[identity], nanoseconds >= previous.nanoseconds {
            let elapsed = now.timeIntervalSince(previous.stamp)
            // Zu kurz für eine Messung — dann den letzten Wert behalten und die Basis
            // nicht verschieben (zwei Läufe kurz hintereinander sind Alltag).
            guard elapsed > 0.5 else { return (usage.ri_phys_footprint, previous.percent) }
            percent = Double(nanoseconds - previous.nanoseconds) / (elapsed * 1e9) * 100
        }
        previousCPUTime[identity] = (now, nanoseconds, percent)
        return (usage.ri_phys_footprint, percent)
    }
}
