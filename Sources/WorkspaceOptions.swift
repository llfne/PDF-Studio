import PDFKit
import SwiftUI

enum UnitChoice: String, Codable, CaseIterable {
    case mm, cm, inch, pt
    var divisor: Double {
        switch self {
        case .mm: return 1
        case .cm: return 10
        case .inch: return 25.4
        case .pt: return 25.4 / 72
        }
    }
}

struct Preferences: Codable, Equatable {
    static let key = "Studio.Options16"
    var appearance = 0, accent = 0, density = 1, backdrop = 0, language = 1
    var sidebar = 202.0, inspector = 316.0, hiddenLeft = false, hiddenRight = false
    var shadow = true, outline = true, motion = true, labels = false
    var startup = 0, startTool = "", rememberWindow = true, rememberDesign = false, confirm = true
    var unit = UnitChoice.mm, decimals = 2, initial = Recipe(), autoExtend = false, widthFit = false
    var keepTint = true, sticky = true, ruler = false, lockRatio = false
    var destination = "", naming = "{原名}_已调整", collision = 0, postExport = 0, compression = 0
    var keepLinks = true, keepMarks = true, keepNotes = true
    var quality = 1, cacheMB = 156, history = 40, parallel = 1, economical = false
    var favorites = ["页面总览", "阅读与批注", "智能压缩"], recent = [String]()
    var shortcuts = ["导入": "o", "导出": "e", "搜索": "f", "工具箱": "t"]
    var tint: Color {
        switch accent {
        case 1: return .blue
        case 2: return .indigo
        case 3: return .orange
        case 4: return .pink
        default: return .accentColor
        }
    }
    var background: Color {
        switch backdrop {
        case 1: return Color(nsColor: .windowBackgroundColor)
        case 2: return Color(white: 0.22)
        case 3: return Color(white: 0.91)
        default: return Color(nsColor: .underPageBackgroundColor)
        }
    }
    var scheme: ColorScheme? { appearance == 0 ? nil : (appearance == 1 ? .light : .dark) }
    var stripping: Bool { !keepLinks || !keepMarks || !keepNotes }
    func validated() throws -> Preferences {
        _ = try initial.compile()
        guard (1...3).contains(parallel), (0...3).contains(compression), (0...2).contains(quality),
            (32...512).contains(cacheMB), (5...100).contains(history), (0...4).contains(decimals),
            (0...2).contains(density), (160...360).contains(sidebar), (294...460).contains(inspector),
            Set(shortcuts.keys) == Set(Preferences().shortcuts.keys),
            Set(shortcuts.values).count == shortcuts.count,
            shortcuts.values.allSatisfy({ Self.keys.contains($0) })
        else { throw Problem("设置值超出范围或快捷键重复") }
        return self
    }
    static let keys = [
        "o", "e", "f", "t", "g", "i", "j", "k", "l", "r", "y", "1", "2", "3", "4", "5", "6", "7", "8", "9",
    ]
    static func read() -> Preferences {
        guard let data = UserDefaults.standard.data(forKey: key),
            let p = try? JSONDecoder().decode(Self.self, from: data).validated()
        else { return Self() }
        return p
    }
    func format(_ w: Double, _ h: Double) -> String {
        decimal(w / unit.divisor, decimals) + " × " + decimal(h / unit.divisor, decimals) + " " + unit.rawValue
    }
    func outputName(_ base: String) -> String {
        let clean = naming.replacingOccurrences(of: "{原名}", with: base)
            .replacingOccurrences(of: "{日期}", with: Date().ISO8601Format().prefix(10))
            .components(separatedBy: CharacterSet(charactersIn: "/:\0").union(.newlines)).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? base + "_已调整" : clean
    }
}
struct PageOrigin: Equatable, Codable {
    let number: Int?
    let spec: PageSpec?
    var label: String
}
extension Source {
    func provenance(_ i: Int) -> PageOrigin {
        if let ancestry, ancestry.indices.contains(i) { return ancestry[i] }
        return PageOrigin(number: i + 1, spec: pages[i], label: "原页 \(i+1)")
    }
    var mixedSizes: Bool {
        guard let p = pages.first else { return false }
        return pages.contains { abs($0.width - p.width) > 0.1 || abs($0.height - p.height) > 0.1 }
    }
}
extension PageSpec {
    var paperName: String {
        for (w, h, label) in [
            (297.0, 420.0, "A3"), (210, 297, "A4"), (148, 210, "A5"), (176, 250, "B5"), (182, 257, "JIS B5"),
            (215.9, 279.4, "Letter"), (215.9, 355.6, "Legal"),
        ] {
            if abs(min(width, height) - w) < 0.55 && abs(max(width, height) - h) < 0.55 { return label }
        }
        return "自定义"
    }
}
struct DesignState: Equatable {
    var common = Recipe()
    var independent = false
    var items = [UUID: Recipe]()
    func value(_ id: UUID?) -> Recipe {
        if independent, let id, let s = items[id] { return s }
        return common
    }
}
extension Studio {
    func useIndependent(_ on: Bool) {
        guard on != design.independent else { return }
        var d = design
        if !on {
            d.common = recipe
            d.items.removeAll()
        }
        d.independent = on
        design = d
    }
    func synchronizeDesign() {
        design = DesignState(common: recipe, independent: design.independent)
    }
    func setTarget(_ horizontal: Bool, _ number: String) {
        guard var p = recipe.paper else { return }
        if prefs.lockRatio, let n = Recipe.parse(number), let w = Recipe.parse(p.width),
            let h = Recipe.parse(p.height), min(w, h, n) > 0
        {
            if horizontal { p.height = decimal(n * h / w, 6) } else { p.width = decimal(n * w / h, 6) }
        }
        if horizontal { p.width = number } else { p.height = number }
        recipe.paper = p
    }
    func setEdge(_ index: Int, _ text: String, link: Int? = nil) {
        guard (0..<4).contains(index) else { return }
        var r = recipe
        let mode = link ?? linkage
        r.edges[index] = text
        if mode == 3 {
            r.edges = Array(repeating: text, count: 4)
        } else if (mode == 1 && index % 2 == 0) || (mode == 2 && index % 2 == 1) {
            r.edges[(index + 2) % 4] = text
        }
        recipe = r
        if viewMode == .original { viewMode = .guides }
    }
    func dragEdge(index: Int, page: Int, millimetres: Double, all: Bool) {
        guard let f = current, f.pages.indices.contains(page), let rule, rule.paper == nil, rule.matches(page + 1)
        else { return }
        let p = f.pages[page]
        let i = rule.mirror && page % 2 == 1 && index % 2 == 0 ? 2 - index : index
        let scale = rule.relative ? (index % 2 == 0 ? p.width : p.height) : 1
        let value = millimetres / scale
        if all && recipe.relative {
            var r = recipe
            r.edges = (0..<4).map { decimal(millimetres / ($0 % 2 == 0 ? p.width : p.height), 8) }
            recipe = r
        } else {
            setEdge(i, decimal(value, 8), link: all ? 3 : linkage)
        }
    }
    func toggleFavorite(_ name: String) {
        if prefs.favorites.contains(name) {
            prefs.favorites.removeAll { $0 == name }
        } else {
            prefs.favorites.append(name)
        }
    }
    func recentlyUsed(_ name: String) {
        guard !name.isEmpty else { return }
        prefs.recent = Array(([name] + prefs.recent.filter { $0 != name }).prefix(6))
    }
    func openTool(_ name: String = "") {
        guard current != nil, busy.isEmpty, !tools else { return }
        startTool = name
        tools = true
    }
    func log(_ message: String) { events = Array((events + [message]).suffix(60)) }
    func clearCache() {
        cacheEpoch += 1
        NotificationCenter.default.post(name: .init("Studio.Purge"), object: nil)
    }
    func configure() {
        fitWidth = prefs.widthFit
        var initial = prefs.initial
        if prefs.rememberDesign, let data = UserDefaults.standard.data(forKey: "Studio.lastRecipe"),
            let restored = try? JSONDecoder().decode(Recipe.self, from: data), (try? restored.compile()) != nil
        {
            initial = restored
        }
        design = DesignState(common: initial)
        cleanDesign = design
    }
    func rememberSession() {
        if prefs.rememberDesign {
            UserDefaults.standard.set(try? JSONEncoder().encode(recipe), forKey: "Studio.lastRecipe")
        }
        if prefs.startup == 2 {
            UserDefaults.standard.set(files.map { $0.original.path }, forKey: "Studio.reopen")
        } else {
            UserDefaults.standard.removeObject(forKey: "Studio.reopen")
        }
    }
    func restoreLastFiles() {
        if prefs.startup == 2, files.isEmpty, busy.isEmpty,
            let paths = UserDefaults.standard.stringArray(forKey: "Studio.reopen")
        {
            load(paths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) })
        }
    }
    var hasPending: Bool {
        !files.isEmpty
            && (cleanDesign != design || files.contains { $0.folder != nil && !savedRevisions.contains($0.url) })
    }
    func logExport(_ count: Int) {
        cleanDesign = design
        savedRevisions = Set(files.map(\.url))
        log("完成导出 \(count) 份")
    }
}
// Renderer uses 8-bit RGBX on white. Keep even isolated coloured pixels and a
// one-pixel guard around the detected extent; pure white pages remain untouched.
func inkBounds(_ image: CGImage, _ spec: PageSpec) throws -> CGRect? {
    guard image.bitsPerPixel == 32, let data = image.dataProvider?.data,
        let bytes = CFDataGetBytePtr(data), CFDataGetLength(data) >= image.bytesPerRow * image.height
    else {
        throw Problem("无法分析白边")
    }
    let w = image.width
    let h = image.height
    var x0 = w
    var y0 = h
    var x1 = -1
    var y1 = -1
    for y in 0..<h {
        let row = bytes.advanced(by: y * image.bytesPerRow)
        for x in 0..<w where min(row[4 * x], row[4 * x + 1], row[4 * x + 2]) < 248 {
            x0 = min(x0, x)
            x1 = max(x1, x)
            y0 = min(y0, y)
            y1 = y
        }
    }
    guard x1 >= 0 else { return nil }
    let sx = spec.width / Double(w)
    let sy = spec.height / Double(h)
    return CGRect(
        x: Double(x0 - 1) * sx, y: Double(y0 - 1) * sy, width: Double(x1 - x0 + 3) * sx,
        height: Double(y1 - y0 + 3) * sy)
}

