import Foundation
import SwiftUI
import XCTest
@testable import Headroom

final class MetricPreferencesTests: XCTestCase {
    func testCanonicalDefaultOrderHasAllSevenMetrics() {
        XCTAssertEqual(
            MetricPreferences.defaultOrder,
            [.energy, .ram, .cpu, .gpu, .battery, .thermal, .fans]
        )
        XCTAssertEqual(Set(MetricPreferences.defaultOrder), Set(Metric.allCases))
        XCTAssertEqual(Set(MetricPreferences.defaultOrder).count, 7)
    }

    func testNormalizedOrderDeduplicatesAndAppendsMissingInCanonicalOrder() {
        XCTAssertEqual(MetricPreferences.normalizedOrder([]), MetricPreferences.defaultOrder)
        XCTAssertEqual(
            MetricPreferences.normalizedOrder([.fans, .ram, .fans, .energy]),
            [.fans, .ram, .energy, .cpu, .gpu, .battery, .thermal]
        )
        let reversed = Array(MetricPreferences.defaultOrder.reversed())
        XCTAssertEqual(MetricPreferences.normalizedOrder(reversed), reversed)
    }

    func testOrderPersistenceRoundTripAndCorruptRecovery() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(MetricPreferences.loadOrder(from: defaults), MetricPreferences.defaultOrder)

        let custom: [Metric] = [.energy, .ram, .fans, .cpu, .battery, .gpu, .thermal]
        MetricPreferences.saveOrder(custom, to: defaults)
        XCTAssertEqual(MetricPreferences.loadOrder(from: defaults), custom)

