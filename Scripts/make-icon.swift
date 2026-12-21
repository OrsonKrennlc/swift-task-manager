import AppKit

// Renders the TaskManager app icon into an .iconset directory.
// Usage: swift Scripts/make-icon.swift <output.iconset>

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.iconset>\n".utf8))
    exit(2)
}
let outputDirectory = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: outputDirectory, withIntermediateDirectories: true)

let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func render(pixels: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }
    rep.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    guard let graphics = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = graphics
    let ctx = graphics.cgContext
    let side = CGFloat(pixels)

    // Apple's macOS icon grid: the squircle occupies the central 824 of 1024 points.
    let inset = side * 100 / 1024
    let body = CGRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
    let radius = body.width * 0.2237
    let squircle = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Drop shadow under the icon body.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.014), blur: side * 0.032, color: color(0, 0, 0, 0.32))
    ctx.addPath(squircle)
    ctx.setFillColor(color(0.22, 0.30, 0.78))
    ctx.fillPath()
    ctx.restoreGState()

    // Deep blue to violet gradient body.
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [color(0.22, 0.55, 1.0), color(0.30, 0.30, 0.88), color(0.42, 0.18, 0.72)] as CFArray,
        locations: [0, 0.55, 1]
    )!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: body.minX, y: body.maxY),
        end: CGPoint(x: body.maxX, y: body.minY),
        options: []
    )

    // Soft top highlight for depth.
    let highlight = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [color(1, 1, 1, 0.28), color(1, 1, 1, 0.0)] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawRadialGradient(
        highlight,
        startCenter: CGPoint(x: body.midX, y: body.maxY),
        startRadius: 0,
        endCenter: CGPoint(x: body.midX, y: body.maxY),
        endRadius: body.width * 0.85,
        options: []
    )

    // Faint concentric gauge rings.
    ctx.setStrokeColor(color(1, 1, 1, 0.10))
    ctx.setLineWidth(max(1, side * 0.012))
    for scale in [0.78, 0.60] as [CGFloat] {
        let r = body.width * scale * 0.5
        ctx.strokeEllipse(in: CGRect(x: body.midX - r, y: body.midY - r, width: r * 2, height: r * 2))
    }
    ctx.restoreGState()

    // Gauge glyph.
    let pointSize = side * 0.46
    let base = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
    let palette = NSImage.SymbolConfiguration(paletteColors: [NSColor.white])
    let configuration = base.applying(palette)
    if let symbol = NSImage(systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration) {
        let size = symbol.size
        let origin = CGPoint(x: body.midX - size.width / 2, y: body.midY - size.height / 2)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.008), blur: side * 0.02, color: color(0, 0, 0, 0.25))
        symbol.draw(in: CGRect(origin: origin, size: size))
        ctx.restoreGState()
    }

    graphics.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for variant in variants {
    guard let data = render(pixels: variant.pixels) else {
        FileHandle.standardError.write(Data("failed to render \(variant.name)\n".utf8))
        exit(1)
    }
    try data.write(to: URL(fileURLWithPath: outputDirectory).appendingPathComponent(variant.name))
}
