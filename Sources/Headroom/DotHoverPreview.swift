import AppKit
import Combine
import SwiftUI

struct DotHoverGaugeItem: Equatable {
    let dot: StatusDot
    let screenX: CGFloat
    let localX: CGFloat

    func loadY(in dots: DotColors) -> CGFloat? {
        dot.level(in: dots).map { DotHoverSnapshot.dotY(for: $0) }
    }
}

struct DotHoverSnapshot: Equatable {
    static let height: CGFloat = 118
    let frame: CGRect
    let menuBarStrip: CGFloat
    let gauges: [DotHoverGaugeItem]

    /// The visible card region flush beneath the menu bar (excluding the transparent
    /// top strip that lets dots drop straight out of their menu bar positions).
    var cardFrame: CGRect {
        CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: Self.height)
    }

    var windowFrame: CGRect {
        CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: Self.height + menuBarStrip)
    }

    static func centers(in layout: MenuBarGroupLayout) -> [(StatusDot, CGFloat)] {
        layout.items.compactMap { item in
            item.segment.dot.map { ($0, item.frame.midX) }
        }
    }

    static func centers(in geometry: DotGeometry) -> [(StatusDot, CGFloat)] {
        geometry.visible.compactMap { dot in
            geometry.center(of: dot).map { (dot, $0) }
        }
    }

    init(centers: [(StatusDot, CGFloat)], buttonScreenFrame: CGRect, visibleFrame: CGRect) {
        let sorted = centers.filter { $0.1.isFinite }.sorted { $0.1 < $1.1 }
        guard let first = sorted.first, let last = sorted.last, visibleFrame.width > 8 else {
            frame = .zero
            menuBarStrip = 0
            gauges = []
            return
        }
        let width = min(visibleFrame.width - 8, max(24, last.1 - first.1 + StatusDot.diameter + 14))
        let idealX = (first.1 + last.1 - width) / 2
        let x = min(max(idealX, visibleFrame.minX + 4), visibleFrame.maxX - 4 - width)
        menuBarStrip = max(0, buttonScreenFrame.height)
        frame = CGRect(x: x, y: buttonScreenFrame.minY - Self.height, width: width, height: Self.height)
        gauges = sorted.map { DotHoverGaugeItem(dot: $0.0, screenX: $0.1, localX: $0.1 - x) }
    }

    func hit(atLocalX x: CGFloat) -> StatusDot? {
        guard x.isFinite else { return nil }
        for (left, right) in zip(gauges, gauges.dropFirst()) {
            if x < (left.localX + right.localX) / 2 { return left.dot }
        }
        return gauges.last?.dot
    }

    static func dotY(for level: Int, height: CGFloat = 118, verticalInset: CGFloat = 7) -> CGFloat {
        let fraction = CGFloat(min(100, max(0, level))) / 100
        return verticalInset + (1 - fraction) * (height - 2 * verticalInset)
    }

    /// Vertical Y position inside the card with bottom space reserved for the hovered metric label.
    static func gaugeY(for level: Int, height: CGFloat = 118, topInset: CGFloat = 8, bottomInset: CGFloat = 22) -> CGFloat {
        let fraction = CGFloat(min(100, max(0, level))) / 100
        return topInset + (1 - fraction) * (height - topInset - bottomInset)
    }
}

struct DotHoverStateMachine {
    enum Phase: Equatable {
        case idle, visible(generation: UInt64), pendingDismiss(generation: UInt64)
    }
    enum Action: Equatable {
        case show(UInt64), keep, scheduleDismiss(UInt64), dismissNow, none
    }

    private(set) var phase: Phase = .idle
    private(set) var suppressedUntilFreshExit = false
    private(set) var generation: UInt64 = 0

    mutating func pointerEnteredOrMoved(overEligibleDot eligible: Bool, panelOpen: Bool) -> Action {
        guard eligible else {
            suppressedUntilFreshExit = false
            guard phase != .idle else { return .none }
            phase = .idle
            return .dismissNow
        }
        if panelOpen { return userClickedOrPanelOpened() }
        guard !suppressedUntilFreshExit else { return .none }
        if phase != .idle { return pointerEnteredPreview() }
        generation &+= 1
        phase = .visible(generation: generation)
        return .show(generation)
    }