        // Corrupt storage with unknown keys and duplicates recovers to a valid 7-element order.
        defaults.set(["unknown", "fans", "fans", "battery"], forKey: MetricPreferences.orderKey)
        XCTAssertEqual(
            MetricPreferences.loadOrder(from: defaults),
            [.fans, .battery, .energy, .ram, .cpu, .gpu, .thermal]
        )
    }

    func testAccessibleUpDownReorderingAndBoundaries() {
        let initial = MetricPreferences.defaultOrder
        XCTAssertFalse(MetricPreferences.canMove(.energy, by: -1, in: initial))
        XCTAssertTrue(MetricPreferences.canMove(.energy, by: 1, in: initial))
        XCTAssertTrue(MetricPreferences.canMove(.fans, by: -1, in: initial))
        XCTAssertFalse(MetricPreferences.canMove(.fans, by: 1, in: initial))
        XCTAssertFalse(MetricPreferences.canMove(.cpu, by: 0, in: initial))

        // Out-of-bounds move is a no-op.
        XCTAssertEqual(MetricPreferences.moving(.energy, by: -1, in: initial), initial)
        XCTAssertEqual(MetricPreferences.moving(.fans, by: 1, in: initial), initial)

        // Move CPU up before RAM -> interleaves CPU between Power and RAM.
        let moved = MetricPreferences.moving(.cpu, by: -1, in: initial)
        XCTAssertEqual(moved, [.energy, .cpu, .ram, .gpu, .battery, .thermal, .fans])

        // Move back down restores original order.
        XCTAssertEqual(MetricPreferences.moving(.cpu, by: 1, in: moved), initial)
    }

    func testDragReorderingForwardBackwardAndIndexSet() {
        let initial = MetricPreferences.defaultOrder
        // Drag Power (index 0) onto Battery (index 4).
        let forward = MetricPreferences.moving(.energy, to: .battery, in: initial)
        XCTAssertEqual(forward, [.ram, .cpu, .gpu, .battery, .energy, .thermal, .fans])

        // Drag Fans (index 6) onto Power (index 0).
        let backward = MetricPreferences.moving(.fans, to: .energy, in: initial)
        XCTAssertEqual(backward, [.fans, .energy, .ram, .cpu, .gpu, .battery, .thermal])

        // Drag onto self is a no-op.
        XCTAssertEqual(MetricPreferences.moving(.cpu, to: .cpu, in: initial), initial)

        // IndexSet move works cleanly.
        let indexSetMoved = MetricPreferences.moving(fromOffsets: IndexSet(integer: 5), toOffset: 1, in: initial)
        XCTAssertEqual(indexSetMoved, [.energy, .thermal, .ram, .cpu, .gpu, .battery, .fans])
    }

    func testIndependentTogglingAndAtLeastOneMetricProtection() {
        // Every single metric can be the sole enabled metric — and cannot be disabled when last.
        for sole in Metric.allCases {
            let enabled: Set<Metric> = [sole]
            XCTAssertFalse(MetricPreferences.canDisable(sole, enabled: enabled))
            XCTAssertEqual(MetricPreferences.toggling(sole, to: false, enabled: enabled), [sole])
            for other in Metric.allCases where other != sole {
                let pair = MetricPreferences.toggling(other, to: true, enabled: enabled)
                XCTAssertEqual(pair, [sole, other])
                XCTAssertTrue(MetricPreferences.canDisable(sole, enabled: pair))
                XCTAssertTrue(MetricPreferences.canDisable(other, enabled: pair))
                // Now disabling `sole` succeeds because `other` remains enabled.
                XCTAssertEqual(MetricPreferences.toggling(sole, to: false, enabled: pair), [other])
            }
        }

        // All 3 dots can be disabled independently when a readout (e.g. Power) is enabled.
        var enabled: Set<Metric> = [.ram, .cpu, .gpu, .energy]
        enabled = MetricPreferences.toggling(.ram, to: false, enabled: enabled)
        enabled = MetricPreferences.toggling(.cpu, to: false, enabled: enabled)
        enabled = MetricPreferences.toggling(.gpu, to: false, enabled: enabled)
        XCTAssertEqual(enabled, [.energy])
        XCTAssertFalse(MetricPreferences.canDisable(.energy, enabled: enabled))
    }

    func testResolvedMenuBarMetricsRespectsOrderAndTemporaryRamFallback() {
        let interleaved: [Metric] = [.energy, .ram, .fans, .cpu, .battery, .gpu, .thermal]
        let allAvailable = MenuBarAvailability(hasWatts: true, hasTemperature: true, hasBattery: true, hasFans: true)

        let full = MetricPreferences.resolvedMenuBarMetrics(
            order: interleaved,
            enabled: Set(Metric.allCases),
            availability: allAvailable
        )
        XCTAssertEqual(full.metrics, interleaved)
        XCTAssertFalse(full.isFallback)

        // User disables all dots and enables only Power & Fans; neither is currently available.
        let savedEnabled: Set<Metric> = [.energy, .fans]
        let noneAvailable = MenuBarAvailability(hasWatts: false, hasTemperature: false, hasBattery: false, hasFans: false)
        let fallback = MetricPreferences.resolvedMenuBarMetrics(
            order: interleaved,
            enabled: savedEnabled,
            availability: noneAvailable
        )
        XCTAssertEqual(fallback.metrics, [.ram])
        XCTAssertTrue(fallback.isFallback)
        // Saved preferences remain untouched.
        XCTAssertEqual(savedEnabled, [.energy, .fans])

        // Once Fans becomes available again, temporary RAM fallback disappears immediately.
        let fansAvailable = MenuBarAvailability(hasWatts: false, hasTemperature: false, hasBattery: false, hasFans: true)
        let recovered = MetricPreferences.resolvedMenuBarMetrics(
            order: interleaved,
            enabled: savedEnabled,
            availability: fansAvailable
        )
        XCTAssertEqual(recovered.metrics, [.fans])
        XCTAssertFalse(recovered.isFallback)
    }

    @MainActor
    func testMonitorModelUnifiedOrderAndIndependentToggles() throws {
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil else {
            throw XCTSkip("Use an isolated CFFIXED_USER_HOME for MonitorModel.")
        }
        let model = MonitorModel.shared
        let saved = (
            model.metricOrder,
            model.visibleDots,
            model.showWatts,
            model.showBattery,
            model.showTemperature,
            model.showFans
        )
        defer {
            model.metricOrder = saved.0
            model.visibleDots = saved.1
            model.showWatts = saved.2
            model.showBattery = saved.3
            model.showTemperature = saved.4
            model.showFans = saved.5
        }

        model.metricOrder = MetricPreferences.defaultOrder
        model.moveMetric(.fans, to: .energy)
        XCTAssertEqual(model.metricOrder.first, .fans)
        XCTAssertEqual(model.canonicalMetricOrder.count, 7)

        // Turn off all dots while keeping Power on.
        model.showWatts = true
        model.showBattery = false
        model.showTemperature = false
        model.showFans = false
        model.setMenuBarMetric(.ram, visible: false)
        model.setMenuBarMetric(.cpu, visible: false)
        model.setMenuBarMetric(.gpu, visible: false)
        XCTAssertEqual(model.enabledMenuBarMetrics, [.energy])
        XCTAssertFalse(model.canDisableMenuBarMetric(.energy))

        // Attempting to turn off the last remaining enabled metric is blocked.
        model.setMenuBarMetric(.energy, visible: false)
        XCTAssertTrue(model.showWatts)
        XCTAssertEqual(model.enabledMenuBarMetrics, [.energy])
    }

    func testMovingByInsertionIndexMatchesUnifiedSemanticsAndNoOps() {
        let base = MetricPreferences.defaultOrder // [.energy, .ram, .cpu, .gpu, .battery, .thermal, .fans]

        // Dropping at sourceIndex or sourceIndex + 1 is a no-op.
        XCTAssertEqual(MetricPreferences.moving(from: 2, toInsertionIndex: 2, in: base), base)
        XCTAssertEqual(MetricPreferences.moving(from: 2, toInsertionIndex: 3, in: base), base)

        // Move index 0 (.energy) down one slot (insertionIndex 2) -> swaps with .ram.
        XCTAssertEqual(
            MetricPreferences.moving(from: 0, toInsertionIndex: 2, in: base),
            [.ram, .energy, .cpu, .gpu, .battery, .thermal, .fans]
        )

        // Move index 0 (.energy) to end (insertionIndex 7).
        XCTAssertEqual(
            MetricPreferences.moving(from: 0, toInsertionIndex: 7, in: base),
            [.ram, .cpu, .gpu, .battery, .thermal, .fans, .energy]
        )

        // Move index 6 (.fans) up one slot (insertionIndex 5) -> swaps with .thermal.
        XCTAssertEqual(
            MetricPreferences.moving(from: 6, toInsertionIndex: 5, in: base),
            [.energy, .ram, .cpu, .gpu, .battery, .fans, .thermal]
        )

        // Move index 6 (.fans) to top (insertionIndex 0).
        XCTAssertEqual(
            MetricPreferences.moving(from: 6, toInsertionIndex: 0, in: base),
            [.fans, .energy, .ram, .cpu, .gpu, .battery, .thermal]
        )
    }

    func testMetricReorderSessionUsesStaticInsertionLineWithoutMutatingOrderDuringHover() {
        let base = MetricPreferences.defaultOrder
        let midpoints: [CGFloat] = [25, 75, 125, 175, 225, 275, 325]
        var session = MetricReorderSession()
        let token = session.beginDrag(.energy)
        XCTAssertTrue(session.isDimmed(.energy))
        XCTAssertNil(session.insertionIndex)

        // Hovering repeatedly at the same Y always yields the same static insertion index (no oscillation).
        for _ in 0..<5 {
            XCTAssertEqual(session.updateInsertion(y: 110, rowMidpoints: midpoints, token: token), 2)
        }
        XCTAssertEqual(session.insertionIndex, 2)
        XCTAssertTrue(session.isEffectiveInsertion(2, in: base))
        XCTAssertFalse(session.isEffectiveInsertion(0, in: base))
        XCTAssertFalse(session.isEffectiveInsertion(1, in: base))

        // Exiting the container clears only the insertion line.
        session.clearInsertion()
        XCTAssertNil(session.insertionIndex)
        XCTAssertTrue(session.isDimmed(.energy))

        // Dropping while outside (no insertion index) does not commit.
        XCTAssertNil(session.commitDrop(base: base, token: token))
        XCTAssertFalse(session.isDimmed(.energy))

        // Dragging .energy down to insertionIndex 3 (between .cpu and .gpu) commits once cleanly.
        let token2 = session.beginDrag(.energy)
        XCTAssertEqual(session.updateInsertion(y: 150, rowMidpoints: midpoints, token: token2), 3)
        let committed = session.commitDrop(base: base, token: token2)
        XCTAssertEqual(committed?.prefix(4), [.ram, .cpu, .energy, .gpu])
        XCTAssertFalse(session.isDimmed(.energy))

        // Dropping at sourceIndex or sourceIndex + 1 is a no-op.
        let token3 = session.beginDrag(.energy)
        XCTAssertEqual(session.updateInsertion(y: 10, rowMidpoints: midpoints, token: token3), 0)
        XCTAssertNil(session.commitDrop(base: base, token: token3))
    }

    @MainActor
    func testUnavailableFanReadoutTriggersTemporaryRAMFallbackAndRecovers() {
        let savedEnabled: Set<Metric> = [.fans]

        let unavailable = MenuBarController.availability(
            watts: nil, temperature: nil, battery: nil, fans: .unavailable
        )
        XCTAssertFalse(unavailable.hasFans)
        let fallback = MetricPreferences.resolvedMenuBarMetrics(
            order: MetricPreferences.defaultOrder,
            enabled: savedEnabled,
            availability: unavailable
        )
        XCTAssertTrue(fallback.isFallback)
        XCTAssertEqual(fallback.metrics, [.ram])

        let recovered = MenuBarController.availability(
            watts: nil, temperature: nil, battery: nil, fans: .running(rpm: 1800, partial: false)
        )
        XCTAssertTrue(recovered.hasFans)
        let restored = MetricPreferences.resolvedMenuBarMetrics(
            order: MetricPreferences.defaultOrder,
            enabled: savedEnabled,
            availability: recovered
        )
        XCTAssertFalse(restored.isFallback)
        XCTAssertEqual(restored.metrics, [.fans])
    }
}
