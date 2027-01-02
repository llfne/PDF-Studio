import CoreGraphics
import CoreText
import Foundation
import ImageIO
import ZIPFoundation

#if canImport(UIKit)
    import UIKit
#else
    import AppKit
#endif

// Read only OOXML parts referenced by the presentation. No external relationships,
// embedded executables, or paths from the archive are ever opened on disk.
enum SlideImport {
    static func convert(_ input: URL, to output: URL) throws {
        let fm = FileManager.default
        guard input.isFileURL, output.isFileURL, !fm.fileExists(atPath: output.path) else {
            throw Problem("请另存为新的 PDF 文件")
        }
        let deck = try OfficeXML.Deck(input)
        let presentation = try deck.part("ppt/presentation.xml")
        guard let size = presentation.root.child("sldSz") else { throw Problem("找不到幻灯片尺寸") }
        var bounds = CGRect(x: 0, y: 0, width: size.pt("cx"), height: size.pt("cy"))
        guard min(bounds.size.width, bounds.size.height) >= 1, max(bounds.width, bounds.height) <= 14400 else {
            throw Problem("幻灯片尺寸无效")
        }
        let slides = presentation.root.child("sldIdLst")?.children.filter { $0.tag == "sldId" } ?? []
        guard !slides.isEmpty, slides.count <= 2000 else { throw Problem("请导入包含 1 到 2000 页的 PPTX") }
        let tmp = output.deletingLastPathComponent().appendingPathComponent(".slides-\(UUID()).pdf")
        defer { try? fm.removeItem(at: tmp) }
        guard let ctx = CGContext(tmp as CFURL, mediaBox: &bounds, nil) else { throw Problem("无法创建幻灯片 PDF") }
        var count = 0
        do {
            defer { ctx.closePDF() }
            for id in slides {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard let path = presentation.paths[id.attr["r:id"] ?? ""] else {
                        throw Problem("无法定位幻灯片内容")
                    }
                    let slide = try deck.part(path)
                    guard slide.root.enabled("show") else { return }
                    let layout = try deck.related(slide, "slideLayout")
                    let master = try deck.related(layout, "slideMaster")
                    let theme = try deck.related(master, "theme")
                    ctx.beginPDFPage(nil)
                    defer { ctx.endPDFPage() }
                    ctx.translateBy(x: 0, y: bounds.height)
                    ctx.scaleBy(x: 1, y: -1)
                    let canvas = Canvas(deck: deck, ctx: ctx, theme: theme?.root)
                    try canvas.draw(bounds, slide, layout, master)
                    count += 1
                }
            }
        }
        guard count > 0 else { throw Problem("PPTX 没有可见的幻灯片") }
        guard CGPDFDocument(tmp as CFURL)?.numberOfPages == count else { throw Problem("幻灯片转换校验失败") }
        try Task.checkCancellation()
        try fm.moveItem(at: tmp, to: output)
    }
}

enum OfficeXML {
    // DrawingML uses thousandths of a percent. Negative edges represent
    // padding. Both DOCX and PPTX use top-left source coordinates.
    static func imageRect(_ box: CGRect, crop: Node?, flipped: Bool) throws -> CGRect {
        guard let crop else { return box }
        func pct(_ key: String) -> CGFloat {
            if let raw = crop.attr[key], raw.hasSuffix("%"),
               let x = Double(raw.dropLast()), x.isFinite { return CGFloat(x / 100) }
            return crop.value(key) / 100000
        }
        let left = pct("l"), right = pct("r"), top = pct("t"), bottom = pct("b")
        let x = 1 - left - right, y = 1 - top - bottom
        guard x >= 0.00001, y >= 0.00001, max(abs(left), abs(right), abs(top), abs(bottom)) <= 100 else {
            throw Problem("Office 插图的裁剪范围无效，请先在原应用中导出 PDF")
        }
        let width = box.width / x, height = box.height / y
        return CGRect(x: box.minX - left * width, y: box.minY - (flipped ? top : bottom) * height,
                      width: width, height: height)
    }

