import AppKit

/// Feste Spaltenbreiten verhindern, dass Messwerte die Menüleiste verschieben.
/// Ausrichtung nach Versalhöhe. Zwei Zeilen à 9 pt brauchen mit den Vorgaben der Schrift rund 22 Punkt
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

    static func drawFitted(_ text: String, in rect: CGRect, baseline: CGFloat, font: NSFont, color: NSColor) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let measured = width(of: text, attributes: attributes)
        guard measured > rect.width else {
            draw(text, at: CGPoint(x: rect.maxX - measured, y: baseline), attributes: attributes)
            return
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        var transform = AffineTransform()
        transform.translate(x: rect.minX, y: 0)
        transform.scale(x: rect.width / measured, y: 1)
        (transform as NSAffineTransform).concat()
        draw(text, at: CGPoint(x: 0, y: baseline), attributes: attributes)
    }

    static func canvas(width: CGFloat, template: Bool = true, draw: @escaping (CGRect) -> Void) -> NSImage {
        let image = NSImage(size: CGSize(width: width, height: height), flipped: false) { rect in
            draw(rect)
            return true
        }
        image.isTemplate = template
        return image
    }
}

// MARK: - Punkte

enum StatusDot: String, CaseIterable {
    case ram, cpu, gpu

    var metric: Metric {
        switch self {
        case .ram: return .ram
        case .cpu: return .cpu
        case .gpu: return .gpu
        }
    }
    var tabs: [Metric] { [metric] }
    static let diameter: CGFloat = 9
    static let cellWidth = diameter + 4

    func level(in dots: DotColors) -> Int? {
        switch self {
        case .ram: return dots.memory
        case .cpu: return dots.cpu
        case .gpu: return dots.gpu
        }
    }

    @MainActor
    static func image(for visible: [StatusDot], colors: DotColors, dotGap: CGFloat = 4) -> NSImage {
        MenuBarImages.canvas(width: (diameter + dotGap) * CGFloat(visible.count), template: false) { rect in
            let geometry = DotGeometry(imageRect: rect, visible: visible)
            for dot in visible {
                guard let x = geometry.center(of: dot) else { continue }
                dot.draw(at: CGPoint(x: x, y: rect.midY), colors: colors)
            }
        }
    }

    func draw(at center: CGPoint, colors: DotColors) {
        let circle = NSRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9)
        guard let level = level(in: colors) else {
            NSColor.secondaryLabelColor.withAlphaComponent(0.45).setFill()
            NSBezierPath(ovalIn: circle).fill()
            return
        }
        let t = CGFloat(level) / 100
        NSColor(calibratedHue: 0.53 * (1 - t), saturation: 0.72 + 0.17 * t,
                brightness: 1, alpha: 1).setFill()
        let path = NSBezierPath(ovalIn: circle)
        switch self == .ram ? colors.swap : .none {
        case .none:
            path.fill()
        case .active:
            path.appendOval(in: circle.insetBy(dx: 2.3, dy: 2.3))
            path.windingRule = .evenOdd
            path.fill()
            let rim = NSBezierPath(ovalIn: circle.insetBy(dx: 0.5, dy: 0.5))
            rim.lineWidth = 0.6
            NSColor.labelColor.withAlphaComponent(0.65).setStroke()
            rim.stroke()
        }
    }
}

@MainActor
enum TwoLineImage {
    private static let font = MenuBarImages.font(ofSize: MenuBarImages.doubleLineSize)

    static func width(fixedReference: String) -> CGFloat {
        ceil(max(MenuBarImages.width(of: fixedReference, attributes: [.font: font]),
                 MenuBarImages.width(of: "—", attributes: [.font: font])))
    }

    static func draw(top: String, bottom: String, in rect: CGRect, color: NSColor) {
        let halfGap = MenuBarImages.lineGap / 2
        MenuBarImages.drawFitted(top, in: rect, baseline: rect.midY + halfGap, font: font, color: color)
        MenuBarImages.drawFitted(bottom, in: rect, baseline: rect.midY - halfGap - font.capHeight,
                                 font: font, color: color)
    }
}

@MainActor
enum WattsImage {
    static let width = TwoLineImage.width(fixedReference: "888W")

    static func image(for watts: WattsReadout) -> NSImage {
        MenuBarImages.canvas(width: width) { draw(watts, in: $0, color: .black) }
    }

    static func draw(_ watts: WattsReadout, in rect: CGRect, color: NSColor) {
        TwoLineImage.draw(top: watts.dcIn.map { "\($0)W" } ?? "—",
                          bottom: "\(watts.systemTotal)W", in: rect, color: color)
    }
}

