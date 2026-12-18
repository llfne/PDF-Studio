import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

func freshURL(_ folder: URL, _ stem: String, _ ext: String) -> URL {
    let chars = stem.map { "/:\n\r".contains($0) ? Character("_") : $0 }
    var safe = String(chars)
    if safe.utf8.count > 210 {
        safe = String(chars.suffix(36))
        while safe.utf8.count > 155 { safe.removeFirst() }
        for ch in chars.prefix(max(0, chars.count - 36)).reversed() {
            if safe.utf8.count + String(ch).utf8.count > 210 { break }
            safe.insert(ch, at: safe.startIndex)
        }
    }
    var i = 1
    while true {
        let name = safe + (i == 1 ? "" : " (\(i))") + "." + ext
        let target = folder.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: target.path) { return target }
        i += 1
    }
}

func imagePDF(_ urls: [URL], widthMM: Double? = nil) throws -> Data {
    let data = NSMutableData()
    guard !urls.isEmpty, let sink = CGDataConsumer(data: data),
        let ctx = CGContext(consumer: sink, mediaBox: nil, nil)
    else { throw Problem("创建图片文档失败") }
    for url in urls {
        try autoreleasepool {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                let img = CGImageSourceCreateThumbnailAtIndex(
                    src, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 16384,
                    ] as CFDictionary)
            else { throw Problem("无法读取 " + url.lastPathComponent) }
            let w = widthMM.map { $0 * 72 / 25.4 } ?? min(Double(img.width) * 0.75, 14400)
            let h = w * Double(img.height) / Double(img.width)
            guard w > 0, h > 0, max(w, h) <= 14400 else { throw Problem("图片页面尺寸超限") }
            var bounds = CGRect(x: 0, y: 0, width: w, height: h)
            let media = Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)
            ctx.beginPDFPage([kCGPDFContextMediaBox: media] as CFDictionary)
            ctx.draw(img, in: bounds)
            ctx.endPDFPage()
        }
    }
    ctx.closePDF()
    guard CGPDFDocument(CGDataProvider(data: data)!)?.numberOfPages == urls.count else {
        throw Problem("图片合成校验失败")
    }
    return data as Data
}

struct OCRLine {
    let text: String
    let box: CGRect
    var vertical = false
}

