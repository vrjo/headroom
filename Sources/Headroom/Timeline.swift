import Foundation
import AppKit

// MARK: - Ergebnistypen

/// Ein Programm, wie es zu einem vergangenen Zeitpunkt dastand.
struct TimelineRow: Identifiable {
    let id: String
    let name: String
    let icon: NSImage?
    let bytes: UInt64
    /// Veränderung gegenüber dem vorigen Schnappschuss.
    let delta: Int64
    /// Läuft heute nicht mehr — taucht nur in der Vergangenheit auf.
    let isGone: Bool
    /// Größter Verursacher der Veränderung in diesem Schritt.
    let isDominant: Bool
}

/// Der Zustand der Programmliste zu einem gewählten Zeitpunkt.
struct TimelineState {
    let time: Date
    let rows: [TimelineRow]
    let dominant: TimelineRow?
    /// Abstand zwischen gewünschtem Zeitpunkt und nächstem vorhandenen Schnappschuss.
    /// Wird angezeigt, statt eine Genauigkeit vorzutäuschen, die es nicht gibt.
    let gap: TimeInterval
}

/// Ein auffälliger Sprung: ein Programm hat den Löwenanteil einer Veränderung verursacht.
struct TimelineEvent {
    let time: Date
    let groupID: String
    let name: String
    let delta: Int64
}

// MARK: - Aufzeichnung

/// Feine Aufzeichnung der Programmwerte, ausschließlich im Arbeitsspeicher und nur so
/// weit zurück, wie das Hauptdiagramm reicht.
///
/// Der Leak-Radar schreibt einen Punkt je Minute auf die Platte — gut für Tagesverläufe,
/// aber viel zu grob, um auf der Zeitleiste des Diagramms einen Zeitpunkt zu treffen.
/// Diese Stufe hebt deshalb schlicht auf, was jeder Scan ohnehin schon ermittelt hat.
/// Kein zusätzlicher Messaufwand, nichts wird auf die Platte geschrieben.
final class TimelineRecorder {
    private struct Snapshot: Codable {
        let time: Date
        let totals: [String: UInt64]
    }

    private struct Identity {
        let name: String
        let icon: NSImage?
    }

    /// Was die Platte behält. Symbole nicht — die holt der nächste Scan ohnehin für
    /// alle laufenden Programme; für inzwischen beendete bleibt das Terminal-Zeichen.
    private struct Store: Codable {
        var snapshots: [Snapshot]
        var names: [String: String]
    }

    private var snapshots: [Snapshot] = []
    private var identities: [String: Identity] = [:]
    private var detected: [TimelineEvent] = []

    /// Deckt das eingestellte Diagramm-Fenster ab, mit etwas Rand.
    var window: TimeInterval = 1830 {
        didSet { prune(before: Date().addingTimeInterval(-window)) }
    }
    /// Nicht dichter als das Diagramm selbst — feiner aufgelöst brächte nichts und
    /// würde die Ablage nur verdoppeln.
    var minimumSpacing: TimeInterval = 4
    /// Ab dieser Veränderung lohnt eine Markierung.
    private let minimumDelta: Int64 = 120 * 1024 * 1024
    /// … und nur, wenn ein einzelnes Programm den Ausschlag gab, nicht viele zusammen.
    private let minimumShare = 0.35

    var events: [TimelineEvent] { detected }

    /// Liegt neben den übrigen Aufzeichnungen und folgt demselben Zeitfenster.
    private var fileURL: URL {
        let support = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Headroom"
        return support.appendingPathComponent(name, isDirectory: true)
            .appendingPathComponent("timeline.json")
    }

