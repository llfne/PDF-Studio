import Foundation
import ImageIO
import PDFKit
import PencilKit
import UIKit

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
    var bookmark: String?
    fileprivate var canPlaceForm = false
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

    struct NeedsOwnerPassword: LocalizedError {
        var errorDescription: String? { "请使用 PDF 所有者密码打开文稿。" }
    }

    static func importFile(_ url: URL, ownerPassword: String? = nil, progress: (Double) -> Void = { _ in }) throws -> [MobilePage] {
        try Task.checkCancellation()
        let name = url.deletingPathExtension().lastPathComponent
        guard url.isFileURL, (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true else {
            throw Problem("请选择本地 PDF 或图片文件")
        }
        if let image = CGImageSourceCreateWithURL(url as CFURL, nil),
           let type = CGImageSourceGetType(image) as String?, type != "com.adobe.pdf"
        {
            // A scanner may put a whole document in one TIFF. Animated GIFs
            // and other photographic formats still represent a single page.
            let count = type == "public.tiff" ? CGImageSourceGetCount(image) : 1
            guard count > 0 else { throw Problem("「\(name)」没有可用图像") }
            let input = MobileInput(url: url)
            return try (0..<count).map { i in
                try Task.checkCancellation()
                if i % 64 == 0 || i == count - 1 { progress(Double(i+1) / Double(count)) }
                return try autoreleasepool {
                    guard let properties = CGImageSourceCopyPropertiesAtIndex(image, i, nil) as? [CFString: Any],
                          let width = properties[kCGImagePropertyPixelWidth] as? Int,
                          let height = properties[kCGImagePropertyPixelHeight] as? Int, min(width, height) > 0
                    else { throw Problem("无法读取图片「\(name)」第 \(i + 1) 页") }
                    let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
                    let ratio = (5...8).contains(orientation) ? Double(width) / Double(height) : Double(height) / Double(width)
                    let w = min(210 * pointsPerMM, 14400 / ratio)
                    let spec = PageSpec(x: 0, y: 0, w: w, h: w * ratio, rotation: 0, unit: 1)
                    return MobilePage(name: name, number: i + 1, source: input, spec: spec)
                }
            }
        }
        guard let doc = PDFDocument(url: url) else { throw Problem("无法读取「\(name)」，请选择 PDF 或图片") }
        if doc.isEncrypted || doc.isLocked {
            guard let ownerPassword else { throw NeedsOwnerPassword() }
            guard !ownerPassword.isEmpty, doc.unlock(withPassword: ownerPassword), doc.permissionsStatus == .owner
            else { throw Problem("需要正确的 PDF 权限密码，只有阅读权限的文件无法编辑。") }
        }
        guard doc.pageCount > 0 else { throw Problem("「\(name)」没有可用页面") }
        let input = MobileInput(url: url, document: doc)
        let titles = Delivery.titles(in: doc)
        let count = doc.pageCount
        return try (0..<count).map { i in
            try Task.checkCancellation()
            if i % 64 == 0 || i == count - 1 { progress(Double(i+1) / Double(count)) }
            return try autoreleasepool {
                guard let page = doc.page(at: i) else { throw Problem("无法读取「\(name)」第 \(i+1) 页") }
                let box = page.bounds(for: .cropBox)
                var unit: CGPDFReal = 1
                if let dictionary = page.pageRef?.dictionary {
                    CGPDFDictionaryGetNumber(dictionary, "UserUnit", &unit)
                }
                guard !box.isNull, !box.isInfinite, !box.isEmpty, unit.isFinite, unit > 0,
                      box.minX.isFinite, box.maxX.isFinite, box.minY.isFinite, box.maxY.isFinite,
                      page.rotation % 90 == 0
                else {
                    throw Problem("「\(name)」第 \(i+1) 页的尺寸或旋转角度无效")
                }
                let spec = PageSpec(
                    x: box.minX, y: box.minY, w: box.width, h: box.height, rotation: page.rotation % 360, unit: unit)
                var pageInfo = MobilePage(name: name, number: i + 1, bookmark: titles[i], source: input, spec: spec)
                if !doc.isEncrypted, let dictionary = page.pageRef?.dictionary {
                    var annotations: CGPDFObjectRef?
                    pageInfo.canPlaceForm = !CGPDFDictionaryGetObject(dictionary, "Annots", &annotations)
                }
                return pageInfo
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
        guard scale.isFinite else { throw Problem("预览比例无效") }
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

    static func export(_ pages: [MobilePage], recipe: Recipe, indices: [Int], to url: URL,
                       delivery: Delivery = Delivery(), forceStream: Bool = false,
                       progress: (Double) -> Void = { _ in }) throws {
        guard !indices.isEmpty, indices.allSatisfy(pages.indices.contains) else { throw Problem("请选择有效的导出页码") }
        guard url.isFileURL, !FileManager.default.fileExists(atPath: url.path) else { throw Problem("目标文件已存在，请另存为新文件") }
        try delivery.validate()
        let rule = try recipe.compile()
        let batch = try PDFBatch(output: url, pages: pages, selected: indices, forceLarge: forceStream)
        var plans = [[String: Any]]()
        let useForms = batch.large && Set(indices.map { pages[$0].sourceURL }).count <= 48
        let renderWeight = useForms ? 0.25 : 0.7
        for (n, i) in indices.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let page = pages[i]
                let layout = try Layout(page, rule, i)
                let background = useForms && page.canPlaceForm
                if useForms { plans.append(background ? layout.plan(page) : [:]) }
                try batch.draw(box: layout.bounds) { ctx in
                    try layout.draw(page, in: ctx, previewScale: nil, overlayOnly: background)
                }
            }
            if n % max(1, indices.count / 100) == 0 {
                progress(renderWeight * Double(n + 1) / Double(indices.count))
            }
        }
        try batch.finish(to: url, marks: indices.map { pages[$0].bookmark ?? "" },
                         options: delivery, backgrounds: plans) { value in
            progress(renderWeight + (1 - renderWeight) * value)
        }
    }
}

extension MobileEngine {
    static func drawForTools(_ page: MobilePage, recipe: Recipe, index: Int, in ctx: CGContext) throws {
        try Layout(page, recipe.compile(), index).draw(page, in: ctx, previewScale: nil)
    }

    static func overlayForTools(_ page: MobilePage, recipe: Recipe, index: Int, in ctx: CGContext,
                                placement: CGAffineTransform) throws -> [String: Any]? {
        guard page.canPlaceForm else { return nil }
        let layout = try Layout(page, recipe.compile(), index)
        try layout.draw(page, in: ctx, previewScale: nil, overlayOnly: true)
        return layout.plan(page, placement: placement)
    }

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
            if let note, !note.drawable(CGSize(width: width / pointsPerMM, height: height / pointsPerMM)) {
                throw Problem("第 \(index+1) 页纸样过密，请增大间距")
            }
        }

        func plan(_ page: MobilePage, placement: CGAffineTransform = .identity) -> [String: Any] {
            let s = page.spec
            // Match PDFKit's crop, clockwise intrinsic rotation and UserUnit,
            // then apply the editor rotation in the final paper coordinate space.
            let angle = CGFloat(turn + s.rotation) * .pi / 180
            let matrix = CGAffineTransform(translationX: original.midX, y: original.midY)
                .rotated(by: -angle).scaledBy(x: s.unit, y: s.unit)
                .translatedBy(x: -(s.x + s.w / 2), y: -(s.y + s.h / 2))
                .concatenating(placement)
            let region = original.intersection(bounds).applying(placement)
            let values: [CGFloat] = [region.minX, region.minY, region.width, region.height,
                                     matrix.a, matrix.b, matrix.c, matrix.d, matrix.tx, matrix.ty]
            return ["file": page.sourceURL.path, "page": page.number, "transform": values]
        }

        func draw(_ page: MobilePage, in ctx: CGContext, previewScale: CGFloat?, overlayOnly: Bool = false) throws {
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.clip(to: bounds)
            if !overlayOnly {
                ctx.setFillColor(gray: 1, alpha: 1)
                ctx.fill(bounds)
            }
            if let note { try drawPaper(note, in: ctx) }
            if !overlayOnly { try drawSource(page, in: ctx, previewScale: previewScale) }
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
                      let image = CGImageSourceCreateThumbnailAtIndex(src, page.number - 1, options as CFDictionary)
                else { throw Problem("无法读取图片「\(page.name)」第 \(page.number) 页") }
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
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: pointsPerMM, y: -pointsPerMM)
            let size = CGSize(width: bounds.width / pointsPerMM, height: bounds.height / pointsPerMM)
            let kept = CGRect(
                x: original.minX / pointsPerMM, y: (bounds.maxY - original.maxY) / pointsPerMM,
                width: original.width / pointsPerMM, height: original.height / pointsPerMM)
            try paper.draw(ctx, size: size, original: kept)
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
