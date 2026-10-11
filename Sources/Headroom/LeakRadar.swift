import Foundation

// MARK: - Befund

struct LeakVerdict {
    /// Wachstum in Bytes pro Stunde, ermittelt per linearer Regression.
    let slopePerHour: Double
    /// Bestimmtheitsmaß der Regression. Trennt stetiges Wachstum von Schwankung.
    let confidence: Double
    let start: Date
    let startValue: UInt64
    let currentValue: UInt64

    var span: TimeInterval { Date().timeIntervalSince(start) }

    /// „400 MB → 1,9 GB in 3 Std.“
    var summary: String {
        let hours = span / 3600
        let duration = hours >= 1
            ? String(format: "%.0f h", hours)
            : String(format: "%.0f min", span / 60)
        return "\(ByteFormat.string(startValue)) → \(ByteFormat.string(currentValue)) in \(duration)"
    }
}

/// Ein Punkt des aufgezeichneten Verlaufs, wie ihn die Oberfläche zum Zeichnen braucht.
struct HistoryPoint: Identifiable {
    let time: Date
    let bytes: UInt64
    var id: Date { time }
}

// MARK: - Radar

/// Beobachtet den Verlauf jeder Gruppe und meldet, was stetig wächst statt zu
/// schwanken. Beantwortet nicht „wer ist gerade groß“, sondern „wer läuft aus dem
/// Ruder“ — das ist die Frage, bei der ein Blick in die Liste sonst nicht hilft.
final class LeakRadar {
    private struct Point: Codable {
        let time: Date
        let bytes: UInt64
        /// Scanner-/Gruppierungsmodus dieses Punkts. Optional hält bestehende
        /// Verlaufsdateien lesbar; sie werden beim ersten neuen Punkt migriert.
        var context: String?
    }

    private struct Store: Codable {
        var series: [String: [Point]]
        var names: [String: String]
    }

    /// Wie weit zurück aufgezeichnet wird — aus den Einstellungen, höchstens vier
    /// Stunden. Ändert sich der Wert, wird sofort gekürzt und gesichert.
    var retention: TimeInterval = 30 * 60 {
        didSet {
            retention = min(retention, Self.hardLimit)
            prune(before: Date().addingTimeInterval(-retention))
            save()
        }
    }

    /// Obergrenze, die keine Einstellung überschreiten kann.
    static let hardLimit: TimeInterval = 4 * 3600

    /// So gewählt, dass je Gruppe rund 60 Messpunkte im Fenster liegen — unabhängig
    /// davon, wie lang das Fenster eingestellt ist.
    private var sampleInterval: TimeInterval { max(15, retention / 60) }
    private let minimumSpan: TimeInterval = 15 * 60
    private let minimumSize: UInt64 = 150 * 1_000_000
    private let minimumSlope: Double = 40 * 1_000_000
    private let minimumConfidence = 0.5

    private var store = Store(series: [:], names: [:])
    private var activeContext: String?
    private var lastWrite = Date.distantPast
    private let fileURL: URL

    init(fileURL overrideURL: URL? = nil) {
        if let overrideURL {
            fileURL = overrideURL
            load()
            return
        }
        let files = FileManager.default
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Der Ordner heißt wie das Programm — so folgt er einer Umbenennung von selbst.
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Headroom"
        let base = support.appendingPathComponent(name, isDirectory: true)

        // Bestand aus der Zeit vor der Umbenennung übernehmen, statt ihn zu verwaisen.
        let legacy = support.appendingPathComponent("RamMonitor", isDirectory: true)
        if !files.fileExists(atPath: base.path), files.fileExists(atPath: legacy.path) {
            try? files.moveItem(at: legacy, to: base)
        }

        try? files.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("history.json")
        load()
    }

    // MARK: Aufzeichnen

    func record(_ groups: [AppGroup], context: String, at now: Date = Date()) {
        var changed = false

        // Alte Dateien hatten noch keinen Kontext. Beim ersten Scan gehören diese
        // Punkte zur gerade aus den gespeicherten Einstellungen aufgebauten Gruppe
        // und können deshalb ohne Verlaufsverlust markiert werden.
        if activeContext == nil {
            for key in Array(store.series.keys) {
                store.series[key] = store.series[key]?.map { point in
                    var migrated = point
                    if migrated.context == nil { migrated.context = context }
                    return migrated
                }
            }
        }
        activeContext = context

        // **Uhr zurückgestellt:** Punkte aus der „Zukunft“ verwerfen, sonst stünde die
        // Aufzeichnung still, bis die Uhr sie wieder eingeholt hat.
        if store.series.values.contains(where: { ($0.last?.time ?? now) > now }) {
            for key in Array(store.series.keys) {
                store.series[key] = store.series[key]?.filter { $0.time <= now }
            }
        }

        // Unterhalb dieser Grenze kann ohnehin nie ein Befund entstehen — mitschreiben
        // würde die Ablage nur mit Hunderten belangloser Reihen füllen.
        let floor: UInt64 = 10 * 1024 * 1024

        for group in groups where group.killable {
            // Nur die eigenen Prozesse zählen. Root-Teile einer Gruppe kommen aus `top`
            // und nur, solange Systemprozesse erhoben werden — mit ihnen sprang eine
            // Reihe beim Öffnen der CPU-Ansicht um Hunderte Megabyte.
            let bytes = Self.ownBytes(of: group)
            guard bytes >= floor else { continue }
            let existing = store.series[group.id] ?? []
            if let last = existing.last(where: { Self.sameContext($0.context, context) }),
               now.timeIntervalSince(last.time) < sampleInterval { continue }
            store.series[group.id] = existing + [Point(
                time: now, bytes: bytes, context: context
            )]
            store.names[group.id] = group.name
            changed = true
        }

        guard changed else { return }
        prune(before: now.addingTimeInterval(-retention))

        // Die Datei nur alle paar Minuten anfassen, nicht bei jedem Messpunkt.
        if now.timeIntervalSince(lastWrite) > 300 {
            save()
            lastWrite = now
        }
    }

