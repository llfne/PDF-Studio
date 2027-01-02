import CoreText
import PDFKit
import XCTest
@testable import PDFStudioMobile

final class ToolsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        if let folder { try FileManager.default.removeItem(at: folder) }
    }

    private func source(_ count: Int) throws -> [MobilePage] {
        let file = folder.appendingPathComponent("章节.pdf")
        var box = CGRect(x: 0, y: 0, width: 500, height: 740)
        let ctx = try XCTUnwrap(CGContext(file as CFURL, mediaBox: &box, nil))
        for n in 1...count {
            ctx.beginPDFPage(nil)
            ctx.textPosition = CGPoint(x: 74, y: 350)
            let font = CTFontCreateWithName("Helvetica" as CFString, 30, nil)
            let text = NSAttributedString(string: "Unit \(n)", attributes: [.init(kCTFontAttributeName as String): font])
            CTLineDraw(CTLineCreateWithAttributedString(text), ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return try MobileEngine.importFile(file)
    }

    private func scan() throws -> MobilePage {
        let url = folder.appendingPathComponent("scan.png")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 2000), format: format).image { render in
            UIColor.white.setFill()
            render.fill(CGRect(x: 0, y: 0, width: 1600, height: 2000))
            UIColor.red.setFill()
            render.fill(CGRect(x: 100, y: 80, width: 500, height: 150))
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 96), .foregroundColor: UIColor.black]
            ("Mountain River" as NSString).draw(at: CGPoint(x: 190, y: 350), withAttributes: attributes)
            ("课堂笔记" as NSString).draw(at: CGPoint(x: 190, y: 710), withAttributes: attributes)
        }
        try XCTUnwrap(image.pngData()).write(to: url)
        return try XCTUnwrap(MobileEngine.importFile(url).first)
    }

    private func result(_ options: ToolsOptions, _ pages: [MobilePage], _ recipe: Recipe = Recipe()) throws -> (URL, ToolsSummary) {
        let url = folder.appendingPathComponent("\(UUID()).pdf")
        let report = try ToolsEngine.process(pages, recipe: recipe, options: options, to: url)
        XCTAssertEqual(CGPDFDocument(url as CFURL)?.numberOfPages, report.sheets)
        return (url, report)
    }

    func testPageSelectionHeadersWatermarkAndNumbers() throws {
        let pages = try source(4)
        let original = try Data(contentsOf: pages[0].sourceURL)
        var options = ToolsOptions()
        options.range = "2，4,4"
        options.header = "讲义标题"
        options.watermark = "DRAFT"
        options.numbers = true
        options.firstNumber = 10
        let recipe = Recipe(edges: ["0", "0", "25.4", "0"], scope: .range, range: "4")
        let (url, report) = try result(options, pages, recipe)
        XCTAssertEqual(report.sheets, 2)
        let output = try MobileEngine.importFile(url)
        for (i, page) in output.enumerated() {
            let text = page.text
            XCTAssertTrue(text.contains("Unit \(2 + i * 2)"), text)
            XCTAssertTrue(text.contains("讲义标题"), text)
            XCTAssertTrue(text.contains("DRAFT"), text)
            XCTAssertTrue(text.contains("第 \(10 + i) 页"), text)
            let width = try MobileEngine.size(page, recipe: Recipe(), index: i).width
            XCTAssertEqual(width, i == 0 ? 500 : 572, accuracy: 0.01)
        }
        XCTAssertEqual(try Data(contentsOf: pages[0].sourceURL), original)
    }

    func testAllSheetLayoutsAndBookletOrder() throws {
        let pages = try source(10)
        for (layout, count) in [(ToolsOptions.Layout.single, 10), (.two, 5), (.four, 3), (.six, 2), (.nine, 2), (.booklet, 6)] {
            var options = ToolsOptions()
            options.layout = layout
            let (url, report) = try result(options, pages)
            XCTAssertEqual(report.sheets, count)
            let doc = try XCTUnwrap(PDFDocument(url: url))
            let size = try XCTUnwrap(doc.page(at: 0)).bounds(for: .mediaBox)
            XCTAssertEqual(size.width * 25.4 / 72, [.two, .six, .booklet].contains(layout) ? 297 : 210, accuracy: 0.01)
            for i in 1...10 {
                let expected = layout == .booklet ? [0,1,2,3,4,5,5,4,3,2][i-1] : (i-1) / (layout.grid.cols * layout.grid.rows)
                let text = try XCTUnwrap(doc.page(at: expected)).string ?? ""
                XCTAssertTrue(text.contains("Unit \(i)"), "\(layout) page \(expected) missing \(i): \(text)")
            }
        }
        XCTAssertEqual(ToolsOptions.Layout.booklet.sheets([0, 1, 2, 3]), [[3, 0], [1, 2]])
        XCTAssertEqual(ToolsOptions.Layout.booklet.sheets([0, 1, 2]), [[nil, 0], [1, 2]])
    }

    func testOCRPreservesImageAndExistingText() throws {
        let photo = try scan()
        let pages = [photo] + (try source(1))
        let (base, _) = try result(ToolsOptions(), pages)
        var options = ToolsOptions()
        options.ocr = true
        let (url, summary) = try result(options, pages)
        XCTAssertEqual(summary.existing, 1)
        XCTAssertEqual(summary.recognized, 1)
        let output = try MobileEngine.importFile(url)
        let text = output[0].text
        XCTAssertTrue(text.localizedCaseInsensitiveContains("Mountain"), text)
        XCTAssertTrue(text.contains("课堂笔记"), text)
        XCTAssertEqual(output[1].text.trimmingCharacters(in: .whitespacesAndNewlines), "Unit 1")
        let before = try MobileEngine.importFile(base)
        let without = try MobileEngine.preview(before[0], recipe: Recipe(), index: 0, maxPixel: 800)
        let with = try MobileEngine.preview(output[0], recipe: Recipe(), index: 0, maxPixel: 800)
        XCTAssertTrue(try XCTUnwrap(without.pngData()) == XCTUnwrap(with.pngData()), "OCR altered visible image")
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let hit = try XCTUnwrap(pdf.findString("Mountain", withOptions: .caseInsensitive).first)
        let ratio = hit.bounds(for: page).midY / page.bounds(for: .mediaBox).height
        XCTAssertEqual(ratio, 0.80, accuracy: 0.035)
    }

    func testAllCompressionModesAndGrayscale() throws {
        let pages = [try scan()] + (try source(1))
        for mode in [ToolsOptions.Compression.small, .medium, .high] {
            var options = ToolsOptions()
            options.compression = mode
            options.grayscale = mode == .small
            let (url, summary) = try result(options, pages)
            XCTAssertEqual(summary.compressed, 1)
            XCTAssertEqual(summary.existing, 1)
            XCTAssertNotNil(try Data(contentsOf: url).range(of: Data("/DCTDecode".utf8)))
            let output = try MobileEngine.importFile(url)
            XCTAssertTrue(output[1].text.contains("Unit 1"))
            let image = try MobileEngine.preview(output[0], recipe: Recipe(), index: 0, maxPixel: 1000)
            let sample = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(x: 110, y: 70, width: 1, height: 1)))
            let rgb = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            rgb.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let bytes = try XCTUnwrap(rgb.data).assumingMemoryBound(to: UInt8.self)
            let saturation = abs(Int(bytes[0]) - Int(bytes[1]))
            if options.grayscale { XCTAssertLessThan(saturation, 3) } else { XCTAssertGreaterThan(saturation, 220) }
        }
    }

    func testChainedCompressionRecognitionAndImposition() throws {
        let pages = [try scan()] + (try source(1))
        var options = ToolsOptions()
        options.layout = .two
        options.compression = .small
        options.includeTextPages = true
        options.ocr = true
        options.watermark = "COPY"
        options.numbers = true
        let (url, summary) = try result(options, pages)
        XCTAssertEqual(summary.compressed, 2)
        XCTAssertEqual(summary.sheets, 1)
        XCTAssertEqual(summary.recognized, 2)
        let page = try XCTUnwrap(MobileEngine.importFile(url).first)
        XCTAssertTrue(page.text.contains("Mountain"))
        XCTAssertTrue(page.text.contains("Unit"))
        XCTAssertTrue(page.text.contains("COPY"))
    }

    func testRejectsBadRangesAndOverwriting() throws {
        let pages = try source(2)
        let original = try Data(contentsOf: pages[0].sourceURL)
        let out = folder.appendingPathComponent("new.pdf")
        var options = ToolsOptions()
        for range in ["2-1", "1,3", "a", "0", "1-1000"] {
            options.range = range
            XCTAssertThrowsError(try ToolsEngine.process(pages, recipe: Recipe(), options: options, to: out))
            XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        }
        options.range = ""
        XCTAssertThrowsError(try ToolsEngine.process(pages, recipe: Recipe(), options: options, to: pages[0].sourceURL))
        XCTAssertEqual(try Data(contentsOf: pages[0].sourceURL), original)
    }
}

