import Foundation
import CoreGraphics

// Keep Quartz sessions short. Closing a segment releases image caches and
// prevents a single classic PDF xref from exceeding its ten-digit limit.
// qpdf assembles the segments using a binary xref stream with variable widths.
final class PDFBatch {
    private let directory: URL
    private var urls = [URL]()
    private var context: CGContext?
    private var segmentPages = 0
    private var pageCount = 0
    private let limit: Int
    let large: Bool

    init(output: URL, pages: [MobilePage], selected: [Int], forceLarge: Bool = false) throws {
        directory = output.deletingLastPathComponent()
        var sizes = [URL: Int64]()
        for i in selected {
            let path = pages[i].sourceURL
            if sizes[path] == nil { sizes[path] = StorageBudget.size(path) }
        }
        let bytes = sizes.values.reduce(0,+)
        large = forceLarge || bytes >= StorageBudget.large || selected.count >= 512
        limit = large ? max(24, (selected.count + 95) / 96) : 256
        if large { try StorageBudget.require(0, at: directory) }
    }

    func draw(box: CGRect, _ body: (CGContext) throws -> Void) throws {
        try Task.checkCancellation()
        if let last = urls.last, segmentPages >= limit ||
            (large && segmentPages % 4 == 0 && StorageBudget.size(last) > 256 * 1024 * 1024) {
            try close()
        }
        if context == nil {
            if large { try StorageBudget.require(0, at: directory) }
            let next = directory.appendingPathComponent(".batch-\(UUID()).pdf")
            urls.append(next)
            guard urls.count <= 160 else { throw Problem("当前输出过大，请分段处理。") }
            context = CGContext(next as CFURL, mediaBox: nil, nil)
        }
        guard let context else { throw Problem("无法创建 PDF，请检查存储空间。") }
        var box = box
        let media = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
        context.beginPDFPage([kCGPDFContextMediaBox: media] as CFDictionary)
        defer { context.endPDFPage() }
        try body(context)
        segmentPages += 1
        pageCount += 1
    }

    private func close() throws {
        guard let ctx = context, let file = urls.last else { return }
        ctx.closePDF()
        context = nil
        guard let pdf = CGPDFDocument(file as CFURL), pdf.numberOfPages == segmentPages else {
            throw Problem("临时文稿校验失败，请检查可用存储空间。")
        }
        segmentPages = 0
    }

    func finish(to url: URL, marks: [String], options: Delivery = Delivery(),
                backgrounds: [[String: Any]] = [], progress: (Double) -> Void = { _ in }) throws {
        try close()
        guard let first = urls.first, marks.count == pageCount else { throw Problem("生成的页数不匹配。") }
        try Task.checkCancellation()
        if large {
            let required = urls.reduce(Int64(0)) { $0 + StorageBudget.size($1) }
            try StorageBudget.require(required, at: directory)
        }
        try options.finish(first, marks: marks, to: url, parts: Array(urls.dropFirst()),
                           backgrounds: backgrounds, progress: progress)
    }

    deinit {
        context?.closePDF()
        for url in urls { try? FileManager.default.removeItem(at: url) }
    }
}