    /// Beim Beenden sichern, damit der Verlauf einen Neustart übersteht.
    func flush() { save() }

    // MARK: Auswerten

    func verdict(for group: AppGroup) -> LeakVerdict? {
        guard Self.ownBytes(of: group) >= minimumSize else { return nil }
        let points = Self.latestRun(pointsForActiveContext(group.id), maximumGap: sampleInterval * 2.5)
        guard points.count >= 6 else { return nil }
        guard let first = points.first, let last = points.last else { return nil }

        let span = last.time.timeIntervalSince(first.time)
        guard span >= minimumSpan else { return nil }

        let (slopePerSecond, confidence) = regression(points, origin: first.time)
        let slopePerHour = slopePerSecond * 3600
        guard slopePerHour >= minimumSlope, confidence >= minimumConfidence else { return nil }

        // **Stetig heißt: in beiden Hälften.** Eine einzige Stufe — ein großes Dokument
        // geöffnet, nach dem Aufwachen fertig geladen — passt ebenfalls gut auf eine
        // Gerade (r² bis 0,75) und stand dann den halben Zeitraum als Leck in der Liste.
        // Bei einer Stufe ist eine der beiden Hälften flach.
        let middle = points.count / 2
        for half in [Array(points[..<middle]), Array(points[middle...])] {
            guard let origin = half.first?.time else { return nil }
            let (halfSlope, _) = regression(half, origin: origin)
            guard halfSlope * 3600 >= minimumSlope / 2 else { return nil }
        }

        return LeakVerdict(
            slopePerHour: slopePerHour,
            confidence: confidence,
            start: first.time,
            startValue: first.bytes,
            currentValue: Self.ownBytes(of: group)
        )
    }

    private static func ownBytes(of group: AppGroup) -> UInt64 {
        group.processes.reduce(0) { $1.killable ? $0 &+ $1.footprint : $0 }
    }

    /// Nur der jüngste zusammenhängende Abschnitt zählt. Zwei flache Stücke vor und
    /// nach einem Ruhezustand — oder vor und nach einer Programmpause — sind kein Trend.
    private static func latestRun(_ points: [Point], maximumGap: TimeInterval) -> [Point] {
        guard var start = points.indices.last else { return [] }
        while start > 0, points[start].time.timeIntervalSince(points[start - 1].time) <= maximumGap {
            start -= 1
        }
        return Array(points[start...])
    }

    /// Ältere Punkte trugen den vollen Kontext `system:…-team:…`. Für den Radar zählt
    /// nur noch die Zusammenfassung nach Hersteller; beide Schreibweisen gelten gleich.
    static func sameContext(_ stored: String?, _ active: String) -> Bool {
        guard let stored else { return false }
        func team(_ value: String) -> Substring {
            value.range(of: "team:").map { value[$0.lowerBound...] } ?? Substring(value)
        }
        return team(stored) == team(active)
    }

    func history(for group: AppGroup) -> [HistoryPoint] {
        pointsForActiveContext(group.id).map { HistoryPoint(time: $0.time, bytes: $0.bytes) }
    }

    private func pointsForActiveContext(_ groupID: String) -> [Point] {
        guard let activeContext else { return store.series[groupID] ?? [] }
        return (store.series[groupID] ?? []).filter { Self.sameContext($0.context, activeContext) }
    }

    /// Kleinste Quadrate über den Verlauf. Liefert Steigung in Bytes/s und r².
    private func regression(_ points: [Point], origin: Date) -> (slope: Double, confidence: Double) {
        let n = Double(points.count)
        let xs = points.map { $0.time.timeIntervalSince(origin) }
        let ys = points.map { Double($0.bytes) }

        let meanX = xs.reduce(0, +) / n
        let meanY = ys.reduce(0, +) / n

        var covariance = 0.0, varianceX = 0.0, varianceY = 0.0
        for index in points.indices {
            let dx = xs[index] - meanX
            let dy = ys[index] - meanY
            covariance += dx * dy
            varianceX += dx * dx
            varianceY += dy * dy
        }
        guard varianceX > 0, varianceY > 0 else { return (0, 0) }

        let slope = covariance / varianceX
        let correlation = covariance / (varianceX * varianceY).squareRoot()
        return (slope, correlation * correlation)
    }

    // MARK: Ablage

    private func prune(before cutoff: Date) {
        for (key, points) in store.series {
            let kept = points.filter { $0.time >= cutoff }
            if kept.isEmpty {
                store.series.removeValue(forKey: key)
                store.names.removeValue(forKey: key)
            } else {
                store.series[key] = kept
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(Store.self, from: data) else { return }
        store = decoded
        // `MonitorModel` setzt die gespeicherte Auswahl erst nach dem Initialisieren.
        // Bis dahin gilt der 30-Minuten-Default nicht als Benutzerentscheidung.
        prune(before: Date().addingTimeInterval(-Self.hardLimit))
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
