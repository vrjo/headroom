import SwiftUI
import AppKit

/// „Keep on top“.
///
/// Ein Menüleisten-Popup kann das grundsätzlich nicht: macOS schließt es, sobald es
/// den Fokus verliert — das ist der Zweck der Bauform. Der Nadel-Knopf öffnet deshalb
/// ein eigenes, schwebendes Fenster mit demselben Inhalt und demselben Modell.
///
/// Es hat **keine Titelleiste**. Ein Systemrahmen mit Ampelknöpfen sähe wie ein
/// fremdes Fenster aus; stattdessen ist der Rahmen randlos und durchsichtig, die
/// Ecken rundet der Inhalt selbst, und geschlossen wird über einen Knopf in der
/// Gestaltung des Programms.
@MainActor
final class FloatingWindow: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = FloatingWindow()

    /// Beobachtbar, nicht abgefragt. Vorher hielt die Fußzeile eine Kopie des
    /// Zustands vom Zeitpunkt ihres Aufbaus — schloss man das Fenster über seinen
    /// eigenen Knopf oder über die Menüleiste, blieb die Nadel gefüllt.
    @Published private(set) var isOpen = false

    private var panel: NSPanel?

    /// Die obere linke Ecke, an der das Fenster erscheinen soll.
    private var anchor: NSPoint?
    /// Gesetzt, sobald das Fenster von Hand verschoben wurde — ab dann bestimmt der
    /// Benutzer die Lage, nicht mehr der Anker.
    private var movedByUser = false
    /// Unterscheidet eigene Positionierung von einer Bewegung des Benutzers.
    private var repositioning = false
    /// Gesetzt, solange am Griff gezogen wird. Dabei wächst das Fenster, AppKit
    /// verschiebt dafür den Ursprung — und weil die Maustaste gedrückt ist, sähe das
    /// wie ein Verschieben des Fensters aus. Genau daraus entstand das Zittern: die
    /// Positionskorrektur schaltete sich mitten in der Bewegung ab.
    private var resizingContent = false

    func beginContentResize() { resizingContent = true }
    func endContentResize() { resizingContent = false }

    func toggle(model: MonitorModel) {
        if isOpen { close() } else { open(model: model) }
    }

    private func open(model: MonitorModel) {
        // Lage merken, solange das Popup noch steht.
        let delegate = NSApp.delegate as? AppDelegate
        let popoverFrame = delegate?.popoverContentFrame
        let buttonFrame = delegate?.statusItemFrame

        let controller = NSHostingController(rootView: FloatingRoot(model: model))
        controller.sizingOptions = [.preferredContentSize]
        let size = controller.view.fittingSize
        controller.view.setFrameSize(size)

        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: size),
            // Randlos: kein Systemrahmen, keine Ampelknöpfe, keine Titelzeile.
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = controller
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        // Nicht ausblenden, wenn das Programm inaktiv wird — sonst wäre der Zweck dahin.
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        // Obere linke Ecke deckungsgleich mit dem Popup. Oben bündig und nicht unten:
        // das schwebende Fenster hat den Schließen-Streifen zusätzlich, unten bündig
        // würde der Inhalt sichtbar nach oben springen.
        if let popoverFrame {
            anchor = NSPoint(x: popoverFrame.minX, y: popoverFrame.maxY)
        } else if let buttonFrame {
            // Kein offenes Popup: mittig unter die Menüleisten-Schaltfläche, also
            // dorthin, wo das Popup erschienen wäre.
            anchor = NSPoint(x: buttonFrame.midX - size.width / 2, y: buttonFrame.minY - 6)
        } else {
            anchor = nil
        }

        movedByUser = false
        if let anchor {
            place(panel, at: anchor)
        } else {
            panel.center()
        }

        panel.orderFrontRegardless()
        panel.makeKey()

        // Erst jetzt steht die endgültige Größe fest: SwiftUI vermisst den Inhalt
        // nicht, bevor er in einem Fenster hängt. Also Layout erzwingen, Größe
        // übernehmen und danach die Ecke setzen.
        controller.view.layoutSubtreeIfNeeded()
        panel.setContentSize(controller.view.fittingSize)
        if let anchor { place(panel, at: anchor) }

        self.panel = panel
        isOpen = true

        // Das Popup daneben stehen zu lassen, wäre derselbe Inhalt zweimal.
        delegate?.closePopover()
    }

    func close() {
        panel?.close()
        panel = nil
        anchor = nil
        isOpen = false
    }

    private func place(_ panel: NSPanel, at point: NSPoint) {
        repositioning = true
        panel.setFrameTopLeftPoint(point)
        repositioning = false
    }

    // MARK: NSWindowDelegate

    /// Der Kern der Sache: SwiftUI vermisst den Inhalt erst nach dem Anzeigen
    /// endgültig, und beim Auf- und Zuklappen von Abschnitten ändert sich die Höhe
    /// erneut. AppKit hält bei einer Größenänderung die **untere** Kante fest, also
    /// wandert die Oberkante — das Fenster sprang dadurch sichtbar weg von der Stelle,
    /// an der es erscheinen sollte. Hier wird stattdessen die obere Kante festgehalten
    /// und nach unten gewachsen, bis der Benutzer das Fenster selbst verschiebt.
    func windowDidResize(_ notification: Notification) {
        guard !movedByUser, let panel, let anchor else { return }
        place(panel, at: anchor)
    }

    func windowDidMove(_ notification: Notification) {
        guard !repositioning else { return }
        // Entscheidend: `windowDidMove` feuert auch, wenn **AppKit** das Fenster
        // verschiebt — beim Einpassen auf den sichtbaren Bildschirmbereich etwa.
        // Vorher galt das als Benutzereingriff und schaltete die Korrektur ab, bevor
        // sie überhaupt greifen konnte. Eine gedrückte Maustaste unterscheidet ein
        // echtes Ziehen von einer Verschiebung durch das System.
        guard !resizingContent, NSEvent.pressedMouseButtons != 0 else { return }
        movedByUser = true
    }

    func windowWillClose(_ notification: Notification) {
        panel = nil
        anchor = nil
        isOpen = false
    }
}

/// Ein randloses Fenster wird normalerweise nie Tastaturfenster — dann nähme kein
/// Bedienelement darin Eingaben an.
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Inhalt des schwebenden Fensters: dieselbe Oberfläche, gerundet beschnitten und mit
/// einem eigenen Schließen-Knopf statt einer Titelleiste.
private struct FloatingRoot: View {
    @ObservedObject var model: MonitorModel

    var body: some View {
        PopoverView(model: model, floating: true)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            )
    }
}
