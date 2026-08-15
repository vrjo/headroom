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
    private var popover: NSPopover?
    private var popoverTinted = false
    private var levelWatcher: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Reines Menüleisten-Programm: kein Dock-Symbol, kein Programmmenü.
        NSApp.setActivationPolicy(.accessory)

        let model = MonitorModel.shared

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.appearance = NSAppearance(named: .darkAqua)
        let controller = NSHostingController(rootView: PopoverView(model: model))
        // Ohne dies bleibt `preferredContentSize` auf dem Wert des ersten Aufbaus
        // stehen. Schrumpft der Inhalt — Abschnitt zugeklappt, Liste kleiner gezogen —,
        // behält das Popup seine alte Höhe und über dem Inhalt klafft eine leere
        // Fläche. Mit dieser Option meldet der Controller jede Größenänderung weiter.
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        self.popover = popover

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusDot.image(for: model.indicator.level)
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        self.statusItem = item

        levelWatcher = model.indicator.$level.sink { [weak self] level in
            self?.statusItem?.button?.image = StatusDot.image(for: level)
        }
    }

    @objc private func statusItemClicked() {
        // Ist das Fenster angeheftet, schließt der Klick es — statt daneben ein
        // zweites mit demselben Inhalt zu öffnen.
        if FloatingWindow.shared.isOpen {
            FloatingWindow.shared.close()
            return
        }

        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
            popover.contentViewController?.view.window?.makeKey()
            tintPopoverChrome()
        }
    }

    /// Färbt den Rahmen des Popovers — einschließlich des Pfeils zur Menüleiste — im
    /// Grundton des Programms. macOS zeichnet beides im Systemgrau, und dieser eine
    /// graue Zipfel über einem durchgehend dunkelblauen Fenster fiel sofort auf.
    /// Der Weg: eine eigene Ansicht zuunterst in die Rahmenansicht des Popover-
    /// Fensters legen; Unteransichten zeichnen über deren eigener Füllung, der
    /// Inhalt liegt weiterhin darüber.
    private func tintPopoverChrome() {
        guard !popoverTinted,
              let frameView = popover?.contentViewController?.view.window?.contentView?.superview
        else { return }
        popoverTinted = true

        let backdrop = NSView(frame: frameView.bounds)
        backdrop.autoresizingMask = [.width, .height]
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = NSColor(
            red: 0.043, green: 0.043, blue: 0.067, alpha: 1
        ).cgColor
        frameView.addSubview(backdrop, positioned: .below, relativeTo: frameView.subviews.first)
    }

    /// Vom schwebenden Fenster benutzt, um das Popup zu schließen, wenn es dorthin
    /// wechselt.
    func closePopover() {
        popover?.performClose(nil)
    }

    /// Die Lage des Popup-Inhalts auf dem Bildschirm — ohne Pfeil und Rahmen, also
    /// genau die Fläche, die das schwebende Fenster übernehmen soll.
    var popoverContentFrame: NSRect? {
        guard let view = popover?.contentViewController?.view,
              let window = view.window, popover?.isShown == true else { return nil }
        let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
        return frame
    }

    /// Ausweichanker, falls das Popup nicht offen ist: die Schaltfläche in der
    /// Menüleiste. Darunter erscheint das Popup ohnehin.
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