    mutating func pointerExitedButton(insidePreview: Bool) -> Action {
        suppressedUntilFreshExit = false
        return insidePreview ? pointerEnteredPreview() : scheduleDismiss()
    }

    mutating func pointerEnteredPreview() -> Action {
        guard phase != .idle else { return .none }
        phase = .visible(generation: generation)
        return .keep
    }

    mutating func pointerExitedPreview(overEligibleDot: Bool) -> Action {
        if overEligibleDot { return pointerEnteredPreview() }
        suppressedUntilFreshExit = false
        return scheduleDismiss()
    }

    private mutating func scheduleDismiss() -> Action {
        guard case .visible = phase else { return .none }
        // Each grace period needs its own token, even within a single session.
        generation &+= 1
        phase = .pendingDismiss(generation: generation)
        return .scheduleDismiss(generation)
    }

    mutating func dismissTimerFired(generation token: UInt64) -> Action {
        guard phase == .pendingDismiss(generation: token) else { return .none }
        phase = .idle
        return .dismissNow
    }

    mutating func userClickedOrPanelOpened() -> Action {
        suppressedUntilFreshExit = true
        phase = .idle
        return .dismissNow
    }
}

@MainActor
private final class DotHoverSessionState: ObservableObject {
    @Published var snapshot: DotHoverSnapshot
    @Published var dots: DotColors
    @Published var hoveredDot: StatusDot?
    @Published var isDropped = false
    let animationDuration: Double

    init(snapshot: DotHoverSnapshot, dots: DotColors, hoveredDot: StatusDot? = nil,
         animationDuration: Double = DotHoverAnimation.initial) {
        self.snapshot = snapshot
        self.dots = dots
        self.hoveredDot = hoveredDot
        self.animationDuration = animationDuration
    }
}

private struct DotHoverGaugeView: View {
    @ObservedObject var session: DotHoverSessionState

    private var highlightWidth: CGFloat {
        let gauges = session.snapshot.gauges
        guard gauges.count >= 2 else { return min(18, max(12, session.snapshot.frame.width - 6)) }
        let minStep = zip(gauges, gauges.dropFirst()).map { $1.localX - $0.localX }.min() ?? 13
        return min(16, max(10, minStep - 1))
    }

    var body: some View {
        let card = RoundedRectangle(cornerRadius: 10)
        let width = session.snapshot.frame.width
        let strip = session.snapshot.menuBarStrip
        let totalHeight = DotHoverSnapshot.height + strip
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                card.fill(Nebula.void.opacity(0.95))
                ForEach([0, 50, 100], id: \.self) { level in
                    Rectangle().fill(.white.opacity(0.08))
                        .frame(width: max(0, width - 10), height: 1)
                        .position(x: width / 2, y: DotHoverSnapshot.gaugeY(for: level))
                }
            }
            .frame(width: width, height: DotHoverSnapshot.height)
            .clipShape(card)
            .overlay(card.strokeBorder(.white.opacity(0.10), lineWidth: 1))
            .offset(y: strip)

            ForEach(session.snapshot.gauges, id: \.dot) { item in
                gauge(item, strip: strip)
            }

