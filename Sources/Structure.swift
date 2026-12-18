import Foundation

struct ReferenceNode: Identifiable {
    let id: Int
    let label: String
    let number: Int
    let children: [ReferenceNode]?
}
func references(_ objects: [ObjectInfo]) -> [ReferenceNode] {
    let ids = Dictionary(objects.map { ($0.number, $0) }, uniquingKeysWith: { a, _ in a })
    let pattern = try? NSRegularExpression(pattern: #"(?:^|[\s\[])(\d+) \d+ R(?=$|[\s\]])"#)
    var visited = Set<Int>()
    var serial = 0
    func walk(_ object: ObjectInfo, via: String, depth: Int) -> ReferenceNode {
        serial += 1
        let id = serial
        var items = [ReferenceNode]()
        let seen = !visited.insert(object.number).inserted
        if !seen, depth < 32, let pattern {
            for key in object.keys.keys.sorted() {
                let value = (object.keys[key] ?? "") as NSString
                if !value.contains(" R") { continue }
                for m in pattern.matches(in: value as String, range: NSRange(location: 0, length: value.length)) {
                    guard let n = Int(value.substring(with: m.range(at: 1))), let next = ids[n] else { continue }
                    if serial > 100000 { break }
                    items.append(walk(next, via: key, depth: depth + 1))
                }
            }
        }
        return ReferenceNode(
            id: id, label: via + "  " + object.label + (seen ? " ↩" : ""), number: object.number,
            children: items.isEmpty ? nil : items)
    }
    var roots = [ReferenceNode]()
    if let catalog = objects.first(where: { $0.keys["/Type"] == "/Catalog" }) {
        roots.append(walk(catalog, via: "", depth: 0))
    }
    for obj in objects where !visited.contains(obj.number) { roots.append(walk(obj, via: "", depth: 0)) }
    return roots
}
