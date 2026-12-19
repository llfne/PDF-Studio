import AppKit
import PDFKit

struct Stationery {
    var mark = ""
    var logo: URL?
    var header = ""
    var footer = ""
    var numbered = true
    var roman = false
    var start = "1"
    var tile = false
    var angle = 35.0
    var opacity = 18.0
    var outside = false
    var size = 11.0
    var range = ""
    var skip = "0"
    static func numeral(_ value: Int) -> String {
        var remaining = value
        var result = ""
        for (unit, token) in [
            (1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"),
            (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I"),
        ] {
            while remaining >= unit {
                result += token
                remaining -= unit
            }
        }
        return result
    }
    func write(_ file: Source, to target: URL, progress: (Int) -> Void) throws -> String {
        let count = file.pages.count
        guard let skip = Int(skip), (0..<count).contains(skip), let start = Int(start),
            (1...1_000_000).contains(start)
        else { throw Problem("请检查跳过页数和起始页码") }
        let selection = try Set(range.isEmpty ? Array(1...count) : pageOrder(range, count: count)).filter {
            $0 > skip
        }
        guard !selection.isEmpty, numbered || logo != nil || !mark.isEmpty || !header.isEmpty || !footer.isEmpty
        else {
            throw Problem("请填写内容并选择至少一页")
        }
        if roman && start + count - skip - 1 > 3999 { throw Problem("罗马数字最大为 3999") }
        let temp = try RevisionFolder()
        defer { withExtendedLifetime(temp) {} }
        let layer = temp.url.appendingPathComponent("overlay.pdf")
        guard let ctx = CGContext(layer as CFURL, mediaBox: nil, nil) else { throw Problem("无法创建水印图层") }
        var image: CGImage?
        if let logo {
            guard let src = CGImageSourceCreateWithURL(logo as CFURL, nil),
                let bitmap = CGImageSourceCreateThumbnailAtIndex(
                    src, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 2048,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                    ] as CFDictionary)
            else { throw Problem("无法读取水印图片") }
            image = bitmap
        }
        let date = DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .none)
        for (i, p) in file.pages.enumerated() {
            try Task.checkCancellation()
            autoreleasepool {
                let w = p.width / p.mm
                let h = p.height / p.mm
                var bounds = CGRect(x: 0, y: 0, width: w, height: h)
                ctx.beginPDFPage(
                    [kCGPDFContextMediaBox: Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)] as CFDictionary
                )
                defer { ctx.endPDFPage() }
                guard selection.contains(i + 1) else { return }
                progress(i + 1)
                let value = start + i - skip
                let label = roman ? Self.numeral(value) : String(value)
                func expand(_ text: String) -> String {
                    text.replacingOccurrences(of: "{页码}", with: label)
                        .replacingOccurrences(of: "{总页数}", with: String(count - skip))
                        .replacingOccurrences(of: "{日期}", with: date)
                        .replacingOccurrences(of: "{文件名}", with: file.name)
                }
                func draw(
                    _ text: String, _ x: Double, _ y: Double, _ width: Double, _ fontSize: Double,
                    _ align: Double = 0.5
                ) {
                    guard !text.isEmpty else { return }
                    let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
                    let line = CTLineCreateWithAttributedString(
                        NSAttributedString(
                            string: text,
                            attributes: [
                                .font: font,
                                .foregroundColor: CGColor(gray: 0.15, alpha: 1),
                            ]))
                    let advance = CTLineGetTypographicBounds(line, nil, nil, nil)
                    guard advance > 0 else { return }
                    ctx.saveGState()
                    ctx.translateBy(x: x - align * min(advance, width), y: y)
                    let scale = min(1, width / advance)
                    ctx.scaleBy(x: scale, y: scale)
                    ctx.textMatrix = .identity
                    ctx.textPosition = .zero
                    CTLineDraw(line, ctx)
                    ctx.restoreGState()
                }
                if image != nil || !mark.isEmpty {
                    ctx.saveGState()
                    ctx.setAlpha(opacity / 100)
                    let cols = tile ? 3 : 1
                    let rows = tile ? 4 : 1
                    let span = min(w / Double(cols), h / Double(rows)) * 0.8
                    for col in 0..<cols {
                        for row in 0..<rows {
                            ctx.saveGState()
                            ctx.translateBy(
                                x: w * (Double(col) + 0.5) / Double(cols),
                                y: h * (Double(row) + 0.5) / Double(rows))
                            ctx.rotate(by: angle * .pi / 180)
                            if let image {
                                let k = span / Double(max(image.width, image.height))
                                let a = k * Double(image.width)
                                let b = k * Double(image.height)
                                ctx.draw(image, in: CGRect(x: -a / 2, y: -b / 2, width: a, height: b))
                            } else {
                                draw(expand(mark), 0, -span * 0.04, span, span * 0.125)
                            }
                            ctx.restoreGState()
                        }
                    }
                    ctx.restoreGState()
                }
                let font = min(size / p.unit, h / 12)
                let inset = min(h * 0.1, max(font * 1.5, 20 / p.unit))
                draw(expand(header), w / 2, h - inset, w * 0.88, font)
                let number = numbered ? (roman ? label : "第 \(label) 页 / 共 \(count-skip) 页") : ""
                if numbered && outside {
                    let right = i % 2 == 0
                    draw(number, right ? w * 0.95 : w * 0.05, inset - font * 0.6, w * 0.28, font, right ? 1 : 0)
                    draw(expand(footer), w / 2, inset - font * 0.6, w * 0.3, font)
                } else {
                    draw(
                        [expand(footer), number].filter { !$0.isEmpty }.joined(separator: "    "), w / 2,
                        inset - font * 0.6, w * 0.88, font)
                }
            }
        }
        ctx.closePDF()
        _ = try file.changedCopy(
            options: ["overlay": layer.path, "overlayPages": Array(selection)], target: target)
        return "已添加到 \(selection.count) 页"
    }
}
