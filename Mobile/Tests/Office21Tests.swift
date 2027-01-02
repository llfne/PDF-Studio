import PDFKit
import XCTest
import ZIPFoundation
@testable import PDFStudioMobile

final class Office21Tests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        if let folder { try FileManager.default.removeItem(at: folder) }
    }

    private func location(_ text: String, in document: PDFDocument) throws -> CGRect {
        let page = try XCTUnwrap(document.page(at: 0))
        let match = try XCTUnwrap(document.findString(text, withOptions: []).first, "找不到 \(text)")
        return match.bounds(for: page)
    }

    func testInheritedWordBordersTableSpacingAndMergedCells() throws {
        let source = try WordTests.document("""
            <w:p><w:pPr><w:pStyle w:val="Title"/></w:pPr><w:r><w:t>Heading</w:t></w:r></w:p>
            <w:tbl><w:tblPr><w:tblStyle w:val="Grid"/></w:tblPr>
            <w:tblGrid><w:gridCol w:w="4000"/><w:gridCol w:w="4000"/></w:tblGrid>
            <w:tr><w:tc><w:tcPr><w:vMerge w:val="restart"/><w:vAlign w:val="center"/></w:tcPr>
            <w:p><w:r><w:t>Combined</w:t></w:r></w:p></w:tc>
            <w:tc><w:p><w:r><w:t>Alpha</w:t></w:r></w:p></w:tc></w:tr>
            <w:tr><w:tc><w:tcPr><w:vMerge/></w:tcPr><w:p/></w:tc>
            <w:tc><w:p><w:r><w:t>Beta</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
            """, in: folder, styles: """
            <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
            <w:docDefaults><w:pPrDefault><w:pPr><w:spacing w:line="276" w:after="200"/></w:pPr></w:pPrDefault></w:docDefaults>
            <w:style w:type="paragraph" w:styleId="Title"><w:pPr><w:pBdr>
            <w:bottom w:val="single" w:color="0066FF" w:sz="16" w:space="3"/>
            </w:pBdr></w:pPr></w:style>
            <w:style w:type="table" w:styleId="Grid"><w:pPr><w:spacing w:line="240" w:after="0"/></w:pPr>
            <w:tblPr><w:tblCellMar><w:left w:w="160"/></w:tblCellMar></w:tblPr></w:style>
            </w:styles>
            """)
        let output = folder.appendingPathComponent("table.pdf")
        try WordImport.convert(source, to: output)
        let document = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(document.pageCount, 1)
        let first = try location("Alpha", in: document)
        XCTAssertEqual(try location("Beta", in: document).minX, 280, accuracy: 1)
        XCTAssertEqual(try location("Combined", in: document).minX, 80, accuracy: 1)
        XCTAssertEqual(first.minX, 280, accuracy: 1)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 596, height: 842, bitsPerComponent: 8, bytesPerRow: 596 * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.drawPDFPage(try XCTUnwrap(document.page(at: 0)?.pageRef))
        let pixels = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        // PDFKit may group the centred merged cell with its upper neighbour.
        // Compare the rendered tops of each capital letter instead.
        func tops(_ columns: Range<Int>) -> [Int] {
            var starts = [Int]()
            var previous = false
            for y in 100..<150 {
                let hasInk = columns.contains { pixels[(y * 596 + $0) * 4 + 3] > 64 }
                if hasInk && !previous { starts.append(y) }
                previous = hasInk
            }
            return starts
        }
        let right = tops(280..<288)
        let left = tops(80..<88)
        XCTAssertEqual(right.count, 2)
        XCTAssertEqual(left.count, 1)
        if let upper = right.first, let lower = right.last, let centre = left.first {
            XCTAssertEqual(Double(lower - upper), 13.4, accuracy: 1)
            XCTAssertEqual(Double(centre), Double(upper + lower) / 2, accuracy: 1)
        }
        XCTAssertTrue((86...96).contains { row in
            [80, 300, 515].allSatisfy { x in
                let index = (row * 596 + x) * 4
                return pixels[index] < 20 && pixels[index + 2] > 200
            }
        }, "标题下边框缺失或宽度不正确")
    }

    private func presentation(_ textBody: String) throws -> URL {
        let url = folder.appendingPathComponent("lists.pptx")
        let zip = try Archive(url: url, accessMode: .create)
        func put(_ path: String, _ body: String) throws {
            let bytes = Data(body.utf8)
            try zip.addEntry(with: "ppt/" + path, type: .file, uncompressedSize: Int64(bytes.count)) { offset, size in
                bytes.subdata(in: Int(offset)..<min(bytes.count, Int(offset) + size))
            }
        }
        try put("presentation.xml", """
            <p:presentation xmlns:p="presentation" xmlns:r="relationships">
            <p:sldIdLst><p:sldId r:id="one"/></p:sldIdLst><p:sldSz cx="12192000" cy="6858000"/></p:presentation>
            """)
        try put("_rels/presentation.xml.rels", """
            <Relationships><Relationship Id="one" Type="slide" Target="slides/one.xml"/></Relationships>
            """)
        try put("slides/one.xml", """
            <p:sld xmlns:p="presentation" xmlns:a="drawing"><p:cSld><p:spTree>
            <p:sp><p:spPr><a:xfrm><a:off x="127000" y="254000"/><a:ext cx="6350000" cy="5080000"/></a:xfrm></p:spPr>
            <p:txBody>\(textBody)</p:txBody></p:sp>
            </p:spTree></p:cSld></p:sld>
            """)
        return url
    }

    func testNestedPresentationListsRestartAfterParentAndKeepHangingIndents() throws {
        let input = try presentation("""
            <a:bodyPr lIns="0"/><a:lstStyle>
            <a:lvl1pPr marL="381000" indent="-381000"><a:buChar char="•"/><a:defRPr sz="1800"/></a:lvl1pPr>
            <a:lvl2pPr marL="889000" indent="-381000"><a:buAutoNum type="alphaLcParenR"/><a:defRPr sz="1400"/></a:lvl2pPr>
            </a:lstStyle>
            <a:p><a:r><a:t>Chapter</a:t></a:r></a:p>
            <a:p><a:pPr lvl="1"/><a:r><a:t>Lake</a:t></a:r></a:p>
            <a:p><a:pPr lvl="1"/><a:r><a:t>Island</a:t></a:r></a:p>
            <a:p><a:r><a:t>Summary</a:t></a:r></a:p>
            <a:p><a:pPr lvl="1"/><a:r><a:t>Shore</a:t></a:r></a:p>
            <a:p><a:pPr marL="0" indent="0"><a:buNone/></a:pPr><a:r><a:t>End</a:t></a:r></a:p>
            """)
        let output = folder.appendingPathComponent("lists.pdf")
        try SlideImport.convert(input, to: output)
        let document = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(document.findString("•", withOptions: []).count, 2)
        XCTAssertEqual(document.findString("a)", withOptions: []).count, 2)
        XCTAssertEqual(document.findString("b)", withOptions: []).count, 1)
        XCTAssertEqual(try location("Chapter", in: document).minX, 40, accuracy: 2)
        XCTAssertEqual(try location("Lake", in: document).minX, 80, accuracy: 2)
        XCTAssertEqual(try location("End", in: document).minX, 10, accuracy: 2)
    }

    func testUnsupportedSlideTextDoesNotCreatePartialPDF() throws {
        let input = try presentation(#"<a:bodyPr vert="eaVert"/><a:p><a:r><a:t>竖排</a:t></a:r></a:p>"#)
        let output = folder.appendingPathComponent("unsupported.pdf")
        XCTAssertThrowsError(try SlideImport.convert(input, to: output))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }
}
