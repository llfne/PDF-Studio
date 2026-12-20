import AppKit

// Draw Finder artwork at both display scales. Icon positions live in dmg.py.
for scale in [1, 2] {
    let w = 660
    let h = 414
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: w * scale, pixelsHigh: h * scale, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: w, height: h)
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let frame = NSRect(x: 0, y: 0, width: w, height: h)
    NSGradient(starting: NSColor(srgbRed: 0.92, green: 0.95, blue: 1, alpha: 1), ending: .white)!.draw(
        in: frame, angle: 90)
    let navy = NSColor(srgbRed: 0.08, green: 0.17, blue: 0.30, alpha: 1)
    let blue = NSColor(srgbRed: 0.12, green: 0.43, blue: 0.95, alpha: 1)
    blue.withAlphaComponent(0.09).setFill()
    for i in 0...41 {
        for j in 0...25 where i < 7 || i > 34 || j < 3 || j > 22 {
            NSBezierPath(ovalIn: NSRect(x: 1 + i * 16, y: 6 + j * 16, width: 2, height: 2)).fill()
        }
    }
    func centered(_ text: String, fromTop: CGFloat, font: NSFont, color: NSColor) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (text as NSString).size(withAttributes: attrs)
        (text as NSString).draw(
            at: NSPoint(x: (CGFloat(w) - size.width) / 2, y: CGFloat(h) - fromTop - size.height),
            withAttributes: attrs)
    }
    centered("PDF Studio", fromTop: 54, font: .systemFont(ofSize: 34, weight: .bold), color: navy)
    centered("将 PDF Studio 拖入「应用程序」文件夹", fromTop: 104, font: .systemFont(ofSize: 15, weight: .medium), color: navy)
    let line = NSBezierPath()
    line.move(to: NSPoint(x: 288, y: 200))
    line.line(to: NSPoint(x: 371, y: 200))
    line.move(to: NSPoint(x: 357, y: 214))
    line.line(to: NSPoint(x: 371, y: 200))
    line.line(to: NSPoint(x: 357, y: 186))
    line.lineWidth = 4
    line.lineCapStyle = .round
    line.lineJoinStyle = .round
    blue.setStroke()
    line.stroke()
    centered(
        "Apple Silicon    ·    macOS 13+", fromTop: 356, font: .systemFont(ofSize: 13, weight: .medium),
        color: navy.withAlphaComponent(0.68))
    ctx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    let suffix = scale == 1 ? "" : "@2x"
    try rep.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: "build/installer" + suffix + ".png"))
}
