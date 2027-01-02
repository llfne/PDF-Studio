import Foundation
import CoreGraphics

// Equivalent to the desktop paper renderer (Sources/NotePaper.swift), but
// MobileStudio persists the original 2.0 enum values in users' project files.

enum MobilePattern: String, Codable, CaseIterable {
    case plain = "空白"
    case dots = "点阵"
    case squares = "方格"
    case lines = "横线"
    case cross = "十字"
    case cornell = "康奈尔"
    case tian = "田字格"
    case mi = "米字格"
    case english = "英语四线"
    case music = "五线谱"
    case iso = "等距三角"
    case engineering = "工程方格"
    case mixed = "大小方格"
}
enum MobileStock: String, Codable, CaseIterable {
    case white = "素白"
    case cotton = "棉纸"
    case kraft = "牛皮纸"
    case grain = "皮纹纸"
    case linen = "亚麻"
    case blue = "雾蓝"
    case offset = "道林纸"
    case cream = "米黄"
    case recycled = "再生纸"
    case rice = "宣纸"
    case watercolor = "水彩纸"
    case parchment = "羊皮纸"
    case matte = "磨砂纸"
    case aged = "复古纸"
    var label: String {
        switch self {
        case .white: return "素纸"
        case .cream: return "米黄纸"
        case .blue: return "霜蓝"
        default: return rawValue
        }
    }

    var tint: Int {
        switch self {
        case .white: return 0xffffff
        case .cotton: return 0xfff9e9
        case .kraft: return 0xdfbb86
        case .grain: return 0xe5c6a8
        case .linen: return 0xe2e8d9
        case .blue: return 0xe4f2fb
        case .offset: return 0xf8f6ee
        case .cream: return 0xfff7e2
        case .recycled: return 0xded8ce
        case .rice: return 0xfbfaf3
        case .watercolor: return 0xf7f7f1
        case .parchment: return 0xf5d7a6
        case .matte: return 0xe7e9ee
        case .aged: return 0xe7ca92
        }
    }
}
struct NotePaper: Codable, Equatable {
    var pattern: MobilePattern = .plain
    var gap: Double = 6
    var stock: MobileStock = .white
    var base: Int?
    var ink: Int?
    var strength: Double?
    var background: Int { base ?? stock.tint }
    var lineColor: Int { ink ?? 0x587786 }
    var horizontalGap, stroke, diameter, inset: Double?
    var texture: Double? = 100
    var major: Int?
    var zones: [NotePaper]?
    var useZones: Bool?
    // A zone is a leaf, ordered left / top / right / bottom. Keep inactive
    // zones while in single-style mode, so toggling back preserves edits.
    mutating func divide(_ enabled: Bool) {
        if enabled && zones == nil { zones = Array(repeating: single, count: 4) }
        useZones = enabled
    }

