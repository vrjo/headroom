import Foundation
import CoreFoundation

struct BoardFrame: Equatable {
    var x: Double
    var top: Double
    var screen: UInt32?
}

enum BoardPlacement {
    static let snapMargin: CGFloat = 12
    static let frameKey = "agentsBoardFrame", pinnedKey = "agentsBoardPinned"

    static func snapped(topLeft: NSPoint, size: NSSize, visible: NSRect) -> NSPoint {
        var point = topLeft
        if abs(point.x - visible.minX) <= snapMargin {
            point.x = visible.minX
        } else if abs(point.x + size.width - visible.maxX) <= snapMargin {
            point.x = visible.maxX - size.width
        }
        if abs(point.y - visible.maxY) <= snapMargin { point.y = visible.maxY }
        return point
    }

    static func restored(_ saved: BoardFrame?, size: NSSize,
                         screens: [(id: UInt32, visible: NSRect)], fallback: NSPoint) -> NSPoint {
        let point = saved.map { NSPoint(x: $0.x, y: $0.top) } ?? fallback
        let screen: (id: UInt32, visible: NSRect)?
        if let saved = saved {
            screen = screens.first { $0.id == saved.screen }
        } else {
            screen = screens.first { $0.visible.contains(fallback) }
        }
        guard let visible = (screen ?? screens.first)?.visible else { return point }
        return NSPoint(x: max(visible.minX, min(point.x, visible.maxX - size.width)),
                       y: min(visible.maxY, max(point.y, visible.minY + size.height)))
    }

    private static func number(_ value: Any?) -> Double? {
        guard let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
              value.doubleValue.isFinite else { return nil }
        return value.doubleValue
    }

    static func load(_ defaults: UserDefaults) -> BoardFrame? {
        guard let values = defaults.dictionary(forKey: frameKey),
              let x = number(values["x"]), abs(x) <= 100000,
              let top = number(values["top"]), abs(top) <= 100000 else { return nil }
        var screen: UInt32?
        if let stored = values["screen"] {
            guard let value = number(stored), value >= 0, value <= Double(UInt32.max),
                  value.rounded(.towardZero) == value else { return nil }
            screen = UInt32(value)
        }
        return BoardFrame(x: x, top: top, screen: screen)
    }

    static func save(_ frame: BoardFrame, to defaults: UserDefaults) {
        var values: [String: Any] = ["x": frame.x, "top": frame.top]
        if let screen = frame.screen { values["screen"] = Int(screen) }
        defaults.set(values, forKey: frameKey)
    }

    static func isPinned(_ defaults: UserDefaults) -> Bool {
        return defaults.bool(forKey: pinnedKey)
    }

    static func setPinned(_ pinned: Bool, _ defaults: UserDefaults) {
        defaults.set(pinned, forKey: pinnedKey)
    }
}
