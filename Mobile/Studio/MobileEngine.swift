import Foundation
import ImageIO
import PDFKit
import PencilKit
import UIKit

enum MobilePattern: String, Codable, CaseIterable {
    case plain = "空白"
    case dots = "点阵"
    case squares = "方格"
    case lines = "横线"
    case cross = "十字"
}

enum MobileStock: String, Codable, CaseIterable {
    case white = "素白"
    case cream = "米黄"
    case blue = "雾蓝"
    case kraft = "牛皮纸"

    var rgb: Int {
        switch self {
        case .white: return 0xffffff
        case .cream: return 0xfff7e2
        case .blue: return 0xeaf4ff
        case .kraft: return 0xe7c596
        }
    }
}

struct NotePaper: Codable, Equatable {
    var pattern: MobilePattern = .plain
    var gap: Double = 6
    var stock: MobileStock = .white

    func validate() throws {
        guard (2...18).contains(gap) else { throw Problem("纸样间距应在 2 到 18 毫米之间") }
    }
}

// Copies of a page share only the input, never the editable ink or rotation.
// PDFKit lazily accesses its file, so searches, exports and previews serialize
// reads of the same document. Separate imports can render concurrently.
private final class MobileInput {
    let url: URL
    private let document: PDFDocument?
    private let lock = NSLock()

    init(url: URL, document: PDFDocument? = nil) {
        self.url = url
        self.document = document
    }

    func withPage<T>(_ number: Int, _ read: (PDFPage?) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return read(document?.page(at: number - 1))
    }

    var isImage: Bool { document == nil }
}

struct MobilePage: Identifiable {
    var id = UUID()
    var name: String
    var number: Int
    var rotation = 0
    var ink: Data?
    fileprivate let source: MobileInput
    fileprivate let spec: PageSpec
    var sourceURL: URL { source.url }

    var text: String {
        source.withPage(number) { page in
            guard let page else { return "" }
            return page.selection(for: page.bounds(for: .cropBox))?.string ?? ""
        }
    }
}

enum MobileEngine {
    private static let pointsPerMM = 72.0 / 25.4

    static func importFile(_ url: URL) throws -> [MobilePage] {
        try Task.checkCancellation()
        let name = url.deletingPathExtension().lastPathComponent
        guard url.isFileURL, (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true else {
            throw Problem("请选择本地 PDF 或图片文件")
        }
        if let image = CGImageSourceCreateWithURL(url as CFURL, nil),
            CGImageSourceGetType(image) as String? != "com.adobe.pdf",
            let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int, min(width, height) > 0
        {
            let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
            let ratio = orientation >= 5 ? Double(width) / Double(height) : Double(height) / Double(width)
            let w = min(210 * pointsPerMM, 14400 / ratio)
            let spec = PageSpec(x: 0, y: 0, w: w, h: w * ratio, rotation: 0, unit: 1)
            let input = MobileInput(url: url)
            return [MobilePage(name: name, number: 1, source: input, spec: spec)]
        }
        guard let doc = PDFDocument(url: url) else { throw Problem("无法读取「\(name)」，请选择 PDF 或图片") }
        guard !doc.isEncrypted, !doc.isLocked else { throw Problem("「\(name)」已加密，请先在原应用中另存未加密副本") }
        guard doc.pageCount > 0 else { throw Problem("「\(name)」没有可用页面") }
        let input = MobileInput(url: url, document: doc)
        return try (0..<doc.pageCount).map { i in
            try Task.checkCancellation()
            return try autoreleasepool {
                guard let page = doc.page(at: i) else { throw Problem("无法读取「\(name)」第 \(i+1) 页") }
                let box = page.bounds(for: .cropBox)
                var unit: CGPDFReal = 1
                if let dictionary = page.pageRef?.dictionary {
                    CGPDFDictionaryGetNumber(dictionary, "UserUnit", &unit)
                }
                guard !box.isNull, !box.isInfinite, !box.isEmpty, unit.isFinite, unit > 0, page.rotation % 90 == 0
                else {
                    throw Problem("「\(name)」第 \(i+1) 页的尺寸或旋转角度无效")
                }
                let spec = PageSpec(
                    x: box.minX, y: box.minY, w: box.width, h: box.height, rotation: page.rotation, unit: unit)
                return MobilePage(name: name, number: i + 1, source: input, spec: spec)
            }
        }
    }

    static func size(_ page: MobilePage, recipe: Recipe, index: Int) throws -> CGSize {
        try Layout(page, recipe.compile(), index).bounds.size
    }

    static func preview(_ page: MobilePage, recipe: Recipe, index: Int, maxPixel: CGFloat) throws -> UIImage {
        try Task.checkCancellation()
        let layout = try Layout(page, recipe.compile(), index)
        guard maxPixel.isFinite, maxPixel > 0 else { throw Problem("预览尺寸无效") }
        let longest = min(4096, ceil(maxPixel))
        let scale = longest / max(layout.bounds.width, layout.bounds.height)
        let w = Int(ceil(layout.bounds.width * scale))
        let h = Int(ceil(layout.bounds.height * scale))
        guard
            let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Problem("无法分配预览内存") }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        try layout.draw(page, in: ctx, previewScale: scale)
        guard let image = ctx.makeImage() else { throw Problem("无法生成预览") }
        return UIImage(cgImage: image)
    }