            if let label = session.hoveredDot?.metric.label, session.isDropped {
                Text(label)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .tracking(0.5)
                    .foregroundStyle(Nebula.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(width: max(0, width - 4), height: 14)
                    .position(x: width / 2, y: strip + DotHoverSnapshot.height - 9)
                    .transition(.opacity)
            }
        }
        .frame(width: width, height: totalHeight)
        .animation(.easeOut(duration: 0.12), value: session.hoveredDot)
        .onAppear {
            guard !session.isDropped else { return }
            if session.animationDuration <= 0.001 {
                session.isDropped = true
            } else {
                withAnimation(.easeOut(duration: session.animationDuration)) {
                    session.isDropped = true
                }
            }
        }
    }

    @ViewBuilder private func gauge(_ item: DotHoverGaugeItem, strip: CGFloat) -> some View {
        let level = item.dot.level(in: session.dots)
        let top = strip + DotHoverSnapshot.gaugeY(for: 100)
        let bottom = strip + DotHoverSnapshot.gaugeY(for: 0)
        let startY = strip > 0 ? strip / 2 : 0
        let targetY = level.map { strip + DotHoverSnapshot.gaugeY(for: $0) } ?? top
        let y = session.isDropped ? targetY : startY
        let color = level.map { Color(nsColor: StatusDot.calibratedNSColor(for: $0)) }
        let isHovered = session.hoveredDot == item.dot && session.isDropped
        let dimmed = session.hoveredDot != nil && session.isDropped && !isHovered

        if let color {
            let axisTop = max(top, y)
            let axisHeight = max(0, bottom - axisTop)
            let barOpacity = session.isDropped ? (dimmed ? 0.62 : 1.0) : 0.0
            Capsule().fill(LinearGradient(colors: [color, color.opacity(isHovered ? 0.78 : 0.52)],
                                          startPoint: .top, endPoint: .bottom))
                .frame(width: isHovered ? 3.4 : 2.5, height: axisHeight)
                .shadow(color: color.opacity(isHovered ? 0.65 : 0.30), radius: isHovered ? 4 : 2)
                .position(x: item.localX, y: (bottom + axisTop) / 2)
                .opacity(barOpacity)
        }

        ZStack {
            if isHovered {
                Circle()
                    .fill((color ?? Color.white).opacity(0.24))
                    .frame(width: StatusDot.diameter + 6, height: StatusDot.diameter + 6)
            }
            if item.dot.showsSwapRing(in: session.dots), let color {
                Circle().strokeBorder(color, lineWidth: 2.3)
                    .background(Circle().fill(Nebula.void))
                    .overlay(Circle().inset(by: 0.5).stroke(Color(nsColor: .labelColor).opacity(0.65), lineWidth: 0.6))
                    .frame(width: StatusDot.diameter, height: StatusDot.diameter)
            } else {
                Circle().fill(color ?? Color(nsColor: .secondaryLabelColor).opacity(0.45))
                    .frame(width: StatusDot.diameter, height: StatusDot.diameter)
            }
        }
        .scaleEffect(isHovered ? 1.12 : 1.0)
        .opacity(dimmed ? 0.68 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .position(x: item.localX, y: y)
    }
}

class DotHoverTrackingView: NSView {
    var pointerChanged: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        addTrackingArea(NSTrackingArea(rect: .zero, options: [
            .mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect
        ], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func mouseEntered(with event: NSEvent) { pointerChanged?(true) }
    override func mouseMoved(with event: NSEvent) { pointerChanged?(true) }
    override func mouseExited(with event: NSEvent) { pointerChanged?(false) }
}

private final class DotHoverContainer: NSView {
    var pointerChanged: ((Bool, CGFloat?) -> Void)?
    var click: ((CGFloat) -> Void)?
    private var pressed = false
    private var cardTrackingArea: NSTrackingArea?

    private var cardRect: CGRect {
        CGRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, DotHoverSnapshot.height))
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cardTrackingArea { removeTrackingArea(cardTrackingArea) }
        let area = NSTrackingArea(rect: cardRect, options: [
            .mouseEnteredAndExited, .mouseMoved, .activeAlways
        ], owner: self, userInfo: nil)
        addTrackingArea(area)
        cardTrackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(cardRect, cursor: .pointingHand)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        cardRect.contains(point) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseEntered(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pointerChanged?(true, point.x)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pointerChanged?(true, point.x)
    }

    override func mouseExited(with event: NSEvent) {
        pointerChanged?(false, nil)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pressed = cardRect.contains(point) && !event.modifierFlags.contains(.control)
    }

    override func mouseUp(with event: NSEvent) {
        guard pressed else { return }
        pressed = false
        let point = convert(event.locationInWindow, from: nil)
        if cardRect.contains(point) { click?(point.x) }
    }
}

private final class DotHoverPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class DotHoverPreviewController {
    private var machine = DotHoverStateMachine()
    private var session: DotHoverSessionState?
    private var panel: DotHoverPanel?
    private var dismissal: DispatchWorkItem?
    private var retractWork: DispatchWorkItem?
    private var subscriptions = Set<AnyCancellable>()
    private let model: MonitorModel
    private let eligible: () -> Bool
    private let snapshot: () -> DotHoverSnapshot?
    private let select: (StatusDot) -> Void
    private let onVisibilityChange: (Bool) -> Void