extension ToolsTests {
    func testStreamedTwoUpAcrossSegments() throws {
        let pages = try source(60)
        var options = ToolsOptions()
        options.layout = .two
        options.header = "Class"
        options.numbers = true
        let file = folder.appendingPathComponent("combined.pdf")
        var steps = [Double]()
        let summary = try ToolsEngine.process(pages, recipe: Recipe(), options: options, to: file,
                                              forceStream: true) { steps.append($0) }
        XCTAssertEqual(steps, steps.sorted())
        XCTAssertEqual(steps.last, 1)
        XCTAssertEqual(summary.sheets, 30)
        let output = try MobileEngine.importFile(file)
        XCTAssertEqual(output.count, 30)
        for (i, page) in output.enumerated() {
            let text = page.text
            XCTAssertTrue(text.contains("Unit \(i * 2 + 1)"), text)
            XCTAssertTrue(text.contains("Unit \(i * 2 + 2)"), text)
            XCTAssertTrue(text.contains("Class"), text)
            XCTAssertTrue(text.contains("第 \(i * 2 + 2) 页"), text)
        }
        let pdf = try XCTUnwrap(PDFDocument(url: file))
        let last = try XCTUnwrap(pdf.page(at: 29))
        let a = try XCTUnwrap(pdf.findString("Unit 59").first)
        let b = try XCTUnwrap(pdf.findString("Unit 60").first)
        XCTAssertLessThan(a.bounds(for: last).maxX, b.bounds(for: last).minX)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix(".batch-") })
    }
}
