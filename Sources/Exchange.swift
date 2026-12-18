import CoreFoundation
import Foundation

private let fields = [
    "Title": "标题", "Author": "作者", "Subject": "主题", "Keywords": "关键字", "Creator": "创建程序", "Producer": "处理程序",
    "CreationDate": "创建日期", "ModDate": "最近修改日期",
]
private let views = [
    "/Fit": "适合页面", "/FitB": "适合窗口", "/XYZ": "坐标缩放", "/FitH": "适合页宽", "/FitV": "适合页高", "/FitBH": "适合窗口宽度",
    "/FitBV": "适合窗口高度", "/FitR": "适合区域",
]
private let axes = [
    "/XYZ": ["左", "上", "比例"], "/FitR": ["左", "下", "右", "上"], "/FitH": ["上"], "/FitBH": ["上"], "/FitV": ["左"],
    "/FitBV": ["左"],
]
private let layouts = [
    "/OneColumn": "单页连续", "/TwoColumnLeft": "双页连续", "/TwoColumnRight": "双页连续首页独置", "/SinglePage": "单页",
    "/TwoPageLeft": "双页", "/TwoPageRight": "双页首页独置",
]
private let modes = [
    "/UseNone": "不显示边栏", "/UseOutlines": "显示文档书签", "/UseThumbs": "显示页面缩略图", "/FullScreen": "全屏显示",
    "/UseOC": "显示可选内容组", "/UseAttachments": "显示附件栏",
]
private let styles = ["/D": "数字", "/R": "大写罗马数字", "/r": "小写罗马数字", "/A": "大写英文字母", "/a": "小写英文字母", "-": "无"]
private let codes = ["/D": "0", "/R": "I", "/r": "i", "/A": "A", "/a": "a", "-": "-"]
private let viewerFlags = [
    "/HideMenubar": "隐藏菜单", "/HideToolbar": "隐藏工具栏", "/HideWindowUI": "只显示文档内容", "/FitWindow": "窗口适合文档首页",
    "/CenterWindow": "窗口居中", "/DisplayDocTitle": "显示文档标题",
]
private func reverse(_ map: [String: String], _ value: String?) -> String? { map.first { $0.value == value }?.key }
func element(_ name: String, _ values: [String: String]) -> XMLElement {
    let node = XMLElement(name: name)
    for key in values.keys.sorted() {
        if let attr = XMLNode.attribute(withName: key, stringValue: values[key] ?? "") as? XMLNode {
            node.addAttribute(attr)
        }
    }
    return node
}
extension XMLElement { func field(_ key: String) -> String? { attribute(forName: key)?.stringValue } }
struct LabelSection: Codable, Equatable {
    var page: Int
    var start: Int
    var style: String
    var prefix: String
}
struct LegacyLink: Codable {
    var page: Int
    var rect: [Double]
    var target: Int
    var url: String
    var index = -1
}
private let boxKeys = [
    "/MediaBox": "页面边框", "/CropBox": "截取边框", "/TrimBox": "裁剪边框", "/ArtBox": "内容边框", "/BleedBox": "出血边框",
]
struct LegacyPage: Codable, Equatable {
    var pages: [Int]
    var rotation: Int
    var rects: [String: [Double]]
}
struct LegacyInfo: Codable {
    var settings = [LegacyPage]()
    var labels = [LabelSection]()
    var reader = [String: String]()
    var links = [LegacyLink]()
    var warnings = [String]()
    func options() throws -> [String: Any] {
        var opts = [String: Any]()
        if !settings.isEmpty { opts["pageSettings"] = try settings.jsonObject() }
        if !labels.isEmpty { opts["labelSections"] = try labels.jsonObject() }
        if !links.isEmpty { opts["linkEdits"] = try links.jsonObject() }
        opts["view"] = reader["初始模式"].flatMap { reverse(modes, $0) }
        opts["layout"] = reader["页面布局"].flatMap { reverse(layouts, $0) }
        if let dir = reader["阅读方向"], ["从左到右", "从右到左"].contains(dir) { opts["rtl"] = dir == "从右到左" }
        var flags = [String: Bool]()
        for (key, name) in viewerFlags { if let value = reader[name] { flags[key] = value == "是" } }
        if !flags.isEmpty { opts["viewerFlags"] = flags }
        return opts
    }
    mutating func validate(_ count: Int) throws {
        labels.sort { $0.page < $1.page }
        var last = 0
        for l in labels {
            guard l.page > last, l.page <= count, (1...99_999_999).contains(l.start), styles[l.style] != nil else {
                throw Problem("旧文件的逻辑页码超出范围或重复")
            }
            last = l.page
        }
    }
}
struct LegacyDocument {
    var rows: [Mark]?
    var metadata = [String: String]()
    var info = LegacyInfo()
}
func infoXML(_ marks: [Mark], meta: [String: String], extras: LegacyInfo = LegacyInfo(), pages: Int? = nil) -> Data
{
    var head = ["程序名称": "PDF Studio", "程序版本": "0.3.3"]
    if let pages { head["页数"] = String(pages) }
    let root = element("PDF信息", head)
    root.addChild(element("度量单位", ["单位": "点"]))
    var info = [String: String]()
    for (key, name) in fields { info[name] = meta[key] }
    root.addChild(element("文档信息", info))
    if !extras.reader.isEmpty { root.addChild(element("阅读器设定", extras.reader)) }
    if !extras.labels.isEmpty {
        let labels = element("页码样式", [:])
        for l in extras.labels {
            labels.addChild(
                element(
                    "样式",
                    [
                        "实际页码": String(l.page), "起始页码": String(l.start), "样式": styles[l.style] ?? "数字",
                        "页码前缀": l.prefix,
                    ]))
        }
        root.addChild(labels)
    }
    if !extras.settings.isEmpty {
        let box = element("页面设置", [:])
        for setting in extras.settings {
            var values = [
                "页码范围": setting.pages.map(String.init).joined(separator: ","), "旋转角度": String(setting.rotation),
            ]
            for (key, caption) in boxKeys {
                values[caption] = setting.rects[key]?.map { String($0) }.joined(separator: " ")
            }
            box.addChild(element("页面", values))
        }
        root.addChild(box)
    }
    let top = element("文档书签", [:])
    root.addChild(top)
    var stack = [top]
    for row in marks {
        let rgb = markTitleColor(row.color)
        var attrs = [
            "文本": row.title, "样式": row.bold ? (row.italic ? "粗斜体" : "粗体") : (row.italic ? "斜体" : "常规"),
            "默认打开": row.closed ? "否" : "是", "红": String(rgb.0), "绿": String(rgb.1), "蓝": String(rgb.2),
        ]
        if row.page > 0 {
            attrs["动作"] = "转到页面"
            attrs["页码"] = String(row.page)
            let kind = row.kind ?? "/Fit"
            attrs["显示方式"] = views[kind]
            for (key, v) in zip(axes[kind] ?? [], row.args ?? []) { attrs[key] = v.map { String($0) } ?? "保持不变" }
        } else if let uri = row.uri {
            attrs["动作"] = "打开网址"
            attrs["路径"] = uri
        }
        let node = element("书签", attrs)
        while stack.count > row.level + 1 { stack.removeLast() }
        stack.last?.addChild(node)
        stack.append(node)
    }
    if !extras.links.isEmpty {
        let box = element("页面链接", [:])
        for link in extras.links {
            var attrs = ["页码": String(link.page)]
            for (k, v) in zip(["左", "下", "右", "上"], link.rect) { attrs[k] = String(v) }
            let node = element("链接", attrs)
            node.addChild(
                element(
                    "链接动作",
                    link.target > 0
                        ? ["动作": "转到页面", "页码": String(link.target), "显示方式": "适合页面"]
                        : ["动作": "打开网址", "路径": link.url]))
            box.addChild(node)
        }
        root.addChild(box)
    }
    let xml = XMLDocument(rootElement: root)
    xml.characterEncoding = "UTF-8"
    return xml.xmlData(options: .nodePrettyPrint)
}
func legacyXML(_ data: Data) throws -> XMLDocument {
    guard data.count <= 32 * 1024 * 1024 else { throw Problem("信息文件超过 32 MB") }
    let bytes = data.filter { $0 != 0 }
    guard bytes.range(of: Data("<!DOCTYPE".utf8)) == nil, bytes.range(of: Data("<!ENTITY".utf8)) == nil else {
        throw Problem("不支持含 DTD 或外部实体的文件")
    }
    return try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
}
private func webAddress(_ s: String?) -> String? {
    guard let s, let u = URL(string: s), ["http", "https", "mailto"].contains(u.scheme?.lowercased() ?? "") else {
        return nil
    }
    return s
}
func readLegacy(_ data: Data, count: Int) throws -> LegacyDocument {
    let xml = try legacyXML(data)
    func section(_ name: String) -> XMLElement? {
        guard let root = xml.rootElement() else { return nil }
        return root.name == name ? root : root.elements(forName: name).first
    }
    var out = LegacyDocument()
    if let info = section("文档信息") ?? section("文档属性") {
        for (key, zh) in fields { out.metadata[key] = info.field(zh) ?? info.field(key) }
    }
    let unit = section("度量单位")?.field("单位") ?? "点"
    guard let factor = ["点": 1.0, "毫米": 72.0 / 25.4, "厘米": 72.0 / 2.54, "英寸": 72.0][unit] else {
        throw Problem("未知度量单位 \(unit)")
    }
    if let viewer = section("阅读器设定") {
        for name in Array(viewerFlags.values) + ["页面布局", "初始模式", "阅读方向"] {
            out.info.reader[name] = viewer.field(name)
        }
    }
    for node in section("页码样式")?.elements(forName: "样式") ?? [] {
        guard let page = Int(node.field("实际页码") ?? ""), let start = Int(node.field("起始页码") ?? "1") else {
            throw Problem("页码样式无效")
        }
        out.info.labels.append(
            LabelSection(
                page: page, start: start, style: reverse(styles, node.field("样式") ?? "数字") ?? "",
                prefix: node.field("页码前缀") ?? ""))
    }
    var totalPages = 0
    for e in section("页面设置")?.elements(forName: "页面") ?? [] {
        let pages = try pageOrder(e.field("页码范围") ?? "", count: count)
        totalPages += pages.count
        guard totalPages <= max(100000, count), let angle = Int(e.field("旋转角度") ?? "0"), angle % 90 == 0 else {
            throw Problem("页面设置范围或旋转角度无效")
        }
        var rects = [String: [Double]]()
        for (key, caption) in boxKeys {
            guard let value = e.field(caption) else { continue }
            let list = value.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map {
                (Double($0) ?? Double.nan) * factor
            }
            guard list.count == 4, list.allSatisfy({ $0.isFinite && abs($0) < 1e8 }), list[0] < list[2],
                list[1] < list[3]
            else { throw Problem("无效的" + caption) }
            rects[key] = list
        }
        out.info.settings.append(LegacyPage(pages: pages, rotation: (angle % 360 + 360) % 360, rects: rects))
    }
    try out.info.validate(count)
    func coord(_ node: XMLElement, _ key: String) throws -> Double? {
        guard let s = node.field(key), !s.isEmpty, s != "保持不变", s != "null" else { return nil }
        guard let value = Double(s), value.isFinite, abs(value) < 1e10 else { throw Problem("坐标 \(key) 无效") }
        return value * (key == "比例" ? 1 : factor)
    }
    for node in section("页面链接")?.elements(forName: "链接") ?? [] {
        let rect = try ["左", "下", "右", "上"].compactMap { try coord(node, $0) }
        let action = node.elements(forName: "链接动作").first ?? node
        let page = Int(node.field("页码") ?? "") ?? 0
        let target = action.field("动作") == "转到页面" ? Int(action.field("页码") ?? "") ?? 0 : 0
        let address = action.field("动作") == "打开网址" ? webAddress(action.field("路径")) : nil
        guard page > 0, page <= count, rect.count == 4, rect[0] < rect[2], rect[1] < rect[3],
            (target > 0 && target <= count) || address != nil
        else {
            out.info.warnings.append("跳过不兼容链接")
            continue
        }
        out.info.links.append(LegacyLink(page: page, rect: rect, target: target, url: address ?? ""))
    }
    var rows = [Mark]()
    func visit(_ node: XMLElement, _ level: Int) throws {
        for case let e as XMLElement in node.children ?? [] where e.name == "书签" || e.name == "bookmark" {
            guard level <= 64, rows.count < 100000 else { throw Problem("目录层级或数量超限") }
            let action = e.field("动作")
            let unsupported = action != nil && !["转到页面", "打开网址", ""].contains(action!)
            guard let title = e.field("文本") ?? e.field("title"),
                let page = Int(unsupported ? "0" : e.field("页码") ?? e.field("page") ?? "0"), page >= 0,
                page <= count
            else { throw Problem("书签标题或页码无效") }
            var row = Mark(title: title, page: page, level: level)
            let style = e.field("样式")
            row.bold = ["粗体", "粗斜体"].contains(style ?? "") || (e.field("粗体") ?? e.field("bold")) == "true"
            row.italic = ["斜体", "粗斜体"].contains(style ?? "") || (e.field("斜体") ?? e.field("italic")) == "true"
            row.closed =
                ["否", "0", "false"].contains(e.field("默认打开") ?? "")
                || (e.field("折叠") ?? e.field("closed")) == "true"
            func byte(_ key: String) -> Int {
                let f = Double(e.field(key) ?? e.field("灰度") ?? "0") ?? 0
                return f.isFinite ? Int((min(1, max(0, f)) * 255).rounded()) : 0
            }
            row.color = String(format: "%02X%02X%02X", byte("红"), byte("绿"), byte("蓝"))
            let hex = (e.field("颜色") ?? e.field("color") ?? "").replacingOccurrences(of: "#", with: "")
            if hex.utf8.count == 6 && hex.allSatisfy(\.isHexDigit) { row.color = hex }
            row.uri = webAddress(action == "打开网址" ? e.field("路径") : e.field("网址") ?? e.field("uri"))
            if unsupported || (action == "打开网址" && row.uri == nil) || e.field("命名位置") != nil {
                out.info.warnings.append("未导入特殊动作")
            }
            row.kind = reverse(views, e.field("显示方式")) ?? e.field("目标类型") ?? e.field("kind") ?? "/Fit"
            if let args = e.field("坐标") ?? e.field("args") {
                row.args = args.components(separatedBy: ",").map { Double($0) }
            } else if let keys = axes[row.kind ?? ""] {
                row.args = try keys.map { try coord(e, $0) }
            }
            guard validDestination(row) else { throw Problem("书签「\(title)」坐标无效") }
            rows.append(row)
            try visit(e, level + 1)
        }
    }
    if let root = section("文档书签") ?? section("bookmarks") {
        try visit(root, 0)
        out.rows = rows
    }
    guard
        out.rows != nil || !out.info.settings.isEmpty || !out.metadata.isEmpty || !out.info.links.isEmpty
            || !out.info.labels.isEmpty
            || !out.info.reader.isEmpty
    else { throw Problem("未找到可导入的书签或文档信息") }
    return out
}
func readInfoXML(_ data: Data, count: Int) throws -> ([Mark], [String: String]) {
    let info = try readLegacy(data, count: count)
    return (info.rows ?? [], info.metadata)
}
func simpleData(_ marks: [Mark], meta: [String: String], labels: [LabelSection]) -> Data {
    func clean(_ text: String) -> String { text.components(separatedBy: .newlines).joined(separator: " ") }
    var result = ["#版本=0.3.3"]
    for k in fields.keys.sorted() {
        if let v = meta[k], !v.isEmpty { result.append("#" + fields[k]! + "=" + clean(v)) }
    }
    for l in labels { result.append("#页码样式=\(l.page),\(codes[l.style] ?? "0"),\(clean(l.prefix))") }
    var last: Bool?
    for m in marks {
        if m.closed != last {
            result.append("#打开书签=" + (m.closed ? "否" : "是"))
            last = m.closed
        }
        result.append(
            String(repeating: "\t", count: m.level) + clean(m.title) + " ………… "
                + (m.page > 0 ? String(m.page) : ""))
    }
    return Data(("\u{feff}" + result.joined(separator: "\r\n") + "\r\n").utf8)
}
func simpleDocument(_ data: Data, count: Int) throws -> LegacyDocument {
    guard data.count <= 32 * 1024 * 1024 else { throw Problem("简易书签文件过大") }
    let gb = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    let utf16 = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
    guard let text = String(data: data, encoding: utf16 ? .utf16 : .utf8) ?? String(data: data, encoding: gb)
    else { throw Problem("无法读取 TXT 编码") }
    var doc = LegacyDocument()
    var indent = "\t"
    var shift = 0
    var closed = true
    let re = try NSRegularExpression(pattern: #"^(.+?)[\s.…·_－-]*?(-?[0-9０-９]+)?\s*$"#)
    var rows = [Mark]()
    for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
        var line = raw.replacingOccurrences(of: "\u{feff}", with: "")
        if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
        if line.hasPrefix("#") || line.hasPrefix("＃"), let p = line.firstIndex(where: { "=﹦＝:：".contains($0) }) {
            let key = String(line[line.index(after: line.startIndex)..<p])
            let v = String(line[line.index(after: p)...])
            switch key {
            case "缩进标记":
                guard !v.isEmpty else { throw Problem("缩进标记不能为空") }
                indent = v
            case "首页页码":
                guard let n = Int(v), (-1_000_000...1_000_000).contains(n) else { throw Problem("首页页码无效") }
                shift = n - 1
            case "打开书签": closed = !["是", "yes", "true", "1", "y"].contains(v.lowercased())
            case "页码样式":
                let parts = v.split(
                    maxSplits: 2, omittingEmptySubsequences: false, whereSeparator: { ";；,， ".contains($0) }
                ).map(String.init)
                guard parts.count >= 2, let page = Int(parts[0]), let style = reverse(codes, parts[1]) else {
                    throw Problem("第 \(index+1) 行的页码样式无效")
                }
                doc.info.labels.append(
                    LabelSection(page: page, start: 1, style: style, prefix: parts.count > 2 ? parts[2] : ""))
            default: if let name = reverse(fields, key) { doc.metadata[name] = v }
            }
            continue
        }
        var level = 0
        while line.hasPrefix(indent) && level <= 64 {
            line.removeFirst(indent.count)
            level += 1
        }
        guard level <= min(64, (rows.last?.level ?? -1) + 1), line.utf8.count <= 16384, rows.count < 100000 else {
            throw Problem("第 \(index+1) 行缩进或长度超限")
        }
        let source = line as NSString
        guard let match = re.firstMatch(in: line, range: NSRange(location: 0, length: source.length)) else {
            continue
        }
        let title = source.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
        var page = 0
        if match.range(at: 2).location != NSNotFound {
            let digits = source.substring(with: match.range(at: 2)).folding(
                options: .widthInsensitive, locale: nil)
            guard let n = Int(digits), (-10_000_000...10_000_000).contains(n), n + shift > 0, n + shift <= count
            else { throw Problem("第 \(index+1) 行的目标超出文稿范围") }
            page = n + shift
        }
        rows.append(Mark(title: title, page: page, level: level, closed: closed))
    }
    guard !rows.isEmpty || !doc.metadata.isEmpty || !doc.info.labels.isEmpty else { throw Problem("没有可用的信息") }
    if !rows.isEmpty { doc.rows = rows }
    try doc.info.validate(count)
    return doc
}
func markTitleColor(_ value: String) -> (Double, Double, Double) {
    let v = Int(value, radix: 16) ?? 0
    return (Double((v >> 16) & 255) / 255, Double((v >> 8) & 255) / 255, Double(v & 255) / 255)
}

