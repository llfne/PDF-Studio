import PDFKit
import XCTest

@testable import PDFStudioMobile

final class RedactTests: XCTestCase {
    private var folder: URL!
    private var source: URL { folder.appendingPathComponent("sensitive.pdf") }
    private var output: URL { folder.appendingPathComponent("copy.pdf") }
    private let top = CGRect(x: 0, y: 0, width: 0.6, height: 0.3)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 300)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let bytes = renderer.pdfData { context in
            for n in 1...3 {
                context.beginPage()
                UIColor.red.setFill()
                context.cgContext.fill(CGRect(x: 0, y: 0, width: 200, height: 90))
                ("Hidden-\(n)" as NSString).draw(at: CGPoint(x: 10, y: 15), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
                UIColor.blue.setFill()
                context.cgContext.fill(CGRect(x: 0, y: 210, width: 200, height: 90))
            }
        }
        let doc = try XCTUnwrap(PDFDocument(data: bytes))
        doc.documentAttributes = [PDFDocumentAttribute.titleAttribute: "Secret title"]
        for n in 0..<doc.pageCount {
            let page = try XCTUnwrap(doc.page(at: n))
            let link = PDFAnnotation(bounds: CGRect(x: 10, y: 260, width: 80, height: 20), forType: .link, withProperties: nil)
            link.url = URL(string: "https://example.com/private")
            page.addAnnotation(link)
            let note = PDFAnnotation(bounds: CGRect(x: 100, y: 240, width: 12, height: 12), forType: .text, withProperties: nil)
            note.contents = "Secret note"
            page.addAnnotation(note)
        }
        XCTAssertTrue(doc.write(to: source))
    }

    override func tearDownWithError() throws {
        if let folder { try FileManager.default.removeItem(at: folder) }
    }

    // Inspect the decompressed pixels of the sole embedded image itself. A
    // viewer screenshot alone cannot distinguish a black overlay from removal.
    private func pixels(_ page: CGPDFPage, width: Int, height: Int) throws -> (Int, Int) -> [UInt8] {
        let dict = try XCTUnwrap(page.dictionary)
        var resources: CGPDFDictionaryRef?
        var objects: CGPDFDictionaryRef?
        XCTAssertTrue(CGPDFDictionaryGetDictionary(dict, "Resources", &resources))
        XCTAssertTrue(CGPDFDictionaryGetDictionary(try XCTUnwrap(resources), "XObject", &objects))
        let images = try XCTUnwrap(objects)
        XCTAssertEqual(CGPDFDictionaryGetCount(images), 1)
        var stream: CGPDFStreamRef?
        CGPDFDictionaryApplyBlock(images, { key, _, _ in
            CGPDFDictionaryGetStream(images, key, &stream)
        }, nil)
        let image = try XCTUnwrap(stream)
        let info = try XCTUnwrap(CGPDFStreamGetDictionary(image))
        var obj: CGPDFObjectRef?
        for key in ["SMask", "Mask", "Alternates", "Metadata"] {
            XCTAssertFalse(CGPDFDictionaryGetObject(info, key, &obj))
        }
        var format = CGPDFDataFormat.raw
        let data = try XCTUnwrap(CGPDFStreamCopyData(image, &format)) as Data
        guard data.count == width * height * 3 else {
            XCTFail("Unexpected raw image size \(data.count)")
            return { _, _ in [] }
        }
        return { x, y in
            let offset = (y * width + x) * 3
            return Array(data[offset..<(offset + 3)])
        }
    }

    func testFlattenAllPagesAndOverwriteSourcePixels() throws {
        let original = try Data(contentsOf: source)
        let doc = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertEqual(doc.page(at: 0)?.annotations.count, 2)
        XCTAssertTrue(doc.string?.contains("Hidden") == true)
        var pages = try MobileEngine.importFile(source)
        pages[1].rotation = 90
        let bottom = CGRect(x: 0.7, y: 0.9, width: 0.3, height: 0.1)
        let side = CGRect(x: 0.7, y: 0, width: 0.3, height: 1)
        var progress: [Int] = []
        try RedactEngine.export(pages, recipe: Recipe(), marks: [0: [top, bottom], 1: [side]], to: output) {
            progress.append($0)
        }
        XCTAssertEqual(progress, [1, 2, 3])
        XCTAssertEqual(try Data(contentsOf: source), original)
        let result = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(result.pageCount, 3)
        XCTAssertNil(result.outlineRoot)
        XCTAssertNil(result.documentAttributes?[PDFDocumentAttribute.titleAttribute])
        for i in 0..<3 {
            let page = try XCTUnwrap(result.page(at: i))
            XCTAssertEqual(page.numberOfCharacters, 0)
            XCTAssertTrue(page.annotations.isEmpty)
            XCTAssertEqual(page.bounds(for: .mediaBox).size, i == 1
                ? CGSize(width: 300, height: 200) : CGSize(width: 200, height: 300))
        }
        let red: [UInt8] = [255, 0, 0], blue: [UInt8] = [0, 0, 255], black: [UInt8] = [0, 0, 0]
        let first = try pixels(XCTUnwrap(result.page(at: 0)?.pageRef), width: 600, height: 900)
        XCTAssertEqual(first(0, 0), black)
        XCTAssertEqual(first(359, 269), black)
        XCTAssertEqual(first(500, 110), red)
        XCTAssertEqual(first(599, 899), black)
        XCTAssertEqual(first(100, 840), blue)
        let second = try pixels(XCTUnwrap(result.page(at: 1)?.pageRef), width: 900, height: 600)
        XCTAssertEqual(second(10, 40), blue)
        XCTAssertEqual(second(800, 540), black)
        let third = try pixels(XCTUnwrap(result.page(at: 2)?.pageRef), width: 600, height: 900)
        XCTAssertEqual(third(35, 200), red)
        XCTAssertEqual(third(490, 830), blue)
        XCTAssertEqual(try MobileEngine.importFile(output).count, 3)
    }

    func testMirroredMarginsAndRepeatedPageUseDisplayedCoordinates() throws {
        let page = try XCTUnwrap(MobileEngine.importFile(source).first)
        let design = Recipe(edges: ["0", "0", "25.4", "0"], mirror: true)
        let marginMark = CGRect(x: 0.8, y: 0, width: 0.2, height: 0.2)
        try RedactEngine.export([page, page], recipe: design, marks: [0: [marginMark]], to: output)
        let result = try XCTUnwrap(PDFDocument(url: output))
        let size = try MobileEngine.size(page, recipe: design, index: 0)
        let width = Int(ceil(size.width * 3)), height = Int(ceil(size.height * 3))
        let one = try pixels(XCTUnwrap(result.page(at: 0)?.pageRef), width: width, height: height)
        let two = try pixels(XCTUnwrap(result.page(at: 1)?.pageRef), width: width, height: height)
        XCTAssertEqual(one(50, 120), [255, 0, 0])
        XCTAssertEqual(one(750, 120), [0, 0, 0])
        XCTAssertEqual(two(50, 120), [255, 255, 255])
        XCTAssertEqual(two(750, 120), [255, 0, 0])
    }

    func testInvalidMarksNeverPublishAPartialFile() throws {
        let pages = try MobileEngine.importFile(source)
        let invalid: [RedactEngine.Marks] = [
            [:], [0: []], [0: [top], -1: [top]], [pages.count: [top]],
            [0: [top, .zero]], [0: [CGRect(x: 0.5, y: 0.2, width: 0.6, height: 0.5)]],
            [0: [CGRect(x: -1, y: 0, width: 1, height: 1)]], [0: [.null]], [0: [.infinite]]
        ]
        for marks in invalid {
            XCTAssertThrowsError(try RedactEngine.export(pages, recipe: Recipe(), marks: marks, to: output))
        }
        var bad = pages
        bad[1].rotation = 45
        XCTAssertThrowsError(try RedactEngine.export(bad, recipe: Recipe(), marks: [0: [top]], to: output))
        let original = try Data(contentsOf: source)
        XCTAssertThrowsError(try RedactEngine.export(pages, recipe: Recipe(), marks: [0: [top]], to: source))
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [source.lastPathComponent])
    }

    func testCancelAfterFirstPage() async throws {
        let pages = try MobileEngine.importFile(source)
        let marks = [0: [top]], url = output
        let task = Task {
            try RedactEngine.export(pages, recipe: Recipe(), marks: marks, to: url) { n in
                XCTAssertEqual(n, 1)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            try await task.value
            XCTFail("Cancellation did not stop export")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [source.lastPathComponent])
    }

    func testReverseDragClipsAtPageEdgesAndIgnoresTaps() {
        let size = CGSize(width: 250, height: 800)
        XCTAssertEqual(RedactEngine.selection(from: CGPoint(x: 125, y: 400), to: CGPoint(x: -14, y: -30), in: size),
                       CGRect(x: 0, y: 0, width: 0.5, height: 0.5))
        XCTAssertEqual(RedactEngine.selection(from: CGPoint(x: 125, y: 400), to: CGPoint(x: 300, y: 860), in: size),
                       CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        XCTAssertNil(RedactEngine.selection(from: .zero, to: CGPoint(x: 1, y: 1), in: size))
        XCTAssertNil(RedactEngine.selection(from: .zero, to: CGPoint(x: 40, y: 20), in: .zero))
    }
}