    init(model: MonitorModel, eligible: @escaping () -> Bool,
         snapshot: @escaping () -> DotHoverSnapshot?, select: @escaping (StatusDot) -> Void,
         onVisibilityChange: @escaping (Bool) -> Void = { _ in }) {
        self.model = model
        self.eligible = eligible
        self.snapshot = snapshot
        self.select = select
        self.onVisibilityChange = onVisibilityChange
    }

    private var panelOpen: Bool { TransientPanel.shared.isOpen || FloatingWindow.shared.isOpen }

    func buttonPointerChanged(inside: Bool) {
        guard model.dotHoverPreviewEnabled else {
            if session != nil { teardownNow() }
            return
        }
        if inside {
            apply(machine.pointerEnteredOrMoved(overEligibleDot: eligible(), panelOpen: panelOpen))
            updateHoveredDotFromPointer()
        } else {
            let insideCard = session?.snapshot.cardFrame.contains(NSEvent.mouseLocation) == true
            apply(machine.pointerExitedButton(insidePreview: insideCard))
            if !insideCard { session?.hoveredDot = nil }
        }
    }

    private func updateHoveredDotFromPointer() {
        guard let session else { return }
        let localX = NSEvent.mouseLocation.x - session.snapshot.frame.minX
        let next = session.snapshot.hit(atLocalX: localX)
        if session.hoveredDot != next { session.hoveredDot = next }
    }

    func clicked() {
        apply(machine.userClickedOrPanelOpened(), immediate: true)
        // Readout and preview clicks may already be outside the tracked button.
        if !eligible() { apply(machine.pointerExitedButton(insidePreview: false), immediate: true) }
    }

    func reconcileAfterLayout() {
        guard session != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.reconcile() }
    }

    private func reconcile() {
        guard let session, let panel else { return }
        guard let next = snapshot() else {
            apply(machine.pointerEnteredOrMoved(overEligibleDot: false, panelOpen: panelOpen))
            return
        }
        let pointer = NSEvent.mouseLocation
        if !next.cardFrame.contains(pointer) && !session.snapshot.cardFrame.contains(pointer) && !eligible() {
            // A sample redraw during a crossing must respect the exit timer.
            if case .pendingDismiss = machine.phase { return }
            apply(machine.pointerEnteredOrMoved(overEligibleDot: false, panelOpen: panelOpen))
            return
        }
        guard next != session.snapshot else { return }
        session.snapshot = next
        panel.setFrame(next.windowFrame, display: true)
    }

    private var effectiveAnimationDuration: Double {
        Self.effectiveDuration(
            configured: model.dotHoverAnimationDuration,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
    }

    static func effectiveDuration(configured: Double, reduceMotion: Bool) -> Double {
        reduceMotion ? 0 : configured
    }

    private func apply(_ action: DotHoverStateMachine.Action, immediate: Bool = false) {
        guard action != .none else { return }
        dismissal?.cancel()
        dismissal = nil
        let duration = effectiveAnimationDuration
        switch action {
        case .show:
            retractWork?.cancel()
            retractWork = nil
            if let existing = session, panel != nil {
                if !existing.isDropped {
                    if duration > 0.001 {
                        withAnimation(.easeOut(duration: duration)) {
                            existing.isDropped = true
                        }
                    } else {
                        existing.isDropped = true
                    }
                }
                updateHoveredDotFromPointer()
                return
            }
            guard let geometry = snapshot(), !panelOpen else {
                apply(machine.pointerEnteredOrMoved(overEligibleDot: false, panelOpen: panelOpen), immediate: true)
                return
            }
            show(geometry)
        case .scheduleDismiss(let token):
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.apply(self.machine.dismissTimerFired(generation: token))
            }
            dismissal = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        case .dismissNow:
            if immediate || panelOpen {
                teardownNow()
            } else {
                retractAndTeardown()
            }
        case .keep:
            retractWork?.cancel()
            retractWork = nil
            if let existing = session, !existing.isDropped {
                if duration > 0.001 {
                    withAnimation(.easeOut(duration: duration)) {
                        existing.isDropped = true
                    }
                } else {
                    existing.isDropped = true
                }
            }
        case .none:
            break
        }
    }

