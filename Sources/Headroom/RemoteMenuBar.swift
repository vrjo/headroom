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

    static func image(cells: [[Metric]], state: RemoteHostState) -> NSImage {
        let key = drawKey(cells: cells, state: state)
        let dots = StatusDot.image(for: key.steps)
        let lines: [String]
        if state.status == .offline || state.status == .unknown {
            lines = ["—"]
        } else if let watts = key.watts {
            if let incoming = key.dcInWatts { lines = ["\(incoming)W", "\(watts)W"] }
            else { lines = ["\(watts)W"] }
        } else {
            lines = []
        }
        let font = MenuBarImages.font(ofSize: lines.count == 2
            ? MenuBarImages.doubleLineSize : MenuBarImages.singleLineSize)
        let textWidth = ceil(lines.map {
            MenuBarImages.width(of: $0, attributes: [.font: font])
        }.max() ?? 0)
        let size = NSSize(width: dots.size.width + (lines.isEmpty ? 0 : gap + textWidth),
                          height: MenuBarImages.height)
        let image = NSImage(size: size, flipped: false) { rect in
            dots.draw(in: NSRect(origin: .zero, size: dots.size))
            // Die dynamische Textfarbe erst beim Zeichnen in der aktuellen Erscheinung auflösen.
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
            let block = font.capHeight * CGFloat(lines.count) + (lines.count == 2 ? MenuBarImages.lineGap : 0)
            let bottom = (rect.height - block) / 2
            for (index, line) in lines.enumerated() {
                let baseline = bottom + CGFloat(lines.count - 1 - index) * (font.capHeight + MenuBarImages.lineGap)
                MenuBarImages.draw(line, at: NSPoint(
                    x: rect.width - MenuBarImages.width(of: line, attributes: attributes), y: baseline
                ), attributes: attributes)
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    static func tooltip(_ state: RemoteHostState) -> String {
        var lines = [AgentsLayout.deviceName(state.alias)]
        if let system = state.snapshot?.system {
            if let used = system.ramUsed, let total = system.ramTotal {
                lines.append("RAM \(ByteFormat.compact(used)) of \(ByteFormat.compact(total))")
            }
            if let cpu = system.cpuPct { lines.append("CPU \(Int(cpu.rounded()))%") }
            if let gpu = system.gpuPct { lines.append("GPU \(Int(gpu.rounded()))%") }
            if let watts = system.watts { lines.append("\(Int(watts.rounded())) W") }
        }
        if state.status == .offline, let failure = state.failure {
            lines.append(RemoteMonitor.causeText(failure, alias: state.alias, everSucceeded: state.everSucceeded))
        }
        if state.snapshot?.clockDiffers == true { lines.append("clock differs") }
        return lines.joined(separator: "\n")
    }

    static func drawKey(cells: [[Metric]], state: RemoteHostState) -> RemoteDrawKey {
        return RemoteDrawKey(
            steps: cellSteps(cells: cells, system: state.snapshot?.system, status: state.status),
            watts: state.snapshot?.system?.watts.map { Int($0.rounded()) },
            dcInWatts: state.snapshot?.system?.dcInWatts.map { Int($0.rounded()) },
            status: state.status
        )
    }
}

struct RemoteDrawKey: Equatable {
    let steps: [Int?]
    let watts: Int?
    let dcInWatts: Int?
    let status: RemoteStatus
}
