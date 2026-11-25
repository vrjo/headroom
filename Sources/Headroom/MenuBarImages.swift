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
@MainActor
enum MenuBarImages {
    /// Die Höhe, die die Menüleiste tatsächlich hergibt — nicht geraten, sondern
    /// erfragt. Auf Geräten mit Aussparung ist sie größer als die früher fest
    /// eingetragenen 16 Punkte, und genau die fehlten oben.
    static var height: CGFloat { NSStatusBar.system.thickness }

    /// Gehört in **jeden** Schlüssel eines Bildspeichers.
    ///
    /// Die Menüleiste ist nicht überall gleich hoch: auf dem Gerät mit Aussparung misst
    /// sie mehr als auf einem externen Monitor. Ein Bild, das für die eine Höhe gebaut
    /// wurde, passt in der anderen nicht — und ohne die Höhe im Schlüssel wurde genau
    /// das wiederverwendet, sobald der Hauptbildschirm wechselte.
    static var cacheSuffix: String { "@\(Int(height))" }

    /// Dieselbe Schrift, die macOS für Uhr und Datum rechts in der Leiste setzt:
    /// `.AppleSystemUIFont` — nachgeprüft, beide melden dieselbe Familie.
    ///
    /// Ein Unterschied ist Absicht: die Uhr setzt ihre Ziffern **proportional** („1"
    /// misst 5,95, „8" misst 8,23), hier haben sie feste Laufweite. Sonst änderte das
    /// Item bei jedem Prozentschritt seine Breite, und alles links davon rutschte mit.
    /// Die Uhr kann sich das leisten, weil sie ohnehin nur einmal je Minute wechselt.
    ///
    /// Die Leiste ist **22 pt** hoch — gemessen, nicht angenommen.
    ///
    /// Eine Zeile darf deshalb 14 pt haben; die Prozentzahl steht damit genauso hoch
    /// wie die des Systems daneben (10,5 pt gemessen an beiden).
    ///
    /// Zwei Zeilen sind der enge Fall. Bei 12 pt blieb zwischen ihnen kein Abstand
    /// mehr, den man Abstand nennen könnte — die Ziffern berührten sich fast. Elf
    /// Punkt mit zweieinhalb Punkt Luft ergibt 18,5 pt Satz in 22 pt Leiste und liegt
    /// mit 8 pt Ziffernhöhe immer noch über den 7,5 pt, die Stats nebenan setzt.
    static let singleLineSize: CGFloat = 14
    static let doubleLineSize: CGFloat = 11
    /// Abstand zwischen zwei Versalhöhen.
    static let lineGap: CGFloat = 2.5

    static func font(ofSize size: CGFloat) -> NSFont {
        let base = NSFont.menuBarFont(ofSize: size)
        let descriptor = base.fontDescriptor.addingAttributes([
            .featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector
            ]]
        ])
        return NSFont(descriptor: descriptor, size: size) ?? base
    }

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

/// Die Verlaufsfarbe eines Punktes. Gleicher Konstruktor und gleiche Hell/Dunkel-Weiche
/// wie `PressureLevel.nsColor`, damit Punkt und Fenster dieselbe Farbe tragen.
extension LoadColor {
    static func color(for load: Double) -> NSColor {
        let dark = rgb(for: load, dark: true)
        let light = rgb(for: load, dark: false)
        let darkColor = NSColor(red: dark.r, green: dark.g, blue: dark.b, alpha: 1)
        let lightColor = NSColor(red: light.r, green: light.g, blue: light.b, alpha: 1)
        return NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark])
            return match == .darkAqua || match == .vibrantDark ? darkColor : lightColor
        }
    }
}

@MainActor
enum StatusDot {
    /// Breite einer Punktzelle — zugleich die Breite der Klickzone in der Menüleiste.
    static let cellWidth: CGFloat = 13

    /// Höchstzahl gemerkter Bilder. Mit 32 Stufen je Punkt gäbe es theoretisch tausende
    /// Kombinationen; im Alltag treten wenige auf, und die Grenze hält den Speicher
    /// auch bei wild schwankender Last klein (34-MB-Lehre bei den Watt-Bildern).
    static let cacheLimit = 64