    private func retractAndTeardown() {
        guard let state = session, panel != nil else {
            teardownNow()
            return
        }
        retractWork?.cancel()
        let duration = effectiveAnimationDuration
        guard duration > 0.001 else {
            teardownNow()
            return
        }
        withAnimation(.easeIn(duration: duration)) {
            state.isDropped = false
            state.hoveredDot = nil
        }
        let work = DispatchWorkItem { [weak self, weak state] in
            guard let self, let state, self.session === state else { return }
            self.teardownNow()
        }
        retractWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func teardownNow() {
        retractWork?.cancel()
        retractWork = nil
        let wasVisible = session != nil
        session = nil
        subscriptions.removeAll()
        panel?.contentViewController = nil
        panel?.close()
        panel = nil
        if wasVisible { onVisibilityChange(false) }
    }

    private func show(_ geometry: DotHoverSnapshot) {
        let initialHover = geometry.hit(atLocalX: NSEvent.mouseLocation.x - geometry.frame.minX)
        let state = DotHoverSessionState(snapshot: geometry, dots: model.menuBar.dots,
                                         hoveredDot: initialHover,
                                         animationDuration: effectiveAnimationDuration)
        session = state
        onVisibilityChange(true)
        let window = DotHoverPanel(contentRect: geometry.windowFrame,
                                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                                   backing: .buffered, defer: false)
        panel = window
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        window.appearance = NSAppearance(named: .darkAqua)
        window.acceptsMouseMovedEvents = true
        window.hidesOnDeactivate = false
        window.animationBehavior = .none

        let container = DotHoverContainer(frame: CGRect(origin: .zero, size: geometry.windowFrame.size))
        container.pointerChanged = { [weak self, weak state] inside, localX in
            guard let self, let state, self.session === state else { return }
            if inside {
                self.apply(self.machine.pointerEnteredPreview())
                if let localX {
                    let next = state.snapshot.hit(atLocalX: localX)
                    if state.hoveredDot != next { state.hoveredDot = next }
                }
            } else {
                let overDot = self.eligible()
                if !overDot { state.hoveredDot = nil }
                self.apply(self.machine.pointerExitedPreview(overEligibleDot: overDot))
            }
        }
        container.click = { [weak self, weak state] x in
            guard let self, let state, self.session === state, !self.panelOpen,
                  let dot = state.snapshot.hit(atLocalX: x) else { return }
            self.clicked()
            self.select(dot)
        }
        let root = NSViewController()
        root.view = container
        let host = NSHostingController(rootView: DotHoverGaugeView(session: state))
        host.sizingOptions = []
        root.addChild(host)
        host.view.frame = container.bounds
        host.view.autoresizingMask = [.width, .height]
        container.addSubview(host.view)
        window.contentViewController = root
        window.setFrame(geometry.windowFrame, display: false)

        model.menuBar.$dots.dropFirst().sink { [weak state] dots in
            withAnimation(.easeOut(duration: 0.22)) { state?.dots = dots }
        }.store(in: &subscriptions)
        TransientPanel.shared.$isOpen.merge(with: FloatingWindow.shared.$isOpen)
            .filter { $0 }
            .sink { [weak self] _ in self?.clicked() }
            .store(in: &subscriptions)
        window.orderFrontRegardless()
    }
}