    static func listNumber(_ number: Int, kind: String) -> String {
        let formats = ["upperLetter": "alphaUc", "lowerLetter": "alphaLc",
                       "upperRoman": "romanUc", "lowerRoman": "romanLc"]
        let kind = formats[kind] ?? kind
        if kind == "decimalZero", (0...9).contains(number) { return "0\(number)" }
        if kind.hasPrefix("alpha"), number > 0 {
            var index = number
            var label = ""
            let letters = Array(kind.hasPrefix("alphaUc") ? "ABCDEFGHIJKLMNOPQRSTUVWXYZ" : "abcdefghijklmnopqrstuvwxyz")
            while index > 0 {
                index -= 1
                label.insert(letters[index % 26], at: label.startIndex)
                index /= 26
            }
            return label
        }
        if kind.hasPrefix("roman"), (1...3999).contains(number) {
            var index = number
            var label = ""
            for (value, digit) in [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"),
                                   (90, "XC"), (50, "L"), (40, "XL"), (10, "X"), (9, "IX"),
                                   (5, "V"), (4, "IV"), (1, "I")] {
                while index >= value { label += digit; index -= value }
            }
            return kind.hasPrefix("romanUc") ? label : label.lowercased()
        }
        return String(number)
    }

    // A missing Microsoft family normally falls back to Helvetica. For Calibri
    // that inflates capitals and causes earlier line wrapping. Approximate the
    // original proportions only if Core Text substituted the requested family.
    static func font(_ name: String, size: CGFloat) -> CTFont {
        let chosen = CTFontCreateWithName(name as CFString, size, nil)
        let actual = (CTFontCopyFamilyName(chosen) as String).lowercased()
        switch name.lowercased() {
        case "calibri", "calibri light":
            if actual.hasPrefix("calibri") { return chosen }
            return CTFontCreateWithName("Helvetica" as CFString, size * 0.92, nil)
        case "cambria" where !actual.hasPrefix("cambria"):
            return CTFontCreateWithName("Georgia" as CFString, size * 0.95, nil)
        default: return chosen
        }
    }

    final class Node {
        let tag: String
        let attr: [String: String]
        var children = [Node]()
        var text = ""
        init(_ key: String, _ attrs: [String: String] = [:]) {
            tag = key.components(separatedBy: ":").last ?? key
            attr = attrs
        }
        func child(_ name: String) -> Node? { children.first { $0.tag == name } }
        func value(_ key: String, _ fallback: CGFloat = 0) -> CGFloat {
            guard let n = Double(attr[key] ?? ""), n.isFinite, abs(n) < 1e12 else { return fallback }
            return CGFloat(n)
        }
        func pt(_ key: String, _ fallback: CGFloat = 0) -> CGFloat { value(key, fallback * 12700) / 12700 }
        func enabled(_ key: String, _ fallback: Bool = true) -> Bool {
            guard let s = attr[key] else { return fallback }
            return s == "true" || s == "1"
        }
        var placeholder: Node? {
            children.first { $0.tag.hasPrefix("nv") }?.child("nvPr")?.child("ph")
        }
        var transform: Node? { child("spPr")?.child("xfrm") ?? child("xfrm") ?? child("grpSpPr")?.child("xfrm") }
        var containsText: Bool {
            if tag == "t" { return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return children.contains { $0.containsText }
        }
    }

