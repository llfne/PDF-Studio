import PDFKit
import XCTest
import ZIPFoundation
@testable import PDFStudioMobile

final class WordTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        if let dir { try FileManager.default.removeItem(at: dir) }
    }

    private func fixture(_ body: String) throws -> URL {
        try Self.document(body, in: dir)
    }

    static func document(_ body: String, in dir: URL, styles: String? = nil) throws -> URL {
        let url = dir.appendingPathComponent("讲义.docx")
        let zip = try Archive(url: url, accessMode: .create)
        func put(_ name: String, _ value: Data) throws {
            try zip.addEntry(with: name, type: .file, uncompressedSize: Int64(value.count), compressionMethod: .deflate) {
                offset, size in
                value.subdata(in: Int(offset)..<min(value.count, Int(offset) + size))
            }
        }
        let xml = """
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
              xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"
              xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
            <w:body>\(body)
              <w:sectPr><w:pgSz w:w="11906" w:h="16838"/>
                <w:pgMar w:left="1440" w:right="1440" w:top="1440" w:bottom="1440"/></w:sectPr>
            </w:body></w:document>
            """
        let styleLink = styles == nil ? "" : #"<Relationship Id="st" Type="styles" Target="styles.xml"/>"#
        let rels = """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
             \(styleLink)
             <Relationship Id="im" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/swatch.png"/>
            </Relationships>
            """
        try put("word/document.xml", Data(xml.utf8))
        if let styles { try put("word/styles.xml", Data(styles.utf8)) }
        try put("word/_rels/document.xml.rels", Data(rels.utf8))
        try put("word/media/swatch.png", try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAQAAAACCAIAAADwyuo0AAAAFElEQVR4nGO8JKHFAANMcBYDAwMAGtYBGH40JfkAAAAASUVORK5CYII=")))
        return url
    }

    func testTextTablePictureAndPageBreak() throws {
        let url = try fixture("""
            <w:p><w:r><w:drawing><a:inline><a:extent cx="1828800" cy="914400"/>
            <a:graphic><a:graphicData><a:pic><a:blipFill><a:blip r:embed="im"/></a:blipFill></a:pic></a:graphicData></a:graphic>
            </a:inline></w:drawing></w:r></w:p>
            <w:p><w:r><w:t>WordFirst</w:t></w:r></w:p>
            <w:tbl><w:tblGrid><w:gridCol w:w="4000"/><w:gridCol w:w="4800"/></w:tblGrid>
            <w:tr><w:tc><w:p><w:r><w:t>TableLeft</w:t></w:r></w:p></w:tc>
            <w:tc><w:p><w:r><w:t>TableRight</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
            <w:p><w:r><w:br w:type="page"/></w:r></w:p>
            <w:p><w:r><w:t>WordSecond 观察记录</w:t></w:r></w:p>
            """)
        let original = try Data(contentsOf: url)
        let pdf = dir.appendingPathComponent("result.pdf")
        try WordImport.convert(url, to: pdf)
        let doc = try XCTUnwrap(PDFDocument(url: pdf))
        XCTAssertEqual(doc.pageCount, 2)
        let first = try XCTUnwrap(doc.page(at: 0))
        let box = first.bounds(for: .mediaBox)
        XCTAssertEqual(box.width, 595.3, accuracy: 0.1)
        XCTAssertEqual(box.height, 841.9, accuracy: 0.1)
        let text = try XCTUnwrap(first.string)
        for word in ["WordFirst", "TableLeft", "TableRight"] { XCTAssertTrue(text.contains(word)) }
        let second = try XCTUnwrap(doc.page(at: 1)?.string)
        XCTAssertTrue(second.contains("WordSecond"))
        XCTAssertTrue(second.contains("观察记录"))
        let context = try XCTUnwrap(CGContext(data: nil, width: 596, height: 842, bitsPerComponent: 8, bytesPerRow: 596 * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 596, height: 842))
        context.drawPDFPage(try XCTUnwrap(first.pageRef))
        let buffer = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let firstPixel = 4 * (83 * 596 + 80)
        XCTAssertGreaterThan(buffer[firstPixel], 195)
        XCTAssertLessThan(buffer[firstPixel + 1], 65)
        XCTAssertGreaterThan(buffer[firstPixel - 4 * 16 + 1], 210)
        XCTAssertGreaterThan(buffer[firstPixel + 4 * 140 + 1], 210)
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertThrowsError(try WordImport.convert(url, to: pdf))
    }

    func testUnsupportedObjectsDoNotCreateIncompletePDF() throws {
        let input = try fixture("<w:p><w:r><w:t>Before</w:t><w:drawing><a:anchor/></w:drawing></w:r></w:p>")
        let output = dir.appendingPathComponent("partial.pdf")
        XCTAssertThrowsError(try WordImport.convert(input, to: output))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }
}