enum Media {
    static func recognize(_ image: CGImage) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = try request.supportedRecognitionLanguages()
        let wanted = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"].filter { supported.contains($0) }
        if !wanted.isEmpty { request.recognitionLanguages = wanted }
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { item in
            guard let text = item.topCandidates(1).first?.string else { return nil }
            return OCRLine(text: text, box: item.boundingBox)
        }
    }

    static func ocr(
        _ file: Source, selection: Set<Int>, layer: URL?, imported: LegacyOCR.Pages? = nil,
        capture: ((Int, [OCRLine]) -> Void)? = nil, progress: (Int) -> Void
    ) throws -> String {
        let renderer = Renderer(file)
        var pdf: CGContext?
        if let layer {
            pdf = CGContext(layer as CFURL, mediaBox: nil, nil)
            if pdf == nil { throw Problem("无法创建临时文字层") }
        }
        defer { pdf?.closePDF() }
        var result = [String]()
        for (i, s) in file.pages.enumerated() {
            try Task.checkCancellation()
            if pdf == nil && !selection.contains(i + 1) { continue }
            try autoreleasepool {
                let w = s.width / s.mm
                let h = s.height / s.mm
                var bounds = CGRect(x: 0, y: 0, width: w, height: h)
                pdf?.beginPDFPage(
                    [kCGPDFContextMediaBox: Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)] as CFDictionary
                )
                defer { pdf?.endPDFPage() }
                guard selection.contains(i + 1) else { return }
                progress(i + 1)
                let lines: [OCRLine]
                if let imported {
                    lines = imported[i + 1] ?? []
                } else {
                    guard let image = renderer.raster(i, 2600) else { throw Problem("无法读取第 \(i+1) 页") }
                    lines = try recognize(image)
                }
                capture?(i + 1, lines)
                result.append(lines.map(\.text).joined(separator: "\n"))
                guard let ctx = pdf else { return }
                let horizontal = lines.flatMap { line -> [OCRLine] in
                    guard line.vertical, !line.text.isEmpty else { return [line] }
                    let dy = line.box.height / Double(line.text.count)
                    return line.text.enumerated().map { i, c in
                        OCRLine(
                            text: String(c),
                            box: CGRect(
                                x: line.box.minX, y: line.box.maxY - CGFloat(i + 1) * dy, width: line.box.width,
                                height: dy))
                    }
                }
                for line in horizontal where !line.text.isEmpty {
                    let b = line.box
                    let font = CTFontCreateWithName("Helvetica" as CFString, max(0.1, h * b.height * 0.85), nil)
                    let string = NSAttributedString(string: line.text, attributes: [.font: font])
                    let ct = CTLineCreateWithAttributedString(string)
                    let advance = CTLineGetTypographicBounds(ct, nil, nil, nil)
                    guard advance > 0 else { continue }
                    ctx.saveGState()
                    ctx.translateBy(x: w * b.minX, y: h * (b.minY + b.height * 0.15))
                    ctx.scaleBy(x: w * b.width / advance, y: 1)
                    ctx.textMatrix = .identity
                    ctx.textPosition = .zero
                    ctx.setTextDrawingMode(.invisible)
                    CTLineDraw(ct, ctx)
                    ctx.restoreGState()
                }
            }
        }
        try file.check()
        return result.joined(separator: "\n\n")
    }

    static func render(_ file: Source, order: [Int], folder: URL, dpi: Int, ext: String, progress: (Int) -> Void)
        throws -> Int
    {
        let renderer = Renderer(file)
        for index in order {
            try Task.checkCancellation()
            try autoreleasepool {
                progress(index)
                let p = file.pages[index - 1]
                let px = max(p.width, p.height) * Double(dpi) / 25.4
                guard px <= 10000, px >= 1 else { throw Problem("第 \(index) 页像素数超限，请降低分辨率") }
                guard let image = renderer.raster(index - 1, Int(px.rounded())) else {
                    throw Problem("无法绘制第 \(index) 页")
                }
                let format: UTType = ext == "png" ? .png : (ext == "jpg" ? .jpeg : .tiff)
                let data = NSMutableData()
                guard let dest = CGImageDestinationCreateWithData(data, format.identifier as CFString, 1, nil)
                else { throw Problem("图片编码失败") }
                CGImageDestinationAddImage(
                    dest, image,
                    [
                        kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi,
                        kCGImageDestinationLossyCompressionQuality: 0.94,
                    ] as CFDictionary)
                guard CGImageDestinationFinalize(dest) else { throw Problem("保存图片失败") }
                try (data as Data).write(
                    to: freshURL(folder, file.name + String(format: "_%04d", index), ext),
                    options: .withoutOverwriting)
            }
        }
        return order.count
    }
    // Expand integer palette indices without painting the PDF page. Row padding is per scanline.
    static func palettePixels(_ dict: CGPDFDictionaryRef, raw: Data, width: Int, height: Int, bits: Int) -> Data? {
        var array: CGPDFArrayRef?
        var base: UnsafePointer<CChar>?
        var kind: UnsafePointer<CChar>?
        var maximum = 0
        guard [1, 2, 4, 8].contains(bits), CGPDFDictionaryGetArray(dict, "ColorSpace", &array), let array,
            CGPDFArrayGetName(array, 0, &kind), let kind, String(cString: kind) == "Indexed",
            CGPDFArrayGetName(array, 1, &base), let base,
            CGPDFArrayGetInteger(array, 2, &maximum), (0...255).contains(maximum)
        else { return nil }
        let stride = String(cString: base) == "DeviceRGB" ? 3 : String(cString: base) == "DeviceGray" ? 1 : 0
        let row = (width * bits + 7) / 8
        guard stride > 0, raw.count >= row * height else { return nil }
        var paletteFormat = CGPDFDataFormat.raw
        var table: CGPDFStringRef?
        var stream: CGPDFStreamRef?
        let lookup: [UInt8]
        if CGPDFArrayGetString(array, 3, &table), let table, let p = CGPDFStringGetBytePtr(table) {
            lookup = Array(UnsafeBufferPointer(start: p, count: min(768, CGPDFStringGetLength(table))))
        } else if CGPDFArrayGetStream(array, 3, &stream), let stream,
            let bytes = CGPDFStreamCopyData(stream, &paletteFormat), paletteFormat == .raw
        {
            lookup = Array((bytes as Data).prefix(768))
        } else {
            return nil
        }
        guard lookup.count >= stride * (maximum + 1) else { return nil }
        var decode: CGPDFArrayRef?
        let mask = (1 << bits) - 1
        var low: CGFloat = 0
        var high = CGFloat(mask)
        if CGPDFDictionaryGetArray(dict, "Decode", &decode), let decode {
            guard CGPDFArrayGetNumber(decode, 0, &low), CGPDFArrayGetNumber(decode, 1, &high), low.isFinite,
                high.isFinite
            else { return nil }
        }
        let indexes = (0...mask).map { v in
            let n = low + (high - low) * CGFloat(v) / CGFloat(mask)
            return min(maximum, Int(max(0, min(255, n.rounded())))) * stride
        }
        var out = Data(count: width * height * 3)
        out.withUnsafeMutableBytes { dst in
            raw.withUnsafeBytes { src in
                let b = src.bindMemory(to: UInt8.self)
                let o = dst.bindMemory(to: UInt8.self)
                for y in 0..<height {
                    for x in 0..<width {
                        let index = indexes[(Int(b[row * y + x * bits / 8]) >> (8 - bits - x * bits % 8)) & mask]
                        let i = (y * width + x) * 3
                        o[i] = lookup[index]
                        o[i + 1] = lookup[index + (stride == 3 ? 1 : 0)]
                        o[i + 2] = lookup[index + (stride == 3 ? 2 : 0)]
                    }
                }
            }
        }
        return out
    }
    static func pictures(_ file: Source, order: [Int], folder: URL, threshold: Int, unique: Bool) throws -> String
    {
        try file.check()
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temp) }
        let opts: [String: Any] = [
            "folder": temp.path, "pages": order, "minWidth": threshold, "minHeight": threshold, "dedup": unique,
        ]
        let result = try Engine.call(["inputs": [file.input], "pictures": opts])
        guard let message = result.message else { throw Problem(result.error ?? "读取图片失败") }
        try file.check()
        for image in try FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil).sorted(
            by: { $0.path < $1.path })
        {
            try Task.checkCancellation()
            try FileManager.default.moveItem(
                at: image,
                to: freshURL(folder, file.name + "_" + image.deletingPathExtension().lastPathComponent, "png"))
        }
        return message
    }
    static func extract(_ file: Source, order: [Int], folder: URL, progress: (Int) -> Void) throws -> String {
        guard let pdf = CGPDFDocument(file.url as CFURL) else { throw Problem("无法打开 PDF") }
        if !pdf.isUnlocked { _ = file.password.withCString { pdf.unlockWithPassword($0) } }
        guard pdf.isUnlocked else { throw Problem("无法解锁此文件") }
        var seen = Set<CGPDFStreamRef>()
        var total = 0
        var skipped = 0
        var masks = 0
        func dict(_ d: CGPDFDictionaryRef?, _ key: String) -> CGPDFDictionaryRef? {
            guard let d else { return nil }
            var v: CGPDFDictionaryRef?
            CGPDFDictionaryGetDictionary(d, key, &v)
            return v
        }
        func name(_ d: CGPDFDictionaryRef, _ key: String) -> String {
            var v: UnsafePointer<CChar>?
            CGPDFDictionaryGetName(d, key, &v)
            return v.map { String(cString: $0) } ?? ""
        }
        func walk(_ res: CGPDFDictionaryRef?, _ number: Int, _ depth: Int) throws {
            guard depth < 32, let objects = dict(res, "XObject") else { return }
            var streams = [CGPDFStreamRef]()
            CGPDFDictionaryApplyBlock(
                objects,
                { _, obj, _ in
                    var ref: CGPDFStreamRef?
                    if CGPDFObjectGetValue(obj, .stream, &ref), let ref { streams.append(ref) }
                    return true
                }, nil)
            for stream in streams where seen.insert(stream).inserted {
                try Task.checkCancellation()
                guard let d = CGPDFStreamGetDictionary(stream) else { continue }
                if name(d, "Subtype") == "Form" {
                    try walk(dict(d, "Resources"), number, depth + 1)
                    continue
                }
                if name(d, "Subtype") != "Image" { continue }
                try autoreleasepool {
                    var w = 0
                    var h = 0
                    var bits = 8
                    CGPDFDictionaryGetInteger(d, "Width", &w)
                    CGPDFDictionaryGetInteger(d, "Height", &h)
                    CGPDFDictionaryGetInteger(d, "BitsPerComponent", &bits)
                    guard w > 0, h > 0, w < 100000, h < 100000, w * h <= 120_000_000 else {
                        skipped += 1
                        return
                    }
                    var format = CGPDFDataFormat.raw
                    guard let raw = CGPDFStreamCopyData(stream, &format) else {
                        skipped += 1
                        return
                    }
                    var ext = format == .jpegEncoded ? "jpg" : "jp2"
                    var data = raw as Data
                    if format == .raw {
                        let cs = name(d, "ColorSpace")
                        let space: CGColorSpace
                        if cs.isEmpty, let pixels = palettePixels(d, raw: data, width: w, height: h, bits: bits) {
                            data = pixels
                            bits = 8
                            space = CGColorSpaceCreateDeviceRGB()
                        } else if cs == "DeviceRGB" {
                            space = CGColorSpaceCreateDeviceRGB()
                        } else if cs == "DeviceGray"
                            || (cs.isEmpty && bits == 1 && !CGPDFDictionaryGetArray(d, "ColorSpace", nil))
                        {
                            space = CGColorSpaceCreateDeviceGray()
                        } else if cs == "DeviceCMYK" {
                            space = CGColorSpaceCreateDeviceCMYK()
                        } else {
                            skipped += 1
                            return
                        }
                        guard [1, 2, 4, 8, 16].contains(bits) else {
                            skipped += 1
                            return
                        }
                        let bpp = bits * space.numberOfComponents
                        let row = (w * bpp + 7) / 8
                        guard data.count >= row * h, let provider = CGDataProvider(data: data as CFData),
                            let image = CGImage(
                                width: w, height: h, bitsPerComponent: bits, bitsPerPixel: bpp, bytesPerRow: row,
                                space: space, bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider,
                                decode: nil, shouldInterpolate: false, intent: .defaultIntent)
                        else {
                            skipped += 1
                            return
                        }
                        let tiff = space.numberOfComponents == 4
                        guard
                            let encoded = NSBitmapImageRep(cgImage: image).representation(
                                using: tiff ? .tiff : .png, properties: [:])
                        else {
                            skipped += 1
                            return
                        }
                        ext = tiff ? "tiff" : "png"
                        data = encoded
                    }
                    try data.write(
                        to: freshURL(folder, file.name + String(format: "_%04d_img%03d", number, total + 1), ext),
                        options: .withoutOverwriting)
                    total += 1
                    // Preserve original JPEG/JPX bytes. Store compatible soft masks separately at their own resolution.
                    var soft: CGPDFStreamRef?
                    if CGPDFDictionaryGetStream(d, "SMask", &soft), let soft,
                        let md = CGPDFStreamGetDictionary(soft)
                    {
                        var mw = 0
                        var mh = 0
                        var mb = 0
                        var mf = CGPDFDataFormat.raw
                        guard CGPDFDictionaryGetInteger(md, "Width", &mw),
                            CGPDFDictionaryGetInteger(md, "Height", &mh),
                            CGPDFDictionaryGetInteger(md, "BitsPerComponent", &mb), mb == 8,
                            name(md, "ColorSpace") == "DeviceGray",
                            mw > 0, mh > 0, mw <= 100000, mh <= 100000, mw * mh <= 120_000_000,
                            let bytes = CGPDFStreamCopyData(soft, &mf), mf == .raw,
                            CFDataGetLength(bytes) >= mw * mh,
                            let provider = CGDataProvider(data: bytes),
                            let mask = CGImage(
                                width: mw, height: mh, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: mw,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
                            let png = NSBitmapImageRep(cgImage: mask).representation(using: .png, properties: [:])
                        else {
                            skipped += 1
                            return
                        }
                        try png.write(
                            to: freshURL(
                                folder, file.name + String(format: "_%04d_img%03d_mask", number, total), "png"),
                            options: .withoutOverwriting)
                        masks += 1
                    }
                }
            }
        }
        for index in order {
            progress(index)
            var page = pdf.page(at: index)?.dictionary
            for _ in 0..<64 {
                guard let d = page else { break }
                if let res = dict(d, "Resources") {
                    try walk(res, index, 0)
                    break
                }
                page = dict(d, "Parent")
            }
        }
        return "已提取 \(total) 张独立图片、\(masks) 张透明度蒙版，跳过 \(skipped) 张不兼容图片。"
    }
}

