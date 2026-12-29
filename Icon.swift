import AppKit

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
  for k in 1...2 {
    let pixels = size * k
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let factor = CGFloat(pixels) / 1024
    ctx.cgContext.scaleBy(x: factor, y: factor)
    let rect = NSRect(x: 74, y: 74, width: 876, height: 876)
    let path = NSBezierPath(roundedRect: rect, xRadius: 201, yRadius: 201)
    NSGradient(
      starting: NSColor(srgbRed: 0.03, green: 0.28, blue: 0.36, alpha: 1),
      ending: NSColor(srgbRed: 0, green: 0.73, blue: 0.6, alpha: 1))!.draw(in: path, angle: 60)
    let film = NSBezierPath(
      roundedRect: NSRect(x: 227, y: 314, width: 570, height: 423), xRadius: 90, yRadius: 90)
    NSColor.white.withAlphaComponent(0.97).setFill()
    film.fill()
    let triangle = NSBezierPath()
    triangle.move(to: .init(x: 473, y: 603))
    triangle.line(to: .init(x: 473, y: 448))
    triangle.line(to: .init(x: 600, y: 525))
    triangle.close()
    NSColor(srgbRed: 0, green: 0.49, blue: 0.45, alpha: 1).set()
    triangle.lineWidth = 40
    triangle.lineJoinStyle = .round
    triangle.stroke()
    triangle.fill()
    let arrow = NSBezierPath()
    arrow.move(to: .init(x: 366, y: 295))
    arrow.line(to: .init(x: 512, y: 186))
    arrow.line(to: .init(x: 658, y: 295))
    arrow.lineWidth = 56
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    NSColor(srgbRed: 0.56, green: 1, blue: 0.84, alpha: 1).setStroke()
    arrow.stroke()
    ctx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    let file = "icon_\(size)x\(size)" + (k == 2 ? "@2x" : "") + ".png"
    try rep.representation(using: .png, properties: [:])!.write(
      to: dir.appendingPathComponent(file))
  }
}