struct TitleFilter {
    var font = ""
    var pages: Set<Int>?
    var top: Double?
    var left: Double?
}
func validDestination(_ mark: Mark) -> Bool {
    if mark.page == 0 { return true }
    let expected = [
        "/Fit": 0, "/FitB": 0, "/XYZ": 3, "/FitH": 1, "/FitV": 1, "/FitBH": 1, "/FitBV": 1, "/FitR": 4,
    ]
    return expected[mark.kind ?? "/Fit"] == (mark.args?.count ?? 0)
        && (mark.args ?? []).allSatisfy { $0?.isFinite ?? true }
}

func legacyDetails(_ d: DocumentDetails) -> LegacyInfo {
    var info = LegacyInfo()
    info.labels = d.labels ?? []
    let prefs = d.preferences ?? [:]
    if let k = prefs["/PageMode"] { info.reader["初始模式"] = modes[k] }
    if let k = prefs["/PageLayout"] { info.reader["页面布局"] = layouts[k] }
    if let k = prefs["/Direction"] { info.reader["阅读方向"] = k == "/R2L" ? "从右到左" : "从左到右" }
    for (key, name) in viewerFlags { if let s = prefs[key] { info.reader[name] = s == "true" ? "是" : "否" } }
    info.links = d.links.compactMap { link in
        guard let rect = link.rect, rect.count == 4, (link.target ?? 0) > 0 || webAddress(link.url) != nil else {
            return nil
        }
        return LegacyLink(page: link.page, rect: rect, target: link.target ?? 0, url: link.url)
    }
    return info
}
