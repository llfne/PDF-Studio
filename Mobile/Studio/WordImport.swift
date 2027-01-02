import CoreGraphics
import CoreText
import Foundation
import ImageIO
#if canImport(UIKit)
    import UIKit
#else
    import AppKit
#endif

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
        let settings = try deck.related(document, "settings")?.root
        if let scheme = try deck.related(document, "theme")?.root.child("themeElements")?.child("fontScheme") {
            writer.defaults.font.major = scheme.child("majorFont")?.child("latin")?.attr["typeface"]
            writer.defaults.font.minor = scheme.child("minorFont")?.child("latin")?.attr["typeface"]
            writer.defaults.font.apply(styles?.child("docDefaults")?.child("rPrDefault")?.child("rPr"))
        }
        let compatibility = settings?.child("compat")?.children.first { $0.word("name") == "compatibilityMode" }
        writer.legacyTableIndent = (compatibility?.number("val", 15) ?? 15) < 15
        writer.evenAndOdd = settings?.child("evenAndOddHeaders")?.on == true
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
        var major: String?, minor: String?
        var name = "Helvetica"
        var eastAsian = "PingFangSC-Regular"
        var size: CGFloat = 11, spacing: CGFloat = 0, rise: CGFloat = 0
        var bold = false, italic = false, underline = false, strike = false
        var ink = CGColor(gray: 0, alpha: 1)

        mutating func apply(_ run: Node?) {
            guard let run else { return }
            if let family = run.child("rFonts") {
                name = family.word("ascii") ?? family.word("hAnsi") ?? name
                eastAsian = family.word("eastAsia") ?? eastAsian
                if let theme = family.word("asciiTheme") ?? family.word("hAnsiTheme") {
                    let face = theme.hasPrefix("major") ? major : minor
                    if let face, !face.isEmpty { name = face }
                }
            }
            if let sz = run.child("sz") { size = min(512, max(1, sz.number("val", size * 2) / 2)) }
            if let space = run.child("spacing") { spacing = min(200, max(-size / 2, space.twips("val"))) }
            if let position = run.child("position") { rise = min(500, max(-500, position.number("val") / 2)) }
            if let alignment = run.child("vertAlign")?.word("val"), ["superscript", "subscript"].contains(alignment) {
                rise = size * (alignment == "superscript" ? 0.36 : -0.15)
                size *= 0.66
            }
            if let b = run.child("b") { bold = b.on }
            if let i = run.child("i") { italic = i.on }
            if let u = run.child("u") { underline = u.on }
            if let s = run.child("strike") { strike = s.on }
            if let color = run.child("color")?.wordColor("val") { ink = color }
        }

        func attributes(_ family: String) -> [NSAttributedString.Key: Any] {
            var font = OfficeXML.font(family, size: size)
            var traits = CTFontSymbolicTraits()
            if bold { traits.insert(.traitBold) }
            if italic { traits.insert(.traitItalic) }
            if !traits.isEmpty { font = CTFontCreateCopyWithSymbolicTraits(font, 0, nil, traits, traits) ?? font }
            var attrs: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): ink,
            ]
            if spacing != 0 { attrs[.init(kCTKernAttributeName as String)] = spacing }
            if rise != 0 { attrs[.init(kCTBaselineOffsetAttributeName as String)] = rise }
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
        var breakBefore = false, keepTogether = false, keepNext = false
        var topBorder: Border?, bottomBorder: Border?
        var list: String?
        var level = "0"
        var tabs = [CGFloat: NSTextAlignment]()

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
            if let rule = properties.child("pBdr") {
                if let top = rule.child("top") { topBorder = Border(top) }
                if let bottom = rule.child("bottom") { bottomBorder = Border(bottom) }
            }
            if let b = properties.child("keepLines") { keepTogether = b.on }
            if let b = properties.child("keepNext") { keepNext = b.on }
            if let b = properties.child("pageBreakBefore") { breakBefore = b.on }
            if let n = properties.child("numPr") {
                level = n.child("ilvl")?.word("val") ?? level
                list = n.child("numId")?.word("val") ?? list
            }
            for tab in properties.child("tabs")?.children ?? [] where tab.tag == "tab" {
                let pos = tab.twips("pos")
                switch tab.word("val") {
                case "clear": tabs[pos] = nil
                case "right", "end", "decimal": tabs[pos] = .right
                case "center": tabs[pos] = .center
                case "bar": break
                default: tabs[pos] = .left
                }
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

    private struct Border {
        var color: CGColor, width: CGFloat, gap: CGFloat, style: String
        init?(_ node: Node) {
            style = node.word("val") ?? "none"
            guard !["nil", "none", "0"].contains(style) else { return nil }
            color = node.wordColor("color") ?? CGColor(gray: 0, alpha: 1)
            width = max(0.125, min(12, node.number("sz", 4) / 8))
            gap = max(0, min(31, node.number("space")))
        }
        func stroke(_ ctx: CGContext, from a: CGPoint, to b: CGPoint) {
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.setStrokeColor(color)
            ctx.setLineWidth(width)
            if style == "dashed" { ctx.setLineDash(phase: 0, lengths: [3 * width, 2 * width]) }
            if style == "dotted" { ctx.setLineDash(phase: 0, lengths: [width, width]) }
            ctx.strokeLineSegments(between: [a, b])
        }
    }

    // An inline drawing is one glyph in Word's paragraph layout. Keep its
    // metrics in the line breaker, then paint at its final baseline position.
    private final class Picture: NSObject {
        static let key = NSAttributedString.Key("MarginIsle.InlineDrawing")
        let path: String
        let size: CGSize
        let crop: Node?
        init(path: String, size: CGSize, crop: Node?) {
            self.path = path
            self.size = size
            self.crop = crop
        }

        func append(to text: NSMutableAttributedString) throws {
            var callbacks = CTRunDelegateCallbacks(
                version: kCTRunDelegateCurrentVersion,
                dealloc: { Unmanaged<Picture>.fromOpaque($0).release() },
                getAscent: { Unmanaged<Picture>.fromOpaque($0).takeUnretainedValue().size.height },
                getDescent: { _ in 0 },
                getWidth: { Unmanaged<Picture>.fromOpaque($0).takeUnretainedValue().size.width })
            let ref = Unmanaged.passRetained(self)
            guard let delegate = CTRunDelegateCreate(&callbacks, ref.toOpaque()) else {
                ref.release()
                throw Problem("无法排版 Word 插图")
            }
            text.append(NSAttributedString(string: "\u{FFFC}", attributes: [
                Self.key: self, .init(kCTRunDelegateAttributeName as String): delegate,
                .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 0)
            ]))
        }
    }

    private enum Item {
        case line(CTLine, CGFloat, CGFloat, Bool)
        case border(Border, CGFloat, CGFloat, Bool)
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
        var overrides = [String: Node]()
        var counters = [String: [Int: Int]]()
        var paper = CGRect.zero, content = CGRect.zero
        var y: CGFloat = 0
        var pages = 0
        var active = false
        var legacyTableIndent = false, evenAndOdd = false
        var firstInSection = 1, normalStyle = "Normal"
        var defaultTableStyle: String?
        var headerY: CGFloat = 0, footerY: CGFloat = 0
        var section: Node?
        var runningParts = [String: String]()
        var pageNumberOffset = 0
        var pageNumber = "1"

        init(_ deck: Deck, _ document: Part, _ styleSheet: Node?, _ numbering: Node?, _ ctx: CGContext) {
            self.deck = deck
            self.document = document
            self.ctx = ctx
            let doc = styleSheet?.child("docDefaults")
            defaults.font.apply(doc?.child("rPrDefault")?.child("rPr"))
            defaults.apply(doc?.child("pPrDefault")?.child("pPr"))
            for s in styleSheet?.children ?? [] where s.tag == "style" {
                if let id = s.word("styleId") {
                    styles[id] = s
                    if ["1", "true"].contains(s.word("default") ?? "") {
                        if s.word("type") == "paragraph" { normalStyle = id }
                        if s.word("type") == "table" { defaultTableStyle = id }
                    }
                }
            }
            var abstract = [String: Node]()
            for n in numbering?.children ?? [] where n.tag == "abstractNum" {
                if let id = n.word("abstractNumId") { abstract[id] = n }
            }
            for n in numbering?.children ?? [] where n.tag == "num" {
                if let id = n.word("numId"), let ref = n.child("abstractNumId")?.word("val") {
                    lists[id] = abstract[ref]
                    overrides[id] = n
                }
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
            for block in body.wordContents {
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
            if let start = settings?.child("pgNumType"), start.word("start") != nil {
                pageNumberOffset = Int(start.number("start", 1)) - pages - 1
            }
            // Word links missing header/footer variants to the preceding
            // section. Keep separate references for first, even and default.
            for ref in settings?.children ?? [] where ["headerReference", "footerReference"].contains(ref.tag) {
                guard let path = document.paths[ref.attr["r:id"] ?? ""] else { throw unsupported("外部页眉页脚") }
                runningParts[ref.tag + (ref.word("type") ?? "default")] = path
            }
            headerY = margins?.twips("header", 36) ?? 36
            footerY = paper.height - (margins?.twips("footer", 36) ?? 36)
            firstInSection = pages + 1
            try nextPage()
            var lastSpace: CGFloat = 0
            for block in blocks {
                try Task.checkCancellation()
                try autoreleasepool {
                    switch block.tag {
                    case "p":
                        let format = paragraphFormat(block)
                        var lines = try rows(block, width: content.width, part: document)
                        if let initial = lines.first, case .space = initial.item {
                            lines[0] = Row(item: .space, height: max(0, initial.height - lastSpace))
                        }
                        lastSpace = 0
                        if let trailing = lines.last, case .space = trailing.item { lastSpace = trailing.height }
                        if (format.keepTogether || format.keepNext) && !format.breakBefore && y > content.minY {
                            let needed = lines.reduce(0) { $0 + $1.height } + (format.keepNext ? defaults.font.size * 1.2 : 0)
                            if needed <= content.height && y + needed > content.maxY { try nextPage() }
                        }
                        for row in lines {
                            if case .pageBreak = row.item { try nextPage(); continue }
                            if y + row.height > content.maxY + 0.01 {
                                if case .space = row.item { continue }
                                try nextPage()
                            }
                            try draw(row, x: content.minX, y: y)
                            y += row.height
                        }
                    case "tbl": lastSpace = 0; try table(block)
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
            let numberFormat = section?.child("pgNumType")?.word("fmt") ?? "decimal"
            pageNumber = OfficeXML.listNumber(pages + pageNumberOffset, kind: numberFormat)
            let box = Data(bytes: &paper, count: MemoryLayout<CGRect>.size)
            ctx.beginPDFPage([kCGPDFContextMediaBox: box] as CFDictionary)
            active = true
            ctx.textMatrix = .identity
            y = content.minY
            for kind in ["headerReference", "footerReference"] {
                let mode = section?.child("titlePg")?.on == true && pages == firstInSection ? "first" : (evenAndOdd && pages % 2 == 0 ? "even" : "default")
                guard let path = runningParts[kind + mode] else { continue }
                let region = try deck.part(path)
                let lines = try region.root.wordContents.flatMap { p -> [Row] in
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
            case .line(let line, let offset, let ascent, let pictures):
                let origin = CGPoint(x: x + offset, y: top - ascent)
                ctx.textPosition = origin
                CTLineDraw(line, ctx)
                guard pictures else { return }
                for run in CTLineGetGlyphRuns(line) as NSArray {
                    let glyphs = run as! CTRun
                    let attributes = CTRunGetAttributes(glyphs) as NSDictionary
                    guard let picture = attributes[Picture.key] as? Picture else { continue }
                    var pos = CGPoint.zero
                    CTRunGetPositions(glyphs, CFRange(location: 0, length: 1), &pos)
                    let box = CGRect(origin: CGPoint(x: origin.x + pos.x, y: origin.y + pos.y), size: picture.size)
                    let rect = try OfficeXML.imageRect(box, crop: picture.crop, flipped: false)
                    let data = try deck.data(picture.path, limit: 24 * 1024 * 1024)
                    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                   kCGImageSourceCreateThumbnailWithTransform: true,
                                   kCGImageSourceThumbnailMaxPixelSize: min(4096, max(128, max(rect.width, rect.height) * 3))] as CFDictionary
                    guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                          let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options) else { throw unsupported("图片格式") }
                    ctx.saveGState()
                    ctx.clip(to: box)
                    ctx.draw(image, in: rect)
                    ctx.restoreGState()
                }
            case .border(let border, let offset, let width, let above):
                let y = top - border.width / 2 - (above ? 0 : border.gap)
                border.stroke(ctx, from: CGPoint(x: x + offset, y: y), to: CGPoint(x: x + offset + width, y: y))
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

        func paragraphFormat(_ paragraph: Node, tableStyles: [Node] = []) -> Paragraph {
            let pPr = paragraph.child("pPr")
            let style = pPr?.child("pStyle")?.word("val") ?? normalStyle
            var p = defaults
            for s in tableStyles + chain(style) {
                p.apply(s.child("pPr"))
                p.font.apply(s.child("rPr"))
            }
            if styles[style] == nil, style.hasPrefix("Heading") || style == "Title" {
                p.font.size = style == "Title" ? 24 : 16
                p.font.bold = true
            }
            p.apply(pPr)
            return p
        }

        func listLabel(_ id: String, level: Int) throws -> (Node?, String) {
            func replacement(_ i: Int) -> Node? {
                overrides[id]?.children.first { $0.tag == "lvlOverride" && $0.word("ilvl") == String(i) }
            }
            func format(_ i: Int) -> Node? {
                replacement(i)?.child("lvl") ??
                    lists[id]?.children.first { $0.tag == "lvl" && $0.word("ilvl") == String(i) }
            }
            func start(_ i: Int) -> Int {
                Int((replacement(i)?.child("startOverride") ?? format(i)?.child("start"))?.number("val", 1) ?? 1)
            }
            var values = counters[id] ?? [:]
            for lower in values.keys where lower > level {
                let restart = Int(format(lower)?.child("lvlRestart")?.number("val", CGFloat(lower)) ?? CGFloat(lower))
                if restart > level { values[lower] = nil }
            }
            if let last = values[level] { values[level] = last + 1 } else { values[level] = start(level) }
            counters[id] = values
            let style = format(level)
            let kind = style?.child("numFmt")?.word("val") ?? "decimal"
            if kind == "none" { return (style, "") }
            guard style?.child("lvlPicBulletId") == nil else { throw unsupported("图片项目符号") }
            var label = style?.child("lvlText")?.word("val") ?? "%\(level + 1)."
            if kind == "bullet" {
                if label.unicodeScalars.contains(where: { $0.properties.generalCategory == .privateUse }) ||
                    style?.child("lvlText") == nil { label = "•" }
            } else {
                for i in 0...level where label.contains("%\(i + 1)") {
                    let fmt = style?.child("isLgl")?.on == true ? "decimal" : format(i)?.child("numFmt")?.word("val") ?? "decimal"
                    let index = values[i] ?? start(i)
                    label = label.replacingOccurrences(of: "%\(i + 1)", with: OfficeXML.listNumber(index, kind: fmt))
                }
            }
            return (style, label)
        }

        func rows(_ paragraph: Node, width: CGFloat, part: Part, tableStyles: [Node] = []) throws -> [Row] {
            let pPr = paragraph.child("pPr")
            var p = paragraphFormat(paragraph, tableStyles: tableStyles)
            let text = NSMutableAttributedString(string: "")
            if let id = p.list, id != "0" {
                guard let level = Int(p.level), (0...8).contains(level) else { throw unsupported("异常列表层级") }
                let (lvl, prefix) = try listLabel(id, level: level)
                if let ind = lvl?.child("pPr")?.child("ind"), pPr?.child("ind") == nil {
                    p.left = ind.twips("left", p.left)
                    p.first = -ind.twips("hanging")
                }
                if !prefix.isEmpty {
                    let suffix = lvl?.child("suff")?.word("val") ?? "tab"
                    let useTab = suffix == "tab" && p.first < 0
                    if useTab { p.tabs[p.left] = .left }
                    p.font.append(prefix + (useTab ? "\t" : suffix == "nothing" ? "" : " "), to: text)
                }
            }
            var output = [Row]()
            if p.breakBefore && y > content.minY { output.append(Row(item: .pageBreak, height: 0)) }
            if p.before > 0 { output.append(Row(item: .space, height: p.before)) }
            var first = true
            var pictures = false
            let usable = width - p.left - p.right
            guard usable >= 1, usable - p.first >= 1, max(abs(p.left), abs(p.right), abs(p.first)) < 14400 else {
                throw Problem("Word 段落缩进过大")
            }

            if let rule = p.topBorder {
                output.append(Row(item: .border(rule, p.left, usable, true), height: rule.width + rule.gap))
            }
            func flush() throws {
                guard text.length > 0 else { return }
                if !p.tabs.isEmpty && text.string.contains("\t") {
                    let style = NSMutableParagraphStyle()
                    let offset = p.left + (first ? p.first : 0)
                    style.tabStops = p.tabs.keys.sorted().compactMap { position in
                        let distance = position - offset
                        guard distance > 0, distance < 14400, let alignment = p.tabs[position] else { return nil }
                        return NSTextTab(textAlignment: alignment, location: distance)
                    }
                    text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
                }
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
                    // Office uses a font's line box, including external leading. Some
                    // Core Text fallbacks expose zero leading even for Office body styles.
                    let natural = max(a + d + leading, p.font.size * 1.2)
                    let height = p.lineMode == "exact" ? p.line : (p.lineMode == "atLeast" ? max(natural, p.line) : natural * p.line)
                    guard height > 0, height <= content.height, output.count < 50000 else { throw unsupported("过高或过长的段落") }
                    let offset = p.left + indent + p.xOffset(available, used)
                    output.append(Row(item: .line(line, offset, a + max(0, height - a - d) * 0.75, pictures), height: height))
                    first = false
                }
                text.mutableString.setString("")
                pictures = false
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
                case "hyperlink", "ins", "smartTag", "moveTo", "sdtContent", "bdo", "dir":
                    for item in element.children { try visit(item, font: font) }
                case "sdt":
                    if let contents = element.child("sdtContent") { try visit(contents, font: font) }
                case "fldSimple":
                    if element.word("instr")?.split(separator: " ").first?.uppercased() == "PAGE" {
                        font.append(pageNumber, to: text)
                    } else { for item in element.children { try visit(item, font: font) } }
                case "instrText": field += element.text
                case "fldChar":
                    switch element.word("fldCharType") {
                    case "begin": field = ""; replaceResult = false
                    case "separate":
                        if field.split(separator: " ").first?.uppercased() == "PAGE" {
                            font.append(pageNumber, to: text)
                            replaceResult = true
                        }
                    case "end": field = ""; replaceResult = false
                    default: break
                    }
                case "drawing":
                    guard let inline = element.child("inline"), let extent = inline.child("extent"),
                          let fill = inline.child("graphic")?.child("graphicData")?.child("pic")?.child("blipFill"),
                          let rel = fill.child("blip")?.attr["r:embed"], let path = part.paths[rel] else {
                        throw unsupported("浮动对象、外部插图或图表")
                    }
                    let width = extent.pt("cx"), height = extent.pt("cy")
                    guard min(width, height) > 0 else { throw Problem("Word 插图尺寸无效") }
                    let scale = min(1, (usable - max(0, p.first)) / width, content.height / height)
                    let size = CGSize(width: width * scale, height: height * scale)
                    try Picture(path: path, size: size, crop: fill.child("srcRect")).append(to: text)
                    pictures = true
                case "pPr", "rPr", "del", "moveFrom", "bookmarkStart", "bookmarkEnd", "proofErr", "permStart", "permEnd",
                     "commentRangeStart", "commentRangeEnd", "commentReference", "lastRenderedPageBreak",
                     "softHyphen", "smartTagPr", "moveFromRangeStart", "moveFromRangeEnd", "moveToRangeStart", "moveToRangeEnd":
                    break
                default: throw unsupported("内容（\(element.tag)）")
                }
            }
            for child in paragraph.children { try visit(child, font: p.font) }
            if first && text.length == 0 { p.font.append(" ", to: text) }
            try flush()
            if let rule = p.bottomBorder {
                output.append(Row(item: .border(rule, p.left, usable, false), height: rule.width + rule.gap))
            }
            if p.after > 0 { output.append(Row(item: .space, height: p.after)) }
            return output
        }

        private struct Cell {
            let x: CGFloat, width: CGFloat, top: CGFloat, left: CGFloat, bottom: CGFloat
            let lines: [Row], fill: CGColor?, alignment: String?
            let rules: [Node]
            let start: Int, span: Int
            var end: Int
            var required: CGFloat { top + lines.reduce(0) { $0 + $1.height } + bottom }
        }

        func table(_ table: Node) throws {
            let properties = table.child("tblPr")
            guard properties?.child("tblpPr") == nil else { throw unsupported("浮动表格") }
            let base = chain(properties?.child("tblStyle")?.word("val") ?? defaultTableStyle)
            let styles = base.compactMap { $0.child("tblPr") } + [properties].compactMap { $0 }
            let grid = table.child("tblGrid")?.children.filter { $0.tag == "gridCol" }.map { $0.twips("w") } ?? []
            let trs = table.wordContents.filter { $0.tag == "tr" }
            guard !trs.isEmpty, grid.count <= 256 else { throw unsupported("空表格或复杂表格") }
            let total = grid.reduce(0, +)
            let available = min(content.width, total > 0 ? total : content.width)
            let alignment = styles.compactMap { $0.child("jc")?.word("val") }.last
            let tableMargins = styles.compactMap { $0.child("tblCellMar") }
            let tableBorders = styles.compactMap { $0.child("tblBorders") }
            let look = properties?.child("tblLook")
            let visualFlags = Int(look?.word("val") ?? "0", radix: 16) ?? 0
            func flag(_ name: String, _ mask: Int) -> Bool {
                if let explicit = look?.word(name) { return ["1", "true"].contains(explicit) }
                return (visualFlags & mask) != 0
            }
            func margin(_ side: String, _ options: [Node], _ fallback: CGFloat) -> CGFloat {
                for option in options.reversed() {
                    let alias = side == "left" ? "start" : side == "right" ? "end" : side
                    if let edge = option.child(side) ?? option.child(alias) {
                        return edge.word("type") == "nil" ? 0 : max(0, edge.twips("w"))
                    }
                }
                return fallback
            }
            let indent = styles.compactMap { $0.child("tblInd")?.twips("w") }.last ?? 0
            let offset: CGFloat
            switch alignment {
            case "center": offset = (content.width - available) / 2
            case "right", "end": offset = content.width - available
            default:
                // Word compatibility mode <= 14 aligns the first cell's text
                // with the left page margin rather than its outside border.
                offset = indent - (legacyTableIndent ? margin("left", tableMargins, 5.4) : 0)
            }

            // Preserve vertically merged cells by laying out connected rows as a
            // group before placing a page break. No row extends over a page edge.
            var rowsOfCells = [[Int]](), cells = [Cell](), heights = [CGFloat]()
            var pending = [Int: Int]()
            for (r, tr) in trs.enumerated() {
                try Task.checkCancellation()
                let nodes = tr.wordContents.filter { $0.tag == "tc" }
                let rowPr = tr.child("trPr")
                guard !nodes.isEmpty, nodes.count <= 256,
                      rowPr?.child("gridBefore") == nil, rowPr?.child("gridAfter") == nil
                else { throw unsupported("非规则表格") }
                var col = 0, x = content.minX + offset
                let fixed = rowPr?.child("trHeight")
                var height = max(0, fixed?.twips("val") ?? 0)
                var indices = [Int](), nextPending = [Int: Int]()
                for (column, node) in nodes.enumerated() {
                    let tc = node.child("tcPr")
                    let children = node.wordContents
                    let span = Int(tc?.child("gridSpan")?.number("val", 1) ?? 1)
                    guard span > 0, span <= 256, tc?.child("hMerge") == nil, tc?.child("textDirection") == nil,
                          !children.contains(where: { !["p", "tcPr", "bookmarkStart", "bookmarkEnd", "proofErr"].contains($0.tag) })
                    else { throw unsupported("嵌套、竖排或非规则表格") }
                    var width = available / CGFloat(nodes.count)
                    if total > 0 {
                        guard col + span <= grid.count else { throw unsupported("表格列宽") }
                        width = grid[col..<(col + span)].reduce(0, +) * available / total
                    }
                    defer { col += span; x += width }
                    let paragraphs = children.filter { $0.tag == "p" }
                    let merge = tc?.child("vMerge")
                    if merge != nil, merge?.word("val") != "restart" {
                        guard let from = pending[col], cells[from].span == span,
                              paragraphs.allSatisfy({ $0.children.allSatisfy { ["pPr", "proofErr"].contains($0.tag) } })
                        else { throw unsupported("异常跨行合并") }
                        cells[from].end = r
                        nextPending[col] = from
                        continue
                    }
                    var regions = [String]()
                    if !flag("noVBand", 0x400) { regions.append(column % 2 == 0 ? "band1Vert" : "band2Vert") }
                    if !flag("noHBand", 0x200) {
                        let index = r - (flag("firstRow", 0x20) ? 1 : 0)
                        regions.append(index % 2 == 0 ? "band1Horz" : "band2Horz")
                    }
                    if column == 0 && flag("firstColumn", 0x80) { regions.append("firstCol") }
                    if column + 1 == nodes.count && flag("lastColumn", 0x100) { regions.append("lastCol") }
                    if r == 0 && flag("firstRow", 0x20) { regions.append("firstRow") }
                    if r + 1 == trs.count && flag("lastRow", 0x40) { regions.append("lastRow") }
                    var local = base
                    for region in regions {
                        for style in base {
                            if let option = style.children.first(where: { $0.tag == "tblStylePr" && $0.word("type") == region }) {
                                local.append(option)
                            }
                        }
                    }
                    let options = local.compactMap { $0.child("tcPr") } + [tc].compactMap { $0 }
                    let margins = tableMargins + options.compactMap { $0.child("tcMar") }
                    let left = margin("left", margins, 5.4), right = margin("right", margins, 5.4)
                    let inner = width - left - right
                    guard inner > 0 else { throw unsupported("过窄的表格列") }
                    let lines = try paragraphs.flatMap { try rows($0, width: inner, part: document, tableStyles: local) }
                    for line in lines { if case .pageBreak = line.item { throw unsupported("表内分页") } }
                    let fill = options.compactMap { $0.child("shd") }.last?.wordColor("fill")
                    let cell = Cell(x: x, width: width, top: margin("top", margins, 0), left: left,
                        bottom: margin("bottom", margins, 0), lines: lines, fill: fill,
                        alignment: options.compactMap { $0.child("vAlign")?.word("val") }.last,
                        rules: options.compactMap { $0.child("tcBorders") }, start: r, span: span, end: r)
                    if merge != nil { nextPending[col] = cells.count }
                    else { height = max(height, cell.required) }
                    indices.append(cells.count)
                    cells.append(cell)
                }
                if fixed?.word("hRule") == "exact", let requested = fixed?.twips("val"), height > requested + 1 {
                    throw unsupported("文字超出固定行高的表格")
                }
                rowsOfCells.append(indices)
                heights.append(max(1, height))
                pending = nextPending
            }
            // Some editors leave a lone vMerge restart after a row is deleted.
            // Such a cell must still contribute its full height to its own row.
            for cell in cells {
                let measured = heights[cell.start...cell.end].reduce(0, +)
                heights[cell.end] += max(0, cell.required - measured)
            }
            var boundaries: [CGFloat] = [0]
            for height in heights { boundaries.append(boundaries.last! + height) }
            var start = 0
            while start < trs.count {
                try Task.checkCancellation()
                var end = start
                var row = start
                while row <= end {
                    for i in rowsOfCells[row] { end = max(end, cells[i].end) }
                    row += 1
                }
                let height = boundaries[end + 1] - boundaries[start]
                guard height <= content.height else { throw unsupported("跨页合并或超长表格行") }
                if y + height > content.maxY { try nextPage() }
                for i in rowsOfCells[start...end].joined() {
                    let cell = cells[i]
                    let top = y + boundaries[cell.start] - boundaries[start]
                    let h = boundaries[cell.end + 1] - boundaries[cell.start]
                    let rect = CGRect(x: cell.x, y: paper.height - top - h, width: cell.width, height: h)
                    if let fill = cell.fill { ctx.setFillColor(fill); ctx.fill(rect) }
                    let a = CGPoint(x: rect.minX, y: rect.maxY), b = CGPoint(x: rect.maxX, y: rect.maxY)
                    let c = CGPoint(x: rect.minX, y: rect.minY), d = CGPoint(x: rect.maxX, y: rect.minY)
                    func edge(_ side: String, _ key: String, _ p: CGPoint, _ q: CGPoint) {
                        let rule = cell.rules.compactMap { $0.child(side) }.last ?? tableBorders.compactMap { $0.child(key) }.last
                        if let rule { Border(rule)?.stroke(ctx, from: p, to: q) }
                    }
                    edge("left", abs(cell.x - content.minX - offset) < 0.01 ? "left" : "insideV", a, c)
                    edge("right", abs(rect.maxX - content.minX - offset - available) < 0.01 ? "right" : "insideV", b, d)
                    edge("top", cell.start == 0 ? "top" : "insideH", a, b)
                    edge("bottom", cell.end + 1 == trs.count ? "bottom" : "insideH", c, d)
                    let extra = max(0, h - cell.required)
                    var pen = top + cell.top + (cell.alignment == "bottom" ? extra : cell.alignment == "center" ? extra / 2 : 0)
                    for line in cell.lines {
                        try draw(line, x: cell.x + cell.left, y: pen)
                        pen += line.height
                    }
                }
                y += height
                start = end + 1
            }
        }
    }
}

private extension OfficeXML.Node {
    // A content control can wrap whole paragraphs, table rows, or cells.
    // Only expose its visible contents, never the bound data or metadata.
    var wordContents: [OfficeXML.Node] {
        children.flatMap { child -> [OfficeXML.Node] in
            if child.tag == "sdt", let content = child.child("sdtContent") { return content.wordContents }
            if ["ins", "moveTo", "customXml"].contains(child.tag) { return child.wordContents }
            return [child]
        }
    }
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
