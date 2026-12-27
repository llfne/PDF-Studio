import AppKit
import PDFKit

struct SearchHit: Identifiable {
    let id: Int
    let excerpt: String
    let count: Int
}

extension Source {
    func textDocument() throws -> PDFDocument {
        try check()
        guard let doc = PDFDocument(url: url), !doc.isLocked || doc.unlock(withPassword: password),
            doc.pageCount == pages.count
        else { throw Problem("系统无法读取此文稿的文字层") }
        return doc
    }
    // PDFKit can put a fallback glyph before its neighbours and insert a space.
    // Only substitute a unique permutation confirmed by physical glyph positions.
    private static let spacedHan = try! NSRegularExpression(pattern: #"[㐀-鿿]+(?: +[㐀-鿿]+)+"#)
    func readingText(_ page: PDFPage, index: Int) -> String {
        let raw = page.selection(for: page.bounds(for: .cropBox))?.string ?? page.string ?? ""
        let range = NSRange(raw.startIndex..., in: raw)
        guard page.rotation == 0, range.length < 200_000,
            Self.spacedHan.firstMatch(in: raw, range: range) != nil,
            let corrected = try? Engine.call(["inputs": [input], "hanRuns": index]).hanRuns,
            !corrected.isEmpty
        else { return raw }
        let matches = Self.spacedHan.matches(in: raw, range: range)
        func signature(_ value: String) -> String { String(value.filter { $0 != " " }.sorted()) }
        let candidates = Dictionary(grouping: corrected, by: signature)
        let locations = Dictionary(grouping: matches.filter { $0.range.length <= 1024 }) {
            signature((raw as NSString).substring(with: $0.range))
        }
        let result = NSMutableString(string: raw)
        for match in matches.reversed() where match.range.length <= 1024 {
            let key = signature((raw as NSString).substring(with: match.range))
            if locations[key]?.count == 1, let choices = candidates[key], choices.count == 1 {
                result.replaceCharacters(in: match.range, with: choices[0])
            }
        }
        return result as String
    }
    func search(_ query: String) throws -> [SearchHit] {
        guard !query.isEmpty else { return [] }
        let doc = try textDocument()
        var hits = [SearchHit]()
        for i in pages.indices {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = doc.page(at: i) else { throw Problem("无法读取第 \(i+1) 页") }
                let text = readingText(page, index: i)
                guard let match = text.range(of: query, options: .caseInsensitive)
                else {
                    return
                }
                let start =
                    text.index(match.lowerBound, offsetBy: -18, limitedBy: text.startIndex) ?? text.startIndex
                var rest = text[match.upperBound...]
                var count = 1
                while let next = rest.range(of: query, options: .caseInsensitive),
                    next.upperBound > rest.startIndex
                {
                    rest = rest[next.upperBound...]
                    count += 1
                }
                hits.append(
                    SearchHit(
                        id: i,
                        excerpt: String(text[start...].prefix(96)).replacingOccurrences(of: "\n", with: " "),
                        count: count))
            }
        }
        try check()
        return hits
    }
    func needsOCR(_ selection: Set<Int>) throws -> Set<Int> {
        let doc = try textDocument()
        var result = Set<Int>()
        for i in selection {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let p = doc.page(at: i - 1) else { throw Problem("无法读取第 \(i) 页") }
                if p.selection(for: p.bounds(for: .cropBox))?.string?.rangeOfCharacter(from: .alphanumerics) == nil
                {
                    result.insert(i)
                }
            }
        }
        return result
    }
}

struct Tile: Identifiable, Equatable {
    let id = UUID()
    let source: Int
    let blank: Bool
    var turn = 0
    init(_ index: Int, blank: Bool = false) {
        self.source = index
        self.blank = blank
    }
    func copy() -> Tile {
        var item = Tile(source, blank: blank)
        item.turn = turn
        return item
    }
}

extension Source {
    func arrange(_ tiles: [Tile], target: URL) throws -> Bool {
        guard tiles.count <= 100000, tiles.contains(where: { !$0.blank }) else {
            throw Problem("请至少保留一页原文稿，整理后最多 10 万页")
        }
        let order = tiles.map { $0.blank ? 0 : $0.source + 1 }
        var blanks = [[String: Any]]()
        var angles = [Int]()
        for (i, t) in tiles.enumerated() {
            let p = pages[t.source]
            angles.append((p.rotation + t.turn) % 360)
            if t.blank { blanks.append(["at": i, "w": p.w, "h": p.h, "unit": p.unit]) }
        }
        let real = order.filter { $0 != 0 }
        var options: [String: Any] = ["blanks": blanks, "rotations": angles]
        if real.count != Set(real).count { options["duplicatePages"] = true }
        if order != Array(1...pages.count) {
            options["marks"] = try mappedMarks(details.marks, order: order).jsonObject()
        }
        return try changedCopy(
            order: real == Array(1...pages.count) ? nil : real,
            boxes: Array(repeating: [], count: tiles.count), options: options, target: target)
    }

