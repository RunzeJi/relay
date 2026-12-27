import AppKit
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let side = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let gc = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.current = gc
        gc.cgContext.scaleBy(x: CGFloat(side)/1024, y: CGFloat(side)/1024)
        let box = NSRect(x: 92, y: 96, width: 840, height: 840)
        let shape = NSBezierPath(roundedRect: box, xRadius: 195, yRadius: 195)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -21)
        shadow.shadowBlurRadius = 32
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.26)
        shadow.set()
        NSColor.systemBlue.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors: [NSColor(red: 0.2, green: 0.8, blue: 0.92, alpha: 1),
                            NSColor(red: 0.12, green: 0.39, blue: 0.94, alpha: 1),
                            NSColor(red: 0.22, green: 0.13, blue: 0.72, alpha: 1)])!.draw(in: shape, angle: -62)
        NSColor.white.withAlphaComponent(0.3).setStroke()
        shape.lineWidth = 5
        shape.stroke()
        let config = NSImage.SymbolConfiguration(pointSize: 490, weight: .bold)
            .applying(.init(paletteColors: [.white, NSColor(calibratedRed: 0.6, green: 0.99, blue: 1, alpha: 1)]))
        let glyph = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
        let h = 625 * glyph.size.height / glyph.size.width
        glyph.draw(in: NSRect(x: 199, y: 516 - h / 2, width: 625, height: h))
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 1 ? "" : "@2x") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name))
    }
}
