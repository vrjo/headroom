import AppKit

/// Classify one gesture before changing tabs. Keep vertical gestures and their
/// momentum in the scroll view even when a finger moves sideways on release.
struct TabSwipe {
    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var vertical = false
    private var horizontal = false
    private var fired = false
    private var lastTime: TimeInterval = -.infinity

    /// nil forwards the event, 0 consumes it, +/-1 steps through the visible tab order.
    mutating func step(dx: CGFloat, dy: CGFloat, time: TimeInterval,
                       phase: NSEvent.Phase, momentum: Bool, precise: Bool = true) -> Int? {
        if momentum { return horizontal && abs(dx) > abs(dy) ? 0 : nil }
        // A wheel emits lines, usually without a begin/end phase. One horizontal
        // notch is enough. Never swallow a vertical wheel event in the same burst.
        if !precise && abs(dx) <= abs(dy) * 1.5 { return nil }
        if phase.contains(.began) || phase.contains(.mayBegin)
            || (phase.isEmpty && time - lastTime > 0.25) {
            self = TabSwipe()
        }
        lastTime = time
        if phase.contains(.cancelled) || vertical { return nil }
        if !precise {
            horizontal = true
            guard !fired else { return 0 }
            fired = true
            return dx < 0 ? 1 : -1
        }
        x += dx
        y += dy
        if !horizontal {
            if abs(y) >= 5 && abs(y) >= abs(x) { vertical = true; return nil }
            guard abs(x) >= 8 && abs(x) > abs(y) * 1.5 else { return nil }
            horizontal = true
        }
        guard !fired, abs(x) >= 32 else { return 0 }
        fired = true
        return x < 0 ? 1 : -1
    }

    static func target(from metric: Metric, order: [Metric], step: Int) -> Metric? {
        guard step != 0, let index = order.firstIndex(of: metric),
              order.indices.contains(index + step) else { return nil }
        return order[index + step]
    }
}
