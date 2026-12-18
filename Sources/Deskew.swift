import CoreGraphics
import Foundation

// Score horizontal alignment of dark pixels on a small temporary preview.
// Only the measured angle is passed to the writer. It wraps the original PDF
// content in a coordinate transform, with no replacement image.
func skewAngle(_ image: CGImage) -> Double {
    let w = image.width
    let h = image.height
    guard w > 90, h > 90, w <= 1600, h <= 1600 else { return 0 }
    var bytes = [UInt8](repeating: 255, count: w * h)
    let drawn = bytes.withUnsafeMutableBytes { buf -> Bool in
        guard
            let c = CGContext(
                data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return false }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    if !drawn { return 0 }
    var points = [(Int, Int)]()
    for y in h / 15..<(h - h / 15) {
        for x in w / 15..<(w - w / 15) where bytes[y * w + x] < 125 && bytes[(y - 1) * w + x] > 155 {
            points.append((x, y))
        }
    }
    guard points.count > 120, points.count < w * h / 6 else { return 0 }
    func score(_ angle: Double) -> Double {
        let slope = tan(angle * .pi / 180)
        let pad = w / 5 + 2
        var rows = [Int](repeating: 0, count: h + 2 * pad)
        for (x, y) in points { rows[pad + y - Int((Double(x) * slope).rounded())] += 1 }
        return rows.reduce(0.0) { $0 + Double($1 * $1) }
    }
    let zero = score(0)
    var best = zero
    var angle = 0.0
    for n in -16...16 {
        let a = Double(n) * 0.25
        let s = score(a)
        if s > best {
            best = s
            angle = a
        }
    }
    let center = angle
    for n in -4...4 {
        let a = center + Double(n) * 0.05
        let s = score(a)
        if s > best {
            best = s
            angle = a
        }
    }
    return best > zero * 1.14 && abs(angle) >= 0.1 ? angle : 0
}

func deskewOptions(_ file: Source, selection: Set<Int>, progress: (Int) -> Void) throws -> [[Double]] {
    let renderer = Renderer(file)
    return try file.pages.enumerated().map { i, p in
        try Task.checkCancellation()
        guard selection.contains(i + 1) else { return [] }
        progress(i + 1)
        guard let img = renderer.raster(i, 960) else { throw Problem("无法读取第 \(i+1) 页") }
        let angle = skewAngle(img) * .pi / 180
        guard angle != 0 else { return [] }
        let scale = min(
            p.w / (p.w * abs(cos(angle)) + p.h * abs(sin(angle))),
            p.h / (p.h * abs(cos(angle)) + p.w * abs(sin(angle))))
        let a = cos(angle) * scale
        let b = sin(angle) * scale
        let x = p.x + p.w / 2
        let y = p.y + p.h / 2
        return [a, b, -b, a, x - a * x + b * y, y - b * x - a * y, p.x, p.y, p.w, p.h]
    }
}
