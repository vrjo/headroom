import Foundation

enum Lightweight {
    static let defaultsKey = "lightweightMode"

    static func setting(defaults: UserDefaults) -> Bool {
        defaults.object(forKey: defaultsKey) as? Bool ?? false
    }

    static func save(_ value: Bool, defaults: UserDefaults) {
        defaults.set(value, forKey: defaultsKey)
    }

    static let title = "Lightweight mode"
    static let note = """
        Stops recording graphics and power over time and measures less often. What is already recorded is kept until it ages out of your time span.
        """
    static let hint = """
        Paused: graphics and power history. Slower: system processes in the CPU list (every minute), agent count (every 30 s), menu bar temperature (every 5 s), figures in this window (every 2 s). \
        The temperature view records once a second; while it is open, it and the menu bar temperature update once a second. \
        Power is not measured while the power readout is off and the battery percentage is off or this Mac has no battery, unless the POWER or BATTERY view is open; a Mac that monitors this one then shows no watts for it.
        """

    static func timeSpanNote(lightweight: Bool) -> String {
        let note = "Everything older is deleted, not just hidden. Four hours is a hard limit that no setting can exceed."
        return lightweight ? note + " Applies to memory, processor and battery." : note
    }
}