    final class Parser: NSObject, XMLParserDelegate {
        private var stack = [Node("root")]
        private var count = 0
        func parse(_ data: Data) throws -> Node {
            let parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false
            parser.externalEntityResolvingPolicy = .never
            parser.delegate = self
            guard parser.parse(), stack.count == 1, let root = stack[0].children.first else {
                throw Problem("Office 文稿数据损坏或过于复杂")
            }
            return root
        }
        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
            qualifiedName: String?, attributes: [String: String]
        ) {
            count += 1
            guard count < 120000, stack.count < 80 else {
                parser.abortParsing()
                return
            }
            let next = Node(name, attributes)
            stack.last?.children.append(next)
            stack.append(next)
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if let tag = stack.last?.tag, ["t", "instrText", "delText"].contains(tag) {
                stack.last?.text += string
            }
        }
        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?)
        {
            if stack.count > 1 { stack.removeLast() }
        }
    }

    struct Part {
        let root: Node
        var paths = [String: String]()
        var byType = [String: String]()
        var tree: Node? { root.child("cSld")?.child("spTree") }
        var background: Node? { root.child("cSld")?.child("bg") }
        func matching(_ ph: Node?) -> Node? {
            guard let ph else { return nil }
            let nodes = tree?.children.filter { $0.placeholder != nil } ?? []
            let type = ph.attr["type"] ?? "obj"
            return nodes.first { ($0.placeholder?.attr["idx"] ?? "0") == (ph.attr["idx"] ?? "0") }
                ?? nodes.first { $0.placeholder?.attr["type"] == type }
        }
    }

    final class Deck {
        let zip: Archive
        private var remaining = 512 * 1024 * 1024
        private var lastRelated = [String: (String, Part)]()
        init(_ url: URL) throws { zip = try Archive(url: url, accessMode: .read) }

        func data(_ path: String, limit: Int = 12 * 1024 * 1024) throws -> Data {
            guard let entry = zip[path], entry.type == .file,
                entry.uncompressedSize <= UInt64(min(limit, remaining))
            else {
                throw Problem("Office 文稿缺少必要内容或解压后过大")
            }
            var out = Data()
            let crc = try zip.extract(entry) { chunk in
                try Task.checkCancellation()
                guard chunk.count <= limit - out.count, chunk.count <= self.remaining else {
                    throw Problem("Office 文稿内容过大，请分批转换")
                }
                self.remaining -= chunk.count
                out.append(chunk)
            }
            guard crc == entry.checksum else { throw Problem("Office 文稿数据校验失败") }
            return out
        }

        func part(_ path: String) throws -> Part {
            var part = Part(root: try Parser().parse(data(path)))
            let dir = (path as NSString).deletingLastPathComponent
            let rels = dir + "/_rels/" + (path as NSString).lastPathComponent + ".rels"
            guard zip[rels] != nil else { return part }
            let links = try Parser().parse(data(rels))
            for link in links.children where link.attr["TargetMode"] != "External" {
                guard let id = link.attr["Id"], let raw = link.attr["Target"],
                    let target = raw.removingPercentEncoding, !target.contains(":"),
                    let type = link.attr["Type"]?.split(separator: "/").last
                else { continue }
                let file = target.hasPrefix("/") ? target : "/" + dir + "/" + target
                var components = [Substring]()
                for token in file.split(separator: "/") where token != "." {
                    if token == ".." {
                        guard components.popLast() != nil else { throw Problem("Office 文稿中的资源路径无效") }
                    } else {
                        components.append(token)
                    }
                }
                let key = components.joined(separator: "/")
                part.paths[id] = key
                part.byType[String(type)] = key
            }
            return part
        }

        func related(_ parent: Part?, _ type: String) throws -> Part? {
            guard let path = parent?.byType[type] else { return nil }
            if let cached = lastRelated[type], cached.0 == path { return cached.1 }
            let value = try part(path)
            lastRelated[type] = (path, value)
            return value
        }
    }
}

