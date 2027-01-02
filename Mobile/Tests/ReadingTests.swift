import XCTest

@testable import PDFStudioMobile

final class ReadingTests: XCTestCase {
    func testMixedSpreadsAndOddFinalPage() throws {
        let sizes = [
            CGSize(width: 210, height: 297), CGSize(width: 960, height: 540),
            CGSize(width: 144, height: 207),
        ]
        for viewport in [CGSize(width: 320, height: 460), CGSize(width: 1024, height: 640)] {
            let spread = ReadingLayout(viewport: viewport, pages: sizes, index: 1, mode: .spread)
            XCTAssertEqual(spread.first, 0)
            let left = try XCTUnwrap(spread.rect(for: 0))
            let right = try XCTUnwrap(spread.rect(for: 1))
            XCTAssertLessThan(left.maxX, right.minX)
            XCTAssertLessThan(right.maxX, viewport.width)
            XCTAssertGreaterThan(right.minY, 0)
            XCTAssertEqual(left.width / left.height, 210 / 297, accuracy: 0.001)
            XCTAssertEqual(right.width / right.height, 960 / 540, accuracy: 0.001)
            XCTAssertNil(spread.rect(for: 2))
            let last = ReadingLayout(viewport: viewport, pages: sizes, index: 2, mode: .spread)
            XCTAssertEqual(last.frames.count, 1)
            XCTAssertEqual(try XCTUnwrap(last.rect(for: 2)).midX, viewport.width / 2, accuracy: 0.001)
            XCTAssertEqual(ReadingMode.spread.neighbor(of: 1, step: 1, count: 3), 2)
            XCTAssertEqual(ReadingMode.spread.neighbor(of: 2, step: -1, count: 3), 0)
            XCTAssertNil(ReadingMode.spread.neighbor(of: 2, step: 1, count: 3))
        }
    }

    func testLongDocumentWindowAndOrientation() throws {
        let pages = Array(repeating: CGSize(width: 210, height: 297), count: 10000)
        for viewport in [CGSize(width: 320, height: 560), CGSize(width: 1180, height: 800)] {
            let plan = ReadingLayout(viewport: viewport, pages: pages, index: 0, mode: .continuous)
            XCTAssertEqual(plan.nearestPage(to: 0), 0)
            XCTAssertEqual(plan.nearestPage(to: plan.size.height), pages.count - 1)
            for i in [0, 1, 4721, 9999] {
                let rect = try XCTUnwrap(plan.rect(for: i))
                XCTAssertEqual(plan.nearestPage(to: rect.midY), i)
                let range = plan.visible(in: CGRect(origin: rect.origin, size: viewport))
                XCTAssertTrue(range.contains(i))
                XCTAssertLessThanOrEqual(range.count, 3)
                XCTAssertTrue(pages.indices.contains(range.upperBound - 1))
            }
        }
        let short = ReadingLayout(
            viewport: CGSize(width: 700, height: 1000),
            pages: [CGSize(width: 400, height: 100)], index: 0, mode: .continuous)
        XCTAssertEqual(try XCTUnwrap(short.rect(for: 0)).midY, 500, accuracy: 0.001)
    }

    func testBookmarkAndBodySearchUsesDocumentIndices() async throws {
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "山海手记", withExtension: "pdf"))
        var pages = try MobileEngine.importFile(sample)
        pages[2].bookmark = "摘录 Ｈｅａｄｌａｎｄｓ"
        let hits = try await EditorPageList.search(pages[...], "headlands")
        XCTAssertEqual(hits.count, 2)
        XCTAssertTrue(hits[pages[2].id]?.contains("摘录") == true)
        let result = IndexedPages(pages, matching: hits)
        XCTAssertEqual(result.map(\.offset), [1, 2])
        pages.remove(at: 1)
        XCTAssertEqual(IndexedPages(pages, matching: hits).map(\.offset), [1])
        XCTAssertEqual(IndexedPages(pages).map(\.element.id), pages.map(\.id))
    }
}
