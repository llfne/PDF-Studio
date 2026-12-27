import AppKit
import PDFKit
import SwiftUI

@MainActor enum Studio16 {
    static func interaction(_ f: Source, _ model: Studio) throws {
        let rect = CGRect(x: 0, y: 0, width: 700, height: 560)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let scroll = NSScrollView(frame: rect)
        window.contentView = scroll
        let canvas = PaperCanvas()
        canvas.studio = model
        scroll.documentView = canvas
        canvas.attach(scroll)
        canvas.refresh(f, Recipe(), .guides, 1, false, Jump(index: 0))
        let p = f.pages[0]
        let size = scroll.contentSize
        let k = min((size.width - 56) / p.width, (size.height - 52) / p.height)
        for side in 0..<4 {
            let x = size.width / 2 + [-1.0, 0, 1, 0][side] * k * p.width / 2
            let y = size.height / 2 + [0.0, -1, 0, 1][side] * k * p.height / 2
            let start = canvas.convert(CGPoint(x: x, y: y), to: nil)
            let end = CGPoint(
                x: start.x + [-1.0, 0, 1, 0][side] * k * 15, y: start.y + [0.0, 1, 0, -1][side] * k * 15)
            func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            canvas.mouseDown(with: event(.leftMouseDown, start))
            canvas.mouseDragged(with: event(.leftMouseDragged, end))
            canvas.mouseUp(with: event(.leftMouseUp, end))
            precondition(
                model.recipe.edges[side] == "15", "Mouse drag failed on edge \(side) \(model.recipe.edges)")
            model.travel(redo: false)
            precondition(model.recipe == Recipe())
        }
        print("PASS: AppKit mouse down, drag and release on all four handles and one-step undo")
    }
    static func run(_ dir: URL) throws {
        func path(_ n: String) -> URL { dir.appendingPathComponent(n + ".pdf") }
        func load(_ url: URL) throws -> Source {
            let r = try Engine.read(url, "")
            guard let pages = r.pages, let details = r.details else { throw Problem(r.error ?? "read") }
            return Source(
                url: url, password: "", pages: pages, encrypted: false, signed: false, warning: false,
                stamp: try FileStamp(url), details: details)
        }
        // Same path and logical ID, different content. All canvases must reload.
        let reload = path("reloaded")
        try FileManager.default.copyItem(at: path("pages"), to: reload)
        let originalFile = try load(reload)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 650, height: 480))
        let canvas = PaperCanvas()
        scroll.documentView = canvas
        canvas.attach(scroll)
        canvas.refresh(originalFile, Recipe(), .guides, 1, false, Jump(index: 0))
        let height = canvas.frame.height
        let replacement = path("one-page")
        _ = try Job(files: [originalFile], range: 0..<1, name: "page").write(
            to: replacement, rule: Recipe().compile())
        try Data(contentsOf: replacement).write(to: reload, options: .atomic)
        var refreshed = try load(reload)
        refreshed.id = originalFile.id
        canvas.refresh(refreshed, Recipe(), .guides, 1, false, Jump(index: 0))
        precondition(refreshed.pages.count == 1 && canvas.frame.height < height / 2)
        print("PASS: canvas reloads changed contents at the same URL and document ID")
        let a = try load(path("pages"))
        let b = try load(path("rotated"))
        let model = Studio()
        model.prefs = Preferences()
        model.files = [a]
        model.select(a)
        try interaction(a, model)
        model.setEdge(0, "20")
        model.setEdge(2, "70")
        model.setEdge(1, "10", link: 2)
        precondition(model.recipe.edges == ["20", "10", "70", "10"])
        model.setEdge(1, "-5")
        precondition(model.recipe.edges == ["20", "-5", "70", "10"])
        model.travel(redo: false)
        model.recipe.note = NotePaper(pattern: .squares, stock: .cotton, base: Stock.cotton.tint)
        model.viewMode = .compare
        model.viewMode = .final
        let original = model.recipe
        model.setEdge(2, "160")
        model.travel(redo: false)
        precondition(model.recipe == original)
        model.travel(redo: true)
        precondition(model.recipe.edges[2] == "160")
        model.travel(redo: false)
        let first = try model.plan()
        _ = try first.0[0].write(to: path("four"), rule: first.1)
        let updated = try load(path("four"))
        precondition(
            abs(updated.pages[0].width - a.pages[0].width - 90) < 0.001
                && abs(updated.pages[0].height - a.pages[0].height - 20) < 0.001)
        print(
            "PASS: edit four independent edges, linked pair and crop, change paper, compare, undo/redo, export and reopen"
        )
        model.recipe.mirror = true
        model.dragEdge(index: 0, page: 1, millimetres: 55, all: false)
        precondition(model.recipe.edges[2] == "55")
        model.dragEdge(index: 2, page: 0, millimetres: 12, all: true)
        precondition(model.recipe.edges == ["12", "12", "12", "12"])
        model.recipe.paper = Paper(width: "200", height: "300")
        model.prefs.lockRatio = true
        model.setTarget(true, "240")
        precondition(model.recipe.paper?.height == "360" && model.recipe.edges[0] == "12")
        print("PASS: mirrored drag mapping, temporary link, target aspect lock, hidden margins retained")
        model.recipe = Recipe(edges: ["-30", "0", "0", "0"])
        let risks = try Job.inspect(model.plan().0)
        precondition(risks.contains(where: { $0.contains("裁线") }))
        model.recipe = Recipe(edges: ["0", "0", "0", "0"])
        let clean = try Job.inspect(model.plan().0)
        precondition(clean.isEmpty)
        print("PASS: content-aware crop preflight and unchanged-page path")
        let colors = [0xfce3ad, 0xffcdcc, 0xaad9fa, 0xe3fcc2]
        var paper = NotePaper()
        paper.zones = colors.map { NotePaper(pattern: .plain, base: $0) }
        paper.useZones = true
        let custom = Recipe(edges: ["25.4", "25.4", "25.4", "25.4"], note: paper)
        model.recipe = custom
        model.files = [a, b]
        model.useIndependent(true)
        model.select(b)
        model.recipe = Recipe(edges: ["0", "0", "50.8", "0"], note: NotePaper(pattern: .dots, base: 0xffe6af))
        model.select(a)
        precondition(model.recipe == custom)
        model.mode = .merge
        let merge = try model.plan()
        _ = try merge.0[0].write(to: path("independent"), rule: merge.1)
        model.synchronizeDesign()
        model.select(b)
        precondition(model.recipe == custom)
        model.travel(redo: false)
        precondition(model.recipe.edges[2] == "50.8")
        model.mode = .split
        model.split = "2"
        let parts = try model.plan()
        _ = try parts.0[3].write(to: path("part16"), rule: parts.1)
        print("PASS: per-document settings, four-region overlay, batch sync/undo, mixed-document merge and split")
        var rules = [NotePaper]()
        for i in Stock.allCases.indices {
            let stock = Stock.allCases[i]
            var item = NotePaper(
                pattern: Ruling.allCases[i % Ruling.allCases.count], stock: stock, gap: 6, base: stock.tint)
            item.horizontalGap = 4
            item.texture = 70
            item.inset = 2
            if i == 13 { item.picture = try Data(contentsOf: dir.appendingPathComponent("image.png")) }
            try item.validate()
            rules.append(item)
            _ = try Job(files: [a], range: 0..<1, name: "sample").write(
                to: path("ruling\(i)"), rule: Recipe(edges: ["0", "0", "65", "0"], note: item).compile())
        }
        let config = Configuration(options: model.prefs, presets: [Preset(name: "四色", recipe: custom)])
        let decoded = try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(config))
        try decoded.check()
        precondition(decoded.presets[0].recipe == custom && decoded.options == config.options)
        var bad = decoded
        bad.options.parallel = 200
        precondition((try? bad.check()) == nil)
        var corrupt = custom
        corrupt.edges = ["1"]
        precondition((try? corrupt.compile()) == nil)
        print(
            "PASS: 13 paper patterns, 14 stocks, embedded photo, configuration roundtrip and malformed settings rejection"
        )
        var policy = Job(files: [a], name: "remove")
        policy.policy.keepLinks = false
        policy.policy.keepMarks = false
        _ = try policy.write(to: path("omit"), rule: Recipe().compile())
        let check = try load(path("omit"))
        precondition(check.details.marks.isEmpty && check.details.links.isEmpty)
        let form = try load(path("form"))
        policy.files = [form]
        policy.policy.keepNotes = false
        _ = try policy.write(to: path("widget"), rule: Recipe().compile())
        print("PASS: optional link and outline removal, form export")
        let annotation = Stroke(
            page: 0, pen: .box, points: [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.8, y: 0.8)], text: "",
            color: 0x0044ff)
        try a.annotate([annotation], flatten: false, target: path("notes16"))
        let marked = try load(path("notes16"))
        var cfg = Imposition()
        try cfg.write(b, to: path("imposed"), style: paper) { _ in }
        cfg.sequence = 3
        precondition(cfg.groups(5) == [[nil, 0], [1, nil], [nil, 2], [3, 4]])
        try cfg.write(marked, to: path("booklet"), style: paper) { _ in }
        cfg.rows = 3
        cfg.cols = 1
        cfg.note = 36
        cfg.sequence = 0
        try cfg.write(a, to: path("handout"), style: NotePaper(pattern: .lines)) { _ in }
        cfg.rows = 8
        cfg.cols = 8
        cfg.gap = 25
        cfg.border = 30
        let invalid: Void? = try? cfg.write(a, to: path("invalid"), style: paper) { _ in }
        precondition(invalid == nil && !FileManager.default.fileExists(atPath: path("invalid").path))
        print(
            "PASS: rotated imposition, booklet page order, annotation input, notes layout and invalid geometry rejection"
        )
    }
}
