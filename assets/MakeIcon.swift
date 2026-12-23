import AppKit
import CoreGraphics

// Generates the Headroom app icon directly in vector CoreGraphics so every size
// from 16x16 to 1024x1024 stays crisp and free of raster artifacts or neon glow.
// Visual motif: matte graphite macOS squircle with Headroom's three signature
// vertical load bars and top dots (RAM, CPU, GPU) leaving clear headroom above.

let side: CGFloat = 1024

func drawIcon(into context: CGContext) {
    let rect = CGRect(x: 0, y: 0, width: side, height: side)
    // Standard macOS icon safe margin (~9.7% inset on 1024 canvas).
    let inset = side * 0.097
    let body = rect.insetBy(dx: inset, dy: inset)
    let corner = body.width * 0.225
    let squircle = CGPath(
        roundedRect: body,
        cornerWidth: corner,
        cornerHeight: corner,
        transform: nil
    )

    // Matte charcoal-graphite surface — understated, native macOS instrument feel.
    context.saveGState()
    context.addPath(squircle)
    context.clip()
    let backdrop = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            NSColor(red: 0.135, green: 0.141, blue: 0.160, alpha: 1).cgColor,
            NSColor(red: 0.082, green: 0.086, blue: 0.100, alpha: 1).cgColor
        ] as CFArray,
        locations: [0, 1]
    )!
    context.drawLinearGradient(
        backdrop,
        start: CGPoint(x: body.midX, y: body.maxY),
        end: CGPoint(x: body.midX, y: body.minY),
        options: []
    )
    context.restoreGState()

    // Subtle hairline inner rim for definition on dark and light wallpapers alike.
    context.saveGState()
    let rimPath = CGPath(
        roundedRect: body.insetBy(dx: 4, dy: 4),
        cornerWidth: corner - 4,
        cornerHeight: corner - 4,
        transform: nil
    )
    context.addPath(rimPath)
    context.setStrokeColor(NSColor(white: 1.0, alpha: 0.10).cgColor)
    context.setLineWidth(8)
    context.strokePath()
    context.restoreGState()

    // Subtle horizontal headroom ceiling line near top of gauge area.
    let gaugeBottom = body.minY + body.height * 0.24
    let gaugeTop = body.minY + body.height * 0.76
    let gaugeHeight = gaugeTop - gaugeBottom
    let ruleLeft = body.minX + body.width * 0.20
    let ruleRight = body.maxX - body.width * 0.20

    context.saveGState()
    context.setStrokeColor(NSColor(white: 1.0, alpha: 0.11).cgColor)
    context.setLineWidth(6)
    context.setLineCap(.round)
    context.move(to: CGPoint(x: ruleLeft, y: gaugeTop))
    context.addLine(to: CGPoint(x: ruleRight, y: gaugeTop))
    context.strokePath()
    context.restoreGState()

    // Three clean vertical bars + top dots (RAM, CPU, GPU), flat and crisp.
    let columns: [(xFraction: CGFloat, level: CGFloat, color: NSColor)] = [
        (0.32, 0.48, NSColor(red: 0.34, green: 0.87, blue: 0.68, alpha: 1)), // Mint
        (0.50, 0.72, NSColor(red: 0.36, green: 0.78, blue: 0.96, alpha: 1)), // Sky
        (0.68, 0.30, NSColor(red: 0.96, green: 0.75, blue: 0.34, alpha: 1))  // Warm amber
    ]

    let barWidth = body.width * 0.056
    let dotDiameter = body.width * 0.128

    for col in columns {
        let cx = body.minX + body.width * col.xFraction
        let dotY = gaugeBottom + gaugeHeight * col.level

        // Colored vertical stem from baseline up to the dot center.
        let stemHeight = max(barWidth, dotY - gaugeBottom)
        let stemRect = CGRect(
            x: cx - barWidth / 2,
            y: gaugeBottom,
            width: barWidth,
            height: stemHeight
        )
        let stemPath = CGPath(
            roundedRect: stemRect,
            cornerWidth: barWidth / 2,
            cornerHeight: barWidth / 2,
            transform: nil
        )
        context.saveGState()
        context.addPath(stemPath)
        context.clip()
        let stemGradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                col.color.cgColor,
                col.color.withAlphaComponent(0.38).cgColor
            ] as CFArray,
            locations: [0, 1]
        )!
        context.drawLinearGradient(
            stemGradient,
            start: CGPoint(x: cx, y: dotY),
            end: CGPoint(x: cx, y: gaugeBottom),
            options: []
        )
        context.restoreGState()

        // Crisp circular dot at the load position.
        let dotRect = CGRect(
            x: cx - dotDiameter / 2,
            y: dotY - dotDiameter / 2,
            width: dotDiameter,
            height: dotDiameter
        )
        context.saveGState()
        context.setFillColor(col.color.cgColor)
        context.fillEllipse(in: dotRect)
        context.restoreGState()
    }
}

func renderPNG(master: NSImage, pixels: Int, to url: URL) {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { return }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    master.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()

    if let data = rep.representation(using: .png, properties: [:]) {
        try? data.write(to: url)
    }
}

// MARK: - Output

let arguments = CommandLine.arguments
let outputDirectory = arguments.count > 1 ? arguments[1] : "."
let supplied = arguments.count > 2 ? arguments[2] : ""

let master: NSImage
if !supplied.isEmpty, supplied != "--draw", FileManager.default.fileExists(atPath: supplied),
   let provided = NSImage(contentsOfFile: supplied) {
    FileHandle.standardError.write("Verwende vorhandene Datei: \(supplied)\n".data(using: .utf8)!)
    master = provided
} else {
    FileHandle.standardError.write("Zeichne das Symbol\n".data(using: .utf8)!)
    master = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
        guard let context = NSGraphicsContext.current?.cgContext else { return false }
        drawIcon(into: context)
        return true
    }
}

if outputDirectory == "--export" {
    renderPNG(master: master, pixels: 1024, to: URL(fileURLWithPath: "icon.png"))
    renderPNG(master: master, pixels: 256, to: URL(fileURLWithPath: "preview.png"))
    FileHandle.standardError.write("Exportiert: icon.png (1024) & preview.png (256)\n".data(using: .utf8)!)
    exit(0)
}

let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024)
]

for variant in variants {
    let url = URL(fileURLWithPath: outputDirectory).appendingPathComponent("\(variant.name).png")
    renderPNG(master: master, pixels: variant.pixels, to: url)
}

FileHandle.standardError.write("Fertig: \(variants.count) Größen in \(outputDirectory)\n".data(using: .utf8)!)