@MainActor
enum TemperatureImage {
    static let width = TwoLineImage.width(fixedReference: "888°")

    static func image(for temperature: TemperatureReadout) -> NSImage {
        MenuBarImages.canvas(width: width) { draw(temperature, in: $0, color: .black) }
    }

    static func draw(_ temperature: TemperatureReadout, in rect: CGRect, color: NSColor) {
        TwoLineImage.draw(top: temperature.cpu.map { "\($0)°" } ?? "—",
                          bottom: temperature.gpu.map { "\($0)°" } ?? "—", in: rect, color: color)
    }
}

@MainActor
enum BatteryImage {
    private static let font = MenuBarImages.font(ofSize: MenuBarImages.singleLineSize)
    static let width = ceil(MenuBarImages.width(of: "100%", attributes: [.font: font]))

    static func image(for charge: Int, level: PressureLevel) -> NSImage {
        MenuBarImages.canvas(width: width, template: false) { draw(charge, level: level, in: $0) }
    }

    static func draw(_ charge: Int, level: PressureLevel, in rect: CGRect) {
        MenuBarImages.drawFitted("\(charge)%", in: rect, baseline: rect.midY - font.capHeight / 2,
                                 font: font, color: level.nsColor)
    }
}

@MainActor
enum FanImage {
    private static let font = MenuBarImages.font(ofSize: MenuBarImages.doubleLineSize)
    static let symbolSize: CGFloat = 14
    static let symbolGap: CGFloat = MenuBarLayout.compactMenuBar ? 1 : 3
    private static let textWidth = ceil(MenuBarImages.width(of: "0000", attributes: [.font: font]))
    static let width = textWidth + symbolGap + symbolSize

    /// Computes centered symbol and text frames within `rect` so short states like
    /// `"Off"` or `"—"` sit tightly next to the fan glyph as a compact centered unit
    /// while preserving a fixed overall width across all RPM values.
    static func layout(for reading: FanReadout, in rect: CGRect) -> (symbolFrame: CGRect, textFrame: CGRect) {
        let measured = MenuBarImages.width(of: reading.text, attributes: [.font: font])
        let renderedTextWidth = min(textWidth, measured)
        let unitWidth = symbolSize + symbolGap + renderedTextWidth
        let startX = rect.minX + max(0, (rect.width - unitWidth) / 2)
        let symbolFrame = CGRect(x: startX, y: rect.midY - symbolSize / 2, width: symbolSize, height: symbolSize)
        let textFrame = CGRect(x: symbolFrame.maxX + symbolGap, y: rect.minY, width: renderedTextWidth, height: rect.height)
        return (symbolFrame, textFrame)
    }

    static func image(for reading: FanReadout) -> NSImage {
        MenuBarImages.canvas(width: width) { draw(reading, in: $0, color: .black) }
    }

    static func draw(_ reading: FanReadout, in rect: CGRect, color: NSColor) {
        let (symbolFrame, textFrame) = layout(for: reading, in: rect)
        let symbol = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [color]))
        symbol?.draw(in: symbolFrame)
        MenuBarImages.drawFitted(reading.text, in: textFrame, baseline: rect.midY - font.capHeight / 2,
                                 font: font, color: color)
    }
}

@MainActor
enum MenuBarGroupImage {
    static let widths = MenuBarGroupLayout.Widths(watts: WattsImage.width, temperature: TemperatureImage.width,
                                                  battery: BatteryImage.width, fans: FanImage.width)

    static func make(layout: MenuBarGroupLayout, dots: DotColors, watts: WattsReadout?,
                     temperature: TemperatureReadout?, battery: BatteryReadout?, fans: FanReadout?) -> NSImage {
        MenuBarImages.canvas(width: layout.totalWidth, template: false) { _ in
            for (segment, frame) in layout.items {
                switch segment {
                case .ramDot, .cpuDot, .gpuDot:
                    segment.dot?.draw(at: CGPoint(x: frame.midX, y: frame.midY), colors: dots)
                case .watts:
                    if let watts { WattsImage.draw(watts, in: frame, color: .labelColor) }
                case .temperature:
                    if let temperature { TemperatureImage.draw(temperature, in: frame, color: .labelColor) }
                case .battery:
                    if let battery { BatteryImage.draw(battery.charge, level: battery.level, in: frame) }
                case .fans:
                    if let fans { FanImage.draw(fans, in: frame, color: .labelColor) }
                }
            }
        }
    }
}
