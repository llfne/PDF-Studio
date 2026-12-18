import Foundation

@main struct Review {
    @MainActor static func main() throws {
        let dir = URL(fileURLWithPath: "build/fixtures")
        let url = dir.appendingPathComponent("changing.pdf")
        try Data("old".utf8).write(to: url)
        let stamp = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let pages = [72.0, 720].map { PageSpec(x: 0, y: 0, w: $0, h: $0, rotation: 0, unit: 1) }
        let source = Source(
            url: url, password: "", pages: pages, encrypted: false, signed: false, warning: false,
            stamp: try FileStamp(url))
        let s = Studio()
        s.files = [source]
        s.mode = .split
        s.splitMode = .ranges
        s.sections = "2"
        s.recipe.edges[0] = "-40"
        var failures = 0
        do {
            let jobs = try s.plan().0
            precondition(jobs.count == 1 && jobs[0].range == 1..<2)
        } catch {
            print("FAIL split subset", error)
            failures += 1
        }
        s.recipe = Recipe()
        s.splitMode = .chapters
        s.files[0].details.marks = [
            Mark(title: "第二页", page: 2), Mark(title: "重复页", page: 2), Mark(title: "链接", page: 0),
        ]
        let groups = try s.plan().0.map(\.range)
        precondition(groups == [0..<1, 1..<2])
        print("PASS: chapter split, front matter, duplicate bookmarks and external targets")
        try Data("new".utf8).write(to: url, options: .atomic)
        if let stamp { try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path) }
        do {
            try source.check()
            print("FAIL replaced file")
            failures += 1
        } catch {}
        if failures != 0 { exit(1) }
        print("PASS: replaced file and split subset")
    }
}
