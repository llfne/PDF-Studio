import SwiftUI

enum Ruling: String, Codable, CaseIterable {
    case plain = "空白"
    case dots = "点阵"
    case squares = "方格"
    case lines = "横线"
    case cross = "十字"
}
enum Stock: String, Codable, CaseIterable {
    case smooth = "素纸"
    case cotton = "棉纸"
    case kraft = "牛皮纸"
    case grain = "皮纹纸"
    case linen = "亚麻"
    case snow = "霜蓝"
    var tint: Int {
        switch self {
        case .smooth: return 0xffffff
        case .cotton: return 0xfff9e9
        case .kraft: return 0xdfbb86
        case .grain: return 0xe5c6a8
        case .linen: return 0xe2e8d9
        case .snow: return 0xe4f2fb
        }
    }
}
struct NotePaper: Codable, Equatable {
    var pattern = Ruling.plain
    var stock = Stock.smooth
    var gap = 6.0
    var base = 0xffffff
    var ink = 0x587786
    var strength = 55.0
    var active: Bool { self.pattern != .plain || self.stock != .smooth || base != 0xffffff }
    static func color(_ hex: Int, alpha: Double = 1) -> CGColor {
        CGColor(
            srgbRed: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255, alpha: alpha)
    }
    // Seeded, seamless grain. The base colour remains independent of the relief.
    private static let tiles: [Stock: CGImage] = {
        var result = [Stock: CGImage]()
        let n = 180
        for paper in Stock.allCases where paper != .smooth {
            var seed: UInt32 = 7531
            func noise() -> Double {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                return Double(seed >> 16) / 65535 - 0.5
            }
            let sites = (0..<100).map { _ in ((noise() + 0.5) * 18, (noise() + 0.5) * 18) }
            var bytes = [UInt8]()
            for y in 0..<n {
                for x in 0..<n {
                    let a = Double(x) * Double.pi / 90
                    let b = Double(y) * Double.pi / 90
                    var value = noise() * 0.11
                    switch paper {
                    case .grain:
                        let u = Double(x % 18) + sin(b * 20) * 0.7
                        let v = Double(y % 18) + cos(a * 18) * 0.7
                        var first = 100.0
                        var second = 100.0
                        for j in -1...1 {
                            for i in -1...1 {
                                let pt = sites[((y / 18 + j + 10) % 10) * 10 + (x / 18 + i + 10) % 10]
                                let d = hypot(pt.0 + Double(i * 18) - u, pt.1 + Double(j * 18) - v)
                                if d < first {
                                    second = first
                                    first = d
                                } else if d < second {
                                    second = d
                                }
                            }
                        }
                        value += second - first < 0.8 ? -0.16 : (second - first < 1.6 ? 0.12 : 0)
                    case .linen: value += 0.055 * (sin(a * 36) + cos(b * 36))
                    case .kraft: value += noise() * 0.10 + sin(a * 2 + sin(b * 3)) * 0.02
                    case .cotton: value += sin(a * 5 + cos(b * 7)) * 0.025
                    case .snow: value *= 0.45
                    default: break
                    }
                    let alpha = UInt8(min(255, abs(value) * 255))
                    let channel: UInt8 = value > 0 ? alpha : 0
                    bytes += [channel, channel, channel, alpha]
                }
            }
            result[paper] = CGImage(
                width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: true,
                intent: .defaultIntent)
        }
        return result
    }()
    // Input coordinates use a top-left origin, in millimetres.
    func draw(_ c: CGContext, size: CGSize, original: CGRect) {
        let out = CGRect(origin: .zero, size: size)
        let kept = original.intersection(out)
        guard active, kept != out, size.width > 0, size.height > 0 else { return }
        c.saveGState()
        defer { c.restoreGState() }
        c.addRect(out)
        if !kept.isNull { c.addRect(kept) }
        c.clip(using: .evenOdd)
        c.setFillColor(Self.color(base))
        c.fill(out)
        if stock != .smooth, let image = Self.tiles[stock] {
            c.draw(image, in: CGRect(x: 0, y: 0, width: 24, height: 24), byTiling: true)
        }
        guard pattern != .plain else { return }
        let step = max(2, min(18, gap))
        guard max(size.width, size.height) / step < 50000, size.width * size.height / (step * step) < 500000 else {
            return
        }
        let color = Self.color(ink, alpha: strength / 100)
        c.setStrokeColor(color)
        c.setFillColor(color)
        c.setLineWidth(0.17)
        for y in stride(from: step / 2, to: size.height, by: step) {
            if pattern == .dots || pattern == .cross {
                for x in stride(from: step / 2, to: size.width, by: step) {
                    if kept.contains(CGPoint(x: x, y: y)) { continue }
                    if pattern == .dots {
                        c.fillEllipse(in: CGRect(x: x - 0.26, y: y - 0.26, width: 0.52, height: 0.52))
                    } else {
                        c.move(to: CGPoint(x: x - 0.6, y: y))
                        c.addLine(to: CGPoint(x: x + 0.6, y: y))
                        c.move(to: CGPoint(x: x, y: y - 0.6))
                        c.addLine(to: CGPoint(x: x, y: y + 0.6))
                    }
                }
            } else {
                c.move(to: CGPoint(x: 0, y: y))
                c.addLine(to: CGPoint(x: size.width, y: y))
            }
        }
        if pattern == .squares {
            for x in stride(from: step / 2, to: size.width, by: step) {
                c.move(to: CGPoint(x: x, y: 0))
                c.addLine(to: CGPoint(x: x, y: size.height))
            }
        }
        c.strokePath()
    }

    func layer(_ pages: [(PageSpec, Margins)], _ folder: RevisionFolder) throws -> [String: Any] {
        guard active, pages.contains(where: { $0.1.expands }) else { return [:] }
        let target = folder.url.appendingPathComponent("paper.pdf")
        guard let c = CGContext(target as CFURL, mediaBox: nil, nil) else { throw Problem("无法创建纸张图层") }
        var indices = [Int]()
        for (i, item) in pages.enumerated() {
            try Task.checkCancellation()
            let (p, m) = item
            let size = CGSize(width: p.width + m.left + m.right, height: p.height + m.top + m.bottom)
            guard
                !m.expands || pattern == .plain
                    || (max(size.width, size.height) / gap < 50000
                        && size.width * size.height / (gap * gap) < 500000)
            else {
                throw Problem("第 \(i+1) 页过大，请增大纸张间距")
            }
            var bounds = CGRect(x: 0, y: 0, width: size.width / p.mm, height: size.height / p.mm)
            c.beginPDFPage(
                [kCGPDFContextMediaBox: Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)] as CFDictionary)
            if m.expands {
                indices.append(i + 1)
                c.translateBy(x: 0, y: bounds.height)
                c.scaleBy(x: 1 / p.mm, y: -1 / p.mm)
                draw(c, size: size, original: CGRect(x: m.left, y: m.top, width: p.width, height: p.height))
            }
            c.endPDFPage()
        }
        c.closePDF()
        return ["overlay": target.path, "overlayPages": indices]
    }
}
extension Margins {
    var expands: Bool { max(left, right, top, bottom) > 0 }
}
