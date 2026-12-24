import AppKit

for points in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let size = points * scale
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let factor = CGFloat(size) / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
    let tile = NSBezierPath(
      roundedRect: NSRect(x: 90, y: 90, width: 844, height: 844), xRadius: 190, yRadius: 190)
    NSGradient(
      starting: NSColor(srgbRed: 0.12, green: 0.21, blue: 0.54, alpha: 1),
      ending: NSColor(srgbRed: 0.22, green: 0.83, blue: 0.78, alpha: 1))!.draw(in: tile, angle: 65)
    func bar(
      _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat, _ color: NSColor
    ) {
      color.setFill()
      NSBezierPath(
        roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: radius, yRadius: radius
      ).fill()
    }
    bar(218, 218, 588, 588, 84, .white.withAlphaComponent(0.93))
    bar(652, 218, 66, 588, 0, .systemOrange)
    for (y, width) in [(624, 260), (486, 260), (348, 161)] {
      bar(
        307, CGFloat(y), CGFloat(width), 54, 27,
        NSColor(srgbRed: 0.1, green: 0.34, blue: 0.48, alpha: 1))
    }
    let suffix = scale == 2 ? "@2x" : ""
    try bitmap.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: "build/Memo.iconset/icon_\(points)x\(points)\(suffix).png"))
  }
}
