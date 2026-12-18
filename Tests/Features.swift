import Foundation
import PDFKit

@main struct FeatureTests {
    static func main() throws {
        let folder = URL(fileURLWithPath: "build/fixtures").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func get(_ url: URL) throws -> Source {
            let r = try Engine.read(url, "")
            guard let pages = r.pages, let info = r.details else { throw Problem(r.error ?? "no pages") }
            return Source(
                url: url, password: "", pages: pages, encrypted: false, signed: false, warning: false,
                stamp: try FileStamp(url), details: info)
        }
        let input = try get(URL(fileURLWithPath: "build/fixtures/原始.pdf"))
        let lockedURL = input.url.deletingLastPathComponent().appendingPathComponent("restricted.pdf")
        let restricted = Source(
            url: lockedURL, password: "open", pages: input.pages, encrypted: true, signed: false, warning: false,
            stamp: try FileStamp(lockedURL))
        let decrypted = folder.appendingPathComponent("owner.pdf")
        _ = try restricted.changedCopy(options: ["unprotect": true], target: decrypted, ownerKey: "owner")
        let checked = try Engine.read(decrypted, "")
        precondition(checked.encrypted == false && checked.pages?.count == 4)
        print("PASS: separately supplied owner password")
        let toc = try parseTOC("第一章  开始 …… 1\n1.1  小节   2\n第二章 结尾    4", shift: 0, count: 4)
        precondition(toc.count == 3 && toc[1].level == 1)
        let exchange = infoXML(toc, meta: ["Title": "中文书签"])
        let imported = try readInfoXML(exchange, count: 4)
        precondition(imported.0 == toc && imported.1["Title"] == "中文书签")
        if let data = try? Data(contentsOf: URL(fileURLWithPath: "build/official-example.xml")) {
            let sample = try readInfoXML(data, count: 10)
            precondition(sample.0.count == 7 && sample.0[3].level == 2 && sample.0.first?.title == "封面")
            print("PASS: PDFPatcher sample XML, GB2312, hierarchy")
        }
        let xpath = try matchMarks(toc, pattern: "//bookmark[@level='1']", xpath: true)
        let regex = try matchMarks(toc, pattern: "^第.+章", xpath: false)
        precondition(xpath == regex && regex == [0, 2])
        let generated = try generatedMarks(input, pattern: "", minSize: 0, firstLine: true)
        precondition(generated.count == 4)
        let url = folder.appendingPathComponent("book.pdf")
        var marks = toc
        marks[1].color = "00CCFF"
        marks[1].bold = true
        marks[1].kind = "/XYZ"
        marks[1].args = [30, 240, 2]
        var branches = marks
        let next = branches.moveBranch(0, down: true)
        precondition(next == 1 && branches.map(\.page) == [4, 1, 2] && branches[2].level == 1)
        _ = branches.moveBranch(1, down: false)
        precondition(branches == marks)
        branches.deleteParent(0)
        precondition(branches.map(\.level) == [0, 0])
        let roundtrip = try readInfoXML(markup(marks).xmlData(), count: 4)
        precondition(roundtrip.0 == marks)
        print("PASS: branch reorder, parent deletion and XYZ bookmark XML roundtrip")
        _ = try input.changedCopy(
            options: [
                "marks": try marks.jsonObject(), "metadata": ["Title": "春日", "Author": "实验室"],
                "view": "/UseOutlines", "rtl": true, "labels": ["start": 4, "prefix": "A-", "style": "/r"],
                "linkEdits": [["page": 1, "index": 0, "url": "https://example.com/test"]],
            ], target: url)
        let book = try get(url)
        precondition(book.details.marks == marks && book.details.meta["Title"] == "春日")
        precondition(book.details.links.first?.url == "https://example.com/test")
        let reversed = folder.appendingPathComponent("reverse.pdf")
        _ = try book.changedCopy(order: [4, 2, 1], options: [:], target: reversed)
        let flipped = try get(reversed)
        precondition(flipped.details.marks.map(\.page) == [3, 2, 1])
        let rule = try Recipe().compile()
        let split = folder.appendingPathComponent("split.pdf")
        _ = try Job(files: [book], range: 1..<4, name: "split").write(to: split, rule: rule)
        let part = try get(split)
        precondition(part.details.marks.map(\.page) == [1, 3] && part.details.marks[0].level == 0)
        let merge = folder.appendingPathComponent("merge.pdf")
        _ = try Job(files: [book, flipped], name: "merge", chapters: true).write(to: merge, rule: rule)
        let combined = try get(merge)
        precondition(combined.details.marks.map(\.page) == [1, 1, 2, 4, 5, 7, 6, 5])
        let uniform = try Recipe(paper: Paper(width: "210", height: "297")).compile()
        let newURL = folder.appendingPathComponent("uniform.pdf")
        _ = try Job(files: [book, flipped], name: "uniform").write(to: newURL, rule: uniform)
        let uniformPDF = try get(newURL)
        precondition(
            uniformPDF.pages.count == 7
                && uniformPDF.pages.allSatisfy { abs($0.width - 210) < 0.0001 && abs($0.height - 297) < 0.0001 })
        print("PASS: uniform A4 merged output, seven pages")
        let objs = try Engine.call(["inputs": [book.input], "scan": true]).objects!
        let tree = references(objs)
        precondition(tree.first?.children?.isEmpty == false)
        let stream = objs.first { $0.stream }!
        let raw = try Engine.call([
            "inputs": [book.input],
            "stream": ["number": stream.number, "generation": stream.generation, "decode": false],
        ])
        precondition((raw.streamData?.count ?? 0) > 0)
        let xml = xmlDump(objs)
        let count = try XMLDocument(data: xml).nodes(forXPath: "//object").count
        precondition(count == objs.count)
        let info = objs.first { $0.keys["/Title"] != nil && $0.keys["/Author"] != nil }!
        let edited = folder.appendingPathComponent("node.pdf")
        _ = try book.changedCopy(
            options: [
                "node": [
                    "number": info.number, "generation": info.generation, "key": "/Title", "text": true,
                    "value": "字典标题",
                ]
            ], target: edited)
        let changed = try get(edited)
        precondition(changed.details.meta["Title"] == "字典标题")
        let copy = folder.appendingPathComponent("clean.pdf")
        _ = try book.changedCopy(
            options: [
                "clean": true, "cleanActions": true, "clearMeta": true, "bw": true,
                "rotations": [90, 180, 270, 0], "linkEdits": [["page": 1, "index": 0, "remove": true]],
            ], target: copy)
        let cleaned = try get(copy)
        precondition(
            cleaned.details.links.count == 3 && cleaned.details.meta["Title"] == ""
                && cleaned.pages[0].rotation == 90)
        for page in cleaned.pages {
            let xy = page.pdfPoint(10, 20)
            let back = page.displayPoint(xy)
            precondition(abs(back[0] - 10) < 0.001 && abs(back[1] - 20) < 0.001)
        }
        let c = CGContext(
            data: nil, width: 800, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 800, height: 800))
        c.rotate(by: 2 * CGFloat.pi / 180)
        c.setFillColor(gray: 0, alpha: 1)
        for y in stride(from: 100, to: 700, by: 42) { c.fill(CGRect(x: 90, y: y, width: 620, height: 9)) }
        let angle = skewAngle(c.makeImage()!)
        precondition(abs(angle + 2) < 0.15)
        print("PASS: 2 degree scan detected with correction", angle)
        let props = PDFDocument(url: url)!
        precondition(props.page(at: 0)?.label == "A-iv")
        print(
            "PASS: bookmarks, XPath, regex, TOC, split, merge, remap, metadata, link, rotation, coordinates, object edit, XML, cleanup, labels"
        )
    }
}