    var divided: Bool { useZones == true && zones?.count == 4 }
    var single: NotePaper {
        var n = self
        n.zones = nil
        n.useZones = nil
        return n
    }
    var active: Bool {
        divided
            ? zones!.contains(where: \.active)
            : (pattern != .plain || stock != .white || background != 0xffffff)
    }
    func validate() throws {
        guard (2...18).contains(gap), (2...18).contains(horizontalGap ?? gap),
            (0.03...1).contains(stroke ?? 0.17), (0.1...2).contains(diameter ?? 0.52),
            (0...100).contains(texture ?? 100), (0...100).contains(strength ?? 55), (0...50).contains(inset ?? 0),
            (2...12).contains(major ?? 5), (0...0xffffff).contains(background), (0...0xffffff).contains(lineColor)
        else { throw Problem("纸张参数超出范围") }
        if useZones == true && zones == nil { throw Problem("缺少四边的分区纸样") }
        if let zones {
            guard zones.count == 4, zones.allSatisfy({ $0.zones == nil }) else { throw Problem("分区纸样损坏") }
            for n in zones { try n.validate() }
        }
    }
    func drawable(_ size: CGSize) -> Bool {
        if divided { return zones!.allSatisfy { $0.drawable(size) } }
        let step = min(gap, horizontalGap ?? gap)
        return pattern == .plain
            || (max(size.width, size.height) / step < 50000 && size.width * size.height / (step * step) < 500000)
    }
    static func color(_ hex: Int, alpha: Double = 1) -> CGColor {
        CGColor(
            srgbRed: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255, alpha: alpha)
    }
    // Seeded, seamless grain. The base colour remains independent of the relief.
    private static let tiles: [MobileStock: CGImage] = {
        var result = [MobileStock: CGImage]()
        let n = 180
        for paper in MobileStock.allCases where paper != .white {
            var seed: UInt32 = 7531
            func noise() -> Double {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                return Double(seed >> 16) / 65535 - 0.5
            }
            let sites = (0..<100).map { _ in ((noise() + 0.5) * 18, (noise() + 0.5) * 18) }
            var bytes = [UInt8]()
            bytes.reserveCapacity(n * n * 4)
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
                    case .blue: value *= 0.45
                    case .offset: value *= 0.7
                    case .cream: value += 0.012 * cos(50 * b)
                    case .recycled: value += noise() > 0.48 ? -0.23 : 0
                    case .rice: value += 0.019 * sin(a * 23 + cos(3 * b) * 6)
                    case .watercolor: value += 0.042 * sin(a * 15 + cos(b * 16)) * sin(b * 14 + sin(a * 7))
                    case .parchment: value += 0.05 * cos(a + cos(b * 2)) * sin(b * 2 + sin(a * 4))
                    case .matte: value *= 1.45
                    case .aged: value += 0.07 * sin(a * 2 + cos(b)) * cos(b + cos(a)) + noise() * 0.03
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
    func draw(_ c: CGContext, size: CGSize, original: CGRect) throws {
        let out = CGRect(origin: .zero, size: size)
        let kept = original.intersection(out)
        guard active, kept != out, size.width > 0, size.height > 0 else { return }
        c.saveGState()
        defer { c.restoreGState() }
        if divided, !kept.isNull, let zones {
            let rects = [
                CGRect(x: 0, y: kept.minY, width: kept.minX, height: kept.height),
                CGRect(x: 0, y: 0, width: size.width, height: kept.minY),
                CGRect(x: kept.maxX, y: kept.minY, width: size.width - kept.maxX, height: kept.height),
                CGRect(x: 0, y: kept.maxY, width: size.width, height: size.height - kept.maxY),
            ]
            for (i, r) in rects.enumerated() where r.width > 0 && r.height > 0 {
                c.saveGState()
                c.clip(to: r)
                c.translateBy(x: r.minX, y: r.minY)
                let padding = zones[i].inset ?? 0
                var avoid = kept.offsetBy(dx: -r.minX, dy: -r.minY)
                if i % 2 == 1 {
                    avoid.origin.x = 0
                    avoid.size.width = r.width
                }
                try zones[i].draw(c, size: r.size, original: padding > 0 ? avoid : .null)
                c.restoreGState()
            }
            return
        }
        c.addRect(out)
        if !kept.isNull { c.addRect(kept) }
        c.clip(using: .evenOdd)
        c.setFillColor(Self.color(background))
        c.fill(out)
        c.saveGState()
        c.setAlpha((texture ?? 100) / 100)
        if stock != .white, texture != 0, let tile = Self.tiles[stock] {
            c.draw(tile, in: CGRect(x: 0, y: 0, width: 24, height: 24), byTiling: true)
        }
        c.restoreGState()
        guard pattern != .plain, drawable(size) else { return }
        if let space = inset, space > 0, !original.isNull {
            c.addRect(out)
            c.addRect(original.insetBy(dx: -space, dy: -space))
            c.clip(using: .evenOdd)
        }
        let dx = horizontalGap ?? gap
        let dy = gap
        let w = size.width
        let h = size.height
        let lw = stroke ?? 0.17
        let col = Self.color(lineColor, alpha: (strength ?? 55) / 100)
        c.setStrokeColor(col)
        c.setFillColor(col)
        c.setLineWidth(lw)
        func line(_ x: Double, _ y: Double, _ u: Double, _ v: Double) {
            c.move(to: CGPoint(x: x, y: y))
            c.addLine(to: CGPoint(x: u, y: v))
        }
        let xs = stride(from: dx / 2, to: w, by: dx)
        let ys = stride(from: dy / 2, to: h, by: dy)
        switch pattern {
        case .dots, .cross:
            let d = diameter ?? 0.52
            for y in ys {
                try Task.checkCancellation()
                for x in xs where !kept.contains(CGPoint(x: x, y: y)) {
                    if pattern == .dots {
                        c.fillEllipse(in: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d))
                    } else {
                        line(x - 0.6, y, x + 0.6, y)
                        line(x, y - 0.6, x, y + 0.6)
                    }
                }
                c.strokePath()
            }
        case .cornell:
            let regions =
                kept.isNull
                ? [out]
                : [
                    CGRect(x: 0, y: kept.minY, width: kept.minX, height: kept.height),
                    CGRect(x: kept.maxX, y: kept.minY, width: w - kept.maxX, height: kept.height),
                    CGRect(x: 0, y: 0, width: w, height: kept.minY),
                    CGRect(x: 0, y: kept.maxY, width: w, height: h - kept.maxY),
                ]
            for r in regions where r.width > 0 && r.height > 0 {
                let x = r.minX + r.width * 0.28
                let y = r.minY + r.height * 0.8
                line(x, r.minY, x, y)
                line(r.minX, y, r.maxX, y)
                c.strokePath()
                c.saveGState()
                c.setAlpha(0.5)
                for yy in stride(from: r.minY + dy, to: y, by: dy) { line(x, yy, r.maxX, yy) }
                c.strokePath()
                c.restoreGState()
            }
        case .english, .music:
            let n = pattern == .music ? 5 : 4
            for y in stride(from: dy / 2, to: h, by: dy * Double(n + 2)) {
                for j in 0..<n {
                    let v = y + Double(j) * dy
                    line(0, v, w, v)
                }
            }
        case .iso:
            let rise = dx * sqrt(3.0) / 2
            let offset = h / sqrt(3.0)
            for y in stride(from: 0.0, to: h, by: rise) { line(0, y, w, y) }
            for x in stride(from: -ceil(offset / dx) * dx, to: w + offset, by: dx) {
                line(x, 0, x - offset, h)
                line(x, 0, x + offset, h)
            }
        case .tian, .mi:
            for x in stride(from: 0.0, to: w, by: dx) { line(x, 0, x, h) }
            for y in stride(from: 0.0, to: h, by: dy) { line(0, y, w, y) }
            c.strokePath()
            c.setLineDash(phase: 0, lengths: [0.6, 0.6])
            c.setAlpha(0.55)
            for x in xs { line(x, 0, x, h) }
            for y in ys { line(0, y, w, y) }
            if pattern == .mi {
                for y in stride(from: 0.0, to: h, by: dy) {
                    try Task.checkCancellation()
                    for x in stride(from: 0.0, to: w, by: dx) {
                        line(x, y, x + dx, y + dy)
                        line(x + dx, y, x, y + dy)
                    }
                    c.strokePath()
                }
            }
        case .mixed, .engineering:
            let n = major ?? (pattern == .mixed ? 2 : 5)
            for pass in 0...1 {
                c.setLineWidth(pass == 1 ? lw * 1.6 : lw * 0.7)
                c.setAlpha(pass == 1 ? 1 : 0.5)
                for (i, x) in xs.enumerated() where (i % n == 0) == (pass == 1) { line(x, 0, x, h) }
                for (i, y) in ys.enumerated() where (i % n == 0) == (pass == 1) { line(0, y, w, y) }
                c.strokePath()
            }
        default:
            for y in ys { line(0, y, w, y) }
            if pattern == .squares { for x in xs { line(x, 0, x, h) } }
        }
        c.strokePath()
    }
}

// Legacy 2.0 documents stored flat colors, without a separate base swatch or
// relief. Migrate them explicitly rather than changing their look on reopen.
extension NotePaper {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pattern = try c.decode(MobilePattern.self, forKey: .pattern)
        gap = try c.decode(Double.self, forKey: .gap)
        stock = try c.decode(MobileStock.self, forKey: .stock)
        base = try c.decodeIfPresent(Int.self, forKey: .base)
        ink = try c.decodeIfPresent(Int.self, forKey: .ink)
        strength = try c.decodeIfPresent(Double.self, forKey: .strength)
        horizontalGap = try c.decodeIfPresent(Double.self, forKey: .horizontalGap)
        stroke = try c.decodeIfPresent(Double.self, forKey: .stroke)
        diameter = try c.decodeIfPresent(Double.self, forKey: .diameter)
        inset = try c.decodeIfPresent(Double.self, forKey: .inset)
        major = try c.decodeIfPresent(Int.self, forKey: .major)
        texture = try c.decodeIfPresent(Double.self, forKey: .texture)
        zones = try c.decodeIfPresent([NotePaper].self, forKey: .zones)
        useZones = try c.decodeIfPresent(Bool.self, forKey: .useZones)
        if texture == nil {
            texture = 0
            if stock == .blue { base = 0xeaf4ff }
            if stock == .kraft { base = 0xe7c596 }
            ink = 0x40638c
            strength = pattern == .dots ? 62 : 42
        }
        try validate()
    }
}
