import CoreGraphics
import CoreText
import Foundation
import ImageIO

// An offline, flowing DOCX reader. Leave the input untouched. Unsupported
// visible objects stop conversion instead of silently exporting an empty box.
enum WordImport {
    private typealias Node = OfficeXML.Node
    private typealias Part = OfficeXML.Part
    private typealias Deck = OfficeXML.Deck

    static func convert(_ input: URL, to output: URL) throws {
        let fm = FileManager.default
        guard input.isFileURL, output.isFileURL, !fm.fileExists(atPath: output.path) else {
            throw Problem("请另存为新的 PDF 文件")
        }
        let deck = try Deck(input)
        let document = try deck.part("word/document.xml")
        guard let body = document.root.child("body") else { throw Problem("找不到 Word 文稿正文") }
        let styles = try deck.related(document, "styles")?.root
        let numbering = try deck.related(document, "numbering")?.root
        let tmp = output.deletingLastPathComponent().appendingPathComponent(".word-\(UUID()).pdf")
        defer { try? fm.removeItem(at: tmp) }
        guard let ctx = CGContext(tmp as CFURL, mediaBox: nil, nil) else { throw Problem("无法创建 Word 转换副本") }
        let writer = Writer(deck, document, styles, numbering, ctx)
        do {
            defer { writer.finish() }
            try writer.draw(body)
        }
        try Task.checkCancellation()
        guard writer.pages > 0, CGPDFDocument(tmp as CFURL)?.numberOfPages == writer.pages else {
            throw Problem("文稿转换失败，请先在 Word 中导出 PDF")
        }
        try fm.moveItem(at: tmp, to: output)
    }

    private struct Font {
        var name = "Helvetica"
        var eastAsian = "PingFangSC-Regular"
        var size: CGFloat = 11
        var bold = false, italic = false, underline = false, strike = false
        var ink = CGColor(gray: 0, alpha: 1)

        mutating func apply(_ run: Node?) {
            guard let run else { return }
            if let family = run.child("rFonts") {
                name = family.word("ascii") ?? family.word("hAnsi") ?? name
                eastAsian = family.word("eastAsia") ?? eastAsian
            }
            if let sz = run.child("sz") { size = min(512, max(1, sz.number("val", size * 2) / 2)) }
            if let b = run.child("b") { bold = b.on }
            if let i = run.child("i") { italic = i.on }
            if let u = run.child("u") { underline = u.on }
            if let s = run.child("strike") { strike = s.on }
            if let color = run.child("color")?.wordColor("val") { ink = color }
        }

