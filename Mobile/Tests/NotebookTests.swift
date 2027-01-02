import PDFKit
import PencilKit
import XCTest
@testable import PDFStudioMobile

final class NotebookTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func testAllTemplatesAndSheetSizes() throws {
        for (i, pattern) in MobilePattern.allCases.enumerated() {
            var draft = Notebook()
            draft.note.pattern = pattern
            draft.note.stock = MobileStock.allCases[i % MobileStock.allCases.count]
            draft.format = Notebook.Format.allCases[i % 4]
            draft.landscape = i % 2 == 1
            draft.count = 5
            let sheets = try draft.makePages(in: root.appendingPathComponent(UUID().uuidString))
            XCTAssertEqual(Set(sheets.map(\.id)).count, 5)
            XCTAssertEqual(Set(sheets.map(\.sourceURL)).count, 1)
            let page = try XCTUnwrap(sheets.first)
            let size = try MobileEngine.size(page, recipe: Recipe(), index: 0)
            XCTAssertEqual(size.width * 25.4 / 72, draft.size.width, accuracy: 0.01)
            XCTAssertEqual(size.height * 25.4 / 72, draft.size.height, accuracy: 0.01)
            XCTAssertNotNil(try MobileEngine.preview(page, recipe: Recipe(), index: 0, maxPixel: 500).cgImage)
        }
        var invalid = Notebook()
        invalid.count = 101
        XCTAssertThrowsError(try invalid.makePages(in: root))
    }

    @MainActor func testInsertAndRecoverNotebook() async throws {
        let doc = MobileStudio(folder: root)
        func wait() async throws {
            for _ in 0..<200 where !doc.busy.isEmpty { try await Task.sleep(nanoseconds: 25_000_000) }
            XCTAssertTrue(doc.busy.isEmpty)
            XCTAssertNil(doc.error)
        }
        var draft = Notebook()
        draft.title = "课堂笔记"
        draft.count = 4
        doc.makeNotebook(draft)
        try await wait()
        XCTAssertEqual(doc.pages.count, 4)
        doc.setBookmark(2, title: "复习")
        doc.index = 1
        draft.format = .a5
        draft.count = 1
        doc.makeNotebook(draft)
        try await wait()
        XCTAssertEqual(doc.pages.count, 5)
        XCTAssertEqual(doc.index, 2)
        let inserted = try XCTUnwrap(doc.current?.sourceURL)
        doc.undo()
        XCTAssertEqual(doc.pages.count, 4)
        doc.redo()
        XCTAssertEqual(doc.current?.sourceURL, inserted)
        let dot = PKStrokePoint(location: CGPoint(x: 42, y: 42), timeOffset: 0, size: CGSize(width: 5, height: 5),
                                opacity: 1, force: 1, azimuth: 0, altitude: .pi/2)
        let stroke = PKStroke(ink: PKInk(.pen, color: .red),
                              path: PKStrokePath(controlPoints: [dot, dot], creationDate: Date()))
        doc.applyInk(PKDrawing(strokes: [stroke]).dataRepresentation())
        doc.home()
        doc.open(try XCTUnwrap(doc.projects.first))
        try await wait()
        XCTAssertEqual(doc.projectTitle, "课堂笔记")
        XCTAssertEqual(doc.pages.compactMap(\.ink).count, 1)
        XCTAssertEqual(doc.pages[3].bookmark, "复习")
        XCTAssertEqual(doc.index, 2)
        let url = root.appendingPathComponent("out.pdf")
        try MobileEngine.export(doc.pages, recipe: doc.recipe, indices: Array(doc.pages.indices), to: url)
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(pdf.pageCount, 5)
        XCTAssertEqual(Delivery.titles(in: pdf)[3], "复习")
    }
}
