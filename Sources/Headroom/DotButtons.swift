import Foundation

struct DotGeometry {
    let imageRect: CGRect
    let visible: [StatusDot]

    private var pitch: CGFloat { imageRect.width / CGFloat(max(1, visible.count)) }

    func center(of dot: StatusDot) -> CGFloat? {
        guard let index = visible.firstIndex(of: dot) else { return nil }
        return imageRect.minX + (CGFloat(index) + 0.5) * pitch
    }

    func hit(at x: CGFloat) -> StatusDot? {
        guard x.isFinite else { return nil }
        for index in visible.indices.dropFirst() {
            if x < imageRect.minX + CGFloat(index) * pitch { return visible[index - 1] }
        }
        return visible.last
    }

    /// Menu bar managers and AppKit can deliver synthetic mouseUp events at the
    /// status button's exact center. Prefer the live hardware pointer whenever
    /// it lies on (or within a few points of) the button; only fall back to the
    /// event coordinate when the pointer is elsewhere.
    static func preferredPoint(pointer: CGPoint, event: CGPoint?, in bounds: CGRect) -> CGPoint? {
        let tolerance = bounds.insetBy(dx: -4, dy: -4)
        if pointer.x.isFinite && pointer.y.isFinite && tolerance.contains(pointer) {
            return pointer
        }
        if let event, event.x.isFinite && event.y.isFinite && bounds.contains(event) {
            return event
        }
        return nil
    }
}

enum DotClickRouter {
    enum Action: Equatable {
        case close
        case showMain(Metric)
    }

    static func action(for dot: StatusDot, isOpen: Bool, page: Page, current: Metric) -> Action {
        isOpen && page == .main && current == dot.metric ? .close : .showMain(dot.metric)
    }
}

enum MenuBarLayout {
    static let compactMenuBar = true
}

enum MenuBarSegment: Equatable {
    case ramDot, cpuDot, gpuDot, watts, temperature, battery, fans

    var dot: StatusDot? {
        switch self {
        case .ramDot: return .ram
        case .cpuDot: return .cpu
        case .gpuDot: return .gpu
        default: return nil
        }
    }

    var metric: Metric {
        switch self {
        case .ramDot: return .ram
        case .cpuDot: return .cpu
        case .gpuDot: return .gpu
        case .watts: return .energy
        case .temperature: return .thermal
        case .battery: return .battery
        case .fans: return .fans
        }
    }

    init(_ metric: Metric) {
        switch metric {
        case .ram: self = .ramDot
        case .cpu: self = .cpuDot
        case .gpu: self = .gpuDot
        case .energy: self = .watts
        case .thermal: self = .temperature
        case .battery: self = .battery
        case .fans: self = .fans
        }
    }
}

struct MenuBarGroupLayout {
    struct Widths {
        let watts, temperature, battery, fans: CGFloat
    }

    private(set) var items: [(segment: MenuBarSegment, frame: CGRect)] = []
    private(set) var totalWidth: CGFloat = 0

    /// Builds a compact group layout in the exact caller-supplied order,
    /// supporting arbitrary dot/readout interleaving.
    /// Adjacent dots share `dotGap` via their cell width (0 extra gap);
    /// every boundary involving a readout uses `segmentGap`.
    init(segments: [MenuBarSegment], widths: Widths,
         dotCellWidth: CGFloat? = nil, dotGap: CGFloat = 4, segmentGap: CGFloat = 7,
         height: CGFloat = 22) {
        let resolvedDotWidth = dotCellWidth ?? (StatusDot.diameter + dotGap)
        for segment in segments {
            let width: CGFloat
            switch segment {
            case .ramDot, .cpuDot, .gpuDot: width = resolvedDotWidth
            case .watts: width = widths.watts
            case .temperature: width = widths.temperature
            case .battery: width = widths.battery
            case .fans: width = widths.fans
            }
            if let previous = items.last?.segment {
                let bothDots = previous.dot != nil && segment.dot != nil
                totalWidth += bothDots ? 0 : segmentGap
            }
            items.append((segment, CGRect(x: totalWidth, y: 0, width: width, height: height)))
            totalWidth += width
        }
    }

    init(metrics: [Metric], widths: Widths,
         dotCellWidth: CGFloat? = nil, dotGap: CGFloat = 4, segmentGap: CGFloat = 7,
         height: CGFloat = 22) {
        self.init(segments: metrics.map(MenuBarSegment.init), widths: widths,
                  dotCellWidth: dotCellWidth, dotGap: dotGap, segmentGap: segmentGap,
                  height: height)
    }

    init(visibleDots: [StatusDot], showWatts: Bool, showTemperature: Bool,
         showBattery: Bool, showFans: Bool, widths: Widths,
         dotCellWidth: CGFloat? = nil, dotGap: CGFloat = 4, segmentGap: CGFloat = 7,
         height: CGFloat = 22) {
        var segments: [MenuBarSegment] = []
        for dot in StatusDot.allCases where visibleDots.contains(dot) {
            segments.append(MenuBarSegment(dot.metric))
        }
        if showWatts { segments.append(.watts) }
        if showTemperature { segments.append(.temperature) }
        if showBattery { segments.append(.battery) }
        if showFans { segments.append(.fans) }
        self.init(segments: segments, widths: widths,
                  dotCellWidth: dotCellWidth, dotGap: dotGap, segmentGap: segmentGap,
                  height: height)
    }

    func offsetBy(_ origin: CGPoint) -> Self {
        var result = self
        result.items = items.map { ($0.segment, $0.frame.offsetBy(dx: origin.x, dy: origin.y)) }
        return result
    }

    var fullFrame: CGRect {
        items.reduce(CGRect.null) { $0.union($1.frame) }
    }

    var dotFrame: CGRect {
        items.filter { $0.segment.dot != nil }.reduce(CGRect.null) { $0.union($1.frame) }
    }

    func frame(for segment: MenuBarSegment) -> CGRect? {
        items.first { $0.segment == segment }?.frame
    }

    func center(for metric: Metric) -> CGFloat? {
        frame(for: MenuBarSegment(metric))?.midX
    }

    func hit(at x: CGFloat) -> MenuBarSegment? {
        guard x.isFinite else { return nil }
        for (left, right) in zip(items, items.dropFirst()) {
            if x < (left.frame.maxX + right.frame.minX) / 2 { return left.segment }
        }
        return items.last?.segment
    }
}