extension SlideImport {
    fileprivate typealias Node = OfficeXML.Node
    fileprivate typealias Part = OfficeXML.Part
    fileprivate struct Canvas {
        let deck: OfficeXML.Deck
        let ctx: CGContext
        let theme: Node?

        func color(_ node: Node?, fallback: Int = 0x172235) -> CGColor {
            var rgb = fallback
            var alpha: CGFloat = 1
            if let value = node?.child("srgbClr")?.attr["val"], let n = Int(value, radix: 16) {
                rgb = n
                alpha = (node?.child("srgbClr")?.child("alpha")?.value("val") ?? 100000) / 100000
            } else if let scheme = node?.child("schemeClr")?.attr["val"] {
                let map = ["tx1": "dk1", "tx2": "dk2", "bg1": "lt1", "bg2": "lt2"]
                let entry = theme?.child("themeElements")?.child("clrScheme")?.child(map[scheme] ?? scheme)
                let hex = entry?.child("srgbClr")?.attr["val"] ?? entry?.child("sysClr")?.attr["lastClr"]
                rgb = Int(hex ?? "", radix: 16) ?? fallback
            }
            let source = node?.child("srgbClr") ?? node?.child("schemeClr")
            var channels = [CGFloat((rgb >> 16) & 255) / 255, CGFloat((rgb >> 8) & 255) / 255, CGFloat(rgb & 255) / 255]
            for transform in source?.children ?? [] {
                let amount = max(0, min(1, transform.value("val") / 100000))
                switch transform.tag {
                case "alpha": alpha = amount
                case "tint": channels = channels.map { 1 - (1 - $0) * amount }
                case "shade", "lumMod": channels = channels.map { $0 * amount }
                case "lumOff": channels = channels.map { min(1, $0 + amount) }
                default: break
                }
            }
            return CGColor(red: channels[0], green: channels[1], blue: channels[2], alpha: min(1, max(0, alpha)))
        }

        func draw(_ bounds: CGRect, _ slide: Part, _ layout: Part?, _ master: Part?) throws {
            guard slide.tree != nil else { throw Problem("幻灯片缺少页面内容，请先在 PowerPoint 中导出 PDF") }
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(bounds)
            if let layer = [slide, layout, master].compactMap({ $0 }).first(where: { $0.background != nil }) {
                let background = layer.background?.child("bgPr")
                ctx.setFillColor(
                    color(background?.child("solidFill") ?? layer.background?.child("bgRef"), fallback: 0xffffff))
                ctx.fill(bounds)
                try picture(background?.child("blipFill"), layer, bounds)
            }
            if slide.root.enabled("showMasterSp"), let master, layout?.root.enabled("showMasterSp") != false {
                try shapes(master.tree, master, backdrop: true)
            }
            if let layout { try shapes(layout.tree, layout, backdrop: true) }
            try shapes(slide.tree, slide, layout: layout, master: master)
        }

        func shapes(_ tree: Node?, _ part: Part, layout: Part? = nil, master: Part? = nil, backdrop: Bool = false)
            throws
        {
            for shape in tree?.children ?? [] {
                try Task.checkCancellation()
                if shape.tag == "AlternateContent" {
                    guard let fallback = shape.child("Fallback"), !fallback.children.isEmpty else {
                        throw Problem("幻灯片含无兼容预览的对象，请先在 PowerPoint 中导出 PDF")
                    }
                    try shapes(fallback, part, layout: layout, master: master, backdrop: backdrop)
                    continue
                }
                guard ["sp", "pic", "cxnSp", "grpSp", "graphicFrame"].contains(shape.tag) else {
                    if shape.tag == "contentPart" || shape.containsText {
                        throw Problem("幻灯片包含无法识别的对象，请先在 PowerPoint 中导出 PDF")
                    }
                    continue
                }
                if backdrop && shape.placeholder != nil { continue }
                let properties = shape.children.first { $0.tag.hasPrefix("nv") }?.child("cNvPr")
                if properties?.enabled("hidden", false) == true { continue }
                let table = shape.child("graphic")?.child("graphicData")?.child("tbl")
                if shape.tag == "graphicFrame" && table == nil {
                    throw Problem("幻灯片含图表、SmartArt 或其他嵌入对象，请先在 PowerPoint 中导出 PDF")
                }
                let template = layout?.matching(shape.placeholder)
                let base = master?.matching(template?.placeholder ?? shape.placeholder)
                let chain = [shape, template, base].compactMap { $0 }
                let transforms = chain.compactMap(\.transform)
                let invalidPosition = Problem("无法确定幻灯片对象的位置或大小，请先在 PowerPoint 中导出 PDF")
                guard let transform = transforms.first, let off = transforms.compactMap({ $0.child("off") }).first,
                    let ext = transforms.compactMap({ $0.child("ext") }).first
                else {
                    if shape.tag == "sp", shape.placeholder != nil, !shape.containsText { continue }
                    throw invalidPosition
                }
                let rect = CGRect(x: off.pt("x"), y: off.pt("y"), width: ext.pt("cx"), height: ext.pt("cy"))
                guard rect.size.width >= 0, rect.size.height >= 0, rect.width <= 100000, rect.height <= 100000
                else { throw invalidPosition }
                if rect.isEmpty && (shape.tag == "pic" || shape.tag == "grpSp" || table != nil || shape.containsText) {
                    throw invalidPosition
                }
                ctx.saveGState()
                defer { ctx.restoreGState() }
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.rotate(by: transform.value("rot") * .pi / 10_800_000)
                ctx.scaleBy(
                    x: transform.enabled("flipH", false) ? -1 : 1, y: transform.enabled("flipV", false) ? -1 : 1)
                ctx.translateBy(x: -rect.width / 2, y: -rect.height / 2)
                let box = CGRect(origin: .zero, size: rect.size)
                if shape.tag == "grpSp" {
                    guard let start = transform.child("chOff"), let range = transform.child("chExt"),
                        range.pt("cx") > 0, range.pt("cy") > 0
                    else { throw invalidPosition }
                    ctx.scaleBy(x: rect.width / range.pt("cx"), y: rect.height / range.pt("cy"))
                    ctx.translateBy(x: -start.pt("x"), y: -start.pt("y"))
                    try shapes(shape, part, layout: layout, master: master, backdrop: backdrop)
                } else if shape.tag == "pic" {
                    guard shape.child("blipFill") != nil else { throw Problem("幻灯片缺少插图数据") }
                    try picture(shape.child("blipFill"), part, box)
                } else if let table {
                    try drawTable(table, box)
                } else {
                    let properties = shape.child("spPr")
                    let geometry = properties?.child("prstGeom")?.attr["prst"] ?? "rect"
                    let path = CGMutablePath()
                    switch geometry {
                    case "ellipse": path.addEllipse(in: box)
                    case "roundRect":
                        let radius = min(rect.width, rect.height) / 7
                        path.addRoundedRect(in: box, cornerWidth: radius, cornerHeight: radius)
                    case "line", "straightConnector1":
                        path.move(to: .zero)
                        path.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
                    case "triangle":
                        path.move(to: CGPoint(x: box.midX, y: 0))
                        path.addLine(to: CGPoint(x: box.width, y: box.height))
                        path.addLine(to: CGPoint(x: 0, y: box.height))
                        path.closeSubpath()
                    default: path.addRect(box)
                    }
                    if properties?.child("noFill") == nil,
                        let fill = properties?.child("solidFill") ?? shape.child("style")?.child("fillRef"),
                        fill.attr["idx"] != "0"
                    {
                        ctx.setFillColor(color(fill, fallback: 0x4472c4))
                        ctx.addPath(path)
                        ctx.fillPath()
                    }
                    let line = properties?.child("ln")
                    if line?.child("noFill") == nil,
                        let stroke = line?.child("solidFill") ?? shape.child("style")?.child("lnRef"),
                        stroke.attr["idx"] != "0"
                    {
                        ctx.setStrokeColor(color(stroke))
                        ctx.setLineWidth(min(200, max(0.1, line?.pt("w", 1) ?? 1)))
                        ctx.addPath(path)
                        ctx.strokePath()
                    }
                    try picture(properties?.child("blipFill"), part, box)
                    guard let text = shape.child("txBody") else { continue }
                    let kind = chain.compactMap { $0.placeholder?.attr["type"] }.first
                    let title = ["title", "ctrTitle"].contains(kind ?? "")
                    let style = master?.root.child("txStyles")?.child(
                        title ? "titleStyle" : kind == nil ? "otherStyle" : "bodyStyle")
                    let levels = chain.compactMap { $0.child("txBody")?.child("lstStyle") } + [style].compactMap { $0 }
                    try drawText(text, box, levels: levels, title: title, fontRef: shape.child("style")?.child("fontRef"),
                                 inherited: chain.dropFirst().compactMap { $0.child("txBody")?.child("bodyPr") })
                }
            }
        }

        func picture(_ fill: Node?, _ part: Part, _ box: CGRect) throws {
            guard !box.isEmpty, fill != nil else { return }
            guard let ref = fill?.child("blip")?.attr["r:embed"], let key = part.paths[ref] else {
                throw Problem("幻灯片中有外链或缺失的图片，请先在 PowerPoint 中导出 PDF")
            }
            let data = try deck.data(key, limit: 48 * 1024 * 1024)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(
                    min(4096, max(128, ceil(max(box.width, box.height) * 3)))),
            ]
            guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                let img = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
            else { throw Problem("无法显示幻灯片中的图片，请先在 PowerPoint 中导出 PDF") }
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.clip(to: box)
            let rect = try OfficeXML.imageRect(box, crop: fill?.child("srcRect"), flipped: true)
            ctx.translateBy(x: rect.minX, y: rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(img, in: CGRect(origin: .zero, size: rect.size))
        }

        func drawTable(_ table: Node, _ box: CGRect) throws {
            let cols = table.child("tblGrid")?.children.map { $0.pt("w") } ?? []
            let rows = table.children.filter { $0.tag == "tr" }
            let width = cols.reduce(0, +)
            let height = rows.reduce(0) { $0 + $1.pt("h") }
            let invalid = Problem("幻灯片表格的行列或合并范围无效，请先在 PowerPoint 中导出 PDF")
            guard width > 0, height > 0, cols.count <= 512, cols.allSatisfy({ $0 > 0 }),
                  rows.allSatisfy({ $0.pt("h") > 0 }) else { throw invalid }
            var y: CGFloat = 0
            var mergedUntil = Array(repeating: -1, count: cols.count)
            for (r, row) in rows.enumerated() {
                try Task.checkCancellation()
                var x: CGFloat = 0
                let h = box.height * row.pt("h") / height
                let cells = row.children.filter { $0.tag == "tc" }
                guard cells.count == cols.count else { throw invalid }
                for (i, cell) in cells.enumerated() {
                    let w = box.width * cols[i] / width
                    defer { x += w }
                    if cell.enabled("hMerge", false) || cell.enabled("vMerge", false) {
                        guard mergedUntil[i] >= r, !cell.containsText else { throw invalid }
                        continue
                    }
                    let span = Int(cell.value("gridSpan", 1)), down = Int(cell.value("rowSpan", 1))
                    guard (1...(cols.count - i)).contains(span), (1...(rows.count - r)).contains(down) else { throw invalid }
                    for col in i..<(i + span) {
                        guard mergedUntil[col] < r else { throw invalid }
                        mergedUntil[col] = r + down - 1
                    }
                    let rect = CGRect(
                        x: x, y: y, width: box.width * cols[i...].prefix(span).reduce(0, +) / width,
                        height: box.height * rows[r...].prefix(down).reduce(0) { $0 + $1.pt("h") } / height)
                    let fill = cell.child("tcPr")?.child("solidFill")
                    ctx.setFillColor(color(fill, fallback: r == 0 ? 0xe5edfa : 0xffffff))
                    ctx.fill(rect)
                    ctx.setStrokeColor(gray: 0.65, alpha: 1)
                    ctx.setLineWidth(0.5)
                    ctx.stroke(rect)
                    if let text = cell.child("txBody") { try drawText(text, rect, cell: cell.child("tcPr")) }
                }
                y += h
            }
        }
        func drawText(
            _ text: Node, _ box: CGRect, levels: [Node] = [], title: Bool = false,
            fontRef: Node? = nil, inherited: [Node] = [], cell: Node? = nil
        ) throws {
            let body = text.child("bodyPr")
            let chain = [cell, body].compactMap { $0 } + inherited
            func attribute(_ key: String) -> String? { chain.compactMap { $0.attr[key] }.first }
            func inset(_ key: String, _ fallback: CGFloat) -> CGFloat {
                let cellKey = "mar" + key.prefix(1).uppercased()
                if let cell, cell.attr[cellKey] != nil { return cell.pt(cellKey) }
                return chain.first(where: { $0.attr[key] != nil })?.pt(key) ?? fallback
            }
            guard ["horz", ""].contains(attribute("vert") ?? ""), (body?.value("numCol", 1) ?? 1) == 1 else {
                throw Problem("幻灯片含竖排或分栏文字，请先在 PowerPoint 中导出 PDF")
            }
            let left = inset("lIns", 7.2)
            let top = inset("tIns", 3.6)
            let rect = CGRect(
                x: box.minX + left, y: box.minY + top, width: box.width - left - inset("rIns", 7.2),
                height: box.height - top - inset("bIns", 3.6))
            guard rect.size.width > 0, rect.size.height > 0 else {
                if text.children.contains(where: { $0.tag == "p" && $0.children.contains(where: { $0.child("t")?.text.isEmpty == false }) }) {
                    throw Problem("幻灯片的文字区域过小，请先在 PowerPoint 中导出 PDF")
                }
                return
            }
            let content = NSMutableAttributedString(string: "")
            let scale = min(
                1, max(0.1, (body?.child("normAutofit")?.value("fontScale", 100000) ?? 100000) / 100000))
            var counters = [Int: Int]()
            for (i, paragraph) in text.children.filter({ $0.tag == "p" }).enumerated() {
                try Task.checkCancellation()
                let format = paragraph.child("pPr")
                let level = min(8, max(0, Int(format?.value("lvl") ?? 0)))
                let formats = [format].compactMap { $0 } + levels.flatMap {
                    [$0.child("lvl\(level + 1)pPr"), $0.child("defPPr")].compactMap { $0 }
                }
                func option(_ key: String) -> Node? { formats.first { $0.attr[key] != nil } }
                func setting(_ key: String) -> Node? { formats.compactMap { $0.child(key) }.first }
                let defaults = formats.compactMap { $0.child("defRPr") }
                let alignment = option("algn")?.attr["algn"]
                let p = NSMutableParagraphStyle()
                switch alignment {
                case "ctr": p.alignment = .center
                case "r": p.alignment = .right
                case "just": p.alignment = .justified
                default: p.alignment = title ? .center : .left
                }
                let margin = option("marL")?.pt("marL") ?? 0
                let indent = option("indent")?.pt("indent") ?? 0
                p.headIndent = min(rect.width - 1, max(0, margin))
                p.firstLineHeadIndent = min(rect.width - 1, max(0, margin + indent))
                p.tailIndent = -max(0, option("marR")?.pt("marR") ?? 0)
                let fallback = defaults.first(where: { $0.attr["sz"] != nil })?.value("sz") ?? (title ? 3400 : 1800)
                let baseSize = min(800, max(1, fallback / 100 * scale))
                func space(_ key: String) -> CGFloat {
                    if let points = setting(key)?.child("spcPts") { return min(500, max(0, points.value("val") / 100)) }
                    return min(500, max(0, (setting(key)?.child("spcPct")?.value("val") ?? 0) / 100000 * baseSize))
                }
                if i > 0 { p.paragraphSpacingBefore = space("spcBef") }
                p.paragraphSpacing = space("spcAft")
                if let exact = setting("lnSpc")?.child("spcPts") {
                    p.minimumLineHeight = min(1000, max(1, exact.value("val") / 100))
                    p.maximumLineHeight = p.minimumLineHeight
                } else if let factor = setting("lnSpc")?.child("spcPct") {
                    p.lineHeightMultiple = min(10, max(0.1, factor.value("val") / 100000))
                }
                if attribute("wrap") == "none" { p.lineBreakMode = .byClipping }
                if i > 0 { content.append(NSAttributedString(string: "\n")) }
                let start = content.length
                let bullet = formats.compactMap { $0.children.first { ["buNone", "buChar", "buAutoNum", "buBlip"].contains($0.tag) } }.first
                if bullet?.tag == "buBlip" { throw Problem("幻灯片含图片项目符号，请先在 PowerPoint 中导出 PDF") }
                var prefix = ""
                if let symbol = bullet?.attr["char"] { prefix = symbol == "\u{F0B7}" ? "•" : symbol }
                counters = counters.filter { $0.key < level || ($0.key == level && bullet?.tag == "buAutoNum") }
                if let bullet, bullet.tag == "buAutoNum" {
                    let n = counters[level] ?? max(1, Int(bullet.value("startAt", 1)))
                    counters[level] = n + 1
                    let type = bullet.attr["type"] ?? ""
                    let label = OfficeXML.listNumber(n, kind: type)
                    if type.hasSuffix("ParenBoth") { prefix = "(" + label + ")" }
                    else if type.hasSuffix("ParenR") { prefix = label + ")" }
                    else if type.hasSuffix("Plain") { prefix = label }
                    else { prefix = label + "." }
                }
                if !prefix.isEmpty {
                    if p.headIndent > p.firstLineHeadIndent {
                        p.tabStops = [NSTextTab(textAlignment: .left, location: p.headIndent)]
                        prefix += "\t"
                    } else { prefix += " " }
                }
                for run in paragraph.children {
                    if run.tag == "br" {
                        content.append(NSAttributedString(string: "\u{2028}"))
                        continue
                    }
                    guard let string = run.child("t")?.text, !string.isEmpty else { continue }
                    let r = run.child("rPr")
                    let properties = [r].compactMap { $0 } + defaults
                    func runOption(_ key: String) -> Node? { properties.first { $0.attr[key] != nil } }
                    let size = min(800, max(1, (r?.value("sz", fallback) ?? fallback) / 100 * scale))
                    let fontKey = title ? "majorFont" : "minorFont"
                    let themeFont = theme?.child("themeElements")?.child("fontScheme")?.child(fontKey)?.child(
                        "latin")?.attr["typeface"]
                    var name = properties.compactMap { $0.child("latin")?.attr["typeface"] }.first ?? ""
                    if name.isEmpty || name.hasPrefix("+") { name = themeFont ?? "Helvetica" }
                    let rise = max(-1, min(1, (runOption("baseline")?.value("baseline") ?? 0) / 100000))
                    var font = OfficeXML.font(name, size: rise == 0 ? size : size * 0.66)
                    var traits: CTFontSymbolicTraits = []
                    if runOption("b")?.enabled("b") == true { traits.insert(.boldTrait) }
                    if runOption("i")?.enabled("i") == true { traits.insert(.italicTrait) }
                    if !traits.isEmpty {
                        font = CTFontCreateCopyWithSymbolicTraits(font, 0, nil, traits, traits) ?? font
                    }
                    let ink = color(properties.compactMap { $0.child("solidFill") }.first ?? fontRef, fallback: 0)
                    var attributes: [NSAttributedString.Key: Any] = [
                        .init(kCTFontAttributeName as String): font,
                        .init(kCTForegroundColorAttributeName as String): ink,
                    ]
                    if let line = runOption("u")?.attr["u"], line != "none" { attributes[.underlineStyle] = 1 }
                    if let spacing = runOption("spc")?.value("spc") { attributes[.kern] = min(200, max(-size / 2, spacing / 100)) }
                    if rise != 0 { attributes[.baselineOffset] = rise * size }
                    content.append(NSAttributedString(string: prefix + string, attributes: attributes))
                    prefix = ""
                }
                if content.length > start {
                    content.addAttribute(
                        .paragraphStyle, value: p, range: NSRange(location: start, length: content.length - start))
                }
            }
            guard content.length > 0 else { return }
            let framesetter = CTFramesetterCreateWithAttributedString(content)
            let fullRange = CFRange(location: 0, length: 0)
            let maxSize = CGSize(width: rect.width, height: 100000)
            let natural = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, fullRange, nil, maxSize, nil)
            let h = max(ceil(natural.height) + 2, rect.height)
            let anchor = attribute("anchor")
            let offset = max(rect.height - natural.height, 0)
            let topSpacing = anchor == "b" ? offset : anchor == "ctr" || (anchor == nil && title) ? offset / 2 : 0
            let path = CGPath(rect: CGRect(x: 0, y: 0, width: rect.width, height: h), transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, fullRange, path, nil)
            ctx.saveGState()
            ctx.textMatrix = .identity
            ctx.translateBy(x: rect.minX, y: rect.minY + topSpacing + h)
            ctx.scaleBy(x: 1, y: -1)
            CTFrameDraw(frame, ctx)
            ctx.restoreGState()
        }
    }
}