    static func export(_ pages: [MobilePage], recipe: Recipe, indices: [Int], to url: URL) throws {
        guard !indices.isEmpty, indices.allSatisfy(pages.indices.contains) else { throw Problem("请选择有效的导出页码") }
        let fm = FileManager.default
        guard url.isFileURL, !fm.fileExists(atPath: url.path) else { throw Problem("目标文件已存在，请另存为新文件") }
        let rule = try recipe.compile()
        let temp = url.deletingLastPathComponent().appendingPathComponent(".studio-\(UUID()).pdf")
        defer { try? fm.removeItem(at: temp) }
        guard let ctx = CGContext(temp as CFURL, mediaBox: nil, nil) else { throw Problem("无法创建 PDF，请检查存储空间") }
        do {
            defer { ctx.closePDF() }
            for index in indices {
                try Task.checkCancellation()
                try autoreleasepool {
                    let layout = try Layout(pages[index], rule, index)
                    var box = layout.bounds
                    let media = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
                    ctx.beginPDFPage([kCGPDFContextMediaBox: media] as CFDictionary)
                    defer { ctx.endPDFPage() }
                    try layout.draw(pages[index], in: ctx, previewScale: nil)
                }
            }
        }
        guard let result = CGPDFDocument(temp as CFURL), result.numberOfPages == indices.count else {
            throw Problem("导出校验失败，请检查可用存储空间")
        }
        try Task.checkCancellation()
        try fm.moveItem(at: temp, to: url)
    }
}

extension MobileEngine {
    // Keep one Y-up layout in physical PDF points for both display and export.
    // PDFKit applies the input crop box and intrinsic rotation. Apply only the
    // extra clockwise turn chosen in the editor, without mutating PDFPage.
    private struct Layout {
        let bounds: CGRect
        let original: CGRect
        let note: NotePaper?
        let turn: Int

        init(_ page: MobilePage, _ rule: Rule, _ index: Int) throws {
            guard index >= 0, index < Int.max, page.rotation % 90 == 0 else { throw Problem("页码或旋转角度无效") }
            let spec = page.spec
            turn = (page.rotation % 360 + 360) % 360
            let display = PageSpec(
                x: spec.x, y: spec.y, w: spec.w, h: spec.h,
                rotation: (spec.rotation + turn) % 360, unit: spec.unit)
            if let message = rule.validate(display, index + 1) { throw Problem(message) }
            let edge = rule.margins(display, index + 1)
            let width = (display.width + edge.left + edge.right) * pointsPerMM
            let height = (display.height + edge.top + edge.bottom) * pointsPerMM
            guard width.isFinite, height.isFinite, min(width, height) > 0,
                max(width, height) <= 14400.0001
            else { throw Problem("第 \(index+1) 页尺寸超出 PDF 范围") }
            bounds = CGRect(x: 0, y: 0, width: width, height: height)
            original = CGRect(
                x: edge.left * pointsPerMM, y: edge.bottom * pointsPerMM,
                width: display.width * pointsPerMM, height: display.height * pointsPerMM)
            note = max(edge.left, edge.right, edge.top, edge.bottom) > 0 ? rule.note : nil
        }

