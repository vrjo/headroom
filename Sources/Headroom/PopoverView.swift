import SwiftUI

/// Inhalt beider Fenster — des Menüleisten-Popups und des schwebenden Fensters. Beide
/// zeigen dasselbe auf demselben Modell.
struct PopoverView: View {
    @ObservedObject var model: MonitorModel
    /// Im schwebenden Fenster erscheint oben rechts ein eigener Schließen-Knopf, weil
    /// es keine Titelleiste hat.
    var floating = false

    var body: some View {
        Group {
            switch model.page {
            case .main:
                NebulaSurface(
                    model: model,
                    floating: floating,
                    explain: { model.page = .explanation }
                )
            case .settings:
                SettingsView(model: model, back: { model.page = .main })
            case .explanation:
                ExplanationView(back: { model.page = .main })
            }
        }
        .onAppear { model.popoverOpened() }
        .onDisappear {
            model.page = .main
            // Solange das schwebende Fenster offen ist, läuft die Messung weiter.
            if !FloatingWindow.shared.isOpen { model.popoverClosed() }
        }
    }
}
