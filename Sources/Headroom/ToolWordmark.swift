import SwiftUI

/// Core Animation moves the work marker without redrawing the label.
struct ToolWordmark: NSViewRepresentable {
    let name: String
    let color: Color
    let working: Bool
    var reduceMotionOverride: Bool? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> Label {
        let view = Label(labelWithString: name)
        view.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        view.installMarker()
        return view
    }

    func updateNSView(_ view: Label, context: Context) {
        view.stringValue = name
        let tint = NSColor(color)
        let moving = working && !(reduceMotionOverride ?? reduceMotion)
        view.textColor = tint
        view.updateMarker(working: working, moving: moving, tint: tint, dark: colorScheme == .dark)
    }

    final class Label: NSTextField {
        private let marker = NSView()
        let track = CALayer()
        let runner = CALayer()
        private var travel: CGFloat = 0

        func installMarker() {
            track.cornerRadius = 1
            runner.cornerRadius = 1
            track.addSublayer(runner)
            let container = CALayer()
            container.addSublayer(track)
            marker.layer = container
            marker.wantsLayer = true
            addSubview(marker)
            wantsLayer = true
        }

        func updateMarker(working: Bool, moving: Bool, tint: NSColor, dark: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            track.isHidden = !working
            track.backgroundColor = (moving ? tint.withAlphaComponent(0.62) : tint).cgColor
            runner.isHidden = !moving
            runner.backgroundColor = (tint.blended(withFraction: 0.48, of: dark ? .white : .black) ?? tint).cgColor
            layoutMarker()
            CATransaction.commit()
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layoutMarker()
            CATransaction.commit()
        }

        private func layoutMarker() {
            let width = max(0, floor(min(bounds.width, intrinsicContentSize.width)) - 4)
            let length = min(11, width)
            let distance = width - length
            marker.frame = CGRect(x: 2, y: isFlipped ? bounds.height - 2 : 0, width: width, height: 2)
            track.frame = CGRect(x: 0, y: 0, width: width, height: 2)
            runner.frame = CGRect(x: 0, y: 0, width: length, height: 2)
            if runner.isHidden || distance <= 0 || travel != distance {
                runner.removeAnimation(forKey: "work")
            }
            travel = distance
            guard !runner.isHidden, distance > 0, runner.animation(forKey: "work") == nil else { return }
            let sweep = CABasicAnimation(keyPath: "position.x")
            sweep.fromValue = runner.position.x
            sweep.toValue = runner.position.x + distance
            sweep.duration = 0.55
            sweep.timingFunction = CAMediaTimingFunction(name: .linear)
            sweep.autoreverses = true
            sweep.repeatCount = .infinity
            sweep.isRemovedOnCompletion = false
            runner.add(sweep, forKey: "work")
        }
    }
}
