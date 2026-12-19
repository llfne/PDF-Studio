import CryptoKit
import PDFKit
import SwiftUI
import Vision

struct ScanFinding: Identifiable {
    let id: Int
    let reason: String
}
extension Source {
    func auditScans(_ progress: (Int) -> Void) throws -> [ScanFinding] {
        try check()
        let renderer = Renderer(self)
        var seen = [Data: Int]()
        var result = [ScanFinding]()
        for (i, p) in pages.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                progress(i + 1)
                if i % 64 == 0 { renderer.pdf = nil }
                guard let image = renderer.raster(i, 768), let data = image.dataProvider?.data else {
                    throw Problem("无法检查第 \(i+1) 页")
                }
                if try inkBounds(image, p) == nil {
                    result.append(ScanFinding(id: i + 1, reason: "可能为空白"))
                } else {
                    var hash = SHA256()
                    hash.update(data: Data("\(image.width)x\(image.height)".utf8))
                    hash.update(data: data as Data)
                    let key = Data(hash.finalize())
                    if let first = seen[key] {
                        result.append(ScanFinding(id: i + 1, reason: "外观与第 \(first) 页相同"))
                    } else {
                        seen[key] = i + 1
                    }
                }
            }
        }
        try check()
        return result
    }
    func blackBorders(_ selection: Set<Int>, _ progress: (Int) -> Void) throws -> [[Double]] {
        let renderer = Renderer(self)
        return try pages.enumerated().map { i, p in
            try Task.checkCancellation()
            guard selection.contains(i + 1) else { return [] }
            progress(i + 1)
            return try autoreleasepool {
                guard let im = renderer.raster(i, 1200), let bytes = im.dataProvider?.data,
                    let ptr = CFDataGetBytePtr(bytes)
                else { throw Problem("页面不可读") }
                func cut(_ vertical: Bool, _ far: Bool) -> Double {
                    let depth = vertical ? im.width : im.height
                    let length = vertical ? im.height : im.width
                    var edge = 0
                    for j in 0..<(depth / 6) {
                        var dark = 0
                        let d = far ? depth - 1 - j : j
                        for k in 0..<length {
                            let a = (vertical ? k : d) * im.bytesPerRow + 4 * (vertical ? d : k)
                            if max(ptr[a], ptr[a + 1], ptr[a + 2]) < 90 { dark += 1 }
                        }
                        if dark * 100 > length * 78 { edge = j + 1 } else if j > edge + 2 { break }
                    }
                    return edge == 0 || edge >= depth / 6 - 1
                        ? 0 : -Double(edge) * (vertical ? p.width : p.height) / Double(depth)
                }
                return p.box(
                    Margins(
                        left: cut(true, false), top: cut(false, false), right: cut(true, true),
                        bottom: cut(false, true)))
            }
        }
    }
    func orient(_ selection: Set<Int>, _ progress: (Int) -> Void) throws -> [Int] {
        let renderer = Renderer(self)
        return try pages.enumerated().map { i, p in
            try Task.checkCancellation()
            guard selection.contains(i + 1) else { return p.rotation }
            progress(i + 1)
            return try autoreleasepool {
                guard let im = renderer.raster(i, 1450) else { throw Problem("页面不可读") }
                var best = 0.0
                var angle = 0
                var baseline = 0.0
                for (turn, orientation) in [CGImagePropertyOrientation.up, .right, .down, .left].enumerated() {
                    try Task.checkCancellation()
                    let req = VNRecognizeTextRequest()
                    req.recognitionLevel = .accurate
                    req.automaticallyDetectsLanguage = true
                    try VNImageRequestHandler(cgImage: im, orientation: orientation).perform([req])
                    let score = (req.results ?? []).reduce(0.0) { sum, line in
                        guard let c = line.topCandidates(1).first, c.confidence > 0.5 else { return sum }
                        return sum + Double(c.string.count) * Double(c.confidence)
                    }
                    if turn == 0 { baseline = score }
                    if score > best {
                        best = score
                        angle = turn * 90
                    }
                }
                return best >= 8 && best > baseline * 1.25 ? (p.rotation + angle) % 360 : p.rotation
            }
        }
    }

    // Rebuild from opaque bitmaps. Never copy original streams, OCR, annotations,
    // attachments or dictionaries into a redacted document.
    func imageOnly(to target: URL, masks: [Int: [CGRect]] = [:], clean: Double? = nil, progress: (Int) -> Void)
        throws
    {
        guard !encrypted else { throw Problem("请先用所有者密码另存解除保护的副本") }
        guard clean != nil || !masks.values.flatMap({ $0 }).isEmpty else { throw Problem("请先框选需要涂销的内容") }
        for (index, rects) in masks {
            guard pages.indices.contains(index),
                rects.allSatisfy({ !$0.isEmpty && CGRect(x: 0, y: 0, width: 1, height: 1).contains($0) })
            else { throw Problem("涂销范围无效") }
        }
        try check()
        let tmp = target.deletingLastPathComponent().appendingPathComponent(".studio-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let out = CGContext(tmp as CFURL, mediaBox: nil, nil) else { throw Problem("无法新建图像副本") }
        let renderer = Renderer(self)
        for (i, p) in pages.enumerated() {
            try Task.checkCancellation()
            progress(i + 1)
            try autoreleasepool {
                let dim = max(p.width, p.height)
                guard dim <= 5080 else { throw Problem("第 \(i+1) 页过大，不能按原尺寸重建") }
                let edge = min(4400, max(32, Int(dim * 220 / 25.4)))
                guard let image = renderer.raster(i, edge),
                    let c = CGContext(
                        data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                else { throw Problem("无法重建第 \(i+1) 页") }
                let w = Double(image.width)
                let h = Double(image.height)
                c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                if let clean, let ptr = c.data?.assumingMemoryBound(to: UInt8.self) {
                    let lut = (0...255).map {
                        UInt8(clamping: Int((Double($0) - 110) * (1 + clean / 100) + 110 + clean * 0.35))
                    }
                    for row in 0..<image.height {
                        let start = ptr.advanced(by: row * c.bytesPerRow)
                        for x in 0..<image.width {
                            for k in 0..<3 {
                                let j = x * 4 + k
                                start[j] = lut[Int(start[j])]
                            }
                        }
                    }
                }
                c.setShouldAntialias(false)
                c.setFillColor(CGColor(gray: 0, alpha: 1))
                for r in masks[i] ?? [] {
                    c.fill(
                        CGRect(x: r.minX * w, y: (1 - r.maxY) * h, width: r.width * w, height: r.height * h)
                            .integral.insetBy(dx: -2, dy: -2))
                }
                guard let bitmap = c.makeImage() else { throw Problem("生成图像失败") }
                var bounds = CGRect(x: 0, y: 0, width: p.width * 72 / 25.4, height: p.height * 72 / 25.4)
                out.beginPDFPage(
                    [kCGPDFContextMediaBox: Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)] as CFDictionary
                )
                out.draw(bitmap, in: bounds)
                out.endPDFPage()
            }
        }
        out.closePDF()
        let r = try Engine.read(tmp, "")
        guard r.pages?.count == pages.count, r.details?.links.isEmpty == true, r.warning == false else {
            throw Problem("图像副本验证失败")
        }
        try check()
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: tmp, to: target)
    }
}

