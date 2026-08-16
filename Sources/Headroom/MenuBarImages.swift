import AppKit

/// Die drei Bilder der Menüleiste — Punkte, Watt, Batterie.
///
/// Ein gemeinsamer Grundsatz, an dem die erste Fassung des Watt-Items gescheitert ist:
/// **das Bild ist genau so breit wie sein Inhalt.** Ein Status-Item ist so breit wie
/// sein Bild, und was im Bild leer bleibt, ist leere Klickfläche in der Menüleiste. Die
/// erste Fassung war auf „000W" festgenagelt und ließ bei zweistelligen Werten sechs
/// Punkte Luft links vom Text stehen — die Zahl wirkte dadurch nach rechts gerückt,
/// obwohl sie im Bild korrekt saß.
///
/// Zweiter Grundsatz: **senkrecht wird nach Versalhöhe ausgerichtet, nicht nach
/// Zeilenhöhe.** Zwei Zeilen à 9 pt brauchen mit den Vorgaben der Schrift rund 22 Punkt
/// und ragten deshalb oben aus dem Bild heraus. Ziffern haben weder Ober- noch
/// Unterlängen; wer ihre Versalhöhe stapelt, bekommt beide Zeilen dicht und mittig
/// unter, ohne die Schrift zu verkleinern.
enum MenuBarImages {
    /// Die Höhe, die die Menüleiste tatsächlich hergibt — nicht geraten, sondern
    /// erfragt. Auf Geräten mit Aussparung ist sie größer als die früher fest
    /// eingetragenen 16 Punkte, und genau die fehlten oben.
    static var height: CGFloat { NSStatusBar.system.thickness }

    /// Setzt Text auf einer Grundlinie ab. `draw(at:)` erwartet die untere linke Ecke
    /// des Textkastens **einschließlich** Unterlänge — ohne diese Korrektur sitzt die
    /// Zeile um den Betrag der Unterlänge zu hoch.
    static func draw(_ text: String, at point: NSPoint, attributes: [NSAttributedString.Key: Any]) {
        let font = attributes[.font] as? NSFont ?? NSFont.systemFont(ofSize: 9)
        (text as NSString).draw(
            at: NSPoint(x: point.x, y: point.y + font.descender),
            withAttributes: attributes
        )
    }

    static func width(of text: String, attributes: [NSAttributedString.Key: Any]) -> CGFloat {
        (text as NSString).size(withAttributes: attributes).width
    }
}

// MARK: - Punkte

enum StatusDot {
    /// Breite einer Punktzelle — zugleich die Breite der Klickzone in der Menüleiste.
    static let cellWidth: CGFloat = 13

    /// Ein Bild je Farbkombination. Bei drei Punkten und drei Farben sind das
    /// höchstens 27 Bilder à ~2 KB, und sie entstehen erst, wenn die Kombination
    /// wirklich auftritt.
    private static var cache: [String: NSImage] = [:]

    static func image(for levels: [PressureLevel]) -> NSImage {
        let key = levels.map { String($0.rawValue) }.joined(separator: "-")
        if let cached = cache[key] { return cached }

        let size = NSSize(width: cellWidth * CGFloat(levels.count), height: MenuBarImages.height)
        let image = NSImage(size: size, flipped: false) { rect in
            let diameter: CGFloat = 9
            for (index, level) in levels.enumerated() {
                let centreX = cellWidth * (CGFloat(index) + 0.5)
                let circle = NSRect(
                    x: centreX - diameter / 2,
                    y: (rect.height - diameter) / 2,
                    width: diameter,
                    height: diameter
                )
                level.nsColor.setFill()
                NSBezierPath(ovalIn: circle).fill()
            }
            return true
        }
        // Ohne dies zwingt macOS das Symbol auf Monochrom und die Farbe verschwindet.
        image.isTemplate = false
        cache[key] = image
        return image
    }
}

// MARK: - Watt