    func splitSpreads(_ selection: Set<Int>, fraction: Double, rtl: Bool, target: URL) throws -> Bool {
        guard (0.1...0.9).contains(fraction), !selection.isEmpty else { throw Problem("请检查切分位置与范围") }
        var order = [Int]()
        var boxes = [[Double]]()
        for (i, p) in pages.enumerated() {
            order.append(i + 1)
            if !selection.contains(i + 1) {
                boxes.append([])
                continue
            }
            order.append(i + 1)
            let left = p.box(Margins(right: -p.width * (1 - fraction)))
            let right = p.box(Margins(left: -p.width * fraction))
            boxes += rtl ? [right, left] : [left, right]
        }
        return try changedCopy(order: order, boxes: boxes, options: ["splitSpreads": true], target: target)
    }

    func cropWhite(
        _ selection: Set<Int>, padding: Double, target: URL, skipEmpty: Bool = false, progress: (Int) -> Void
    ) throws -> Int {
        guard (0...100).contains(padding) else { throw Problem("保留白边应为 0 至 100 mm") }
        let renderer = Renderer(self)
        let doc = try textDocument()
        let boxes = try pages.enumerated().map { i, p -> [Double] in
            try Task.checkCancellation()
            guard selection.contains(i + 1) else { return [] }
            progress(i + 1)
            if i.isMultiple(of: 64) { renderer.pdf = nil }
            return try autoreleasepool {
                guard let image = renderer.raster(i, 1600), let page = doc.page(at: i) else {
                    throw Problem("无法分析第 \(i+1) 页")
                }
                guard var ink = try inkBounds(image, p) else { return [] }
                for item in page.annotations {
                    let b = item.bounds
                    let a = p.displayPoint([b.minX, b.minY])
                    let c = p.displayPoint([b.maxX, b.maxY])
                    ink = ink.union(CGRect(x: a[0], y: a[1], width: c[0] - a[0], height: c[1] - a[1]).standardized)
                }
                return p.box(
                    Margins(
                        left: min(0, padding - ink.minX), top: min(0, padding - ink.minY),
                        right: min(0, ink.maxX + padding - p.width), bottom: min(0, ink.maxY + padding - p.height))
                )
            }
        }
        let count = boxes.filter { !$0.isEmpty }.count
        if skipEmpty && count == 0 { return 0 }
        guard count > 0 else { throw Problem("没有检测到可裁白边，空白页面已保留") }
        _ = try changedCopy(boxes: boxes, options: [:], target: target)
        return count
    }
}

struct Compression {
    var level = 0
    var megabytes = "5"
    var quality = 80.0
    var edge = 2400.0
    static let names = ["无损", "高清", "均衡", "极限", "指定大小", "自定义"]
    func write(_ file: Source, to target: URL, progress: (Int) -> Void) throws -> String {
        let profiles = [(4096, 0.88), (2400, 0.72), (1280, 0.45), (800, 0.30)]
        var candidates = [(Int, Double)]()
        var goal: Int64?
        switch level {
        case 1...3: candidates = [profiles[level - 1]]
        case 4:
            guard let mb = Recipe.parse(megabytes), mb >= 0.01 else { throw Problem("目标大小至少 0.01 MB") }
            goal = Int64(mb * 1_000_000)
            candidates = profiles
        case 5: candidates = [(Int(edge), quality / 100)]
        default: break
        }
        try file.check()
        let before = try FileStamp(file.url).size
        var best = before
        var winner = file.url
        let temp = try RevisionFolder()
        defer { withExtendedLifetime(temp) {} }
        var changed = 0
        for (i, profile) in ([(0, 0.0)] + candidates).enumerated() {
            try Task.checkCancellation()
            if let goal, best <= goal { break }
            progress(i + 1)
            let url = temp.url.appendingPathComponent("candidate-\(i).pdf")
            var options: [String: Any] = ["compact": true, "bw": true]
            if profile.0 > 0 { options["photos"] = ["edge": profile.0, "quality": profile.1] }
            var count = 0
            let warning = try file.changedCopy(options: options, target: url) { count = $0.changedImages ?? 0 }
            let size = try FileStamp(url).size
            if !warning && size < best {
                if winner != file.url { try FileManager.default.removeItem(at: winner) }
                best = size
                winner = url
                changed = count
            } else {
                try FileManager.default.removeItem(at: url)
            }
        }
        try file.check()
        try Task.checkCancellation()
        try FileManager.default.copyItem(at: winner, to: target)
        let status = goal.map { best <= $0 ? "已达到目标。" : "未达到目标，已保留最小结果。" } ?? ""
        let summary =
            best == before
            ? "保留原件字节。" : "优化 \(changed) 张图片，节省 \(decimal(Double(before-best)*100/Double(before),1))%。"
        return "\(before) → \(best) 字节。" + summary + status
    }
}
