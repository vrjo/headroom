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
    private var lastWrite = Date.distantPast
    private let fileURL: URL

    init() {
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

    func record(_ groups: [AppGroup]) {
        let now = Date()
        var changed = false

        // Unterhalb dieser Grenze kann ohnehin nie ein Befund entstehen — mitschreiben
        // würde die Ablage nur mit Hunderten belangloser Reihen füllen.
        let floor: UInt64 = 10 * 1024 * 1024

        for group in groups where group.killable && group.total >= floor {
            let existing = store.series[group.id] ?? []
            if let last = existing.last, now.timeIntervalSince(last.time) < sampleInterval { continue }
            store.series[group.id] = existing + [Point(time: now, bytes: group.total)]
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
        guard group.total >= minimumSize else { return nil }
        guard let points = store.series[group.id], points.count >= 5 else { return nil }
        guard let first = points.first, let last = points.last else { return nil }

        let span = last.time.timeIntervalSince(first.time)
        guard span >= minimumSpan else { return nil }

        let (slopePerSecond, confidence) = regression(points, origin: first.time)
        let slopePerHour = slopePerSecond * 3600
        guard slopePerHour >= minimumSlope, confidence >= minimumConfidence else { return nil }

        return LeakVerdict(
            slopePerHour: slopePerHour,
            confidence: confidence,
            start: first.time,
            startValue: first.bytes,
            currentValue: group.total
        )
    }

    func history(for group: AppGroup) -> [HistoryPoint] {
        (store.series[group.id] ?? []).map { HistoryPoint(time: $0.time, bytes: $0.bytes) }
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
        prune(before: Date().addingTimeInterval(-retention))
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