    /// Ohne diese beiden Aufrufe klafft nach jedem Neustart eine Lücke: das
    /// Hauptdiagramm wird von der Platte geladen und zeigt sofort die volle halbe
    /// Stunde, die Zeitreise hätte für diesen Bereich aber keine Schnappschüsse — das
    /// Zeigen auf das Diagramm bliebe wirkungslos, bis sich der Recorder neu gefüllt
    /// hat. Beide Aufzeichnungen brauchen denselben Lebenszyklus.
    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let store = try? JSONDecoder().decode(Store.self, from: data) else { return }
        snapshots = store.snapshots
        identities = store.names.mapValues { Identity(name: $0, icon: nil) }
        prune(before: Date().addingTimeInterval(-window))
    }

    func save() {
        let store = Store(
            snapshots: snapshots,
            names: identities.mapValues(\.name)
        )
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: Schreiben

    func record(_ groups: [AppGroup], at time: Date = Date()) {
        if let last = snapshots.last, time.timeIntervalSince(last.time) < minimumSpacing { return }

        var totals: [String: UInt64] = [:]
        totals.reserveCapacity(groups.count)
        for group in groups {
            totals[group.id] = group.total
            identities[group.id] = Identity(name: group.name, icon: group.icon)
        }

        if let previous = snapshots.last,
           let event = dominantChange(from: previous.totals, to: totals, at: time) {
            detected.append(event)
        }
        snapshots.append(Snapshot(time: time, totals: totals))
        prune(before: time.addingTimeInterval(-window))
    }

    /// Sucht das Programm, das den größten Teil der Veränderung zu verantworten hat.
    /// Zwei Bedingungen, damit nicht jedes Rauschen markiert wird: die Veränderung muss
    /// für sich groß genug sein, und sie muss einen erheblichen Anteil an der Summe
    /// aller Veränderungen ausmachen — sonst war es nicht ein Programm, sondern viele.
    private func dominantChange(
        from previous: [String: UInt64],
        to current: [String: UInt64],
        at time: Date
    ) -> TimelineEvent? {
        var strongest: (id: String, delta: Int64) = ("", 0)
        var totalMovement: Int64 = 0

        for id in Set(previous.keys).union(current.keys) {
            let delta = Int64(current[id] ?? 0) - Int64(previous[id] ?? 0)
            totalMovement += abs(delta)
            if abs(delta) > abs(strongest.delta) { strongest = (id, delta) }
        }

        guard abs(strongest.delta) >= minimumDelta, totalMovement > 0 else { return nil }
        guard Double(abs(strongest.delta)) / Double(totalMovement) >= minimumShare else { return nil }

        return TimelineEvent(
            time: time,
            groupID: strongest.id,
            name: identities[strongest.id]?.name ?? strongest.id,
            delta: strongest.delta
        )
    }

    private func prune(before cutoff: Date) {
        snapshots.removeAll { $0.time < cutoff }
        detected.removeAll { $0.time < cutoff }

        // Namen und Symbole nur so lange halten, wie ein Schnappschuss sie erwähnt.
        var referenced = Set<String>()
        for snapshot in snapshots { referenced.formUnion(snapshot.totals.keys) }
        identities = identities.filter { referenced.contains($0.key) }
    }

    // MARK: Lesen

    /// Der Zustand zum gewünschten Zeitpunkt. `liveIDs` dient nur dazu, inzwischen
    /// beendete Programme als solche zu kennzeichnen.
    func state(at wanted: Date, liveIDs: Set<String>) -> TimelineState? {
        guard !snapshots.isEmpty else { return nil }

        // Nächstgelegener Schnappschuss. Bei geschlossenem Fenster wird seltener
        // gescannt, dann kann er einige Sekunden danebenliegen — das wird angezeigt.
        var chosen = 0
        var smallest = Double.greatestFiniteMagnitude
        for (index, snapshot) in snapshots.enumerated() {
            let distance = abs(snapshot.time.timeIntervalSince(wanted))
            if distance < smallest { smallest = distance; chosen = index }
        }

        // Liegt der nächste Schnappschuss zu weit weg, wäre das Gezeigte geraten.
        // Dann lieber gar nichts zeigen als einen fremden Zustand.
        guard smallest <= 120 else { return nil }

        let snapshot = snapshots[chosen]
        let previous = chosen > 0 ? snapshots[chosen - 1].totals : [:]
        let event = detected.first { abs($0.time.timeIntervalSince(snapshot.time)) < 0.001 }

        var rows = snapshot.totals.map { id, bytes in
            TimelineRow(
                id: id,
                name: identities[id]?.name ?? id,
                icon: identities[id]?.icon,
                bytes: bytes,
                delta: previous.isEmpty ? 0 : Int64(bytes) - Int64(previous[id] ?? 0),
                isGone: !liveIDs.contains(id),
                isDominant: id == event?.groupID
            )
        }
        rows.sort { $0.bytes > $1.bytes }

        return TimelineState(
            time: snapshot.time,
            rows: rows,
            dominant: rows.first(where: \.isDominant),
            gap: smallest
        )
    }
}
