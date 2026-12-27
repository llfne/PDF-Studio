import PDFKit
import SwiftUI

@main struct WorkspaceTests {
    @MainActor static func main() async throws {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        func path(_ name: String) -> URL { dir.appendingPathComponent(name + ".pdf") }
        func load(_ url: URL, _ pw: String = "") throws -> Source {
            let r = try Engine.read(url, pw)
            guard let pages = r.pages, let details = r.details else { throw Problem(r.error ?? "missing pages") }
            return Source(
                url: url, password: pw, pages: pages, encrypted: r.encrypted!, signed: false, warning: false,
                stamp: try FileStamp(url), details: details)
        }
        let input = try load(path("pages"))
        let rotated = try load(path("rotated"))
        let hits = try input.search("test")
        precondition(hits.count == 1 && hits[0].count == 2)
        let selected = try input.needsOCR([1, 2, 3, 4, 5])
        precondition(selected == [2, 3, 4, 5])
        let layer = path("ocr")
        let lines = [2: [OCRLine(text: "Studio", box: CGRect(x: 0.1, y: 0.3, width: 0.5, height: 0.1))]]
        _ = try Media.ocr(input, selection: selected, layer: layer, imported: lines) { _ in }
        _ = try input.changedCopy(options: ["ocr": layer.path, "ocrPages": [2]], target: path("mixed"))
        let another = try load(path("mixed")).needsOCR(selected)
        precondition(another == [3, 4, 5])
        print("PASS: case-insensitive search counts, skip text while OCRing mixed pages")
        var grid = GridState(5, 0)
        grid.select(grid.tiles[1].id, extend: true)
        let moved = grid.move(grid.tiles[0].id, before: nil)
        precondition(moved && grid.tiles.map(\.source) == [2, 3, 4, 0, 1])
        grid.history(false)
        precondition(grid.tiles.map(\.source) == [0, 1, 2, 3, 4])
        grid.history(true)
        grid.select(grid.tiles[0].id)
        grid.rotate()
        grid.insert(blank: true)
        grid.select(grid.tiles[2].id)
        grid.insert(blank: false)
        grid.select(grid.tiles[5].id)
        grid.select(grid.tiles[6].id, toggle: true)
        grid.remove()
        _ = try input.arrange(grid.tiles, target: path("grid"))
        let reordered = try load(path("grid"))
        precondition(reordered.details.marks.map(\.page) == [1, 3])
        _ = try rotated.splitSpreads([1, 2, 3, 4], fraction: 0.5, rtl: false, target: path("spreads"))
        let spread = try load(path("spreads"))
        precondition(spread.details.links.count == 4 && spread.details.marks.map(\.page) == [1, 3, 5, 7])
        _ = try rotated.splitSpreads([2], fraction: 0.3, rtl: true, target: path("rtl"))
        let rtl = try load(path("rtl"))
        precondition(rtl.pages.count == 6 && abs(rtl.pages[1].width / rotated.pages[1].width - 0.7) < 0.00001)
        let n = try rotated.cropWhite([1, 2, 3, 4, 5], padding: 0, target: path("cropped")) { _ in }
        let trimmed = try load(path("cropped"))
        precondition(n == 4 && trimmed.pages.last == rotated.pages.last)
        print(
            "PASS: grid range, multi-drag, undo, redo, duplicate, blank, delete, bookmarks, split RTL and automatic crop"
        )
        var overlay = Stationery()
        overlay.header = "Header {文件名}"
        overlay.footer = "文稿"
        overlay.mark = "内部资料"
        overlay.skip = "1"
        _ = try overlay.write(rotated, to: path("stamp")) { _ in }
        overlay.logo = dir.appendingPathComponent("image.png")
        overlay.tile = true
        overlay.range = "1"
        overlay.skip = "0"
        overlay.numbered = false
        overlay.header = ""
        overlay.footer = ""
        _ = try overlay.write(input, to: path("logo")) { _ in }
        precondition(Stationery.numeral(1994) == "MCMXCIV")
        let link: [String: Any] = ["index": -1, "page": 1, "rect": [10, 20, 30, 40], "target": 3]
        _ = try input.changedCopy(options: ["linkEdits": [link, link]], target: path("links"))
        let links = try load(path("links"))
        precondition(links.details.links.count == 5)
        let transform = [[1.0, 0, 0, 1, 5, 8, 0, 0, 600, 400], [], [], [], []]
        _ = try links.changedCopy(options: ["deskew": transform, "linkEdits": [link]], target: path("aligned"))
        let aligned = try load(path("aligned"))
        precondition(aligned.details.links.count == 5 && aligned.details.links.first?.rect == [65, 98, 165, 128])
        print("PASS: watermarks, header, footer, link deduplication and deskew link coordinates")
        let photo = try load(path("photo"))
        let msg = try Compression(level: 3).write(photo, to: path("compressed")) { _ in }
        print(msg)
        let target = try Compression(level: 4, megabytes: "0.01").write(photo, to: path("small")) { _ in }
        precondition(target.contains("未达到目标"))
        let exact = try Compression(level: 4, megabytes: "10").write(input, to: path("exact")) { _ in }
        precondition(exact.contains("已达到目标"))
        let same = try Data(contentsOf: input.url) == Data(contentsOf: path("exact"))
        precondition(same)
        print("PASS: compression targets, smaller-only fallback")
        let form = try load(path("form"))
        let rejected = path("invalid")
        func reject(_ operation: () throws -> Void) {
            do {
                try operation()
                fatalError("invalid operation accepted")
            } catch { precondition(!FileManager.default.fileExists(atPath: rejected.path)) }
        }
        reject { _ = try form.splitSpreads([1], fraction: 0.5, rtl: false, target: rejected) }
        reject { _ = try form.arrange([Tile(0), Tile(0)], target: rejected) }
        reject { _ = try form.changedCopy(options: ["deskew": [transform[0]]], target: rejected) }
        reject { _ = try input.splitSpreads([1], fraction: 0, rtl: false, target: rejected) }
        reject { _ = try input.cropWhite([5], padding: 0, target: rejected) { _ in } }
        reject { _ = try input.arrange([Tile(0, blank: true)], target: rejected) }
        let al = try load(path("form"))
        precondition(al.stamp == form.stamp)
        print("PASS: interactive form safeguards, blank-only input, invalid split and no partial outputs")
        let large = try load(path("large-scan"))
        let largeGrid = GridState(large.pages.count, 998)
        precondition(largeGrid.tiles.count == 1000)
        let renderer = Renderer(large)
        for i in stride(from: 0, to: 1000, by: 9) {
            let img = autoreleasepool { renderer.raster(i, 320) }
            precondition(img != nil)
        }
        _ = try large.splitSpreads([1, 500, 1000], fraction: 0.5, rtl: false, target: path("large-out"))
        let largeOut = try load(path("large-out"))
        precondition(largeOut.pages.count == 1003)
        print("PASS: 1000 shared-image pages, 112 thumbnail samples, selected spreads to 1003 pages")
        let model = Studio()
        model.files = [input, rotated]
        model.swapFiles(0, 1)
        precondition(model.files[0].id == rotated.id)
        model.travel(redo: false)
        precondition(model.files[0].id == input.id)
        model.forget(rotated.id)
        precondition(model.future.isEmpty)
        let history = Studio()
        history.files = [input, rotated]
        history.useIndependent(true)
        history.select(input)
        history.setEdge(0, "10")
        history.select(rotated)
        for edge in ["20", "30", "40"] { history.setEdge(0, edge) }
        history.travel(redo: false)
        history.forget(input.id)
        precondition((history.past + history.future).allSatisfy { $0.snapshot?.items[input.id] == nil })
        history.travel(redo: false)
        precondition(history.recipe.edges[0] == "20")
        history.travel(redo: true)
        history.travel(redo: true)
        precondition(history.recipe.edges[0] == "40")
        print("PASS: removing one independent design preserves the other document's undo and redo")
        model.files = [input]
        model.select(input)
        let folder = try RevisionFolder()
        let dest = folder.url.appendingPathComponent(input.url.lastPathComponent)
        _ = try input.splitSpreads([1], fraction: 0.5, rtl: false, target: dest)
        let revision = try input.revision(folder)
        model.apply(revision, named: "切分")
        model.recipe.edges[0] = "5"
        let second = try RevisionFolder()
        let job = try model.plan()
        _ = try job.0[0].write(to: second.url.appendingPathComponent(input.url.lastPathComponent), rule: job.1)
        let next = try revision.revision(second)
        model.apply(next, named: "扩边", reset: true)
        precondition(model.current?.original == input.url && model.current?.pages.count == 6)
        model.travel(redo: false)
        precondition(model.current?.url == dest && model.recipe.edges[0] == "5")
        model.travel(redo: false)
        model.travel(redo: false)
        precondition(model.current?.url == input.url && model.recipe == Recipe())
        for _ in 0..<3 { model.travel(redo: true) }
        let output = try model.plan()
        _ = try output.0[0].write(to: path("chain"), rule: output.1)
        let equality = try Data(contentsOf: path("chain")) == Data(contentsOf: next.url)
        precondition(equality)
        model.page = 3
        let manifest = try JSONDecoder().decode(SessionState.self, from: JSONEncoder().encode(model.sessionState()))
        let restored = Studio()
        await restored.restoreSession(manifest)
        guard let copy = restored.current else { throw Problem(restored.notice) }
        precondition(copy.original == input.url && copy.url != next.url && copy.folder != nil)
        precondition(restored.hasPending && restored.number == 3 && restored.jump.index == 3)
        precondition(copy.ancestry == next.ancestry && restored.recipe == Recipe())
        let preserved = try Data(contentsOf: next.url) == Data(contentsOf: copy.url)
        precondition(preserved)
        restored.logExport(1)
        precondition(!restored.hasPending)
        print("PASS: recovered revision owns a private copy and retains original path, pending changes and page")
        do {
            _ = try output.0[0].write(to: path("chain"), rule: output.1)
            fatalError("overwrote output")
        } catch {}
        let encrypted = try load(URL(fileURLWithPath: "build/fixtures/加密.pdf"), "studio123")
        let locked = try RevisionFolder()
        _ = try encrypted.splitSpreads(
            [1], fraction: 0.5, rtl: false,
            target: locked.url.appendingPathComponent(encrypted.url.lastPathComponent))
        let verified = try encrypted.revision(locked)
        precondition(verified.encrypted && verified.pages.count == 5)
        print("PASS: chained operations, history, exact export, overwrite refusal and AES revision")
    }
}
