import PDFKit
import XCTest
import ZIPFoundation
@testable import PDFStudioMobile

// Small packages with editable XML fixtures exercise the same ZIP, PDF writer
// and PDFKit paths used by the app. No external Office application is required.
final class OfficeAuditTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var output: URL { folder.appendingPathComponent("review.pdf") }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func package(_ suffix: String, _ parts: [String: String], image: Data? = nil) throws -> URL {
        let url = folder.appendingPathComponent(UUID().uuidString + "." + suffix)
        let zip = try Archive(url: url, accessMode: .create)
        var entries = parts.mapValues { Data($0.utf8) }
        entries["word/media/swatch.png"] = image
        for (path, data) in entries {
            try zip.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { offset, count in
                data.subdata(in: Int(offset)..<min(Int(offset) + count, data.count))
            }
        }
        return url
    }

    private func word(_ body: String, header: String = "", numbering: String = "", image: Data? = nil) throws -> PDFDocument {
        let input = try package("docx", [
            "word/document.xml": """
                <w:document xmlns:w="word" xmlns:a="drawing" xmlns:r="relationships">
                <w:body>\(body)<w:sectPr/></w:body></w:document>
                """,
            "word/_rels/document.xml.rels": """
                <Relationships><Relationship Id="hd" Type="header" Target="header1.xml"/>
                <Relationship Id="im" Type="image" Target="media/swatch.png"/>
                <Relationship Id="n" Type="numbering" Target="numbering.xml"/></Relationships>
                """,
            "word/header1.xml": "<w:hdr xmlns:w=\"word\">\(header)</w:hdr>",
            "word/numbering.xml": "<w:numbering xmlns:w=\"word\">\(numbering)</w:numbering>",
        ], image: image)
        try WordImport.convert(input, to: output)
        return try XCTUnwrap(PDFDocument(url: output))
    }

    private func slide(_ shapes: String) throws -> PDFDocument {
        let input = try package("pptx", [
            "ppt/presentation.xml": """
                <p:presentation xmlns:p="presentation" xmlns:r="relationships">
                <p:sldIdLst><p:sldId r:id="one"/></p:sldIdLst><p:sldSz cx="12192000" cy="6858000"/></p:presentation>
                """,
            "ppt/_rels/presentation.xml.rels": """
                <Relationships><Relationship Id="one" Type="slide" Target="slides/one.xml"/></Relationships>
                """,
            "ppt/slides/one.xml": """
                <p:sld xmlns:p="presentation" xmlns:a="drawing"><p:cSld><p:spTree>\(shapes)</p:spTree></p:cSld></p:sld>
                """,
        ])
        try SlideImport.convert(input, to: output)
        return try XCTUnwrap(PDFDocument(url: output))
    }

    func testLinkedHeadersAndSectionNumbers() throws {
        let doc = try word("""
            <w:p><w:pPr><w:sectPr><w:headerReference w:type="default" r:id="hd"/>
            <w:pgNumType w:start="7"/></w:sectPr></w:pPr><w:r><w:t>First</w:t></w:r></w:p>
            <w:p><w:r><w:t>Second</w:t></w:r></w:p>
            """, header: """
            <w:p><w:r><w:t>Chapter</w:t></w:r>
            <w:fldSimple w:instr="PAGE"><w:r><w:t>0</w:t></w:r></w:fldSimple></w:p>
            """)
        XCTAssertEqual(doc.pageCount, 2)
        for i in 0..<2 {
            let text = try XCTUnwrap(doc.page(at: i)?.string)
            XCTAssertTrue(text.contains("Chapter\(7+i)"), text)
        }
    }

    func testWordContentControlsKeepRowsCellsAndInlineText() throws {
        let doc = try word("""
            <w:tbl><w:tblGrid><w:gridCol w:w="3600"/><w:gridCol w:w="3600"/></w:tblGrid>
            <w:tr><w:tc><w:p><w:r><w:t>One</w:t></w:r></w:p></w:tc>
            <w:sdt><w:sdtContent><w:tc><w:p><w:r><w:t>Two</w:t></w:r></w:p></w:tc></w:sdtContent></w:sdt></w:tr>
            <w:sdt><w:sdtContent><w:tr><w:tc><w:p><w:r><w:t>Three</w:t></w:r></w:p></w:tc>
            <w:tc><w:p><w:bdo w:val="ltr"><w:r><w:t>Four</w:t></w:r></w:bdo></w:p></w:tc></w:tr></w:sdtContent></w:sdt>
            </w:tbl>
            """)
        let text = try XCTUnwrap(doc.string)
        for label in ["One", "Two", "Three", "Four"] { XCTAssertTrue(text.contains(label), text) }
    }

    func testWordCroppedImageExcludesLeftHalf() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 30)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 30, height: 30))
            UIColor.blue.setFill()
            ctx.fill(CGRect(x: 30, y: 0, width: 30, height: 30))
        }
        let doc = try word("""
            <w:p><w:r><w:drawing><a:inline><a:extent cx="1270000" cy="1270000"/>
            <a:graphic><a:graphicData><a:pic><a:blipFill><a:blip r:embed="im"/><a:srcRect l="50000"/></a:blipFill>
            </a:pic></a:graphicData></a:graphic></a:inline></w:drawing></w:r></w:p>
            """, image: XCTUnwrap(image.pngData()))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 596, height: 842, bitsPerComponent: 8, bytesPerRow: 596 * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.drawPDFPage(try XCTUnwrap(doc.page(at: 0)?.pageRef))
        let pixels = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        for x in [87, 150] {
            let index = (110 * 596 + x) * 4
            XCTAssertLessThan(pixels[index], 32)
            XCTAssertGreaterThan(pixels[index + 2], 220)
        }
    }

    func testWordListFormatsAndNesting() throws {
        func paragraph(_ level: Int, _ text: String) -> String {
            """
            <w:p><w:pPr><w:numPr><w:ilvl w:val="\(level)"/><w:numId w:val="1"/></w:numPr></w:pPr>
            <w:r><w:t>\(text)</w:t></w:r></w:p>
            """
        }
        let doc = try word(paragraph(0, "Intro") + paragraph(1, "Lake") + paragraph(1, "Hill") +
            paragraph(0, "End") + paragraph(1, "Ocean"), numbering: """
            <w:abstractNum w:abstractNumId="2">
            <w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="upperRoman"/><w:lvlText w:val="%1."/></w:lvl>
            <w:lvl w:ilvl="1"><w:start w:val="1"/><w:numFmt w:val="lowerLetter"/><w:lvlText w:val="%1.%2)"/></w:lvl>
            </w:abstractNum>
            <w:num w:numId="1"><w:abstractNumId w:val="2"/><w:lvlOverride w:ilvl="0"><w:startOverride w:val="3"/></w:lvlOverride></w:num>
            """)
        let text = try XCTUnwrap(doc.string)
        for label in ["III.", "III.a)", "III.b)", "IV.", "IV.a)"] { XCTAssertTrue(text.contains(label), text) }
    }

    func testUnpositionedSlideTextCannotVanish() throws {
        XCTAssertThrowsError(try slide("<p:sp><p:txBody><a:p><a:r><a:t>Lost title</a:t></a:r></a:p></p:txBody></p:sp>"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testWordTabsPositionHeaderAndFooterValues() throws {
        let doc = try word("""
            <w:p><w:pPr><w:tabs><w:tab w:val="center" w:pos="4320"/><w:tab w:val="right" w:pos="8640"/></w:tabs></w:pPr>
            <w:r><w:t>Left</w:t><w:tab/><w:t>Center</w:t><w:tab/><w:t>Right</w:t></w:r></w:p>
            """)
        let page = try XCTUnwrap(doc.page(at: 0))
        let center = try XCTUnwrap(doc.findString("Center", withOptions: []).first).bounds(for: page)
        let right = try XCTUnwrap(doc.findString("Right", withOptions: []).first).bounds(for: page)
        XCTAssertEqual(center.midX, 72 + 216, accuracy: 2)
        XCTAssertEqual(right.maxX, 72 + 432, accuracy: 2)
    }

    func testInlineImageSharesItsParagraphBaselineAndWidth() throws {
        let input = try WordTests.document("""
            <w:p><w:r><w:t>Before</w:t>
            <w:drawing><a:inline><a:extent cx="508000" cy="254000"/>
            <a:graphic><a:graphicData><a:pic><a:blipFill><a:blip r:embed="im"/></a:blipFill></a:pic></a:graphicData></a:graphic>
            </a:inline></w:drawing><w:t>After</w:t></w:r></w:p>
            """, in: folder)
        try WordImport.convert(input, to: output)
        let doc = try XCTUnwrap(PDFDocument(url: output))
        let page = try XCTUnwrap(doc.page(at: 0))
        let before = try XCTUnwrap(doc.findString("Before", withOptions: []).first).bounds(for: page)
        let after = try XCTUnwrap(doc.findString("After", withOptions: []).first).bounds(for: page)
        XCTAssertEqual(before.minY, after.minY, accuracy: 1)
        XCTAssertEqual(after.minX - before.maxX, 40, accuracy: 2)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 596, height: 842, bitsPerComponent: 8, bytesPerRow: 596 * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.drawPDFPage(try XCTUnwrap(page.pageRef))
        let pixels = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        let index = (82 * 596 + 125) * 4
        XCTAssertGreaterThan(pixels[index], 195)
        XCTAssertLessThan(pixels[index + 1], 65)
    }

    func testHeadingWithKeepAndPageBreakUsesOnlyOneBreak() throws {
        let doc = try word("""
            <w:p><w:pPr><w:spacing w:line="13800" w:lineRule="exact"/></w:pPr>
            <w:r><w:t>Intro</w:t></w:r></w:p>
            <w:p><w:pPr><w:pageBreakBefore/><w:keepNext/></w:pPr><w:r><w:t>Heading</w:t></w:r></w:p>
            <w:p><w:r><w:t>Text</w:t></w:r></w:p>
            """)
        XCTAssertEqual(doc.pageCount, 2)
        XCTAssertTrue(doc.page(at: 1)?.string?.contains("Heading") == true)
    }

    func testSlideAutoSizedSingleLineKeepsTail() throws {
        let doc = try slide("""
            <p:sp><p:spPr><a:xfrm><a:off x="254000" y="254000"/><a:ext cx="1270000" cy="508000"/></a:xfrm></p:spPr>
            <p:txBody><a:bodyPr wrap="none"><a:spAutoFit/></a:bodyPr>
            <a:p><a:r><a:t><![CDATA[Title containing important information]]></a:t></a:r></a:p></p:txBody></p:sp>
            """)
        let page = try XCTUnwrap(doc.page(at: 0))
        let first = try XCTUnwrap(doc.findString("Title", withOptions: []).first).bounds(for: page)
        let last = try XCTUnwrap(doc.findString("information", withOptions: []).first).bounds(for: page)
        XCTAssertEqual(first.minY, last.minY, accuracy: 1)
        XCTAssertGreaterThan(last.maxX, 165)
    }

    func testSlideTableWithHorizontallyAndVerticallyMergedCells() throws {
        let doc = try slide("""
            <p:graphicFrame><p:xfrm><a:off x="0" y="0"/><a:ext cx="7620000" cy="2540000"/></p:xfrm>
            <a:graphic><a:graphicData><a:tbl>
            <a:tblGrid><a:gridCol w="2540000"/><a:gridCol w="2540000"/><a:gridCol w="2540000"/></a:tblGrid>
            <a:tr h="1270000"><a:tc gridSpan="2" rowSpan="2"><a:txBody><a:p><a:r><a:t>Summary</a:t></a:r></a:p></a:txBody></a:tc>
            <a:tc hMerge="1" rowSpan="2"/><a:tc><a:txBody><a:p><a:r><a:t>First</a:t></a:r></a:p></a:txBody></a:tc></a:tr>
            <a:tr h="1270000"><a:tc vMerge="1" gridSpan="2"/><a:tc vMerge="1" hMerge="1"/>
            <a:tc><a:txBody><a:p><a:r><a:t>Second</a:t></a:r></a:p></a:txBody></a:tc></a:tr>
            </a:tbl></a:graphicData></a:graphic></p:graphicFrame>
            """)
        let page = try XCTUnwrap(doc.page(at: 0))
        let first = try XCTUnwrap(doc.findString("First", withOptions: []).first).bounds(for: page)
        let second = try XCTUnwrap(doc.findString("Second", withOptions: []).first).bounds(for: page)
        XCTAssertEqual(doc.findString("Summary", withOptions: []).count, 1)
        XCTAssertEqual(first.minX, 407.2, accuracy: 2)
        XCTAssertEqual(first.minY - second.minY, 100, accuracy: 2)
    }

    func testSlideTableNeverDropsExtraCells() throws {
        XCTAssertThrowsError(try slide("""
            <p:graphicFrame><p:xfrm><a:off x="0" y="0"/><a:ext cx="4320000" cy="1440000"/></p:xfrm>
            <a:graphic><a:graphicData><a:tbl>
            <a:tblGrid><a:gridCol w="4320000"/></a:tblGrid><a:tr h="1440000"><a:tc/>
            <a:tc><a:txBody><a:p><a:r><a:t>Lost</a:t></a:r></a:p></a:txBody></a:tc></a:tr>
            </a:tbl></a:graphicData></a:graphic></p:graphicFrame>
            """))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }
}
