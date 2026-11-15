import Foundation

/// Einstellung „Status dots“. Gespeichert unter "dotStyle"; Default `.two`.
enum DotStyle: String, CaseIterable { case two, three }

/// Reine Aufteilung der Punkte auf Zellen und Klickziele — ohne AppKit, damit sie sich
/// ohne Menüleiste testen lässt.
enum DotLayout {
    /// Zellen der Punkte von links nach rechts. Bei zwei Punkten ist die Reihenfolge fest
    /// (RAM links, Rechenleistung rechts — Nutzerentscheid 2026-11-15): ein Punkt, der je nach Einstellung die Seite
    /// wechselt, würde das Muskelgedächtnis stören. Nur bei drei Punkten gilt die
    /// Reihenfolge und Sichtbarkeit aus den Einstellungen.
    static func cells(style: DotStyle, order: [Metric], visible: Set<Metric>) -> [[Metric]] {
        switch style {
        case .two:
            return [[.ram], [.cpu, .gpu]]
        case .three:
            return order
                .filter { Metric.dotMetrics.contains($0) && visible.contains($0) }
                .map { [$0] }
        }
    }

    static func cellIndex(of metric: Metric, in cells: [[Metric]]) -> Int? {
        cells.firstIndex { $0.contains(metric) }
    }

    /// Welche Ansicht ein Klick auf diese Zelle öffnet. Ist das Fenster offen und zeigt
    /// schon eine Metrik dieser Zelle, bleibt es dabei, damit der zweite Klick wie bisher
    /// schließt. Bei geschlossenem Fenster zählt die zuletzt gewählte Ansicht nicht: die
    /// Rechenzelle öffnet dann die gerade stärker belastete — die, derentwegen der Punkt
    /// gefärbt ist.
    static func metric(forCell cell: [Metric], current: Metric, panelOpen: Bool, cpu: Double?, gpu: Double?) -> Metric {
        if panelOpen, cell.contains(current) { return current }
        if cell.count == 1, let only = cell.first { return only }
        if let gpu, gpu > (cpu ?? 0) { return .gpu }
        return .cpu
    }
}

enum DotTooltip {
    /// "This Mac\nCPU 50 % · GPU 100 % · Memory 62 % (normal)". Fehlende oder nicht
    /// endliche Werte erscheinen als „—“, damit die Zeile nie eine erfundene Zahl trägt.
    static func text(cpuPercent: Double?, gpuPercent: Double?, memoryPercent: Double, pressure: PressureLevel) -> String {
        func percent(_ value: Double?) -> String {
            guard let value, value.isFinite else { return "—" }
            return "\(Int(value.rounded())) %"
        }
        return "This Mac\nCPU \(percent(cpuPercent)) · GPU \(percent(gpuPercent)) · "
            + "Memory \(percent(memoryPercent)) (\(pressure.label.lowercased()))"
    }
}

enum MenuBarDefaults {
    static let temperatureOffMigrationKey = "migratedTemperatureOff"

    /// Einmalig: die Temperatur ist ab jetzt standardmäßig aus. Wer sie vorher
    /// eingeschaltet hatte, bekommt sie einmal abgeschaltet; wer sie danach bewusst
    /// wieder einschaltet, behält sie — darum das Merkzeichen.
    static func migrate(_ defaults: UserDefaults) {
        guard !defaults.bool(forKey: temperatureOffMigrationKey) else { return }
        defaults.set(false, forKey: "showTemperature")
        defaults.set(true, forKey: temperatureOffMigrationKey)
    }
}
