import CoreText
import PDFKit
import PencilKit
import UIKit
import XCTest
import ZIPFoundation

@testable import PDFStudioMobile

final class EngineTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        if let folder { try FileManager.default.removeItem(at: folder) }
    }

    // The red rectangle is near the displayed top-left corner. A nonzero
    // crop origin makes a second translation visible in the pixel checks.
    private func fixture() throws -> URL {
        let url = folder.appendingPathComponent("原稿.pdf")
        var media = CGRect(x: 0, y: 0, width: 300, height: 400)
        var crop = CGRect(x: 40, y: 50, width: 200, height: 300)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &media, nil))
        for name in ["Lake", "Ridge"] {
            let box = Data(bytes: &crop, count: MemoryLayout<CGRect>.size)
            ctx.beginPDFPage([kCGPDFContextCropBox: box] as CFDictionary)
            ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            ctx.fill(CGRect(x: 50, y: 310, width: 30, height: 30))
            ctx.textPosition = CGPoint(x: 68, y: 180)
            let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
            let line = NSAttributedString(string: name, attributes: [.init(kCTFontAttributeName as String): font])
            CTLineDraw(CTLineCreateWithAttributedString(line), ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }

    private func rgb(_ image: UIImage, x: Int, y: Int) throws -> [UInt8] {
        let region = CGRect(x: x, y: y, width: 1, height: 1)
        let sample = try XCTUnwrap(image.cgImage?.cropping(to: region))
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        return [data[0], data[1], data[2]]
    }

    func testRotationsAndMirror() throws {
        let input = try fixture()
        var page = try XCTUnwrap(MobileEngine.importFile(input).first)
        XCTAssertEqual(page.sourceURL, input)
        let design = Recipe(edges: ["0", "0", "25.4", "0"], mirror: true, note: NotePaper(stock: .cream))
        for (rotation, x, y) in [(0, 25, 25), (90, 275, 25), (180, 175, 275), (270, 25, 175)] {
            page.rotation = rotation
            for index in [0, 1] {
                let size = try MobileEngine.size(page, recipe: design, index: index)
                let portrait = rotation % 180 == 0
                XCTAssertEqual(size.width, portrait ? 272 : 372, accuracy: 0.01)
                XCTAssertEqual(size.height, portrait ? 300 : 200, accuracy: 0.01)
                let image = try MobileEngine.preview(
                    page, recipe: design, index: index, maxPixel: max(size.width, size.height))
                let color = try rgb(image, x: x + index * 72, y: y)
                XCTAssertGreaterThan(color[0], 220)
                XCTAssertLessThan(color[1], 30)
                let paper = try rgb(image, x: index == 0 ? Int(size.width) - 12 : 12, y: 60)
                XCTAssertLessThan(paper[2], 240)
                XCTAssertGreaterThan(paper[2], 210)
            }
        }
    }

    func testSubsetReorderAndSourceIntegrity() throws {
        let url = try fixture()
        let original = try Data(contentsOf: url)
        let pages = try MobileEngine.importFile(url)
        XCTAssertEqual(pages.map(\.number), [1, 2])
        var duplicate = pages[0]
        duplicate.id = UUID()
        duplicate.rotation = 90
        let sequence = pages + [duplicate]
        let design = Recipe(
            edges: ["-5", "10", "0", "0"], scope: .range, range: "2",
            note: NotePaper(pattern: .squares, stock: .blue))
        let out = folder.appendingPathComponent("导出.pdf")
        try MobileEngine.export(sequence, recipe: design, indices: [1, 2, 0], to: out)
        let result = try MobileEngine.importFile(out)
        XCTAssertEqual(result.count, 3)
        XCTAssertTrue(result[0].text.contains("Ridge"))
        XCTAssertTrue(result[1].text.contains("Lake"))
        XCTAssertTrue(result[2].text.contains("Lake"))
        let size = try MobileEngine.size(result[0], recipe: Recipe(), index: 0)
        XCTAssertEqual(size.width, 200 - 5 * 72 / 25.4, accuracy: 0.01)
        XCTAssertEqual(size.height, 300 + 10 * 72 / 25.4, accuracy: 0.01)
        let rotated = try MobileEngine.size(result[1], recipe: Recipe(), index: 1)
        XCTAssertEqual(rotated.width, 300, accuracy: 0.01)
        let crop = try MobileEngine.preview(result[1], recipe: Recipe(), index: 1, maxPixel: 300)
        XCTAssertLessThan(try rgb(crop, x: 275, y: 25)[1], 30)
        XCTAssertThrowsError(try MobileEngine.export(sequence, recipe: design, indices: [0], to: url))
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testInvalidInputsLeaveNoResult() throws {
        let pages = try MobileEngine.importFile(fixture())
        let bad = folder.appendingPathComponent("bad.pdf")
        try Data("broken".utf8).write(to: bad)
        XCTAssertThrowsError(try MobileEngine.importFile(bad))
        let dest = folder.appendingPathComponent("unused.pdf")
        XCTAssertThrowsError(try MobileEngine.export(pages, recipe: Recipe(), indices: [], to: dest))
        XCTAssertThrowsError(try MobileEngine.export(pages, recipe: Recipe(), indices: [-1], to: dest))
        let invalid = Recipe(edges: ["-100", "0", "0", "0"], scope: .range, range: "2")
        XCTAssertThrowsError(try MobileEngine.export(pages, recipe: invalid, indices: [0, 1], to: dest))
        XCTAssertThrowsError(
            try MobileEngine.preview(
                pages[0], recipe: Recipe(note: NotePaper(gap: 0)),
                index: 0, maxPixel: 300))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    func testImageAndPDFMerge() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).image { renderer in
            UIColor.systemBlue.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        }
        let url = folder.appendingPathComponent("photo.png")
        try XCTUnwrap(image.pngData()).write(to: url)
        let pages = try MobileEngine.importFile(url) + MobileEngine.importFile(fixture())
        XCTAssertEqual(pages.count, 3)
        XCTAssertEqual(pages[0].text, "")
        let size = try MobileEngine.size(pages[0], recipe: Recipe(), index: 0)
        XCTAssertEqual(size.width / size.height, 2, accuracy: 0.001)
        let out = folder.appendingPathComponent("merged.pdf")
        try MobileEngine.export(pages, recipe: Recipe(), indices: [0, 2], to: out)
        let merged = try MobileEngine.importFile(out)
        XCTAssertEqual(merged.count, 2)
        XCTAssertTrue(merged[1].text.contains("Ridge"))
        let preview = try MobileEngine.preview(merged[0], recipe: Recipe(), index: 0, maxPixel: 400)
        XCTAssertGreaterThan(try rgb(preview, x: 70, y: 70)[2], 200)
    }

    func testHandwritingStaysInTopMargin() throws {
        var page = try XCTUnwrap(MobileEngine.importFile(fixture()).first)
        let points = (0...5).map { i in
            PKStrokePoint(
                location: CGPoint(x: 50 + i * 20, y: 45), timeOffset: Double(i) * 0.1,
                size: CGSize(width: 9, height: 9), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        let stroke = PKStroke(ink: PKInk(.pen, color: .red), path: path)
        page.ink = PKDrawing(strokes: [stroke]).dataRepresentation()
        let design = Recipe(edges: ["0", "25.4", "0", "0"], note: NotePaper(pattern: .dots))
        let out = folder.appendingPathComponent("handwriting.pdf")
        try MobileEngine.export([page], recipe: design, indices: [0], to: out)
        let rendered = try XCTUnwrap(MobileEngine.importFile(out).first)
        XCTAssertTrue(rendered.text.contains("Lake"))
        let preview = try MobileEngine.preview(rendered, recipe: Recipe(), index: 0, maxPixel: 372)
        let red = try rgb(preview, x: 95, y: 45)
        XCTAssertGreaterThan(red[0], 200)
        XCTAssertLessThan(red[1], 80)
        XCTAssertGreaterThan(try rgb(preview, x: 95, y: 327)[1], 220)
    }
}

extension EngineTests {
    static func presentation(in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("课件.pptx")
        let archive = try Archive(url: url, accessMode: .create)
        func put(_ path: String, _ bytes: Data) throws {
            try archive.addEntry(
                with: path, type: .file, uncompressedSize: Int64(bytes.count), compressionMethod: .deflate
            ) {
                offset, count in
                bytes.subdata(in: Int(offset)..<(Int(offset) + count))
            }
        }
        func xml(_ path: String, _ body: String) throws {
            try put("ppt/" + path, Data(body.utf8))
        }
        try xml(
            "presentation.xml",
            """
            <p:presentation xmlns:p="presentation" xmlns:r="relationships">
            <p:sldIdLst><p:sldId r:id="b"/><p:sldId r:id="skip"/><p:sldId r:id="a"/></p:sldIdLst>
            <p:sldSz cx="12192000" cy="6858000"/></p:presentation>
            """)
        try xml(
            "_rels/presentation.xml.rels",
            """
            <Relationships>
            <Relationship Id="a" Type="slide" Target="slides/slide1.xml"/>
            <Relationship Id="b" Type="slide" Target="slides/slide2.xml"/>
            <Relationship Id="skip" Type="slide" Target="slides/slide3.xml"/>
            </Relationships>
            """)
        for i in 1...3 {
            try xml(
                "slides/slide\(i).xml",
                """
                <p:sld xmlns:p="presentation" xmlns:a="drawing" xmlns:r="relationships" show="\(i == 3 ? 0 : 1)">
                <p:cSld><p:spTree>
                <p:sp><p:spPr>
                  <a:xfrm><a:off x="127000" y="254000"/><a:ext cx="3810000" cy="1270000"/></a:xfrm>
                  <a:solidFill><a:srgbClr val="2266DD"/></a:solidFill>
                </p:spPr><p:txBody><a:p><a:r><a:t>Slide\(i)</a:t></a:r></a:p></p:txBody></p:sp>
                <p:pic><p:blipFill><a:blip r:embed="img"/></p:blipFill><p:spPr>
                  <a:xfrm><a:off x="5080000" y="254000"/><a:ext cx="1270000" cy="1270000"/></a:xfrm>
                </p:spPr></p:pic>
                </p:spTree></p:cSld></p:sld>
                """)
            try xml(
                "slides/_rels/slide\(i).xml.rels",
                """
                <Relationships><Relationship Id="img" Type="image" Target="../media/image.png"/></Relationships>
                """)
        }
        let red = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { renderer in
            UIColor.red.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        try put("ppt/media/image.png", XCTUnwrap(red.pngData()))
        return url
    }

    func testPresentationOrderHiddenSlidesAndMedia() throws {
        let input = try Self.presentation(in: folder)
        let original = try Data(contentsOf: input)
        let out = folder.appendingPathComponent("slides.pdf")
        try SlideImport.convert(input, to: out)
        let pages = try MobileEngine.importFile(out)
        XCTAssertEqual(pages.count, 2)
        XCTAssertTrue(pages[0].text.contains("Slide2"))
        XCTAssertTrue(pages[1].text.contains("Slide1"))
        XCTAssertEqual(try MobileEngine.size(pages[0], recipe: Recipe(), index: 0).width, 960, accuracy: 0.1)
        let image = try MobileEngine.preview(pages[0], recipe: Recipe(), index: 0, maxPixel: 960)
        XCTAssertLessThan(try rgb(image, x: 150, y: 90)[0], 80)
        let red = try rgb(image, x: 450, y: 70)
        XCTAssertGreaterThan(red[0], 200)
        XCTAssertLessThan(red[1], 50)
        XCTAssertThrowsError(try SlideImport.convert(input, to: out))
        XCTAssertEqual(try Data(contentsOf: input), original)
    }
}

extension EngineTests {
    func testStreamedCropOriginMirrorRotationAndBookmarks() throws {
        let input = try fixture()
        let page = try XCTUnwrap(MobileEngine.importFile(input).first)
        let design = Recipe(edges: ["0", "0", "25.4", "0"], mirror: true, note: NotePaper(stock: .cream))
        for (rotation, x, y) in [(0, 25, 25), (90, 275, 25), (180, 175, 275), (270, 25, 175)] {
            var copy = page
            copy.rotation = rotation
            copy.bookmark = "Test"
            let url = folder.appendingPathComponent("turn-\(rotation).pdf")
            var steps = [Double]()
            try MobileEngine.export([copy, copy], recipe: design, indices: [0,1], to: url, forceStream: true) {
                steps.append($0)
            }
            XCTAssertEqual(steps, steps.sorted())
            XCTAssertEqual(steps.last, 1)
            let pages = try MobileEngine.importFile(url)
            XCTAssertEqual(pages.count, 2)
            for (i, p) in pages.enumerated() {
                XCTAssertEqual(p.bookmark, "Test")
                XCTAssertTrue(p.text.contains("Lake"))
                let maxSide: CGFloat = rotation % 180 == 0 ? 300 : 372
                let image = try MobileEngine.preview(p, recipe: Recipe(), index: i, maxPixel: maxSide)
                let color = try rgb(image, x: x + i * 72, y: y)
                XCTAssertGreaterThan(color[0], 220)
                XCTAssertLessThan(color[1], 30)
                let paper = try rgb(image, x: i == 0 ? Int(image.size.width) - 12 : 12, y: 60)
                XCTAssertTrue((210...240).contains(paper[2]))
            }
        }
    }

    func testLargeSpaceChecksPreserveReserve() throws {
        let size: Int64 = 10_809_828_339
        try StorageBudget.validate(size, free: size + StorageBudget.reserve)
        XCTAssertThrowsError(try StorageBudget.validate(size, free: size + StorageBudget.reserve - 1))
        XCTAssertThrowsError(try StorageBudget.validate(0, free: 0))
        XCTAssertThrowsError(try StorageBudget.validate(Int64.max, free: Int64.max))
        XCTAssertThrowsError(try StorageBudget.validate(-1, free: Int64.max))
    }
}
