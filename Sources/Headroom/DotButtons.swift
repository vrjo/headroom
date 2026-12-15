import AppKit

/// Das Bild liegt auf dem Statusknopf, damit auch die vom System separat
/// gezeichnete Menüleiste beide Farben zeigt. Darüber liegen echte Tasten.
@MainActor
final class DotButtons: NSObject {
    private let click: (StatusDot) -> Void
    private let ram = DotButton()
    private let cpu = DotButton()
    private(set) var visible: [StatusDot] = []

    init(click: @escaping (StatusDot) -> Void) {
        self.click = click
        super.init()
        for dot in StatusDot.allCases {
            let child = button(for: dot)
            child.identifier = NSUserInterfaceItemIdentifier("Headroom.\(dot.rawValue)")
            child.title = ""
            child.isBordered = false
            child.focusRingType = .none
            child.target = self
            child.action = dot == .ram ? #selector(ramClicked) : #selector(cpuClicked)
            child.sendAction(on: .leftMouseUp)
        }
    }

    func button(for dot: StatusDot) -> NSButton { dot == .ram ? ram : cpu }

    @objc private func ramClicked() { click(.ram) }
    @objc private func cpuClicked() { click(.cpu) }

    func install(on parent: NSStatusBarButton) {
        parent.target = self
        parent.action = #selector(parentClicked(_:))
        parent.sendAction(on: [.leftMouseUp, .rightMouseUp])
        parent.imagePosition = .imageOnly
        parent.imageScaling = .scaleNone
        parent.addSubview(ram)
        parent.addSubview(cpu)
    }

    func show(_ dots: [StatusDot], in parent: NSStatusBarButton) {
        visible = dots
        for dot in StatusDot.allCases {
            let child = button(for: dot)
            child.isHidden = !dots.contains(dot)
            child.isEnabled = !child.isHidden
        }
        layout(in: parent)
    }

    func layout(in parent: NSStatusBarButton) {
        let bounds = parent.bounds
        for dot in visible {
            let child = button(for: dot)
            var frame = bounds
            var mask: NSView.AutoresizingMask = [.width, .height]
            if visible.count == 2 {
                frame.size.width = bounds.width / 2
                if dot == .cpu { frame.origin.x = bounds.midX }
                mask.insert(dot == .ram ? .maxXMargin : .minXMargin)
            }
            child.autoresizingMask = mask
            if child.frame != frame { child.frame = frame }
        }
    }

    /// Manche Menüleisten leiten nur die Aktion des Statusknopfs weiter.
    /// Bei synthetischen Ereignissen kann AppKit dessen Mitte melden. Der
    /// Zeiger hat nur innerhalb einer tatsächlich sichtbaren Taste Vorrang.
    func hit(in parent: NSStatusBarButton, pointer: NSPoint, event: NSPoint?) -> NSButton? {
        if visible.count == 1, let dot = visible.first { return button(for: dot) }
        for point in [pointer, event].compactMap({ $0 }) {
            for dot in visible {
                let child = button(for: dot)
                if child.superview === parent, child.hitTest(point) != nil { return child }
            }
        }
        return nil
    }

    @objc private func parentClicked(_ parent: NSStatusBarButton) {
        guard let window = parent.window else { return }
        func local(_ screen: NSPoint) -> NSPoint {
            parent.convert(window.convertPoint(fromScreen: screen), from: nil)
        }
        let event = NSApp.currentEvent
        var position: NSPoint?
        if let event, event.type == .leftMouseUp || event.type == .rightMouseUp {
            let point = event.locationInWindow
            position = local(event.window?.convertPoint(toScreen: point) ?? point)
        }
        let child = hit(in: parent, pointer: local(NSEvent.mouseLocation), event: position)
        // Tastaturaktivierung des gesamten Elements ohne Zeiger.
        guard let target = child ?? visible.first.map(button(for:)) else { return }
        target.sendAction(target.action, to: target.target)
    }
}

private final class DotButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {
        if isEnabled { sendAction(action, to: target) }
    }
}
