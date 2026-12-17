import Foundation

struct DotGeometry {
    let imageRect: CGRect
    let visible: [StatusDot]

    func center(of dot: StatusDot) -> CGFloat? {
        guard let index = visible.firstIndex(of: dot) else { return nil }
        return imageRect.minX + (CGFloat(index) + 0.5) * StatusDot.cellWidth
    }

    func hit(at x: CGFloat) -> StatusDot? {
        guard x.isFinite else { return nil }
        return x < imageRect.midX ? visible.first : visible.last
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

    static func action(for dot: StatusDot, isOpen: Bool, page: Page, current: Metric,
                       cpu: Double, gpu: Double, gpuAvailable: Bool) -> Action {
        // Erst die offene Gruppe prüfen. Die Last kann seit dem Öffnen gewechselt haben.
        if isOpen && page == .main && dot.tabs.contains(current) { return .close }
        switch dot {
        case .ram: return .showMain(.ram)
        case .cpu: return .showMain(gpuAvailable && gpu > cpu ? .gpu : .cpu)
        }
    }
}