struct Flow: Codable {
    var borders = false, deskew = false, trim = false, ocr = false, compact = true
    var paper = false, orient = false
    var enabled: Bool { borders || deskew || trim || ocr || compact || paper || orient }
    func run(_ input: Source, recipe: Recipe, to target: URL, progress: (String) -> Void) throws {
        var file = input
        func transform(_ name: String, _ f: (Source, URL) throws -> Bool) throws {
            try Task.checkCancellation()
            progress(name)
            let folder = try RevisionFolder()
            let dest = folder.url.appendingPathComponent(file.url.lastPathComponent)
            if try f(file, dest) { file = try file.revision(folder) }
        }
        let all = Set(1...input.pages.count)
        if orient {
            try transform("方向识别") { src, url in
                let angles = try src.orient(all) { _ in }
                if angles == src.pages.map(\.rotation) { return false }
                _ = try src.changedCopy(options: ["rotations": angles], target: url)
                return true
            }
        }
        if borders {
            try transform("去黑边") { src, url in
                let b = try src.blackBorders(all) { _ in }
                guard b.contains(where: { !$0.isEmpty }) else { return false }
                _ = try src.changedCopy(boxes: b, options: [:], target: url)
                return true
            }
        }
        if deskew {
            try transform("纠偏") { src, url in
                let m = try deskewOptions(src, selection: all) { _ in }
                guard m.contains(where: { !$0.isEmpty }) else { return false }
                _ = try src.changedCopy(options: ["deskew": m], target: url)
                return true
            }
        }
        if trim {
            try transform("裁白边") { src, url in
                try src.cropWhite(all, padding: 3, target: url, skipEmpty: true) { _ in } > 0
            }
        }
        if ocr {
            try transform("OCR") { src, url in
                let wanted = try src.needsOCR(all)
                guard !wanted.isEmpty else { return false }
                let layer = url.deletingLastPathComponent().appendingPathComponent("\(UUID()).pdf")
                defer { try? FileManager.default.removeItem(at: layer) }
                let result = try Media.ocr(src, selection: wanted, layer: layer) { _ in }
                guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
                _ = try src.changedCopy(options: ["ocr": layer.path, "ocrPages": Array(wanted)], target: url)
                return true
            }
        }
        if paper {
            try transform("套用页面设计") { src, url in
                let rule = try recipe.compile()
                for (i, p) in src.pages.enumerated() {
                    if let error = rule.validate(p, i + 1) { throw Problem(error) }
                }
                _ = try Job(files: [src], name: src.name).write(to: url, rule: rule)
                return true
            }
        }
        if compact {
            try transform("无损压缩") { src, url in
                _ = try Compression().write(src, to: url) { _ in }
                return true
            }
        }
        try Task.checkCancellation()
        try input.check()
        _ = try Job(files: [file], name: file.name).write(to: target, rule: Recipe().compile())
    }
}