    private static var cache: [String: NSImage] = [:]
    static var cachedCount: Int { cache.count }
    /// Schlüssel, ältester zuerst — zum Verdrängen beim Überschreiten von `cacheLimit`.
    private static var cacheOrder: [String] = []

    /// `nil` heißt grau: kein Messwert für diesen Punkt.
    static func image(for steps: [Int?]) -> NSImage {
        let key = steps.map { $0.map(String.init) ?? "n" }.joined(separator: "-") + MenuBarImages.cacheSuffix
        if let cached = cache[key] {
            // Zuletzt benutzt nach hinten: so fliegt der am längsten ungebrauchte Eintrag zuerst.
            if let position = cacheOrder.firstIndex(of: key) {
                cacheOrder.remove(at: position)
                cacheOrder.append(key)
            }
            return cached
        }

        let size = NSSize(width: cellWidth * CGFloat(steps.count), height: MenuBarImages.height)
        let image = NSImage(size: size, flipped: false) { rect in
            let diameter: CGFloat = 9
            for (index, step) in steps.enumerated() {
                let centreX = cellWidth * (CGFloat(index) + 0.5)
                let circle = NSRect(
                    x: centreX - diameter / 2,
                    y: (rect.height - diameter) / 2,
                    width: diameter,
                    height: diameter
                )
                let color = step.map { LoadColor.color(for: LoadStep.load(of: $0)) }
                    ?? NSColor.tertiaryLabelColor
                color.setFill()
                NSBezierPath(ovalIn: circle).fill()
            }
            return true
        }
        // Ohne dies zwingt macOS das Symbol auf Monochrom und die Farbe verschwindet.
        image.isTemplate = false
        cache[key] = image
        cacheOrder.append(key)
        if cacheOrder.count > cacheLimit {
            cache.removeValue(forKey: cacheOrder.removeFirst())
        }
        return image
    }
}

// MARK: - Zweizeilige Anzeigen

/// Zwei Zahlen übereinander, rechtsbündig — die Bauform, die sich Watt und Temperatur
/// teilen. Als Bild statt als Titel, weil `NSStatusItem` einen Titel nur einzeilig
/// setzt.
///
/// Eine Zeichnung für beide: zwei Kopien liefen bei der nächsten Größenkorrektur
/// auseinander, und genau die gab es hier schon zweimal.
@MainActor
enum TwoLineImage {
    private static let font = MenuBarImages.font(ofSize: MenuBarImages.doubleLineSize)