        func draw(_ page: MobilePage, in ctx: CGContext, previewScale: CGFloat?) throws {
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.clip(to: bounds)
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(bounds)
            if let note { try drawPaper(note, in: ctx) }
            try drawSource(page, in: ctx, previewScale: previewScale)
            try Task.checkCancellation()
            if let ink = page.ink { try drawInk(ink, in: ctx, previewScale: previewScale) }
        }

        private func drawSource(_ page: MobilePage, in ctx: CGContext, previewScale: CGFloat?) throws {
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.clip(to: original)
            ctx.translateBy(x: original.midX, y: original.midY)
            ctx.rotate(by: -CGFloat(turn) * .pi / 180)
            let raw = CGSize(width: page.spec.width / page.spec.mm, height: page.spec.height / page.spec.mm)
            ctx.scaleBy(x: page.spec.unit, y: page.spec.unit)
            ctx.translateBy(x: -raw.width / 2, y: -raw.height / 2)
            if page.source.isImage {
                let longest = previewScale.map { min(4800, max(1, ceil($0 * max(raw.width, raw.height)))) } ?? 4800
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: Int(longest),
                ]
                guard let src = CGImageSourceCreateWithURL(page.source.url as CFURL, nil),
                    let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
                else { throw Problem("无法读取图片「\(page.name)」") }
                ctx.interpolationQuality = .high
                ctx.draw(image, in: CGRect(origin: .zero, size: raw))
            } else {
                let ok = page.source.withPage(page.number) { source in
                    guard let source else { return false }
                    source.displaysAnnotations = true
                    source.draw(with: .cropBox, to: ctx)
                    return true
                }
                guard ok else { throw Problem("无法绘制「\(page.name)」第 \(page.number) 页") }
            }
        }

        private func drawPaper(_ paper: NotePaper, in ctx: CGContext) throws {
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.addRect(bounds)
            ctx.addRect(original.intersection(bounds))
            ctx.clip(using: .evenOdd)
            let rgb = paper.stock.rgb
            ctx.setFillColor(
                red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
            ctx.fill(bounds)
            guard paper.pattern != .plain else { return }
            let step = CGFloat(paper.gap * pointsPerMM)
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.setStrokeColor(red: 0.25, green: 0.39, blue: 0.55, alpha: 0.42)
            ctx.setFillColor(red: 0.25, green: 0.39, blue: 0.55, alpha: 0.62)
            ctx.setLineWidth(0.48)
            let xs = stride(from: step / 2, to: bounds.width, by: step)
            let ys = stride(from: step / 2, to: bounds.height, by: step)
            if paper.pattern == .dots || paper.pattern == .cross {
                guard bounds.width / step * (bounds.height / step) < 250_000 else {
                    throw Problem("纸样过密，请增大间距")
                }
                for y in ys {
                    try Task.checkCancellation()
                    for x in xs {
                        if original.contains(CGPoint(x: x, y: bounds.height - y)) { continue }
                        if paper.pattern == .dots {
                            ctx.fillEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                        } else {
                            ctx.move(to: CGPoint(x: x - 1.75, y: y))
                            ctx.addLine(to: CGPoint(x: x + 1.75, y: y))
                            ctx.move(to: CGPoint(x: x, y: y - 1.75))
                            ctx.addLine(to: CGPoint(x: x, y: y + 1.75))
                        }
                    }
                    if paper.pattern == .cross { ctx.strokePath() }
                }
                return
            }
            for y in ys {
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: bounds.width, y: y))
            }
            if paper.pattern == .squares {
                for x in xs {
                    ctx.move(to: CGPoint(x: x, y: 0))
                    ctx.addLine(to: CGPoint(x: x, y: bounds.height))
                }
            }
            ctx.strokePath()
        }

        private func drawInk(_ data: Data, in ctx: CGContext, previewScale: CGFloat?) throws {
            let drawing = try PKDrawing(data: data)
            guard !drawing.strokes.isEmpty else { return }
            let rect = drawing.bounds.integral.intersection(bounds)
            guard !rect.isNull, !rect.isEmpty else { return }
            // Rasterize only the ink layer. PencilKit points start at the upper left.
            let scale = min(previewScale ?? 3, 4096 / max(rect.width, rect.height))
            guard let image = drawing.image(from: rect, scale: scale).cgImage else {
                throw Problem("无法绘制手写笔迹")
            }
            let target = CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
            ctx.draw(image, in: target)
        }
    }
}
