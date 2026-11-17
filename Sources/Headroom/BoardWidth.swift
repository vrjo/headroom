import Foundation

enum BoardWidth {
    static let defaultWidth: CGFloat = 384
    static let maximum: CGFloat = 900
    static let widthKey = "agentsBoardWidth"

    static func clamped(_ width: CGFloat, screenWidth: CGFloat) -> CGFloat {
        min(bounded(width), screenWidth - 16)
    }

    static func load(_ defaults: UserDefaults) -> CGFloat {
        bounded(defaults.object(forKey: widthKey) as? CGFloat ?? defaultWidth)
    }

    static func save(_ width: CGFloat, to defaults: UserDefaults) {
        defaults.set(Double(bounded(width)), forKey: widthKey)
    }

    private static func bounded(_ width: CGFloat) -> CGFloat {
        guard width.isFinite else { return defaultWidth }
        return min(max(width, defaultWidth), maximum)
    }
}
