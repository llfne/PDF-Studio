import CoreText
import Foundation
import ImageIO
import UIKit
import Vision

struct ToolsOptions {
    enum Layout: String, CaseIterable {
        case original = "保留尺寸"
        case single = "统一 A4"
        case two = "2 合 1"
        case four = "4 合 1"
        case six = "6 合 1"
        case nine = "9 合 1"
        case booklet = "小册子"

        var grid: (cols: Int, rows: Int) {
            switch self {
            case .original, .single: return (1, 1)
            case .two, .booklet: return (2, 1)
            case .four: return (2, 2)
            case .six: return (3, 2)
            case .nine: return (3, 3)
            }
        }

        func sheets(_ indices: [Int]) -> [[Int?]] {
            if self == .booklet {
                let padded = ((indices.count + 3) / 4) * 4
                func source(_ index: Int) -> Int? { indices.indices.contains(index) ? indices[index] : nil }
                // Left-bound, print both sides turning on the short edge.
                return stride(from: 0, to: padded / 2, by: 2).flatMap { i in
                    [[source(padded - 1 - i), source(i)], [source(i + 1), source(padded - 2 - i)]]
                }
            }
            let count = grid.cols * grid.rows
            return stride(from: 0, to: indices.count, by: count).map { start in
                indices[start..<min(start + count, indices.count)].map(Optional.some)
            }
        }
    }

    enum Compression: String, CaseIterable {
        case off = "关闭"
        case high = "清晰"
        case medium = "均衡"
        case small = "精简"

        var settings: (longEdge: CGFloat, quality: CGFloat) {
            switch self {
            case .off: return (0, 0)
            case .high: return (3000, 0.86)
            case .medium: return (2000, 0.72)
            case .small: return (1300, 0.53)
            }
        }
    }

    var range = ""
    var layout = Layout.original
    var compression = Compression.off
    var grayscale = false
    var includeTextPages = false
    var ocr = false
    var watermark = ""
    var opacity = 0.18
    var header = ""
    var numbers = false
    var firstNumber = 1

    func selection(_ count: Int) throws -> [Int] {
        guard count > 0 else { throw Problem("请先导入文稿") }
        let expression = range.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expression.isEmpty else { return Array(0..<count) }
        let selector = try Recipe(scope: .range, range: expression).compile()
        guard selector.selection.allSatisfy({ $0.upperBound <= count }) else {
            throw Problem("页码超出 1 到 \(count) 页的范围")
        }
        return (0..<count).filter { selector.matches($0 + 1) }
    }

