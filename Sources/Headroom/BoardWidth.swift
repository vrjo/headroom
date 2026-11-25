import Foundation
import CoreFoundation

enum BoardWidth {
    static let defaultWidth: CGFloat = 384
    static let maximum: CGFloat = 900
    static let widthKey = "agentsBoardWidth"
    static let inset: CGFloat = 18

    static func clamped(_ width: CGFloat, screenWidth: CGFloat = .infinity) -> CGFloat {
        let finiteWidth = width.isFinite ? width : defaultWidth
        return min(max(finiteWidth, defaultWidth), maximum, max(1, screenWidth - 16))
    }

    /// A new automatic width must exceed the current one by at least this much to be adopted.
    static let growthDeadband: CGFloat = 12

    /// High-water-mark policy for the automatic width while the board is open: only growth by at least
    /// `growthDeadband` (or up to the maximum) is adopted, never shrinking, so rows that change width from
    /// second to second can not make the board toggle back and forth. `nil` means "keep the current width".
    static func stabilizedAutomatic(current: CGFloat, required: CGFloat) -> CGFloat? {
        guard required > current else { return nil }
        guard required - current >= growthDeadband || required >= maximum else { return nil }
        return required
    }

    static func leftEdge(of frame: CGRect, for width: CGFloat, in visible: CGRect) -> CGFloat {
        let preferred = abs(frame.maxX - visible.maxX) <= BoardPlacement.snapMargin
            ? frame.maxX - width : frame.minX
        return max(visible.minX, min(preferred, visible.maxX - width))
    }

    // The original preference was a number. Store a relative adjustment in the same key.
    struct Preference {
        private var legacyWidth: CGFloat?
        private var adjustment: CGFloat

        init(_ defaults: UserDefaults) {
            legacyWidth = Self.number(defaults.object(forKey: widthKey)).map { clamped($0) }
            adjustment = Self.number(defaults.dictionary(forKey: widthKey)?["adjustment"]) ?? 0
        }

        /// The user has chosen a width of their own (a drag-resize); the content no longer drives it.
        var isManual: Bool {
            if let legacyWidth { return legacyWidth != defaultWidth }
            return abs(adjustment) > 0.5
        }

        func width(automatic: CGFloat, screenWidth: CGFloat = .infinity) -> CGFloat {
            clamped(legacyWidth ?? (automatic + adjustment), screenWidth: screenWidth)
        }

        mutating func migrate(automatic: CGFloat, in defaults: UserDefaults) {
            guard let legacyWidth else { return }
            // The old board also saved 384 on a height-only drag.
            setAdjustment(legacyWidth == defaultWidth ? 0 : legacyWidth - automatic, in: defaults)
        }

        mutating func setAdjustment(_ value: CGFloat, in defaults: UserDefaults) {
            adjustment = value
            legacyWidth = nil
            defaults.set(["adjustment": Double(value)], forKey: widthKey)
        }

        private static func number(_ value: Any?) -> CGFloat? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite else { return nil }
            return CGFloat(number.doubleValue)
        }
    }
}
