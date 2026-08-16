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
    /// Die Menüleiste gehört dem Controller. Der Delegat startet nur.
    private(set) static var menuBar: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Reines Menüleisten-Programm: kein Dock-Symbol, kein Programmmenü.
        NSApp.setActivationPolicy(.accessory)

        let model = MonitorModel.shared
        let controller = MenuBarController(model: model)
        controller.install()
        Self.menuBar = controller

        // Der Pfeil folgt **immer** `model.metric` — gleich ob der Wechsel aus der
        // Menüleiste kam oder aus dem Schalter im Fenster. Ein Beobachter statt zwei
        // getrennter Wege; sonst driften die beiden Pfade früher oder später
        // auseinander.
        TransientPanel.shared.followMetric(of: model) { [weak controller] metric in
            controller?.anchorScreenX(for: metric)
        }
    }
}

// MARK: - Menüleisten-Punkt

enum StatusDot {
    /// Breite einer Punktzelle — zugleich die Breite der Klickzone in der Menüleiste.
    static let cellWidth: CGFloat = 13

    /// Ein Bild je Farbkombination. Bei drei Punkten und drei Farben sind das
    /// höchstens 27 Bilder à ~2 KB, und sie entstehen erst, wenn die Kombination
    /// wirklich auftritt. Neu gezeichnet wird also nur beim ersten Auftreten einer
    /// Kombination, nicht bei jedem Farbwechsel.
    private static var cache: [String: NSImage] = [:]

    static func image(for levels: [PressureLevel]) -> NSImage {
        let key = levels.map { String($0.rawValue) }.joined(separator: "-")
        if let cached = cache[key] { return cached }

        let cell = cellWidth
        let size = NSSize(width: cell * CGFloat(levels.count), height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let diameter: CGFloat = 9
            for (index, level) in levels.enumerated() {
                let centreX = cell * (CGFloat(index) + 0.5)
                let circle = NSRect(
                    x: centreX - diameter / 2,
                    y: (rect.height - diameter) / 2,
                    width: diameter,
                    height: diameter
                )
                level.nsColor.setFill()
                NSBezierPath(ovalIn: circle).fill()
            }
            return true
        }
        // Ohne dies zwingt macOS das Symbol auf Monochrom und die Farbe verschwindet.
        image.isTemplate = false
        cache[key] = image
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
