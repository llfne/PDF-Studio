import ImageIO
import PDFKit
import XCTest
@testable import PDFStudioMobile

final class TIFFTests: XCTestCase {
    func testTIFFFrameOrderAndSingleGIF() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func make(_ type: String, _ name: String) throws -> URL {
            let file = folder.appendingPathComponent(name)
            let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, type as CFString, 2, nil))
            for color in [UIColor.red, UIColor.blue] {
                let image = UIGraphicsImageRenderer(size: CGSize(width: 50, height: 65)).image { c in
                    color.setFill()
                    c.fill(CGRect(x: 0, y: 0, width: 50, height: 65))
                }
                CGImageDestinationAddImage(writer, try XCTUnwrap(image.cgImage), nil)
            }
            XCTAssertTrue(CGImageDestinationFinalize(writer))
            return file
        }
        let tiff = try make("public.tiff", "扫描.tif")
        let pages = try MobileEngine.importFile(tiff)
        XCTAssertEqual(pages.map(\.number), [1,2])
        let output = folder.appendingPathComponent("scan.pdf")
        try MobileEngine.export(pages, recipe: Recipe(), indices: [1,0], to: output)
        let imported = try MobileEngine.importFile(output)
        XCTAssertEqual(imported.count, 2)
        for (i, page) in imported.enumerated() {
            let preview = try MobileEngine.preview(page, recipe: Recipe(), index: i, maxPixel: 160)
            let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                                bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(try XCTUnwrap(preview.cgImage), in: CGRect(x: 0,y: 0,width: 1,height: 1))
            let pixel = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            XCTAssertGreaterThan(pixel[i == 0 ? 2 : 0], 220)
            XCTAssertLessThan(pixel[i == 0 ? 0 : 2], 40)
        }
        let gif = try make("com.compuserve.gif", "photo.gif")
        XCTAssertEqual(try MobileEngine.importFile(gif).count, 1)
    }
}
