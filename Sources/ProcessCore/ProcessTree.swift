import Foundation

/// Das Mindeste, was die Baum-Summierung braucht — bewusst ohne Identität und Pfad,
/// damit Tests sie mit festen Listen füttern können.
public struct ProcessNode: Hashable, Sendable {
    public let pid: pid_t
    public let ppid: pid_t
    public let footprint: UInt64
    public let cpuPercent: Double

    public init(pid: pid_t, ppid: pid_t, footprint: UInt64, cpuPercent: Double = 0) {
        self.pid = pid
        self.ppid = ppid
        self.footprint = footprint
        self.cpuPercent = cpuPercent
    }
}

/// Reine Funktionen über eine Prozessliste: wer gehört zu einer Wurzel?
public enum ProcessTree {
    /// Die Wurzel und alle Nachfahren über `ppid`. Nur PIDs aus `nodes` kommen vor;
    /// fehlt die Wurzel in der Liste, ist das Ergebnis leer.
    public static func members(of roots: [pid_t], in nodes: [ProcessNode]) -> Set<pid_t> {
        var children: [pid_t: [pid_t]] = [:]
        var known = Set<pid_t>()
        for node in nodes {
            known.insert(node.pid)
            // Ein Prozess ist nie sein eigenes Kind (kernel_task: pid 0, ppid 0).
            if node.ppid != node.pid { children[node.ppid, default: []].append(node.pid) }
        }
        var result = Set<pid_t>()
        var stack = roots.filter { known.contains($0) }
        while let pid = stack.popLast() {
            // `insert` schützt zugleich vor Zyklen und vor doppelt gezählten Bäumen.
            guard result.insert(pid).inserted else { continue }
            stack.append(contentsOf: children[pid] ?? [])
        }
        return result
    }

    /// Summe der Footprints und der CPU über die Vereinigung aller Bäume. Liegt eine
    /// Wurzel im Baum einer anderen, wird sie nicht doppelt gezählt.
    public static func total(of roots: [pid_t], in nodes: [ProcessNode]) -> (footprint: UInt64, cpuPercent: Double) {
        let members = members(of: roots, in: nodes)
        var footprint: UInt64 = 0
        var cpu = 0.0
        for node in nodes where members.contains(node.pid) {
            footprint &+= node.footprint
            cpu += node.cpuPercent
        }
        return (footprint, cpu)
    }
}
