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

    init(visibleDots: [StatusDot], showWatts: Bool, showTemperature: Bool,
         showBattery: Bool, showFans: Bool, widths: Widths,
         dotCellWidth: CGFloat? = nil, dotGap: CGFloat = 4, segmentGap: CGFloat = 7,
         height: CGFloat = 22) {
        func append(_ segment: MenuBarSegment, width: CGFloat, gap: CGFloat) {
            if !items.isEmpty { totalWidth += gap }
            items.append((segment, CGRect(x: totalWidth, y: 0, width: width, height: height)))
            totalWidth += width
        }
        for dot in StatusDot.allCases where visibleDots.contains(dot) {
            append(MenuBarSegment(dot.metric), width: dotCellWidth ?? (StatusDot.diameter + dotGap), gap: 0)
        }
        if showWatts { append(.watts, width: widths.watts, gap: segmentGap) }
        if showTemperature { append(.temperature, width: widths.temperature, gap: segmentGap) }
        if showBattery { append(.battery, width: widths.battery, gap: segmentGap) }
        if showFans { append(.fans, width: widths.fans, gap: segmentGap) }
    }

    func offsetBy(_ origin: CGPoint) -> Self {
        var result = self
        result.items = items.map { ($0.segment, $0.frame.offsetBy(dx: origin.x, dy: origin.y)) }
        return result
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