    static func make(top: String, bottom: String) -> NSImage {
        let lines = [top, bottom]
        // Schwarz gezeichnet und als **Vorlage** markiert: AppKit färbt das Bild dann in
        // der Textfarbe der Menüleiste — weiß auf dunkler, schwarz auf heller Leiste,
        // samt Hervorhebung. Fest weiß gezeichnet stand die Zahl auf einer hellen
        // Leiste fast unsichtbar da. Zahlen sind eine Menge und tragen keine Farbe.
        let attributes = lines.map { _ in
            [NSAttributedString.Key.font: font,
             .foregroundColor: NSColor.black]
        }
        let width = ceil(zip(lines, attributes).map { MenuBarImages.width(of: $0, attributes: $1) }.max() ?? 0)
        let cap = font.capHeight
        let gap = MenuBarImages.lineGap
        let block = cap * 2 + gap

        let image = NSImage(
            size: NSSize(width: width, height: MenuBarImages.height), flipped: false
        ) { rect in
            let bottomBaseline = (rect.height - block) / 2
            let baselines = [bottomBaseline + cap + gap, bottomBaseline]
            for (index, line) in lines.enumerated() {
                // Rechtsbündig, damit die Einheiten untereinander stehen, auch wenn
                // oben zwei und unten drei Ziffern stehen.
                let x = rect.width - MenuBarImages.width(of: line, attributes: attributes[index])
                MenuBarImages.draw(
                    line, at: NSPoint(x: x, y: baselines[index]), attributes: attributes[index]
                )
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - Watt

/// **Ohne Bildspeicher.** Die erste Fassung hielt bis zu tausend fertige Bilder vor —
/// unter der Annahme, die Werte pendelten um eine Handvoll Zahlen. Gemessen: 181
/// verschiedene Temperaturpaare in 21 Minuten, und jedes gezeichnete Bild behält seine
/// Rasterung. Nach zwei Tagen lagen 34 MB Bilddaten im Speicher, der Footprint war
/// 74 statt 28 MB. Neu gezeichnet wird ohnehin nur, wenn eine Zahl ihre Totzone
/// verlässt — höchstens einmal je Sekunde, ein kleines Bild.
@MainActor
enum WattsImage {
    static func image(for watts: WattsReadout) -> NSImage {
        let top = watts.dcIn.map { "\($0)W" } ?? "—"
        return TwoLineImage.make(top: top, bottom: "\(watts.systemTotal)W")
    }
}

// MARK: - Temperatur

/// Oben der heißeste Kern, darunter die heißeste Stelle der Grafikeinheit.
///
/// Das Gradzeichen statt „C": in einer Menüleiste zählt jeder Punkt Breite, und
/// „85°" liest sich so eindeutig wie „85 °C", ohne zwei Zeichen dafür zu verbrauchen.
@MainActor
enum TemperatureImage {
    /// Ohne Bildspeicher — siehe `WattsImage`.
    static func image(for temperature: TemperatureReadout) -> NSImage {
        // Ein Strich, wo gerade nichts gemessen wird. Die Zeile bleibt stehen, damit die
        // Anzeige nicht ihre Breite ändert und die Leiste nicht zappelt.
        let top = temperature.cpu.map { "\($0)°" } ?? "—"
        let bottom = temperature.gpu.map { "\($0)°" } ?? "—"
        return TwoLineImage.make(top: top, bottom: bottom)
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
@MainActor
enum BatteryImage {
    /// So groß wie die Uhr daneben — mehr passt in eine 22 Punkt hohe Leiste nicht,
    /// und weniger verschenkte den Platz, der hier frei war.
    private static let font = MenuBarImages.font(ofSize: MenuBarImages.singleLineSize)

    /// Ohne Bildspeicher — siehe `WattsImage`. Die Farbe ist dynamisch und wird beim
    /// Zeichnen für die helle oder dunkle Leiste aufgelöst.
    static func image(for charge: Int, level: PressureLevel) -> NSImage {
        let text = "\(charge)%"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: level.nsColor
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
        return image
    }
}

// MARK: - AI

/// M-A1e K1c: Arbeitende Chats und Subagenten für die Menüleiste (R7).
struct AIWorking: Equatable {
    let chats: Int
    let subagents: Int
    var remote: Int? = nil
    var localIsPro = false
    var showPeerWhenUnavailable = true
    var peerUnreachable = false
    var total: Int { chats + subagents }
    var air: Int? { localIsPro ? remote : total }
    var pro: Int? { localIsPro ? total : remote }
}

/// Template image sized to the current counter text.
@MainActor
enum AIItemImage {
    private static let font = MenuBarImages.font(ofSize: MenuBarImages.singleLineSize)

    /// Above 99 the compact counter shows 99 and the tooltip shows the exact count.
    nonisolated static func text(_ working: AIWorking?) -> String {
        if let working, working.remote == nil, !working.showPeerWhenUnavailable {
            return "AI \(min(working.total, 99))"
        }
        let left = working?.air.map { String(min($0, 99)) } ?? "–"
        let right = working?.pro.map { String(min($0, 99)) } ?? "–"
        return "AI " + left + "|" + right
    }

    nonisolated static func tooltip(_ working: AIWorking?) -> String {
        let unavailable = working?.peerUnreachable == true ? "nicht erreichbar" : "unbekannt"
        return "AI agents · Air " + (working?.air.map(String.init) ?? unavailable)
            + " · Pro " + (working?.pro.map(String.init) ?? unavailable)
    }

    static func apply(_ working: AIWorking?, to item: NSStatusItem) {
        let image = image(working)
        item.button?.image = image
        if item.length != image.size.width { item.length = image.size.width }
    }

    static func image(_ working: AIWorking?) -> NSImage {
        let text = text(working)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor.black
        ]
        let width = ceil(MenuBarImages.width(of: text, attributes: attributes)) + 2
        let image = NSImage(
            size: NSSize(width: width, height: MenuBarImages.height), flipped: false
        ) { rect in
            let baseline = (rect.height - font.capHeight) / 2
            MenuBarImages.draw(text, at: NSPoint(x: 1, y: baseline), attributes: attributes)
            return true
        }
        image.isTemplate = true
        return image
    }
}
