import Foundation

struct FileStamp: Equatable {
    let device: Int32
    let inode: UInt64
    let size: Int64
    let seconds, nanos: Int
    init(_ url: URL) throws {
        var s = stat()
        guard url.withUnsafeFileSystemRepresentation({ stat($0, &s) }) == 0, (s.st_mode & S_IFMT) == S_IFREG else {
            throw Problem("无法访问文件「\(url.lastPathComponent)」")
        }
        device = s.st_dev
        inode = s.st_ino
        size = s.st_size
        seconds = s.st_mtimespec.tv_sec
        nanos = s.st_mtimespec.tv_nsec
    }
}
struct Mark: Codable, Equatable {
    var title: String
    var page: Int
    var level = 0
    var color = "000000"
    var bold = false
    var italic = false
    var closed = false
    var kind: String? = "/Fit"
    var args: [Double?]?
    var uri: String?
}
struct LinkInfo: Decodable {
    let page, index: Int
    let url: String
    var rect: [Double]?
    var target: Int?
}
struct DocumentDetails: Decodable {
    var meta = [String: String]()
    var links = [LinkInfo]()
    var marks = [Mark]()
    var labels: [LabelSection]?
    var preferences: [String: String]?
    var owner = false
    var outlineFailed = false
}
struct ObjectInfo: Decodable, Identifiable {
    let number, generation: Int
    let type: String
    let stream: Bool
    let keys: [String: String]
    var id: Int { number }
    var label: String { "\(number) \(generation) R   " + type + (stream ? " · stream" : "") }
}
extension Encodable {
    func jsonObject() throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(self)) }
}
extension PageSpec {
    // Coordinates are millimetres from the top left of the displayed page.
    func pdfPoint(_ left: Double, _ top: Double) -> [Double] {
        let a = left / mm
        let b = top / mm
        switch rotation {
        case 90: return [x + b, y + a]
        case 180: return [x + w - a, y + b]
        case 270: return [x + w - b, y + h - a]
        default: return [x + a, y + h - b]
        }
    }
    func displayPoint(_ point: [Double?]) -> [Double] {
        let u = (point[0] ?? x) - x
        let v = (point[1] ?? (y + h)) - y
        switch rotation {
        case 90: return [v * mm, u * mm]
        case 180: return [(w - u) * mm, v * mm]
        case 270: return [(h - v) * mm, (w - u) * mm]
        default: return [u * mm, (h - v) * mm]
        }
    }
}
func mappedMarks(_ marks: [Mark], order: [Int], offset: Int = 0, indent: Int = 0) -> [Mark] {
    var lookup = [Int: Int]()
    for (i, old) in order.enumerated() where lookup[old] == nil { lookup[old] = i + 1 + offset }
    var result = [Mark]()
    var ancestors = [Int]()
    for var row in marks {
        while let last = ancestors.last, last >= row.level { ancestors.removeLast() }
        if row.page > 0 {
            guard let page = lookup[row.page] else { continue }
            row.page = page
        }
        ancestors.append(row.level)
        row.level = ancestors.count - 1 + indent
        result.append(row)
    }
    return result
}
func pageOrder(_ expression: String, count: Int, exclude: Bool = false) throws -> [Int] {
    var list = [Int]()
    for piece in expression.replacingOccurrences(of: "，", with: ",").components(separatedBy: ",") {
        let pair = piece.components(separatedBy: "-").map { $0.trimmingCharacters(in: .whitespaces) }
        guard pair.count <= 2, let a = Int(pair[0]), let b = Int(pair.last ?? ""), (1...count).contains(a),
            (1...count).contains(b)
        else { throw Problem("页码应在 1 至 \(count) 之间，例如 3-1, 5") }
        guard list.count + abs(a - b) < max(100000, count) else { throw Problem("页码过多，请分批处理") }
        list += stride(from: a, through: b, by: a <= b ? 1 : -1)
    }
    if exclude {
        let omitted = Set(list)
        list = (1...count).filter { !omitted.contains($0) }
    }
    guard !list.isEmpty else { throw Problem("请至少保留一页") }
    return list
}
extension Source {
    func changedCopy(
        order: [Int]? = nil, boxes: [[Double]]? = nil, options: [String: Any], target: URL,
        ownerKey: String? = nil, report: ((Response) -> Void)? = nil
    ) throws
        -> Bool
    {
        try check()
        var input = self.input
        if let ownerKey, options["unprotect"] as? Bool == true { input["password"] = ownerKey }
        var opts = options
        if let order {
            input["range"] = order.map(String.init).joined(separator: ",")
            if opts["marks"] == nil { opts["marks"] = try mappedMarks(details.marks, order: order).jsonObject() }
        }
        let b = boxes ?? Array(repeating: [], count: order?.count ?? pages.count)
        return try Engine.write(
            inputs: [input], boxes: b, options: opts, files: [self], target: target, report: report)
    }
}
extension Engine {
    static func write(
        inputs: [[String: String]], boxes: [[Double]], options: [String: Any], files: [Source], target: URL,
        report: ((Response) -> Void)? = nil
    ) throws -> Bool {
        let tmp = target.deletingLastPathComponent().appendingPathComponent(".studio-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let response = try call(["inputs": inputs, "boxes": boxes, "output": tmp.path, "options": options])
        if let message = response.error { throw Problem(message == "password" ? "密码不正确，请重试。" : message) }
        for file in files { try file.check() }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: tmp, to: target)
        report?(response)
        return response.warning == true
    }
}

// The editor stores a preorder traversal. Moves must keep an entire branch together.
extension Array where Element == Mark {
    func branchEnd(_ i: Int) -> Int {
        guard indices.contains(i) else { return count }
        var j = i + 1
        while j < count && self[j].level > self[i].level { j += 1 }
        return j
    }
    func sibling(of i: Int, down: Bool) -> Int? {
        guard indices.contains(i) else { return nil }
        var j = down ? branchEnd(i) : i - 1
        if !down { while j >= 0 && self[j].level > self[i].level { j -= 1 } }
        return indices.contains(j) && self[j].level == self[i].level ? j : nil
    }
    mutating func moveBranch(_ i: Int, down: Bool) -> Int {
        guard let other = sibling(of: i, down: down) else { return i }
        let left = Swift.min(i, other)
        let right = Swift.max(i, other)
        let end = branchEnd(right)
        let second = Array(self[right..<end])
        replaceSubrange(left..<end, with: second + self[left..<right])
        return down ? left + second.count : left
    }
    mutating func deleteParent(_ i: Int) {
        guard indices.contains(i) else { return }
        for j in i + 1..<branchEnd(i) { self[j].level -= 1 }
        remove(at: i)
    }
    mutating func normalizeLevels() {
        var limit = 0
        for i in indices {
            self[i].level = Swift.min(limit, Swift.max(0, self[i].level))
            limit = Swift.min(64, self[i].level + 1)
        }
    }
    mutating func adjustBranch(_ i: Int, level: Int) {
        guard indices.contains(i) else { return }
        let delta = level - self[i].level
        for j in i..<branchEnd(i) { self[j].level += delta }
        normalizeLevels()
    }
}
