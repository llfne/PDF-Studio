import PDFKit
import SwiftUI

@main struct Studio15 {
    @MainActor static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        func path(_ name: String) -> URL { folder.appendingPathComponent(name + ".pdf") }
        func load(_ url: URL, _ key: String = "") throws -> Source {
            let r = try Engine.read(url, key)
            guard let pages = r.pages, let info = r.details else { throw Problem(r.error ?? "load") }
            return Source(
                url: url, password: key, pages: pages, encrypted: r.encrypted!, signed: false, warning: false,
                stamp: try FileStamp(url), details: info)
        }
        let rotated = try load(path("rotated"))
        let src = try load(path("pages"))
        let sample = try load(URL(fileURLWithPath: "Resources/山海手记.pdf"))
        let old = try JSONDecoder().decode(
            Recipe.self,
            from: Data(
                #"{"relative":false,"edges":["0","0","70","0"],"mirror":false,"scope":"全部页面","range":""}"#.utf8))
        precondition(old.note == nil)
        for (index, stock) in Stock.allCases.enumerated() {
            let settings = Recipe(
                edges: ["0", "0", "80", "0"],
                note: NotePaper(pattern: Ruling.allCases[index % 5], stock: stock, gap: 6, base: stock.tint))
            let data = try JSONEncoder().encode(settings)
            let check = try JSONDecoder().decode(Recipe.self, from: data)
            precondition(settings == check)
            _ = try Job(files: [sample], name: "paper").write(to: path("paper-\(index)"), rule: check.compile())
        }
        let design = Recipe(
            edges: ["0", "0", "50.8", "0"],
            note: NotePaper(pattern: .squares, stock: .kraft, gap: 5.08, base: 0xe7c38d))
        let rule = try design.compile()
        _ = try Job(files: [rotated], name: "rot").write(to: path("note"), rule: rule)
        _ = try Job(files: [src, sample], name: "merged").write(to: path("note-merged"), rule: rule)
        _ = try Job(files: [src], range: 1..<3, name: "split").write(to: path("note-split"), rule: rule)
        _ = try Job(files: [sample], name: "sample").write(
            to: path("notebook"),
            rule: Recipe(
                edges: ["0", "0", "80", "0"],
                note: NotePaper(pattern: .squares, stock: .cotton, gap: 6, base: Stock.cotton.tint)
            ).compile())
        let encrypted = try load(URL(fileURLWithPath: "build/fixtures/加密.pdf"), "studio123")
        _ = try Job(files: [encrypted], name: "encrypted").write(to: path("enc-paper"), rule: rule)
        print("PASS: 6 paper stocks, 5 rulings, old and new presets, split, merge and encrypted note pages")
        let security: [String: Any] = [
            "user": "reader-15", "owner": "editor-15", "print": false, "copy": false, "modify": false,
        ]
        _ = try src.changedCopy(options: ["protect": security], target: path("protected"))
        let wrong = try Engine.read(path("protected"), "incorrect")
        let reader = try Engine.read(path("protected"), "reader-15")
        let editor = try Engine.read(path("protected"), "editor-15")
        precondition(wrong.error == "password" && reader.restricted == true && editor.details?.owner == true)
        let audit = try Engine.call(["inputs": [src.input], "privacy": true])
        precondition(audit.message?.contains("4 个") == true)
        print("PASS: privacy inspection and role-specific permissions")
        let marks = Pen.allCases.filter { $0 != .redact }.enumerated().map { i, pen in
            Stroke(
                page: 0, pen: pen,
                points: [CGPoint(x: 0.1, y: Double(i) * 0.1 + 0.02), CGPoint(x: 0.42, y: Double(i) * 0.1 + 0.08)],
                text: "笔记 Note", color: 0xff8020)
        }
        try src.annotate(marks, flatten: false, target: path("annotated"))
        let annotated = try load(path("annotated"))
        guard let pixels = Renderer(annotated, includeAnnotations: true).raster(0, 600)?.dataProvider?.data,
            let flatPixels = Renderer(annotated).raster(0, 600)?.dataProvider?.data
        else { throw Problem("drawing annotations") }
        precondition(pixels as Data != flatPixels as Data)
        print("PASS: main renderer displays annotations without adding them to OCR input")
        try src.annotate(marks, flatten: true, target: path("flattened"))
        try src.imageOnly(to: path("masked"), masks: [0: [CGRect(x: 0, y: 0.45, width: 0.5, height: 0.3)]]) { _ in
        }
        try src.imageOnly(to: path("cleaned"), clean: 40) { _ in }
        print("PASS: PDFKit annotations and image-only copies generated")
        let scan = try load(path("scan15"))
        let hits = try scan.auditScans { _ in }
        precondition(hits.map(\.id) == [2, 3])
        let b = try scan.blackBorders([1]) { _ in }
        precondition(b[0].count == 8 && abs(b[0][0] - 20) < 1)
        let angles = try scan.orient([3]) { _ in }
        precondition(angles[2] == 0)
        let flow = Flow(borders: true, trim: true, compact: true, paper: true)
        var steps = [String]()
        try flow.run(scan, recipe: design, to: path("flow")) { steps.append($0) }
        let result = try load(path("flow"))
        precondition(steps.count == 4 && result.pages.count == 3)
        print("PASS: Vision orientation, black-edge bounds, blank and duplicate pages and chained batch workflow")
        let model = Studio()
        model.files = [src]
        model.select(src)
        model.trackingSession = true
        model.recipe = design
        model.page = 2
        let state = try JSONDecoder().decode(
            SessionState.self, from: UserDefaults.standard.data(forKey: SessionState.key)!)
        precondition(state.files == [src.url] && state.page == 2 && state.recipe == design)
        UserDefaults.standard.removeObject(forKey: SessionState.key)
        print("PASS: session manifest and recipe recovery")
    }
}
