import Foundation
import SwiftUI

/// Live availability of non-dot menu bar readouts.
/// Dots (RAM, CPU, GPU) always have a visual representation when enabled.
struct MenuBarAvailability: Equatable {
    var hasWatts: Bool
    var hasTemperature: Bool
    var hasBattery: Bool
    var hasFans: Bool

    func isAvailable(_ metric: Metric) -> Bool {
        switch metric {
        case .ram, .cpu, .gpu: return true
        case .energy: return hasWatts
        case .thermal: return hasTemperature
        case .battery: return hasBattery
        case .fans: return hasFans
        }
    }
}

/// Resolved metrics to render in the compact menu bar item.
struct MenuBarResolution: Equatable {
    let metrics: [Metric]
    /// `true` when every user-enabled metric was temporarily unavailable and a
    /// transient RAM dot fallback was substituted without altering preferences.
    let isFallback: Bool
}

/// Pure, canonical preference helpers for the 7-metric order, independent
/// menu-bar visibility toggles, and transient fallback resolution.
enum MetricPreferences {
    /// Canonical 7-element default order: Power, RAM, CPU, GPU, Battery, Temp, Fans.
    static let defaultOrder: [Metric] = [.energy, .ram, .cpu, .gpu, .battery, .thermal, .fans]
    static let orderKey = "metricOrder"

    /// Returns a canonical 7-element permutation containing each `Metric` exactly once.
    /// Duplicates are removed (keeping first occurrence) and missing metrics are appended
    /// in `defaultOrder`.
    static func normalizedOrder(_ raw: [Metric]) -> [Metric] {
        var result: [Metric] = []
        result.reserveCapacity(defaultOrder.count)
        for metric in raw where !result.contains(metric) {
            result.append(metric)
        }
        for metric in defaultOrder where !result.contains(metric) {
            result.append(metric)
        }
        return result
    }

    static func loadOrder(from defaults: UserDefaults, key: String = orderKey) -> [Metric] {
        let raw = (defaults.stringArray(forKey: key) ?? []).compactMap(Metric.init(rawValue:))
        return normalizedOrder(raw)
    }

    static func saveOrder(_ order: [Metric], to defaults: UserDefaults, key: String = orderKey) {
        defaults.set(normalizedOrder(order).map(\.rawValue), forKey: key)
    }

    static func canMove(_ metric: Metric, by delta: Int, in order: [Metric]) -> Bool {
        guard delta != 0 else { return false }
        let normalized = normalizedOrder(order)
        guard let index = normalized.firstIndex(of: metric) else { return false }
        return normalized.indices.contains(index + delta)
    }

    static func moving(_ metric: Metric, by delta: Int, in order: [Metric]) -> [Metric] {
        var normalized = normalizedOrder(order)
        guard delta != 0,
              let index = normalized.firstIndex(of: metric),
              normalized.indices.contains(index + delta) else {
            return normalized
        }
        let item = normalized.remove(at: index)
        normalized.insert(item, at: index + delta)
        return normalized
    }

    static func moving(_ metric: Metric, to target: Metric, in order: [Metric]) -> [Metric] {
        var normalized = normalizedOrder(order)
        guard let from = normalized.firstIndex(of: metric),
              let to = normalized.firstIndex(of: target),
              from != to else {
            return normalized
        }
        let item = normalized.remove(at: from)
        normalized.insert(item, at: to)
        return normalized
    }

    static func moving(fromOffsets source: IndexSet, toOffset destination: Int, in order: [Metric]) -> [Metric] {
        var normalized = normalizedOrder(order)
        normalized.move(fromOffsets: source, toOffset: destination)
        return normalized
    }

    /// Moves the element at `sourceIndex` to `insertionIndex` (in `0...order.count`),
    /// matching standard drop-between-rows semantics. Dropping at `sourceIndex` or
    /// `sourceIndex + 1` is a no-op.
    static func moving(from sourceIndex: Int, toInsertionIndex insertionIndex: Int, in order: [Metric]) -> [Metric] {
        var normalized = normalizedOrder(order)
        guard normalized.indices.contains(sourceIndex),
              (0...normalized.count).contains(insertionIndex),
              insertionIndex != sourceIndex,
              insertionIndex != sourceIndex + 1 else {
            return normalized
        }
        let item = normalized.remove(at: sourceIndex)
        let adjusted = insertionIndex > sourceIndex ? insertionIndex - 1 : insertionIndex
        normalized.insert(item, at: adjusted)
        return normalized
    }

