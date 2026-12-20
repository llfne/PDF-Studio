import Foundation

func decimal(_ value: Double, _ places: Int = 2) -> String {
    if places == 0 { return String(format: "%.0f", value) }
    return String(format: "%.*f", places, value).replacingOccurrences(
        of: "\\.?0+$", with: "", options: .regularExpression)
}

struct Margins: Equatable {
    var left = 0.0, top = 0.0, right = 0.0, bottom = 0.0
    var zero: Bool { self == Margins() }
}

struct PageSpec: Codable, Equatable {
    let x, y, w, h: Double
    let rotation: Int
    let unit: Double
    var mm: Double { unit * 25.4 / 72 }
    var width: Double { (rotation % 180 == 0 ? w : h) * mm }
    var height: Double { (rotation % 180 == 0 ? h : w) * mm }
    func box(_ m: Margins) -> [Double] {
        if m.zero { return [] }
        let edge = [m.left, m.top, m.right, m.bottom]
        let offset = rotation / 90
        func d(_ i: Int) -> Double { edge[(i + offset) % 4] / mm }
        return [x - d(0), y - d(3), x + w + d(2), y + h + d(1), x, y, x + w, y + h]
    }
}

enum Scope: String, Codable, CaseIterable {
    case all = "全部页面"
    case odd = "奇数页"
    case even = "偶数页"
    case range = "指定页码"
}
struct Paper: Codable, Equatable {
    var width = "210"
    var height = "297"
}
struct Recipe: Codable, Equatable {
    var relative = false
    var edges = ["0", "0", "0", "0"]
    var mirror = false
    var scope = Scope.all
    var range = ""
    var paper: Paper?
    var note: NotePaper?
    static func parse(_ text: String) -> Double? {
        let s = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "，", with: ".").replacingOccurrences(of: ",", with: ".")
        if s.isEmpty { return 0 }
        guard let n = Double(s), n.isFinite, abs(n) <= 1e7 else { return nil }
        return n
    }
    func compile() throws -> Rule {
        guard edges.count == 4 else { throw Problem("需要四个边距") }
        try note?.validate()
        let v = edges.compactMap(Self.parse)
        guard v.count == 4 else { throw Problem("请为四边输入有效数字") }
        var selection = [ClosedRange<Int>]()
        if scope == .range {
            let pieces = range.replacingOccurrences(of: "，", with: ",").replacingOccurrences(of: " ", with: "")
                .components(separatedBy: ",")
            for part in pieces {
                let pair = part.components(separatedBy: "-")
                guard pair.count <= 2, let a = Int(pair[0]), let b = Int(pair.last ?? ""), a > 0, b >= a else {
                    throw Problem("请用 1, 3-5 这样的格式填写页码")
                }
                selection.append(a...b)
            }
        }
        var target: CGSize?
        if let paper {
            guard let w = Self.parse(paper.width), let h = Self.parse(paper.height), min(w, h) >= 0.01 else {
                throw Problem("请填写有效的成品宽高，最小 0.01 mm")
            }
            target = CGSize(width: w, height: h)
        }
        return Rule(
            relative: relative, edges: v, mirror: mirror, scope: scope, selection: selection, paper: target,
            note: note)
    }
}
struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
struct Rule {
    let relative: Bool
    let edges: [Double]
    let mirror: Bool
    let scope: Scope
    let selection: [ClosedRange<Int>]
    let paper: CGSize?
    let note: NotePaper?
    func matches(_ number: Int) -> Bool {
        switch scope {
        case .all: return true
        case .odd: return number % 2 == 1
        case .even: return number % 2 == 0
        case .range: return selection.contains { $0.contains(number) }
        }
    }
    func margins(_ p: PageSpec, _ number: Int) -> Margins {
        guard matches(number) else { return Margins() }
        if let paper {
            let x = (paper.width - p.width) / 2
            let y = (paper.height - p.height) / 2
            return Margins(left: x, top: y, right: x, bottom: y)
        }
        let a = relative ? p.width : 1
        let b = relative ? p.height : 1
        let flip = mirror && number % 2 == 0
        return Margins(
            left: edges[flip ? 2 : 0] * a, top: edges[1] * b, right: edges[flip ? 0 : 2] * a, bottom: edges[3] * b)
    }
    func validate(_ p: PageSpec, _ number: Int) -> String? {
        let m = margins(p, number)
        if m.zero { return nil }
        let w = p.width + m.left + m.right
        let h = p.height + m.top + m.bottom
        if min(w, h) < 0.01 || min(m.left, 0) + min(m.right, 0) <= -p.width
            || min(m.top, 0) + min(m.bottom, 0) <= -p.height
        {
            return "第 \(number) 页裁切过多，请保留部分原页面"
        }
        if max(w, h) > max(14400 * p.mm, max(p.width, p.height)) { return "第 \(number) 页超出 PDF 尺寸上限" }
        return nil
    }
}

func splitGroups(_ expression: String, count: Int, custom: Bool) throws -> [Range<Int>] {
    if !custom {
        guard let n = Int(expression), n > 0, n <= 1_000_000 else { throw Problem("每份页数应为正整数，最多 1000000") }
        return stride(from: 0, to: count, by: n).map { $0..<min($0 + n, count) }
    }
    let segments = try Recipe(scope: .range, range: expression).compile().selection
    return try segments.map { part in
        guard part.upperBound <= count else { throw Problem("指定页段超出文稿范围（共 \(count) 页）") }
        return part.lowerBound - 1..<part.upperBound
    }
}
