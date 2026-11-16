import AppKit
import HeadroomQueryCore

enum RemoteSlots {
    static let count = 3
    static let creationOrder = [2, 1, 0]
    static func assignment(enabled: [String]) -> [String?] {
        let assigned = enabled.prefix(count).map { Optional($0) }
        return assigned + Array(repeating: nil, count: count - assigned.count)
    }
}

@MainActor enum RemoteMenuBar {
    static let gap: CGFloat = 6

    static func cellSteps(cells: [[Metric]], system: RemoteSystem?, status: RemoteStatus) -> [Int?] {
        guard status == .ok || status == .stale, let system else {
            return Array(repeating: nil, count: cells.count)
        }
        let fraction: Double?
        if let used = system.ramUsed, let total = system.ramTotal, total > 0 {
            fraction = Double(used) / Double(total)
        } else {
            fraction = nil
        }
        let ram = system.pressure.flatMap { PressureLevel(rawValue: $0) }.map {
            Load.ram(usedFraction: fraction, pressure: $0)
        }
        let cpu: Double?
        if let percent = system.cpuPct, let cores = system.cores, cores > 0 {
            cpu = Load.cpu(percent: percent / Double(cores))
        } else {
            cpu = nil
        }
        let gpu = system.gpuPct.flatMap { Load.gpu(percent: $0, available: true) }
        let compute = Load.compute(cpu: cpu, gpu: gpu)
        return cells.map { cell in
            let load: Double?
            if cell == [.ram] { load = ram }
            else if cell == [.cpu] { load = cpu }
            else if cell == [.gpu] { load = gpu }
            else { load = compute }
            return load.map { LoadStep.step(for: $0) }
        }
    }

    // K1d: Zeichnen, Tooltip und Zeichenschlüssel folgen in K5.
    static func image(cells: [[Metric]], state: RemoteHostState) -> NSImage { return NSImage(size: .zero) }
    static func tooltip(_ state: RemoteHostState) -> String { return "" }
    static func drawKey(cells: [[Metric]], state: RemoteHostState) -> RemoteDrawKey {
        return RemoteDrawKey(steps: [], watts: nil, dcInWatts: nil, status: .unknown)
    }
}

struct RemoteDrawKey: Equatable {
    let steps: [Int?]
    let watts: Int?
    let dcInWatts: Int?
    let status: RemoteStatus
}
