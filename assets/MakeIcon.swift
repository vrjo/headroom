import AppKit
import CoreGraphics

// Erzeugt das Programmsymbol in allen von macOS verlangten Größen.
//
// Bewusst gezeichnet statt aus einer Rasterdatei skaliert: ein Symbol wird von 16 bis
// 1024 Punkt gebraucht, und ein hochskaliertes PNG franst bei den kleinen Größen aus,
// während eine gezeichnete Fassung bei jeder Kantenlänge scharf bleibt.
//
// Liegt `assets/icon.png` vor, hat diese Datei Vorrang — dann wird sie verwendet und
// nur noch in die Größen zerlegt.

let side: CGFloat = 1024

func lerp(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
    NSColor(
        red: a.redComponent + (b.redComponent - a.redComponent) * t,
        green: a.greenComponent + (b.greenComponent - a.greenComponent) * t,
        blue: a.blueComponent + (b.blueComponent - a.blueComponent) * t,
        alpha: 1
    )
}

func drawIcon(into context: CGContext) {
    let rect = CGRect(x: 0, y: 0, width: side, height: side)

    // Grundfläche: abgerundetes Quadrat im Apple-Seitenverhältnis, dunkles Marineblau.
    let inset = side * 0.045
    let body = rect.insetBy(dx: inset, dy: inset)
    let shape = CGPath(
        roundedRect: body,
        cornerWidth: body.width * 0.235,
        cornerHeight: body.height * 0.235,
        transform: nil
    )
    context.saveGState()
    context.addPath(shape)
    context.clip()
    let backdrop = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            NSColor(red: 0.09, green: 0.13, blue: 0.20, alpha: 1).cgColor,
            NSColor(red: 0.04, green: 0.06, blue: 0.11, alpha: 1).cgColor
        ] as CFArray,
        locations: [0, 1]
    )!
    context.drawLinearGradient(
        backdrop,
        start: CGPoint(x: body.minX, y: body.maxY),
        end: CGPoint(x: body.maxX, y: body.minY),
        options: []
    )
    context.restoreGState()

    let center = CGPoint(x: rect.midX, y: rect.midY)
    let radius = side * 0.325
    let ringWidth = side * 0.072

    // Der offene Teil des Rings — der Speicher, der noch frei ist.
    context.setLineWidth(ringWidth)
    context.setLineCap(.round)
    context.setStrokeColor(NSColor(red: 0.22, green: 0.27, blue: 0.38, alpha: 1).cgColor)
    // Nur die Lücke, nicht der ganze Ring: mit `clockwise: true` deckte sich dieser
    // Bogen exakt mit dem farbigen und war schlicht unsichtbar.
    context.addArc(
        center: center, radius: radius,
        startAngle: -70 * .pi / 180, endAngle: -2 * .pi / 180,
        clockwise: false
    )
    context.strokePath()

    // Der belegte Teil. Zuerst als Bogen zu Segmenten zerlegt und einzeln gefärbt —
    // das hinterließ sichtbare Nahtstellen, der Ring sah aus wie ein Gewinde. Jetzt
    // wird der Bogen zu einer Fläche verdickt, diese als Maske gesetzt und ein
    // durchgehender Verlauf hindurchgezeichnet. Nahtlos, und der diagonale Verlauf
    // entspricht der Vorlage genauer als ein Verlauf entlang des Bogens.
    let arc = CGMutablePath()
    arc.addArc(
        center: center, radius: radius,
        startAngle: -70 * .pi / 180,
        endAngle: -362 * .pi / 180,
        clockwise: true
    )
    let band = arc.copy(strokingWithWidth: ringWidth, lineCap: .round, lineJoin: .round, miterLimit: 10)

    context.saveGState()
    context.addPath(band)
    context.clip()
    let ringGradient = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            NSColor(red: 0.13, green: 0.72, blue: 0.98, alpha: 1).cgColor,
            NSColor(red: 0.20, green: 0.88, blue: 0.86, alpha: 1).cgColor,
            NSColor(red: 0.36, green: 0.94, blue: 0.62, alpha: 1).cgColor
        ] as CFArray,
        locations: [0, 0.55, 1]
    )!
    context.drawLinearGradient(
        ringGradient,
        start: CGPoint(x: center.x - radius, y: center.y - radius),
        end: CGPoint(x: center.x + radius, y: center.y + radius),
        options: []
    )
    context.restoreGState()

    // Die Kurve in der Mitte: der Speicherverlauf, den das Programm zeichnet.
    let waveWidth = side * 0.44
    let path = CGMutablePath()
    let samples = 200
    for index in 0...samples {
        let t = CGFloat(index) / CGFloat(samples)
        let x = center.x - waveWidth / 2 + waveWidth * t
        // Drei Ausschläge, der mittlere am höchsten — wie eine Lastspitze.
        let envelope = sin(t * .pi)
        let y = center.y
            + sin(t * .pi * 6.0) * side * 0.030 * envelope
            + sin(t * .pi * 2.0 - 1.2) * side * 0.052 * envelope
        if index == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
    }

    context.setLineCap(.round)
    context.setLineJoin(.round)
    // Erst breit und schwach als Schein, dann schmal und kräftig.
    context.setStrokeColor(NSColor(red: 0.20, green: 0.90, blue: 0.95, alpha: 0.28).cgColor)
    context.setLineWidth(side * 0.055)
    context.addPath(path)
    context.strokePath()

    context.setStrokeColor(NSColor(red: 0.35, green: 0.97, blue: 1.0, alpha: 1).cgColor)
    context.setLineWidth(side * 0.026)
    context.addPath(path)
    context.strokePath()
}

// MARK: - Ausgabe

let arguments = CommandLine.arguments
let outputDirectory = arguments.count > 1 ? arguments[1] : "."
let supplied = arguments.count > 2 ? arguments[2] : ""

let master: NSImage
if !supplied.isEmpty, FileManager.default.fileExists(atPath: supplied),
   let provided = NSImage(contentsOfFile: supplied) {
    FileHandle.standardError.write("Verwende vorhandene Datei: \(supplied)\n".data(using: .utf8)!)
    master = provided
} else {
    FileHandle.standardError.write("Zeichne das Symbol\n".data(using: .utf8)!)
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
        guard let context = NSGraphicsContext.current?.cgContext else { return false }
        drawIcon(into: context)
        return true
    }
    master = image
}

/// Die Größen, die `iconutil` für ein vollständiges Symbol erwartet.
let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024)
]

for variant in variants {
    let pixels = variant.pixels
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { continue }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    master.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else { continue }
    let url = URL(fileURLWithPath: outputDirectory).appendingPathComponent("\(variant.name).png")
    try? data.write(to: url)
}

FileHandle.standardError.write("Fertig: \(variants.count) Größen in \(outputDirectory)\n".data(using: .utf8)!)