func fontOptions(_ url: URL, match: String, face: Int = 0) throws -> [String: Any] {
    guard face >= 0, !match.isEmpty, FileManager.default.isReadableFile(atPath: url.path) else {
        throw Problem("请选择可读取的字体和字面")
    }
    return ["path": url.path, "match": match, "face": face]
}

enum LegacyOCR {
    typealias Pages = [Int: [OCRLine]]
    static func read(_ data: Data, pages: [PageSpec]) throws -> Pages {
        let doc = try legacyXML(data)
        guard let root = doc.rootElement() else { throw Problem("识别结果文件为空") }
        var result = Pages()
        for page in root.elements(forName: "识别结果") {
            guard let number = Int(page.field("页码") ?? ""), number > 0, number <= pages.count else {
                throw Problem("识别结果页码超出范围")
            }
            let spec = pages[number - 1]
            for img in page.elements(forName: "图片") {
                guard let w = Double(img.field("宽") ?? ""), let h = Double(img.field("高") ?? ""), min(w, h) > 0,
                    max(w, h) < 1e8
                else { throw Problem("识别图像尺寸无效") }
                let nums = (img.field("矩阵") ?? "").split(whereSeparator: { $0.isWhitespace || "[],;".contains($0) }
                ).map { Double($0) ?? .nan }
                guard nums.count == 6, nums.allSatisfy({ $0.isFinite && abs($0) < 1e10 }) else {
                    throw Problem("识别图像变换矩阵无效")
                }
                func point(_ x: Double, _ y: Double) -> CGPoint {
                    let px = nums[0] * x / w + nums[2] * (1 - y / h) + nums[4]
                    let py = nums[1] * x / w + nums[3] * (1 - y / h) + nums[5]
                    let display = spec.displayPoint([px, py])
                    return CGPoint(x: display[0] / spec.width, y: 1 - display[1] / spec.height)
                }
                for item in img.elements(forName: "内容") {
                    guard let text = item.field("文本"), !text.isEmpty else { continue }
                    let xy = ["左", "上", "右", "下"].map { Double(item.field($0) ?? "") ?? .nan }
                    guard xy.allSatisfy({ $0.isFinite && $0 >= 0 }), max(xy[0], xy[2]) <= w, max(xy[1], xy[3]) <= h
                    else { throw Problem("识别文字坐标越界") }
                    let pts = [point(xy[0], xy[1]), point(xy[0], xy[3]), point(xy[2], xy[1]), point(xy[2], xy[3])]
                    let x = pts.map(\.x)
                    let y = pts.map(\.y)
                    let rect = CGRect(
                        x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!
                    ).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                    if !rect.isEmpty {
                        result[number, default: []].append(
                            OCRLine(text: text, box: rect, vertical: item.field("方向") == "纵向"))
                    }
                }
            }
        }
        guard !result.isEmpty else { throw Problem("没有可用的识别结果，请检查文件与当前 PDF 是否匹配") }
        return result
    }
    static func export(_ records: Pages, pages: [PageSpec]) -> Data {
        let root = element("PDF信息", ["程序版本": "0.3.3", "程序名称": "PDF Studio", "页数": String(pages.count)])
        for number in records.keys.sorted() where number > 0 && number <= pages.count {
            let p = pages[number - 1]
            let base = p.pdfPoint(0, p.height)
            let right = p.pdfPoint(p.width, p.height)
            let up = p.pdfPoint(0, 0)
            let matrix = [
                right[0] - base[0], right[1] - base[1], up[0] - base[0], up[1] - base[1], base[0], base[1],
            ].map { decimal($0, 8) }.joined(separator: " ")
            let w = max(1, round(2600 * p.width / max(p.width, p.height)))
            let h = max(1, round(2600 * p.height / max(p.width, p.height)))
            let page = element("识别结果", ["页码": String(number)])
            let image = element("图片", ["矩阵": matrix, "宽": String(Int(w)), "高": String(Int(h))])
            for line in records[number] ?? [] {
                let b = line.box
                image.addChild(
                    element(
                        "内容",
                        [
                            "文本": line.text, "方向": line.vertical ? "纵向" : "横向",
                            "左": String(Int(round(b.minX * w))), "上": String(Int(round((1 - b.maxY) * h))),
                            "右": String(Int(round(b.maxX * w))), "下": String(Int(round((1 - b.minY) * h))),
                        ]))
            }
            page.addChild(image)
            root.addChild(page)
        }
        let xml = XMLDocument(rootElement: root)
        xml.characterEncoding = "UTF-8"
        return xml.xmlData(options: .nodePrettyPrint)
    }
}