        func attributes(_ family: String) -> [NSAttributedString.Key: Any] {
            var font = CTFontCreateWithName(family as CFString, size, nil)
            var traits = CTFontSymbolicTraits()
            if bold { traits.insert(.traitBold) }
            if italic { traits.insert(.traitItalic) }
            if !traits.isEmpty { font = CTFontCreateCopyWithSymbolicTraits(font, size, nil, traits, traits) ?? font }
            var attrs: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): ink,
            ]
            if underline { attrs[.init(kCTUnderlineStyleAttributeName as String)] = 1 }
            if strike { attrs[.init("NSStrikethrough")] = 1 }
            return attrs
        }

        func append(_ string: String, to text: NSMutableAttributedString) {
            guard !string.isEmpty else { return }
            let start = text.length
            text.append(NSAttributedString(string: string, attributes: attributes(name)))
            let range = NSRange(location: 0, length: (string as NSString).length)
            guard let regex = eastAsianCharacters else { return }
            regex.enumerateMatches(in: string, range: range) { hit, _, _ in
                guard let match = hit?.range else { return }
                text.addAttributes(attributes(eastAsian), range: NSRange(location: start + match.location, length: match.length))
            }
        }
    }

    private static let eastAsianCharacters = try? NSRegularExpression(pattern: #"[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}　-〿]+"#)

    private struct Paragraph {
        var font = Font()
        var before: CGFloat = 0, after: CGFloat = 0
        var left: CGFloat = 0, right: CGFloat = 0, first: CGFloat = 0
        var line: CGFloat = 1, lineMode = "auto"
        var align = "left"
        var breakBefore = false
        var list: String?
        var level = "0"

        mutating func apply(_ properties: Node?) {
            guard let properties else { return }
            if let spacing = properties.child("spacing") {
                before = spacing.twips("before", before)
                after = spacing.twips("after", after)
                if spacing.word("line") != nil {
                    lineMode = spacing.word("lineRule") ?? "auto"
                    line = spacing.number("line", 240) / (lineMode == "auto" ? 240 : 20)
                }
            }
            if let ind = properties.child("ind") {
                left = ind.twips("left", ind.twips("start", left))
                right = ind.twips("right", ind.twips("end", right))
                first = ind.word("hanging") == nil ? ind.twips("firstLine", first) : -ind.twips("hanging")
            }
            align = properties.child("jc")?.word("val") ?? align
            if let b = properties.child("pageBreakBefore") { breakBefore = b.on }
            if let n = properties.child("numPr") {
                level = n.child("ilvl")?.word("val") ?? level
                list = n.child("numId")?.word("val") ?? list
            }
        }

        func xOffset(_ width: CGFloat, _ used: CGFloat) -> CGFloat {
            switch align {
            case "center": return max(0, width - used) / 2
            case "end", "right": return max(0, width - used)
            default: return 0
            }
        }
    }

    private enum Item {
        case line(CTLine, CGFloat, CGFloat)
        case picture(String, CGFloat, CGFloat)
        case pageBreak, space
    }
    private struct Row {
        let item: Item
        let height: CGFloat
    }

    private final class Writer {
        let deck: Deck, document: Part, ctx: CGContext
        var defaults = Paragraph()
        var styles = [String: Node]()
        var lists = [String: Node]()
        var counters = [String: Int]()
        var paper = CGRect.zero, content = CGRect.zero
        var y: CGFloat = 0
        var pages = 0
        var active = false
        var header = [Row](), footer = [Row]()
        var headerY: CGFloat = 0, footerY: CGFloat = 0
        var section: Node?

        init(_ deck: Deck, _ document: Part, _ styleSheet: Node?, _ numbering: Node?, _ ctx: CGContext) {
            self.deck = deck
            self.document = document
            self.ctx = ctx
            let doc = styleSheet?.child("docDefaults")
            defaults.font.apply(doc?.child("rPrDefault")?.child("rPr"))
            defaults.apply(doc?.child("pPrDefault")?.child("pPr"))
            for s in styleSheet?.children ?? [] where s.tag == "style" {
                if let id = s.word("styleId") { styles[id] = s }
            }
            var abstract = [String: Node]()
            for n in numbering?.children ?? [] where n.tag == "abstractNum" {
                if let id = n.word("abstractNumId") { abstract[id] = n }
            }
            for n in numbering?.children ?? [] where n.tag == "num" {
                if let id = n.word("numId"), let ref = n.child("abstractNumId")?.word("val") { lists[id] = abstract[ref] }
            }
        }

        func unsupported(_ name: String) -> Problem {
            Problem("此 Word 文稿包含暂不支持的\(name)，请先在 Word 中导出 PDF 以保留排版。")
        }

        func finish() {
            if active { ctx.endPDFPage() }
            ctx.closePDF()
        }

        func draw(_ body: Node) throws {
            var blocks = [Node]()
            for block in body.children {
                if block.tag == "sectPr" { continue }
                blocks.append(block)
                if let settings = block.child("pPr")?.child("sectPr") {
                    try layout(blocks, settings)
                    blocks.removeAll(keepingCapacity: true)
                }
            }
            if !blocks.isEmpty || pages == 0 { try layout(blocks, body.child("sectPr")) }
        }

        func layout(_ blocks: [Node], _ settings: Node?) throws {
            guard (settings?.child("cols")?.number("num", 1) ?? 1) == 1 else { throw unsupported("多栏分节") }
            let size = settings?.child("pgSz"), margins = settings?.child("pgMar")
            paper = CGRect(x: 0, y: 0, width: size?.twips("w", 595.28) ?? 595.28, height: size?.twips("h", 841.89) ?? 841.89)
            let l = margins?.twips("left", 72) ?? 72, t = margins?.twips("top", 72) ?? 72
            let r = margins?.twips("right", 72) ?? 72, b = margins?.twips("bottom", 72) ?? 72
            content = CGRect(x: l, y: t, width: paper.width - l - r, height: paper.height - t - b)
            guard min(l, r, t, b) >= 0, min(content.size.width, content.size.height) >= 16,
                  max(paper.width, paper.height) <= 14400, min(paper.size.width, paper.size.height) > 0 else {
                throw Problem("Word 页面尺寸或页边距无效")
            }
            section = settings
            headerY = margins?.twips("header", 36) ?? 36
            footerY = paper.height - (margins?.twips("footer", 36) ?? 36)
            try nextPage()
            for block in blocks {
                try Task.checkCancellation()
                try autoreleasepool {
                    switch block.tag {
                    case "p":
                        for row in try rows(block, width: content.width, part: document) {
                            if case .pageBreak = row.item { try nextPage(); continue }
                            if y + row.height > content.maxY + 0.01 {
                                if case .space = row.item { continue }
                                try nextPage()
                            }
                            try draw(row, x: content.minX, y: y)
                            y += row.height
                        }
                    case "tbl": try table(block)
                    case "bookmarkStart", "bookmarkEnd", "proofErr", "permStart", "permEnd": break
                    default: throw unsupported("内容（\(block.tag)）")
                    }
                }
            }
        }

        func nextPage() throws {
            try Task.checkCancellation()
            guard pages < 2000 else { throw Problem("文稿超过 2000 页，请分批处理") }
            if active { ctx.endPDFPage() }
            pages += 1
            let box = Data(bytes: &paper, count: MemoryLayout<CGRect>.size)
            ctx.beginPDFPage([kCGPDFContextMediaBox: box] as CFDictionary)
            active = true
            ctx.textMatrix = .identity
            y = content.minY
            for kind in ["headerReference", "footerReference"] {
                let refs = section?.children.filter { $0.tag == kind } ?? []
                let mode = section?.child("titlePg")?.on == true && pages == 1 ? "first" : (pages % 2 == 0 ? "even" : "default")
                guard let ref = refs.first(where: { $0.word("type") == mode }) ?? refs.first(where: { $0.word("type") == "default" }) else { continue }
                guard let path = document.paths[ref.attr["r:id"] ?? ""] else { throw unsupported("外部页眉页脚") }
                let region = try deck.part(path)
                let lines = try region.root.children.flatMap { p -> [Row] in
                    guard p.tag == "p" else { throw unsupported("复杂页眉页脚") }
                    return try rows(p, width: content.width, part: region)
                }
                var top = kind == "headerReference" ? headerY : footerY - lines.reduce(0) { $0 + $1.height }
                for line in lines { try draw(line, x: content.minX, y: top); top += line.height }
            }
        }

        func draw(_ row: Row, x: CGFloat, y: CGFloat) throws {
            let top = paper.height - y
            switch row.item {
            case .line(let line, let offset, let ascent):
                ctx.textPosition = CGPoint(x: x + offset, y: top - ascent)
                CTLineDraw(line, ctx)
            case .picture(let path, let offset, let width):
                let data = try deck.data(path, limit: 24 * 1024 * 1024)
                let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                               kCGImageSourceCreateThumbnailWithTransform: true,
                               kCGImageSourceThumbnailMaxPixelSize: min(4096, max(width, row.height) * 3)] as CFDictionary
                guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options) else { throw unsupported("图片格式") }
                ctx.draw(image, in: CGRect(x: x + offset, y: top - row.height, width: width, height: row.height))
            case .space, .pageBreak: break
            }
        }

        func chain(_ name: String?) -> [Node] {
            var current = name
            var stack = [Node]()
            while let key = current, let style = styles[key], stack.count < 16 {
                stack.append(style)
                current = style.child("basedOn")?.word("val")
            }
            return stack.reversed()
        }

        func rows(_ paragraph: Node, width: CGFloat, part: Part) throws -> [Row] {
            let pPr = paragraph.child("pPr")
            let style = pPr?.child("pStyle")?.word("val") ?? "Normal"
            var p = defaults
            for s in chain(style) {
                p.apply(s.child("pPr"))
                p.font.apply(s.child("rPr"))
            }
            if styles[style] == nil, style.hasPrefix("Heading") || style == "Title" {
                p.font.size = style == "Title" ? 24 : 16
                p.font.bold = true
            }
            p.apply(pPr)
            let text = NSMutableAttributedString(string: "")
            if let id = p.list, id != "0" {
                let lvl = lists[id]?.children.first(where: { $0.tag == "lvl" && $0.word("ilvl") == p.level })
                let key = id + "-" + p.level
                let number = counters[key] ?? Int(lvl?.child("start")?.number("val", 1) ?? 1)
                counters[key] = number + 1
                let prefix = lvl?.child("numFmt")?.word("val") == "bullet" ? "• " : "\(number). "
                if let ind = lvl?.child("pPr")?.child("ind"), pPr?.child("ind") == nil {
                    p.left = ind.twips("left", p.left)
                    p.first = -ind.twips("hanging")
                }
                p.font.append(prefix, to: text)
            }
            var output = [Row]()
            if p.breakBefore && y > content.minY { output.append(Row(item: .pageBreak, height: 0)) }
            if p.before > 0 { output.append(Row(item: .space, height: p.before)) }
            var first = true
            let usable = width - p.left - p.right
            guard usable >= 1, usable - p.first >= 1, max(abs(p.left), abs(p.right), abs(p.first)) < 14400 else {
                throw Problem("Word 段落缩进过大")
            }

            func flush() throws {
                guard text.length > 0 else { return }
                let setter = CTTypesetterCreateWithAttributedString(text)
                var pos = 0
                while pos < text.length {
                    try Task.checkCancellation()
                    let indent = first ? p.first : 0
                    let available = usable - indent
                    let length = CTTypesetterSuggestLineBreak(setter, pos, Double(available))
                    guard length > 0 else { throw Problem("Word 段落过窄，无法排版") }
                    var line = CTTypesetterCreateLine(setter, CFRange(location: pos, length: length))
                    pos += length
                    if p.align == "both", pos < text.length {
                        line = CTLineCreateJustifiedLine(line, 1, Double(available)) ?? line
                    }
                    var a: CGFloat = 0, d: CGFloat = 0, leading: CGFloat = 0
                    let used = CGFloat(CTLineGetTypographicBounds(line, &a, &d, &leading)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
                    let natural = max(a + d + leading, p.font.size)
                    let height = p.lineMode == "exact" ? p.line : (p.lineMode == "atLeast" ? max(natural, p.line) : natural * p.line)
                    guard height > 0, height <= content.height, output.count < 50000 else { throw unsupported("过高或过长的段落") }
                    let offset = p.left + indent + p.xOffset(available, used)
                    output.append(Row(item: .line(line, offset, a + max(0, height - a - d) / 2), height: height))
                    first = false
                }
                text.mutableString.setString("")
            }

            var field = "", replaceResult = false
            func visit(_ element: Node, font: Font) throws {
                switch element.tag {
                case "r":
                    let properties = element.child("rPr")
                    var f = font
                    for s in chain(properties?.child("rStyle")?.word("val")) { f.apply(s.child("rPr")) }
                    f.apply(properties)
                    if properties?.child("vanish")?.on == true { return }
                    for item in element.children { try visit(item, font: f) }
                case "t":
                    if !replaceResult { font.append(element.text, to: text) }
                case "tab": font.append("\t", to: text)
                case "noBreakHyphen": font.append("‑", to: text)
                case "br", "cr":
                    if element.word("type") == "page" {
                        try flush()
                        output.append(Row(item: .pageBreak, height: 0))
                        first = false
                    } else if element.word("type") == "column" { throw unsupported("分栏") }
                    else { font.append("\n", to: text) }
                case "hyperlink", "ins", "smartTag", "moveTo", "sdtContent":
                    for item in element.children { try visit(item, font: font) }
                case "sdt":
                    if let contents = element.child("sdtContent") { try visit(contents, font: font) }
                case "fldSimple":
                    if element.word("instr")?.split(separator: " ").first?.uppercased() == "PAGE" {
                        font.append(String(pages), to: text)
                    } else { for item in element.children { try visit(item, font: font) } }
                case "instrText": field += element.text
                case "fldChar":
                    switch element.word("fldCharType") {
                    case "begin": field = ""; replaceResult = false
                    case "separate":
                        if field.split(separator: " ").first?.uppercased() == "PAGE" {
                            font.append(String(pages), to: text)
                            replaceResult = true
                        }
                    case "end": field = ""; replaceResult = false
                    default: break
                    }
                case "drawing":
                    guard let inline = element.child("inline"), let extent = inline.child("extent"),
                          let image = inline.child("graphic")?.child("graphicData")?.child("pic")?.child("blipFill")?.child("blip"),
                          let rel = image.attr["r:embed"], let path = part.paths[rel] else {
                        throw unsupported("浮动对象、外部插图或图表")
                    }
                    let width = extent.pt("cx"), height = extent.pt("cy")
                    guard min(width, height) > 0 else { throw Problem("Word 插图尺寸无效") }
                    try flush()
                    let scale = min(1, usable / width, content.height / height)
                    let left = p.left + p.xOffset(usable, width * scale)
                    output.append(Row(item: .picture(path, left, width * scale), height: height * scale))
                    first = false
                case "pPr", "rPr", "del", "moveFrom", "bookmarkStart", "bookmarkEnd", "proofErr", "permStart", "permEnd",
                     "commentRangeStart", "commentRangeEnd", "commentReference", "lastRenderedPageBreak",
                     "softHyphen", "smartTagPr", "bdo", "moveFromRangeStart", "moveFromRangeEnd", "moveToRangeStart", "moveToRangeEnd":
                    break
                default: throw unsupported("内容（\(element.tag)）")
                }
            }
            for child in paragraph.children { try visit(child, font: p.font) }
            if first && text.length == 0 { p.font.append(" ", to: text) }
            try flush()
            if p.after > 0 { output.append(Row(item: .space, height: p.after)) }
            return output
        }

        func table(_ table: Node) throws {
            let grid = table.child("tblGrid")?.children.filter { $0.tag == "gridCol" }.map { $0.twips("w") } ?? []
            let trs = table.children.filter { $0.tag == "tr" }
            guard !trs.isEmpty else { throw unsupported("空表格或复杂表格") }
            let total = grid.reduce(0, +)
            let available = min(content.width, total > 0 ? total : content.width)
            let alignment = table.child("tblPr")?.child("jc")?.word("val")
            let offset = alignment == "center" ? (content.width - available) / 2 : (alignment == "right" ? content.width - available : 0)
            for tr in trs {
                try Task.checkCancellation()
                let cells = tr.children.filter { $0.tag == "tc" }
                guard !cells.isEmpty, cells.count <= 256 else { throw unsupported("复杂表格") }
                var col = 0
                var columns = [(CGFloat, [Row], CGColor?)]()
                var height: CGFloat = tr.child("trPr")?.child("trHeight")?.twips("val") ?? 0
                for cell in cells {
                    let properties = cell.child("tcPr")
                    let span = Int(properties?.child("gridSpan")?.number("val", 1) ?? 1)
                    guard span > 0, span <= 256, properties?.child("vMerge") == nil,
                          !cell.children.contains(where: { !["p", "tcPr", "bookmarkStart", "bookmarkEnd", "proofErr"].contains($0.tag) })
                    else { throw unsupported("跨行合并或嵌套表格") }
                    var width = available / CGFloat(cells.count)
                    if total > 0 {
                        guard col + span <= grid.count else { throw unsupported("表格列宽") }
                        width = grid[col..<(col + span)].reduce(0, +) * available / total
                    }
                    col += span
                    let lines = try cell.children.filter { $0.tag == "p" }.flatMap { try rows($0, width: width - 10, part: document) }
                    for line in lines { if case .pageBreak = line.item { throw unsupported("表内分页") } }
                    height = max(height, lines.reduce(0) { $0 + $1.height } + 6)
                    columns.append((width, lines, properties?.child("shd")?.wordColor("fill")))
                }
                guard height <= content.height else { throw unsupported("超长表格行") }
                if y + height > content.maxY { try nextPage() }
                var x = content.minX + offset
                for (width, lines, fill) in columns {
                    let rect = CGRect(x: x, y: paper.height - y - height, width: width, height: height)
                    if let fill { ctx.setFillColor(fill); ctx.fill(rect) }
                    ctx.setStrokeColor(gray: 0.53, alpha: 1)
                    ctx.stroke(rect, width: 0.45)
                    var top = y + 3
                    for line in lines {
                        try draw(line, x: x + 5, y: top)
                        top += line.height
                    }
                    x += width
                }
                y += height
            }
        }
    }
}

private extension OfficeXML.Node {
    func word(_ key: String) -> String? { attr["w:" + key] ?? attr[key] }
    func number(_ key: String, _ fallback: CGFloat = 0) -> CGFloat {
        value("w:" + key, value(key, fallback))
    }
    func twips(_ key: String, _ fallback: CGFloat = 0) -> CGFloat { number(key, fallback * 20) / 20 }
    var on: Bool { !["0", "false", "off", "none"].contains(word("val") ?? "true") }
    func wordColor(_ key: String) -> CGColor? {
        guard let raw = word(key), raw.count == 6, let rgb = Int(raw, radix: 16) else { return nil }
        return CGColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}
