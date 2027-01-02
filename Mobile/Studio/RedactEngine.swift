import UIKit

enum RedactEngine {
    // Zero-based page index, rectangles in the final page's top-left coordinate
    // system, normalized to the displayed page (including margins and rotation).
    typealias Marks = [Int: [CGRect]]

    static func selection(from start: CGPoint, to end: CGPoint, in size: CGSize) -> CGRect? {
        guard size.width > 0, size.height > 0 else { return nil }
        let raw = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
        let rect = raw.standardized.intersection(CGRect(origin: .zero, size: size))
        guard !rect.isNull, rect.width >= 2, rect.height >= 2 else { return nil }
        return CGRect(x: rect.minX / size.width, y: rect.minY / size.height,
                      width: rect.width / size.width, height: rect.height / size.height)
    }

    static func export(_ pages: [MobilePage], recipe: Recipe, marks: Marks, to url: URL,
                       progress: (Int) -> Void = { _ in }) throws {
        try Task.checkCancellation()
        guard marks.values.contains(where: { !$0.isEmpty }) else { throw Problem("请先框选需要涂销的内容") }
        for (index, rects) in marks {
            guard pages.indices.contains(index), rects.allSatisfy({
                $0.origin.x >= 0 && $0.origin.y >= 0 && $0.size.width > 0 && $0.size.height > 0 &&
                $0.maxX <= 1.0000000001 && $0.maxY <= 1.0000000001
            }) else { throw Problem("涂销区域无效，请重新框选") }
        }

        let fm = FileManager.default
        guard url.isFileURL, !fm.fileExists(atPath: url.path) else { throw Problem("请另存为新文件") }
        let temp = url.deletingLastPathComponent().appendingPathComponent(".redact-\(UUID()).pdf")
        defer { try? fm.removeItem(at: temp) }
        // Never reference the source PDF in the new file. Only opaque image
        // segments, including those for unmarked pages, enter the final merge.
        let batch = try PDFBatch(output: temp, pages: pages, selected: Array(pages.indices))
        for (index, page) in pages.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let size = try MobileEngine.size(page, recipe: recipe, index: index)
                let image = try raster(page, recipe: recipe, index: index, size: size, marks: marks[index] ?? [])
                let box = CGRect(origin: .zero, size: size)
                try batch.draw(box: box) { pdf in pdf.draw(image, in: box) }
            }
            progress(index + 1)
        }
        try Task.checkCancellation()
        try batch.finish(to: temp, marks: Array(repeating: "", count: pages.count))
        guard let output = CGPDFDocument(temp as CFURL), output.numberOfPages == pages.count else {
            throw Problem("涂销副本页数校验失败，请检查存储空间")
        }
        for number in 1...pages.count {
            try Task.checkCancellation()
            guard let page = output.page(at: number), isImageOnly(page) else {
                throw Problem("第 \(number) 页未通过图像校验，已取消生成")
            }
        }
        try fm.moveItem(at: temp, to: url)
    }

    // The PDF writer sees only a flattened opaque bitmap. Even pages without
    // marks take this path, so shared PDF objects cannot reintroduce content.
    static func raster(_ page: MobilePage, recipe: Recipe, index: Int, size: CGSize, marks: [CGRect],
                       maxPixel: CGFloat = 4096) throws -> CGImage {
        try Task.checkCancellation()
        let scale = min(3, maxPixel / max(size.width, size.height))
        let width = ceil(size.width * scale), height = ceil(size.height * scale)
        guard let ctx = CGContext(data: nil, width: Int(width), height: Int(height),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw Problem("内存不足，无法生成图像")
        }
        ctx.saveGState()
        ctx.scaleBy(x: width / size.width, y: height / size.height)
        try MobileEngine.drawForTools(page, recipe: recipe, index: index, in: ctx)
        ctx.restoreGState()
        ctx.setShouldAntialias(false)
        ctx.setFillColor(gray: 0, alpha: 1)
        for rect in marks {
            let pixels = CGRect(x: rect.minX * width, y: (1 - rect.maxY) * height,
                                width: rect.width * width, height: rect.height * height)
            // Round outwards and cover edge antialiasing before PDF encoding.
            ctx.fill(pixels.integral.insetBy(dx: -2, dy: -2))
        }
        guard let image = ctx.makeImage() else { throw Problem("无法生成图像") }
        return image
    }

    private static func isImageOnly(_ page: CGPDFPage) -> Bool {
        var resources: CGPDFDictionaryRef?
        var objects: CGPDFDictionaryRef?
        var extra: CGPDFObjectRef?
        guard let dict = page.dictionary, !CGPDFDictionaryGetObject(dict, "Annots", &extra),
              CGPDFDictionaryGetDictionary(dict, "Resources", &resources), let resources,
              !CGPDFDictionaryGetObject(resources, "Font", &extra),
              CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects,
              CGPDFDictionaryGetCount(objects) == 1 else { return false }
        var found = false
        CGPDFDictionaryApplyBlock(objects, { key, _, _ in
            var stream: CGPDFStreamRef?
            var type: UnsafePointer<CChar>?
            if CGPDFDictionaryGetStream(objects, key, &stream), let stream,
               let info = CGPDFStreamGetDictionary(stream),
               CGPDFDictionaryGetName(info, "Subtype", &type), let type {
                found = String(cString: type) == "Image"
            }
            return false
        }, nil)
        return found
    }
}
