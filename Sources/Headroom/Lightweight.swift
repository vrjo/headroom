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
        Power is not measured while the power readout is off and the battery percentage is off or this Mac has no battery, unless the POWER or BATTERY view is open; a Mac that monitors this one then shows no watts for it. \
        The power readout changes only when the reading moves by more than 2 W.
        """

    static func timeSpanNote(lightweight: Bool) -> String {
        let note = "Everything older is deleted, not just hidden. Four hours is a hard limit that no setting can exceed."
        return lightweight ? note + " Applies to memory, processor and battery." : note
    }

    static func recorded(_ sample: MemorySample, lightweight: Bool) -> MemorySample {
        guard lightweight else { return sample }
        var recorded = sample
        recorded.gpuPercent = nil
        recorded.watts = nil
        recorded.dcInWatts = nil
        return recorded
    }

    /// Ein beobachtender Fern-Mac zählt dabei nicht als Abnehmer. Diese bekannte
    /// Einschränkung steht im Hinweis zum Lightweight-Modus.
    static func measuresPower(lightweight: Bool, showWatts: Bool, showBattery: Bool,
                              batteryPresent: Bool, showingEnergy: Bool) -> Bool {
        !lightweight || showingEnergy || showWatts || (showBattery && batteryPresent)
    }

    static func showsHistoryChart(metric: Metric, lightweight: Bool) -> Bool {
        !lightweight || (metric != .gpu && metric != .energy)
    }

    static func historyHoverIndex(_ index: Int?, metric: Metric, lightweight: Bool) -> Int? {
        showsHistoryChart(metric: metric, lightweight: lightweight) ? index : nil
    }

    static let gpuHistoryOff = "Graphics history is off in Lightweight mode."
    static let powerHistoryOff = "Power history is off in Lightweight mode."

    static func systemStatsMaxAge(popoverOpen: Bool, lightweight: Bool) -> TimeInterval {
        if lightweight {
            return popoverOpen ? Tuning.Light.systemStatsMaxAgeOpen : Tuning.Light.systemStatsMaxAgeClosed
        }
        return popoverOpen ? Tuning.systemStatsMaxAgeOpen : Tuning.systemStatsMaxAgeClosed
    }

    static func temperatureEveryNTicks(lightweight: Bool) -> Int {
        lightweight ? Tuning.Light.temperatureEveryNTicks : Tuning.temperatureEveryNTicks
    }

    /// Der Verlauf übernimmt nur eine in diesem Tick gemessene Temperatur.
    /// Läuft die TEMP-Spur, ist ihr Messwert höchstens ein Spurintervall alt.
    static func recordsTemperature(measuredNow: Bool, traceRunning: Bool) -> Bool {
        measuredNow || traceRunning
    }

    static func thermalTraceInterval(lightweight: Bool) -> TimeInterval {
        lightweight ? Tuning.Light.thermalTraceInterval : Tuning.thermalTraceInterval
    }

    static func thermalCaption(lightweight: Bool) -> String {
        lightweight
            ? "Recorded once a second since you opened this view"
            : "Recorded twice a second since you opened this view"
    }

    static func publishesBubble(tick: Int, lightweight: Bool, popoverOpen: Bool) -> Bool {
        !lightweight || !popoverOpen || tick % Tuning.Light.bubbleEveryNTicks == 0
    }

    /// Bei offener Blase hängt der Lightweight-Modus nur an Veröffentlichungsticks einen Punkt an.
    /// Eine halbe Sekunde Spiel verhindert, dass Timer-Jitter den Punkt um einen ganzen 2-s-Schritt verzögert.
    static func appendsHistory(sinceLast: TimeInterval?, pointInterval: TimeInterval,
                               publish: Bool, lightweightOpen: Bool) -> Bool {
        guard lightweightOpen else { return sinceLast.map { $0 >= pointInterval } ?? true }
        return publish && (sinceLast.map { $0 >= pointInterval - Tuning.tickInterval / 2 } ?? true)
    }

    static func wattsDeadband(lightweight: Bool) -> Double {
        lightweight ? Tuning.Light.wattsDeadband : Tuning.wattsDeadband
    }
}
