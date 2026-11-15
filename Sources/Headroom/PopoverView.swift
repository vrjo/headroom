import SwiftUI

/// Inhalt beider Fenster — des Menüleisten-Popups und des schwebenden Fensters. Beide
/// zeigen dasselbe auf demselben Modell.
struct PopoverView: View {
    @ObservedObject var model: MonitorModel
    /// Im schwebenden Fenster erscheint oben rechts ein eigener Schließen-Knopf, weil
    /// es keine Titelleiste hat.
    var floating = false

    var body: some View {
        ZStack {
            switch model.page {
            case .main:
                if model.metric == .agents {
                    AgentsView(model: model, explain: { model.page = .explanation })
                } else {
                    NebulaSurface(
                        model: model,
                        floating: floating,
                        explain: { model.page = .explanation }
                    )
                }
            case .settings:
                SettingsView(model: model, back: { model.page = .main })
            case .explanation:
                ExplanationView(sample: model.sample, back: { model.page = .main })
            }
        }
        // **Ein Grund für alle Seiten.** Die Erklärseite brachte keinen eigenen mit; in
        // der Blase fiel das nicht auf, im angehefteten Fenster stand ihr Text
        // durchsichtig über dem Schreibtisch — und im hellen Erscheinungsbild schwarz.
        .background(Nebula.void)
        .environment(\.colorScheme, .dark)
    }
}