    var mark: String { watermark.trimmingCharacters(in: .whitespacesAndNewlines) }
    var heading: String { header.trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct ToolsSummary {
    var sheets = 0
    var compressed = 0
    var existing = 0
    var recognized = 0
    var empty = 0
}

enum ToolsEngine {
    typealias Progress = (Double) -> Void

    // Use the editor's point-space drawing path directly. No rasterization unless
    // the user chose JPEG compression for this particular input page.
    static func process(
        _ pages: [MobilePage], recipe: Recipe, options: ToolsOptions, to url: URL,
        forceStream: Bool = false, progress: Progress = { _ in }
    ) throws -> ToolsSummary {
        let indices = try options.selection(pages.count)
        let sheets = options.layout.sheets(indices)
        guard options.heading.count <= 120, options.mark.count <= 80,
              (0.05...0.60).contains(options.opacity), (1...9999).contains(options.firstNumber)
        else { throw Problem("请将水印控制在 80 字内，页眉控制在 120 字内，并检查页码与透明度") }
        let fm = FileManager.default
        guard url.isFileURL, !fm.fileExists(atPath: url.path) else { throw Problem("文件已存在，请另存副本") }
        let batch = try PDFBatch(output: url, pages: pages, selected: indices, forceLarge: forceStream)
        let useForms = batch.large && Set(indices.map { pages[$0].sourceURL }).count <= 48
        let order = Dictionary(uniqueKeysWithValues: indices.enumerated().map { ($1, $0) })
        var plans = [[String: Any]]()
        var summary = ToolsSummary(sheets: sheets.count)
        var done = 0
        let renderWeight = useForms && options.compression == .off && !options.ocr ? 0.25 : 0.75
        for sheet in sheets {
            let box = CGRect(origin: .zero, size: try sheetSize(sheet, pages, recipe, options.layout))
            var layers = [[String: Any]]()
            try batch.draw(box: box) { context in
                if !useForms {
                    context.setFillColor(gray: 1, alpha: 1)
                    context.fill(box)
                }
                for (cell, index) in sheet.enumerated() {
                    guard let index else { continue }
                    try Task.checkCancellation()
                    try autoreleasepool {
                        let page = pages[index]
                        let size = try MobileEngine.size(page, recipe: recipe, index: index)
                        let target = slot(cell, in: box, layout: options.layout)
                        let scale = min(target.width / size.width, target.height / size.height)
                        let t = CGAffineTransform(translationX: target.midX - scale * size.width / 2,
                                                  y: target.midY - scale * size.height / 2).scaledBy(x: scale, y: scale)
                        context.saveGState()
                        defer { context.restoreGState() }
                        context.concatenate(t)
                        context.clip(to: CGRect(origin: .zero, size: size))
                        if let layer = try draw(page, size: size, index: index, recipe: recipe, options: options,
                                                in: context, summary: &summary, placement: useForms ? t : nil) {
                            layers.append(layer)
                        }
                        let position = order[index] ?? done
                        stamp(size, number: options.firstNumber + position, options: options, in: context)
                    }
                    done += 1
                    if done % max(1, indices.count / 100) == 0 {
                        progress(renderWeight * Double(done) / Double(indices.count))
                    }
                }
            }
            if useForms { plans.append(["layers": layers]) }
        }
        try Task.checkCancellation()
        let marks = sheets.map { sheet in
            sheet.compactMap { $0 }.compactMap { pages[$0].bookmark }.joined(separator: " · ")
        }
        try batch.finish(to: url, marks: marks, backgrounds: plans) { value in
            progress(renderWeight + (1 - renderWeight) * value)
        }
        return summary
    }

    private static func sheetSize(
        _ sheet: [Int?], _ pages: [MobilePage], _ recipe: Recipe, _ layout: ToolsOptions.Layout
    ) throws -> CGSize {
        if layout == .original, let index = sheet.first ?? nil {
            return try MobileEngine.size(pages[index], recipe: recipe, index: index)
        }
        let mm = 72.0 / 25.4
        return layout.grid.cols > layout.grid.rows
            ? CGSize(width: 297 * mm, height: 210 * mm) : CGSize(width: 210 * mm, height: 297 * mm)
    }

    private static func slot(_ cell: Int, in box: CGRect, layout: ToolsOptions.Layout) -> CGRect {
        guard layout != .original else { return box }
        let grid = layout.grid
        let width = box.width / CGFloat(grid.cols), height = box.height / CGFloat(grid.rows)
        let x = CGFloat(cell % grid.cols) * width, y = CGFloat(grid.rows - 1 - cell / grid.cols) * height
        return CGRect(x: x, y: y, width: width, height: height).insetBy(dx: 12, dy: 12)
    }

    private static func draw(
        _ page: MobilePage, size: CGSize, index: Int, recipe: Recipe, options: ToolsOptions,
        in context: CGContext, summary: inout ToolsSummary, placement: CGAffineTransform?
    ) throws -> [String: Any]? {
        var layer: [String: Any]?
        let process = options.compression != .off || options.ocr
        let hasText = process && !page.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let compress = options.compression != .off && (!hasText || options.includeTextPages)
        let recognize = options.ocr && (!hasText || compress)
        if hasText && !compress { summary.existing += 1 }
        let bounds = CGRect(origin: .zero, size: size)
        let settings = options.compression.settings
        var bitmap: CGImage?
        if compress || recognize {
            let edge = max(settings.longEdge, recognize ? 2400 : 0)
            bitmap = try MobileEngine.preview(page, recipe: recipe, index: index, maxPixel: edge).cgImage
            guard bitmap != nil else { throw Problem("无法生成第 \(index + 1) 页图像") }
        }
        if compress, let bitmap {
            let image = try jpeg(bitmap, compression: options.compression, gray: options.grayscale)
            context.draw(image, in: bounds)
            summary.compressed += 1
        } else {
            if let placement {
                layer = try MobileEngine.overlayForTools(page, recipe: recipe, index: index, in: context, placement: placement)
            }
            if layer == nil { try MobileEngine.drawForTools(page, recipe: recipe, index: index, in: context) }
        }
        if recognize, let bitmap {
            let request = VNRecognizeTextRequest()
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.recognitionLevel = .accurate
            try VNImageRequestHandler(cgImage: bitmap).perform([request])
            try Task.checkCancellation()
            var found = false
            for observation in request.results ?? [] {
                guard let text = observation.topCandidates(1).first?.string, !text.isEmpty else { continue }
                let frame = observation.boundingBox.applying(CGAffineTransform(scaleX: size.width, y: size.height))
                drawText(text, in: frame, color: nil, context: context)
                found = true
            }
            if found { summary.recognized += 1 } else { summary.empty += 1 }
        }
        return layer
    }

    private static func jpeg(
        _ source: CGImage, compression: ToolsOptions.Compression, gray: Bool
    ) throws -> CGImage {
        let (cap, quality) = compression.settings
        let ratio = min(1, cap / CGFloat(max(source.width, source.height)))
        let width = max(1, Int((CGFloat(source.width) * ratio).rounded()))
        let height = max(1, Int((CGFloat(source.height) * ratio).rounded()))
        let space = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
        let alpha: CGImageAlphaInfo = gray ? .none : .noneSkipLast
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: alpha.rawValue
        ) else { throw Problem("内存不足，请降低压缩清晰度") }
        ctx.interpolationQuality = .high
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = NSMutableData()
        guard let pixels = ctx.makeImage(),
              let encoder = CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil)
        else { throw Problem("无法创建压缩图像") }
        CGImageDestinationAddImage(encoder, pixels, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(encoder),
              let data = CGDataProvider(data: bytes),
              let image = CGImage(
                jpegDataProviderSource: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw Problem("无法完成 JPEG 压缩") }
        return image
    }

    private static func stamp(_ size: CGSize, number: Int, options: ToolsOptions, in context: CGContext) {
        let width = size.width, height = size.height
        let short = min(width, height)
        let textHeight = min(short * 0.035, 16)
        let inset = min(short * 0.02, 12)
        let color = CGColor(gray: 0.22, alpha: 1)
        if !options.mark.isEmpty {
            context.saveGState()
            context.translateBy(x: width / 2, y: height / 2)
            context.rotate(by: atan2(height, width) * 0.6)
            let area = CGRect(x: -width * 0.38, y: -short * 0.07, width: width * 0.76, height: short * 0.14)
            drawText(options.mark, in: area, color: CGColor(gray: 0.24, alpha: options.opacity), context: context)
            context.restoreGState()
        }
        if !options.heading.isEmpty {
            let area = CGRect(x: width * 0.06, y: height - inset - textHeight, width: width * 0.88, height: textHeight)
            drawText(options.heading, in: area, color: color, context: context)
        }
        if options.numbers {
            let area = CGRect(x: width * 0.1, y: inset, width: width * 0.8, height: textHeight)
            drawText("第 \(number) 页", in: area, color: color, context: context)
        }
    }

    // Vision normalized rectangles and the PDF drawing context share a lower-left
    // origin. Scale the invisible text to its recognition box so selection aligns.
    private static func drawText(_ text: String, in box: CGRect, color: CGColor?, context: CGContext) {
        let text = NSAttributedString(string: text, attributes: [
            .init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 14, nil),
            .init(kCTForegroundColorFromContextAttributeName as String): true,
        ])
        let line = CTLineCreateWithAttributedString(text)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        let height = ascent + descent
        guard width > 0, height > 0, box.width > 0, box.height > 0 else { return }
        let sx = box.width / width, sy = box.height / height
        let x = color == nil ? sx : min(sx, sy), y = color == nil ? sy : min(sx, sy)
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: box.midX - width * x / 2, y: box.midY + (descent - ascent) * y / 2)
        context.scaleBy(x: x, y: y)
        context.textMatrix = .identity
        context.textPosition = .zero
        if let color {
            context.setTextDrawingMode(.fill)
            context.setFillColor(color)
        } else {
            context.setTextDrawingMode(.invisible)
        }
        CTLineDraw(line, context)
    }
}
