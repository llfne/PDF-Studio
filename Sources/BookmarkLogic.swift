import Foundation
import PDFKit

func markup(_ rows: [Mark]) -> XMLDocument {
    let root = XMLElement(name: "bookmarks")
    var stack = [root]
    for (i, m) in rows.enumerated() {
        let node = XMLElement(name: "bookmark")
        for (key, value) in [
            "index": String(i), "title": m.title, "page": String(m.page), "level": String(m.level + 1),
            "color": m.color, "bold": String(m.bold), "italic": String(m.italic),
        ] {
            node.addAttribute(XMLNode.attribute(withName: key, stringValue: value) as! XMLNode)
        }
        var location = ["kind": m.kind ?? "/Fit", "closed": String(m.closed)]
        if let uri = m.uri { location["uri"] = uri }
        if let args = m.args {
            location["args"] = args.map { $0.map { String($0) } ?? "null" }.joined(separator: ",")
        }
        for (key, value) in location {
            node.addAttribute(XMLNode.attribute(withName: key, stringValue: value) as! XMLNode)
        }
        while stack.count > m.level + 1 { stack.removeLast() }
        stack.last?.addChild(node)
        stack.append(node)
    }
    return XMLDocument(rootElement: root)
}
func matchMarks(_ rows: [Mark], pattern: String, xpath: Bool) throws -> Set<Int> {
    if pattern.isEmpty { return Set(rows.indices) }
    if xpath {
        let xml = markup(rows)
        return Set(
            try xml.nodes(forXPath: pattern).compactMap { node in
                guard let e = node as? XMLElement, let v = e.attribute(forName: "index")?.stringValue else {
                    return nil
                }
                return Int(v)
            })
    }
    let regex = try NSRegularExpression(pattern: pattern)
    return Set(
        rows.indices.filter {
            let text = rows[$0].title
            return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        })
}
func parseTOC(_ text: String, shift: Int, count: Int) throws -> [Mark] {
    let pattern = try NSRegularExpression(pattern: #"^\s*(.+?)(?:[.…·．\s]+)([0-9]+)\s*$"#)
    var rows = [Mark]()
    for line in text.components(separatedBy: .newlines) {
        let s = line as NSString
        guard let m = pattern.firstMatch(in: line, range: NSRange(location: 0, length: s.length)),
            let num = Int(s.substring(with: m.range(at: 2))), num < 10_000_000, (1...count).contains(num + shift)
        else { continue }
        let title = s.substring(with: m.range(at: 1))
        let level = title.range(of: #"^第.+节|^\d+\.\d+"#, options: .regularExpression) != nil ? 1 : 0
        rows.append(Mark(title: title, page: num + shift, level: rows.isEmpty ? 0 : level))
    }
    if rows.isEmpty { throw Problem("未找到带页码的目录行。示例为「第一章 起点 …… 12」。请确认页码偏移量。") }
    return rows
}
func generatedMarks(
    _ file: Source, pattern: String, minSize: Double, firstLine: Bool, filter: TitleFilter = TitleFilter()
) throws -> [Mark] {
    guard let pdf = PDFDocument(url: file.url), !pdf.isLocked || pdf.unlock(withPassword: file.password) else {
        throw Problem("无法读取文本")
    }
    let regex = try NSRegularExpression(pattern: pattern.isEmpty ? ".+" : pattern)
    var rows = [Mark]()
    for index in file.pages.indices {
        try Task.checkCancellation()
        if let pages = filter.pages, !pages.contains(index + 1) { continue }
        guard let page = pdf.page(at: index), let text = page.attributedString else { continue }
        let plain = text.string as NSString
        var i = 0
        while i < plain.length {
            let r = plain.lineRange(for: NSRange(location: i, length: 0))
            i = NSMaxRange(r)
            let title = plain.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty { continue }
            if !firstLine {
                guard regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) != nil else {
                    continue
                }
                var size = 0.0
                var match = filter.font.isEmpty
                text.enumerateAttribute(.font, in: r) { value, _, _ in
                    if let font = value as? NSFont {
                        size = max(size, font.pointSize)
                        if font.fontName.localizedCaseInsensitiveContains(filter.font) { match = true }
                    }
                }
                guard match && size >= minSize else { continue }
            }
            let area = page.selection(for: r)?.bounds(for: page) ?? page.bounds(for: .cropBox)
            let spec = file.pages[index]
            let point = spec.displayPoint([area.minX, area.maxY])
            if let top = filter.top, point[1] > top { continue }
            if let left = filter.left, point[0] > left { continue }
            rows.append(
                Mark(
                    title: String(title.prefix(180)), page: index + 1, kind: "/XYZ",
                    args: [area.minX, area.maxY, nil]))
            if firstLine { break }
        }
    }
    if rows.isEmpty { throw Problem("未找到匹配的标题。扫描文档可先使用文字识别。") }
    return rows
}
func xmlDump(_ objects: [ObjectInfo]) -> Data {
    let root = XMLElement(name: "pdf")
    for object in objects {
        let node = XMLElement(name: "object")
        node.addAttribute(XMLNode.attribute(withName: "id", stringValue: object.label) as! XMLNode)
        for key in object.keys.keys.sorted() {
            let kv = XMLElement(name: "entry", stringValue: object.keys[key])
            kv.addAttribute(XMLNode.attribute(withName: "key", stringValue: key) as! XMLNode)
            node.addChild(kv)
        }
        root.addChild(node)
    }
    return XMLDocument(rootElement: root).xmlData(options: [.nodePrettyPrint])
}