extension Job {
    static func inspect(_ jobs: [Job]) throws -> [String] {
        var flags = Set<String>()
        var examples = [String]()
        var cutCount = 0
        var heavy = 0
        var active: Renderer?
        guard let options = jobs.first?.policy else { return [] }
        let removed = [
            options.keepLinks ? "" : "链接", options.keepMarks ? "" : "书签", options.keepNotes ? "" : "批注",
        ].filter { !$0.isEmpty }
        if !removed.isEmpty { flags.insert("按设置移除" + removed.joined(separator: "、") + "。") }
        for job in jobs {
            for f in job.files {
                if active?.source.id != f.id {
                    try f.check()
                    active = Renderer(f, includeAnnotations: true)
                }
                guard let r = job.rules[f.id], let renderer = active else { continue }
                for i in job.range ?? f.pages.indices {
                    try Task.checkCancellation()
                    let p = f.pages[i]
                    let m = r.margins(p, i + 1)
                    if m.zero { continue }
                    let w = p.width + m.left + m.right
                    let h = p.height + m.top + m.bottom
                    if min(w, h) < 10 || max(w, h) / min(w, h) > 12 { flags.insert("存在过窄或极端比例的页面，请复核目标尺寸。") }
                    if m.expands, let n = r.note, n.active {
                        if !n.drawable(CGSize(width: w, height: h)) { throw Problem("纸样过密，请增大间距或减小尺寸") }
                        if n.picture != nil || n.zones?.contains(where: { $0.picture != nil }) == true
                            || n.pattern != .plain || n.divided
                        {
                            heavy += 1
                        }
                    }
                    if min(m.top, m.bottom, m.left, m.right) < 0 {
                        if i % 64 == 0 { renderer.pdf = nil }
                        try autoreleasepool {
                            guard let image = renderer.raster(i, 512) else {
                                flags.insert("有页面未能自动检查裁切范围。")
                                return
                            }
                            if let ink = try inkBounds(image, p) {
                                let frame = CGRect(x: -m.left, y: -m.top, width: w, height: h).insetBy(
                                    dx: -0.2, dy: -0.2)
                                if !frame.contains(
                                    ink.intersection(CGRect(x: 0, y: 0, width: p.width, height: p.height)))
                                {
                                    cutCount += 1
                                    if examples.count < 3 { examples.append(f.name + " 第 \(i+1) 页") }
                                }
                            }
                            if let d = renderer.pdf?.page(at: i + 1)?.dictionary {
                                var a: CGPDFArrayRef?
                                if CGPDFDictionaryGetArray(d, "Annots", &a), let a, CGPDFArrayGetCount(a) > 0 {
                                    flags.insert("裁切范围内的页面含链接、批注或表单，请检查可见位置。")
                                }
                            }
                        }
                    }
                }
            }
        }
        if cutCount > 0 { flags.insert("约 \(cutCount) 页的裁线可能经过可见内容，包括 " + examples.joined(separator: "、") + "。") }
        if heavy >= 100 { flags.insert("共有 \(heavy) 页使用纸样或背景图片，文件可能明显增大。") }
        return flags.sorted()
    }
}