    /// Always keep at least one metric enabled across all 7 metrics.
    static func canDisable(_ metric: Metric, enabled: Set<Metric>) -> Bool {
        !enabled.subtracting([metric]).isEmpty
    }

    static func toggling(_ metric: Metric, to visible: Bool, enabled: Set<Metric>) -> Set<Metric> {
        if visible {
            return enabled.union([metric])
        }
        return canDisable(metric, enabled: enabled) ? enabled.subtracting([metric]) : enabled
    }

    /// Resolves the ordered list of metrics to display in the compact menu bar.
    /// If every enabled metric is temporarily unavailable, falls back to a
    /// temporary `.ram` dot without mutating saved preferences.
    static func resolvedMenuBarMetrics(
        order: [Metric],
        enabled: Set<Metric>,
        availability: MenuBarAvailability
    ) -> MenuBarResolution {
        let normalized = normalizedOrder(order)
        let resolved = normalized.filter { enabled.contains($0) && availability.isAvailable($0) }
        if !resolved.isEmpty {
            return MenuBarResolution(metrics: resolved, isFallback: false)
        }
        return MenuBarResolution(metrics: [.ram], isFallback: true)
    }
}

extension MonitorModel {
    var canonicalMetricOrder: [Metric] {
        MetricPreferences.normalizedOrder(metricOrder)
    }

    var enabledMenuBarMetrics: Set<Metric> {
        var enabled = visibleDots.intersection(Metric.dotMetrics)
        if showWatts { enabled.insert(.energy) }
        if showBattery { enabled.insert(.battery) }
        if showTemperature { enabled.insert(.thermal) }
        if showFans { enabled.insert(.fans) }
        return enabled
    }

    func showsInMenuBar(_ metric: Metric) -> Bool {
        switch metric {
        case .ram, .cpu, .gpu: return showsDot(for: metric)
        case .energy: return showWatts
        case .battery: return showBattery
        case .thermal: return showTemperature
        case .fans: return showFans
        }
    }

    func canDisableMenuBarMetric(_ metric: Metric) -> Bool {
        MetricPreferences.canDisable(metric, enabled: enabledMenuBarMetrics)
    }

    func setMenuBarMetric(_ metric: Metric, visible: Bool) {
        if !visible && !canDisableMenuBarMetric(metric) { return }
        switch metric {
        case .ram, .cpu, .gpu:
            if visible {
                visibleDots.insert(metric)
            } else {
                visibleDots.remove(metric)
            }
        case .energy:
            showWatts = visible
        case .battery:
            showBattery = visible
        case .thermal:
            showTemperature = visible
        case .fans:
            showFans = visible
        }
    }

    func canMoveMetric(_ metric: Metric, by delta: Int) -> Bool {
        MetricPreferences.canMove(metric, by: delta, in: metricOrder)
    }

    func moveMetric(_ metric: Metric, by delta: Int) {
        let updated = MetricPreferences.moving(metric, by: delta, in: metricOrder)
        if metricOrder != updated { metricOrder = updated }
    }

    func moveMetric(_ metric: Metric, to target: Metric) {
        let updated = MetricPreferences.moving(metric, to: target, in: metricOrder)
        if metricOrder != updated { metricOrder = updated }
    }

    func moveMetrics(fromOffsets source: IndexSet, toOffset destination: Int) {
        let updated = MetricPreferences.moving(fromOffsets: source, toOffset: destination, in: metricOrder)
        if metricOrder != updated { metricOrder = updated }
    }

    func moveMetric(from sourceIndex: Int, toInsertionIndex insertionIndex: Int) {
        let updated = MetricPreferences.moving(from: sourceIndex, toInsertionIndex: insertionIndex, in: metricOrder)
        if metricOrder != updated { metricOrder = updated }
    }
}
