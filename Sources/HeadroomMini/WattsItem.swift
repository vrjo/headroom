import AppKit

/// Die zwei Zahlen des Items, gerundet wie sie dort stehen. `nil` heißt: dieser Mac
/// führt den Wert nicht, oder der Sensor schweigt seit über einer halben Minute.
struct WattsReadout: Equatable {
    /// Was das Netzteil liefert. Ohne Netzteil 0 — das ist die Antwort, keine Lücke.
    var dcIn: Int
    var systemTotal: Int
}

/// Hält den letzten guten Wert kurz fest — dieselbe Regel wie `SensorHold` in
/// Headroom: ein einzelner misslungener SMC-Lesevorgang ist ein Aussetzer, keine
/// Abwesenheit. Erst nach fünf Fehlschlägen oder dreißig Sekunden gilt der Wert als weg.
struct Hold {
    private var value: Double?
    private var stamp = Date.distantPast
    private var misses = 0

    mutating func update(_ fresh: Double?) -> Double? {
        if let fresh {
            value = fresh
            stamp = Date()
            misses = 0
            return fresh
        }
        misses += 1
        guard misses < 5, Date().timeIntervalSince(stamp) < 30 else {
            value = nil
            return nil
        }
        return value
    }
}

/// Gewechselt wird erst, wenn der Messwert mehr als einen Dreiviertel-Watt von der
/// stehenden Zahl abweicht — sonst pendelt 9,5 W im Takt zwischen „9W" und „10W" und
/// die Menüleiste zeichnet dauernd neu. Derselbe Wert wie `Tuning.wattsDeadband`.
func settle(_ value: Double, shown: Int?) -> Int {
    guard let shown, abs(value - Double(shown)) <= 0.75 else { return Int(value.rounded()) }
    return shown
}

/// Das Bild: zwei Zahlen übereinander, rechtsbündig, nach Versalhöhe gesetzt — die
/// Bauform von `TwoLineImage` in Headroom, mit derselben Schrift und denselben Maßen.
///
/// **Ein Unterschied mit Absicht: das Bild ist eine Vorlage** (`isTemplate`). macOS
/// färbt es dann selbst passend zur hellen oder dunklen Leiste, statt fest weiß zu
/// zeichnen. Und es gibt **keinen Bildspeicher** — ein neues Bild entsteht nur, wenn
/// sich eine der beiden Zahlen ändert, und das alte wird freigegeben.
enum WattsImage {
    private static let font: NSFont = {
        let size: CGFloat = 11
        let base = NSFont.menuBarFont(ofSize: size)
        let descriptor = base.fontDescriptor.addingAttributes([
            .featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector
            ]]
        ])
        return NSFont(descriptor: descriptor, size: size) ?? base
    }()

    private static let lineGap: CGFloat = 2.5

    static func make(top: String, bottom: String) -> NSImage {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let lines = [top, bottom]
        let widths = lines.map { ($0 as NSString).size(withAttributes: attributes).width }
        let width = ceil(widths.max() ?? 0)
        let height = NSStatusBar.system.thickness
        let cap = font.capHeight
        let block = cap * 2 + lineGap

        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            let bottomBaseline = (rect.height - block) / 2
            let baselines = [bottomBaseline + cap + lineGap, bottomBaseline]
            for index in lines.indices {
                // `draw(at:)` meint die Unterkante samt Unterlänge — daher `descender`.
                let point = NSPoint(x: rect.width - widths[index], y: baselines[index] + font.descender)
                (lines[index] as NSString).draw(at: point, withAttributes: attributes)
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
