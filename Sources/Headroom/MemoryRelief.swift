import Darwin
import Foundation
import MachO

/// M-L2: Gibt zerstückelten, ungenutzten Heap an das System zurück.
///
/// Beleg (`messung-ml1.md`, `messung-mn1.md` Lauf 3): Nach dem Öffnen des Dashboards bleiben
/// ~25 MB `MALLOC_SMALL` dirty bei ~14 MB lebendem Heap (Footprint 41 MB statt 25 MB), und direkt
/// nach dem Start liegen 7 MB Überhang im selben Bereich. `malloc_zone_pressure_relief` gibt
/// genau diese Seiten ab; lebende Objekte bleiben unberührt.
///
/// Die Planung ist von der Freigabe getrennt, damit sie ohne Zeit und ohne echten Heap
/// testbar ist: `schedule` ersetzt eine noch wartende Freigabe (Entprellen), `cancel` nimmt sie zurück.
final class MemoryRelief {
    /// Wartezeit nach dem Schließen: SwiftUI gibt seine Ansicht erst im Folgetakt frei.
    static let delayAfterClose: TimeInterval = 3
    /// Einmal kurz nach dem Start, wenn der Anlaufspeicher zerstückelt ist.
    static let delayAfterLaunch: TimeInterval = 30

    private let relieve: () -> Void
    private let enqueue: (TimeInterval, @escaping () -> Void) -> Void
    /// Nummer der gültigen Planung; eine ältere Ausführung erkennt sich daran und tut nichts.
    private var generation = 0
    private(set) var pending = false

    init(
        relieve: @escaping () -> Void = { _ = malloc_zone_pressure_relief(nil, 0) },
        enqueue: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    ) {
        self.relieve = relieve
        self.enqueue = enqueue
    }

    /// Plant eine Freigabe in `delay` Sekunden und verwirft eine noch wartende.
    func schedule(after delay: TimeInterval) {
        generation += 1
        let mine = generation
        pending = true
        enqueue(delay) { [weak self] in
            guard let self, self.generation == mine, self.pending else { return }
            self.pending = false
            self.relieve()
        }
    }

    /// Nimmt eine wartende Freigabe zurück, z. B. wenn das Fenster wieder aufgeht.
    func cancel() {
        generation += 1
        pending = false
    }
}
