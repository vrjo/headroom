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

/// RAM totals captured on process scans and retained for the chart window.
final class TimelineRecorder {
    private struct Snapshot: Codable {
        let time: Date
        let totals: [String: UInt64]
        /// Die Gruppierung, unter der diese IDs entstanden. Optional hält bestehende
        /// Dateien lesbar; zwei alte Schnappschüsse ohne Feld gehören zueinander.
        let context: String?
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
        var breaks: [Date]?
    }

    private var breaks: [Date] = []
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
    private var canSave = true
    private let customURL: URL?

    init(fileURL: URL? = nil) { customURL = fileURL }

    private var fileURL: URL {
        if let customURL { return customURL }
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
        defer {
            let now = Date()
            insertBreak(at: now)
            prune(before: now.addingTimeInterval(-(LeakRadar.hardLimit + 60)))
            rebuildEvents()
        }
        let store: Store
        do {
            let loaded = try Self.saveQueue.sync { try HistoryFile.read(Store.self, from: fileURL) }
            canSave = true
            guard let loaded else { return }
            store = loaded
        } catch {
            canSave = false
            return
        }
        snapshots = store.snapshots
        breaks = (store.breaks ?? []).sorted()
        identities = store.names.mapValues { Identity(name: $0, icon: nil) }
    }

