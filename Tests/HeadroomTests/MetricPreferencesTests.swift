import Foundation
import SwiftUI
import XCTest
@testable import Headroom

final class MetricPreferencesTests: XCTestCase {
    func testCanonicalDefaultOrderHasAllSevenMetrics() {
        XCTAssertEqual(
            MetricPreferences.defaultOrder,
            [.ram, .cpu, .gpu, .energy, .battery, .thermal, .fans]
        )
        XCTAssertEqual(MetricPreferences.defaultOrder, Metric.allCases)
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
            [.fans, .battery, .ram, .cpu, .gpu, .energy, .thermal]
        )
    }

    func testAccessibleUpDownReorderingAndBoundaries() {
        let initial = MetricPreferences.defaultOrder
        XCTAssertFalse(MetricPreferences.canMove(.ram, by: -1, in: initial))
        XCTAssertTrue(MetricPreferences.canMove(.ram, by: 1, in: initial))
        XCTAssertTrue(MetricPreferences.canMove(.fans, by: -1, in: initial))
        XCTAssertFalse(MetricPreferences.canMove(.fans, by: 1, in: initial))
        XCTAssertFalse(MetricPreferences.canMove(.cpu, by: 0, in: initial))

        // Out-of-bounds move is a no-op.
        XCTAssertEqual(MetricPreferences.moving(.ram, by: -1, in: initial), initial)
        XCTAssertEqual(MetricPreferences.moving(.fans, by: 1, in: initial), initial)

        // Move Power up before GPU -> interleaves Power between CPU and GPU.
        let moved = MetricPreferences.moving(.energy, by: -1, in: initial)
        XCTAssertEqual(moved, [.ram, .cpu, .energy, .gpu, .battery, .thermal, .fans])

        // Move back down restores original order.
        XCTAssertEqual(MetricPreferences.moving(.energy, by: 1, in: moved), initial)
    }

    func testDragReorderingForwardBackwardAndIndexSet() {
        let initial = MetricPreferences.defaultOrder
        // Drag RAM (index 0) onto Battery (index 4).
        let forward = MetricPreferences.moving(.ram, to: .battery, in: initial)
        XCTAssertEqual(forward, [.cpu, .gpu, .energy, .battery, .ram, .thermal, .fans])

        // Drag Fans (index 6) onto RAM (index 0).
        let backward = MetricPreferences.moving(.fans, to: .ram, in: initial)
        XCTAssertEqual(backward, [.fans, .ram, .cpu, .gpu, .energy, .battery, .thermal])

        // Drag onto self is a no-op.
        XCTAssertEqual(MetricPreferences.moving(.cpu, to: .cpu, in: initial), initial)

        // IndexSet move works cleanly.
        let indexSetMoved = MetricPreferences.moving(fromOffsets: IndexSet(integer: 5), toOffset: 1, in: initial)
        XCTAssertEqual(indexSetMoved, [.ram, .thermal, .cpu, .gpu, .energy, .battery, .fans])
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
        model.moveMetric(.fans, to: .ram)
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

    func testMetricReorderSessionClearsPreviewWhenDroppingOutsideRows() {
        let base = MetricPreferences.defaultOrder
        var session = MetricReorderSession()
        session.beginDrag(.ram, base: base)
        XCTAssertTrue(session.isDimmed(.ram))

        // Dragging RAM over CPU updates the preview order without committing.
        XCTAssertTrue(session.enter(target: .cpu, base: base))
        XCTAssertEqual(session.displayedOrder(base: base).prefix(2), [.cpu, .ram])
        XCTAssertTrue(session.isDimmed(.ram))

        // Exiting the row list (e.g. dropping over Item spacing) immediately reverts display & dimming.
        session.exit(target: .cpu)
        XCTAssertEqual(session.displayedOrder(base: base), base)
        XCTAssertFalse(session.isDimmed(.ram))
        XCTAssertNil(session.commitDrop())

        // A foreign plain-text drag after an exit-cancelled drag must NEVER preview or commit.
        XCTAssertFalse(session.enter(target: .fans, base: base, token: "foreign-drag"))
        XCTAssertEqual(session.displayedOrder(base: base), base)
        XCTAssertNil(session.commitDrop(token: "foreign-drag"))

        // Moving between rows (enter GPU before exit CPU) keeps the preview and commits cleanly.
        session.beginDrag(.ram, base: base)
        _ = session.enter(target: .cpu, base: base)
        _ = session.enter(target: .gpu, base: base)
        session.exit(target: .cpu)
        XCTAssertTrue(session.isDimmed(.ram))
        let committed = session.commitDrop()
        XCTAssertEqual(committed?.prefix(3), [.cpu, .gpu, .ram])
        XCTAssertFalse(session.isDimmed(.ram))
    }

    func testMetricReorderDropDelegateLifecycleDefersItemProvidersToPerformDrop() {
        let base = MetricPreferences.defaultOrder
        var session = MetricReorderSession()
        var committed: [Metric]?
        let delegate = MetricReorderDropDelegate(
            target: .cpu,
            session: Binding(get: { session }, set: { session = $0 }),
            baseOrder: { base },
            commit: { committed = $0 }
        )

        // No active session: reject hover and drop even if a conforming item exists.
        XCTAssertFalse(delegate.validateHover(hasConformingItem: true))
        XCTAssertEqual(delegate.hoverProposal(hasConformingItem: true).operation, .forbidden)

        // Start drag: hover validation/enter/update succeed without querying itemProviders.
        let token = session.beginDrag(.ram, base: base)
        XCTAssertFalse(delegate.validateHover(hasConformingItem: false))
        XCTAssertTrue(delegate.validateHover(hasConformingItem: true))
        XCTAssertEqual(delegate.hoverProposal(hasConformingItem: true).operation, .move)
        XCTAssertTrue(delegate.handleHoverEntered(hasConformingItem: true))
        XCTAssertEqual(session.displayedOrder(base: base).prefix(2), [.cpu, .ram])

        // Foreign provider token is rejected at performDrop.
        let foreign = NSItemProvider()
        foreign.suggestedName = "other-token"
        XCTAssertFalse(delegate.handlePerformDrop(providers: [foreign]))
        XCTAssertNil(committed)

        // Matching session token commits the reordered list.
        let matching = NSItemProvider()
        matching.suggestedName = token
        XCTAssertTrue(delegate.handlePerformDrop(providers: [matching]))
        XCTAssertEqual(committed?.prefix(2), [.cpu, .ram])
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
