import AppKit

// Render at each backing scale so iconutil can package a Retina icon.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let factor = CGFloat(pixels) / 1024
        NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
        let tile = NSBezierPath(roundedRect: NSRect(x: 88, y: 88, width: 848, height: 848),
                                xRadius: 192, yRadius: 192)
        NSGradient(starting: NSColor(srgbRed: 0.08, green: 0.12, blue: 0.29, alpha: 1),
                   ending: NSColor(srgbRed: 0.22, green: 0.42, blue: 0.68, alpha: 1))!
            .draw(in: tile, angle: 70)
        for row in 0...2 {
            for col in 0...3 where row != 0 || col == 0 {
                let color: NSColor = row == 1 ? .systemCyan : .white
                color.setFill()
                let key = NSRect(x: 213 + 154 * col, y: 290 + 154 * row,
                                 width: row == 0 ? 598 : 136, height: 136)
                NSBezierPath(roundedRect: key, xRadius: 29, yRadius: 29).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
