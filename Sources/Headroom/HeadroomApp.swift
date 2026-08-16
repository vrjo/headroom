import SwiftUI
import AppKit
import Combine

@main
struct HeadroomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Keine eigene Szene: Menüleisten-Symbol und Fenster verwaltet der Delegat.
        // `MenuBarExtra` wäre kürzer, gibt aber das Klickverhalten nicht heraus — und
        // genau das wird gebraucht, damit ein Klick bei angehefteten Fenster schließt,
        // statt ein zweites zu öffnen.
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var levelWatcher: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Reines Menüleisten-Programm: kein Dock-Symbol, kein Programmmenü.
        NSApp.setActivationPolicy(.accessory)

        let model = MonitorModel.shared

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusDot.image(for: model.menuBar.dots.ram)
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        self.statusItem = item

        // Bis das Punkte-Item kommt, zeigt das Symbol den Speicherdruck allein — der
        // Wärmezustand ist bewusst nicht mehr eingemischt (siehe `updateMenuBar`).
        levelWatcher = model.menuBar.$dots.sink { [weak self] dots in
            self?.statusItem?.button?.image = StatusDot.image(for: dots.ram)
        }
    }

    @objc private func statusItemClicked() {
        // Ist das Fenster angeheftet, schließt der Klick es — statt daneben ein
        // zweites mit demselben Inhalt zu öffnen.
        if FloatingWindow.shared.isOpen {
            FloatingWindow.shared.close()
            return
        }
        TransientPanel.shared.toggle(
            model: MonitorModel.shared,
            from: statusItem?.button,
            anchorScreenX: statusItemFrame?.midX
        )
    }

    /// Ausweichanker für das angeheftete Fenster, falls nichts offen ist: die
    /// Schaltfläche in der Menüleiste. Darunter erscheint das Fenster ohnehin.
    var statusItemFrame: NSRect? {
        guard let button = statusItem?.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }
}

// MARK: - Menüleisten-Punkt

enum StatusDot {
    private static var cache: [Int: NSImage] = [:]

    static func image(for level: PressureLevel) -> NSImage {
        if let cached = cache[level.rawValue] { return cached }

        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let diameter: CGFloat = 9
            let circle = NSRect(
                x: (rect.width - diameter) / 2,
                y: (rect.height - diameter) / 2,
                width: diameter,
                height: diameter
            )
            level.nsColor.setFill()
            NSBezierPath(ovalIn: circle).fill()
            return true
        }
        // Ohne dies zwingt macOS das Symbol auf Monochrom und die Farbe verschwindet.
        image.isTemplate = false
        cache[level.rawValue] = image
        return image
    }
}

extension PressureLevel {
    var color: Color {
        switch self {
        case .normal: return .green
        case .warning: return .yellow
        case .critical: return .red
        }
    }

    var nsColor: NSColor {
        switch self {
        case .normal: return NSColor(red: 0.36, green: 0.94, blue: 0.74, alpha: 1)
        case .warning: return NSColor(red: 0.99, green: 0.80, blue: 0.36, alpha: 1)
        case .critical: return NSColor(red: 1.00, green: 0.45, blue: 0.48, alpha: 1)
        }
    }
}