/// Zwei Zeilen: oben, was das Netzteil liefert, darunter, was das System zieht. Als
/// Bild statt als Titel, weil `NSStatusItem` einen Titel nur einzeilig setzt.
enum WattsImage {
    /// Elf Punkt, nicht neun. Die Menüleiste ist auf diesem Gerät 24 Punkt hoch; zwei
    /// Versalhöhen à 7,8 plus zwei Punkt Abstand brauchen davon 17,6 — der Platz war
    /// da, die erste Fassung hat ihn nur nicht genutzt.
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private static var cache: [String: NSImage] = [:]

    static func image(for watts: WattsReadout) -> NSImage {
        let key = "\(watts.dcIn)-\(watts.systemTotal)-\(watts.flow)"
        if let cached = cache[key] { return cached }

        let lines = ["\(watts.dcIn)W", "\(watts.systemTotal)W"]
        // Die obere Zeile ist die zufließende Leistung und trägt deshalb den Zustand
        // als Farbe: grün, solange mindestens so viel hereinkommt wie hinausgeht, gelb,
        // sobald der Akku zuzahlt. Die untere Zeile ist reine Menge und bleibt weiß.
        let inflow = watts.flow == .gaining
            ? PressureLevel.normal.nsColor
            : PressureLevel.warning.nsColor
        let colours = [inflow.withAlphaComponent(0.95), NSColor.white.withAlphaComponent(0.65)]
        let attributes = colours.map {
            [NSAttributedString.Key.font: font, .foregroundColor: $0]
        }

        // Genau so breit wie die längere Zeile — bei gleicher Stellenzahl sind beide
        // gleich breit, weil die Ziffern dieselbe Laufweite haben.
        let width = ceil(zip(lines, attributes).map { MenuBarImages.width(of: $0, attributes: $1) }.max() ?? 0)
        let cap = font.capHeight
        let gap: CGFloat = 2
        let block = cap * 2 + gap
        let height = MenuBarImages.height

        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            let bottomBaseline = (rect.height - block) / 2
            let baselines = [bottomBaseline + cap + gap, bottomBaseline]
            for (index, line) in lines.enumerated() {
                // Rechtsbündig: so stehen die Einheiten untereinander, auch wenn oben
                // zwei und unten drei Ziffern stehen.
                let x = rect.width - MenuBarImages.width(of: line, attributes: attributes[index])
                MenuBarImages.draw(
                    line, at: NSPoint(x: x, y: baselines[index]), attributes: attributes[index]
                )
            }
            return true
        }
        image.isTemplate = false
        cache[key] = image
        return image
    }
}

// MARK: - Batterie

/// Der Ladestand als reine Zahl.
///
/// Ohne Batteriesymbol: macOS zeichnet daneben schon eines, und ein zweites daneben
/// wiederholte nur die Form, während die Zahl die eigentliche Auskunft ist. Ohne
/// Rahmen bleibt außerdem Platz für eine Schrift, die man im Vorbeigehen liest.
///
/// Die Farbe trägt den Zustand — die einzige Stelle in der Menüleiste neben den
/// Punkten, an der Farbe etwas bedeutet.
enum BatteryImage {
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private static var cache: [String: NSImage] = [:]

    static func image(for charge: Int, level: PressureLevel) -> NSImage {
        let key = "\(charge)-\(level.rawValue)"
        if let cached = cache[key] { return cached }

        let text = "\(charge)%"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: level.nsColor.withAlphaComponent(0.95)
        ]
        let width = ceil(MenuBarImages.width(of: text, attributes: attributes))

        let image = NSImage(
            size: NSSize(width: width, height: MenuBarImages.height), flipped: false
        ) { rect in
            // Nach Versalhöhe mittig, nicht nach Zeilenhöhe: sonst sitzt die Zahl
            // sichtbar zu tief, weil die Schrift Platz für Unterlängen einrechnet, die
            // in „82%" niemand braucht.
            let baseline = (rect.height - font.capHeight) / 2
            MenuBarImages.draw(text, at: NSPoint(x: 0, y: baseline), attributes: attributes)
            return true
        }
        image.isTemplate = false
        cache[key] = image
        return image
    }
}
