import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let side = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let factor = CGFloat(side) / 120
        NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
        let tile = NSBezierPath(roundedRect: NSRect(x: 9, y: 9, width: 102, height: 102), xRadius: 24, yRadius: 24)
        NSGradient(starting: NSColor(srgbRed: 0.04, green: 0.15, blue: 0.17, alpha: 1),
                   ending: NSColor(srgbRed: 0.16, green: 0.49, blue: 0.44, alpha: 1))!.draw(in: tile, angle: 65)
        let beam = NSBezierPath()
        beam.move(to: NSPoint(x: 18, y: 28))
        beam.line(to: NSPoint(x: 82, y: 91))
        beam.line(to: NSPoint(x: 82, y: 28))
        beam.close()
        let glow = NSColor(srgbRed: 1, green: 0.94, blue: 0.73, alpha: 1)
        NSGradient(starting: .clear, ending: glow)!.draw(in: beam, angle: 0)
        glow.setFill()
        NSBezierPath(roundedRect: NSRect(x: 78, y: 26, width: 8, height: 68), xRadius: 4, yRadius: 4).fill()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 1 ? "" : "@2x") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
    }
}
