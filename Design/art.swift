import AppKit

func color(_ hex: Int) -> NSColor {
    NSColor(
        srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255,
        alpha: 1)
}
func rounded(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}
for pt in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let n = pt * scale
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let c = NSGraphicsContext.current!.cgContext
        c.scaleBy(x: Double(n) / 1024, y: Double(n) / 1024)
        let base = rounded(91, 91, 842, 842, 198)
        c.saveGState()
        c.setShadow(
            offset: CGSize(width: 0, height: -12), blur: 24,
            color: color(0x11284e).withAlphaComponent(0.36).cgColor)
        color(0x3152cd).setFill()
        base.fill()
        c.restoreGState()
        NSGradient(colors: [color(0x54c6ff), color(0x267bfb), color(0x3940cc)])!.draw(in: base, angle: -67)
        c.saveGState()
        c.translateBy(x: 512, y: 512)
        c.rotate(by: -0.16)
        color(0x93ddff).setFill()
        rounded(-170, -263, 423, 541, 55).fill()
        c.restoreGState()
        c.saveGState()
        c.setShadow(
            offset: CGSize(width: 0, height: -15), blur: 30,
            color: color(0x13258c).withAlphaComponent(0.46).cgColor)
        NSColor.white.setFill()
        rounded(281, 234, 418, 556, 56).fill()
        c.restoreGState()
        color(0x175de5).setFill()
        rounded(349, 649, 271, 36, 18).fill()
        rounded(349, 574, 180, 36, 18).fill()
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 210, y: 474))
        path.line(to: NSPoint(x: 386, y: 474))
        path.line(to: NSPoint(x: 386, y: 177))
        path.move(to: NSPoint(x: 239, y: 523))
        path.line(to: NSPoint(x: 239, y: 325))
        path.line(to: NSPoint(x: 449, y: 325))
        path.lineWidth = 51
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color(0xff643e).setStroke()
        path.stroke()
        NSGraphicsContext.current = nil
        try rep.representation(using: .png, properties: [:])!.write(
            to: URL(fileURLWithPath: "build/Studio.iconset/icon_\(pt)x\(pt)\(scale==2 ? "@2x":"").png"))
    }
}