    /// Kodiert und schreibt **nicht auf dem Haupt-Thread**: eine Wertkopie geht an eine
    /// eigene Warteschlange. Vorher hielt jedes Sichern die Oberfläche bis zu 100 ms
    /// an. Beim Beenden synchron, damit nichts verloren geht — `sync` wartet dabei auch
    /// einen noch laufenden Schreibvorgang ab.
    func save(synchronously: Bool = false) {
        guard canSave else { return }
        let store = Store(
            snapshots: snapshots,
            names: identities.mapValues(\.name),
            breaks: breaks
        )
        let url = fileURL
        let work = {
            guard let data = try? JSONEncoder().encode(store) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        if synchronously {
            Self.saveQueue.sync(execute: work)
        } else {
            Self.saveQueue.async(execute: work)
        }
    }

    private static let saveQueue = DispatchQueue(label: "headroom.timeline.save", qos: .utility)

    // MARK: Schreiben

    func recordBreak(at time: Date = Date()) {
        insertBreak(at: time)
        prune(before: time.addingTimeInterval(-window))
    }

    private func insertBreak(at time: Date) {
        snapshots.removeAll { $0.time > time }
        detected.removeAll { $0.time > time }
        breaks.removeAll { $0 > time }
        if breaks.last != time { breaks.append(time) }
    }

    func record(_ groups: [AppGroup], context: String? = nil, at time: Date = Date()) {
        if time < (snapshots.last?.time ?? .distantPast) || time < (breaks.last ?? .distantPast) {
            recordBreak(at: time)
        }
        let previous = snapshots.last.flatMap {
            crossesHistoryBreak(breaks, from: $0.time, to: time) ? nil : $0
        }
        if let previous, time.timeIntervalSince(previous.time) < minimumSpacing { return }

        var totals: [String: UInt64] = [:]
        totals.reserveCapacity(groups.count)
        for group in groups {
            totals[group.id] = group.total
            identities[group.id] = Identity(name: group.name, icon: group.icon)
        }

        if let previous, previous.context == context,
           let event = dominantChange(from: previous.totals, to: totals, at: time) {
            detected.append(event)
        }
        snapshots.append(Snapshot(time: time, totals: totals, context: context))
        prune(before: time.addingTimeInterval(-window))
    }

    /// Ereignisse sind abgeleitete Daten. Sie erneut aufzubauen ist kleiner und
    /// robuster als eine zweite persistierte Liste, die mit den Schnappschüssen aus
    /// dem Takt geraten kann.
    private func rebuildEvents() {
        detected.removeAll(keepingCapacity: true)
        guard snapshots.count > 1 else { return }
        for index in 1..<snapshots.count {
            let previous = snapshots[index - 1]
            let current = snapshots[index]
            guard previous.context == current.context,
                  !crossesHistoryBreak(breaks, from: previous.time, to: current.time) else { continue }
            if let event = dominantChange(
                from: previous.totals,
                to: current.totals,
                at: current.time
            ) {
                detected.append(event)
            }
        }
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
        var totalMovement: UInt64 = 0

        for id in Set(previous.keys).union(current.keys) {
            let delta = signedDelta(current: current[id] ?? 0, previous: previous[id] ?? 0)
            let magnitude = delta.magnitude
            totalMovement = totalMovement > UInt64.max - magnitude
                ? UInt64.max : totalMovement + magnitude
            if magnitude > strongest.delta.magnitude { strongest = (id, delta) }
        }

        guard strongest.delta.magnitude >= UInt64(minimumDelta), totalMovement > 0 else { return nil }
        guard Double(strongest.delta.magnitude) / Double(totalMovement) >= minimumShare else { return nil }

        return TimelineEvent(
            time: time,
            groupID: strongest.id,
            name: identities[strongest.id]?.name ?? strongest.id,
            delta: strongest.delta
        )
    }

    /// Speicherwerte sind unsigned. Der Weg über `Int64(value)` konnte bei einer
    /// beschädigten Verlaufsdatei schon vor der Subtraktion überlaufen. Für die Anzeige
    /// genügt eine gesättigte Differenz, die `Int64.min` bewusst vermeidet (dessen
    /// Betrag ist ebenfalls nicht darstellbar).
    private func signedDelta(current: UInt64, previous: UInt64) -> Int64 {
        if current >= previous {
            return Int64(min(current - previous, UInt64(Int64.max)))
        }
        return -Int64(min(previous - current, UInt64(Int64.max)))
    }

    private func prune(before cutoff: Date) {
        breaks.removeAll { $0 < cutoff }
        let before = snapshots.count
        snapshots.removeAll { $0.time < cutoff }
        detected.removeAll { $0.time < cutoff }
        guard snapshots.count != before else { return }

        // Namen und Symbole nur so lange halten, wie ein Schnappschuss sie erwähnt.
        var referenced = Set<String>()
        for snapshot in snapshots { referenced.formUnion(snapshot.totals.keys) }
        identities = identities.filter { referenced.contains($0.key) }
    }

    // MARK: Lesen

    /// Exact chart inspection. Legacy state(at:) retains its nearest-scan behavior.
    func inspection(at time: Date?, liveIDs: Set<String>, liveContext: String) -> Inspection<TimelineState> {
        guard let time else { return .live }
        guard let state = state(at: time, liveIDs: liveIDs, liveContext: liveContext),
              state.time == time else { return .unobserved(time) }
        return .historical(time, state)
    }


    /// Der Zustand zum gewünschten Zeitpunkt. `liveIDs` dient nur dazu, inzwischen
    /// beendete Programme als solche zu kennzeichnen.
    /// `liveContext`: unter welcher Gruppierung `liveIDs` entstanden. Nur bei gleichem
    /// Kontext lässt sich „läuft nicht mehr“ sagen — aus der CPU-Ansicht aufgezeichnete
    /// Systemprozesse fehlen in der RAM-Liste, laufen aber natürlich weiter.
    func state(at wanted: Date, liveIDs: Set<String>, liveContext: String) -> TimelineState? {
        state(at: wanted, liveIDs: liveIDs, liveContext: liveContext, compareLive: true)
    }

    func state(at wanted: Date, liveIDs: Set<String>, liveContext: String,
               compareLive: Bool) -> TimelineState? {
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
        guard !crossesHistoryBreak(breaks, from: wanted, to: snapshot.time) else { return nil }
        let previous: [String: UInt64]
        if chosen > 0, snapshots[chosen - 1].context == snapshot.context,
           !crossesHistoryBreak(breaks, from: snapshots[chosen - 1].time, to: snapshot.time) {
            previous = snapshots[chosen - 1].totals
        } else {
            previous = [:]
        }
        let event = detected.first { $0.time == snapshot.time }

        let comparable = compareLive && snapshot.context == liveContext
        // Ältere Schnappschüsse enthielten noch jeden Hintergrunddienst. Was unter der
        // Aufzeichnungsschwelle liegt, bleibt auch beim Lesen draußen.
        var rows = snapshot.totals.filter { $0.value >= Tuning.timelineMinimumBytes }.map { id, bytes in
            TimelineRow(
                id: id,
                name: identities[id]?.name ?? id,
                icon: identities[id]?.icon,
                bytes: bytes,
                delta: previous.isEmpty ? 0 : signedDelta(
                    current: bytes,
                    previous: previous[id] ?? 0
                ),
                isGone: comparable && !liveIDs.contains(id),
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
