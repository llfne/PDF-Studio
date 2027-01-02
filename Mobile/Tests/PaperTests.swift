import XCTest
import UIKit
import PDFKit
@testable import PDFStudioMobile

final class PaperTests: XCTestCase {
    private var dir: URL!
    private var page: MobilePage!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let url = try XCTUnwrap(Bundle.main.url(forResource: "山海手记", withExtension: "pdf"))
        page = try XCTUnwrap(MobileEngine.importFile(url).first)
    }

    override func tearDownWithError() throws {
        if let dir { try FileManager.default.removeItem(at: dir) }
    }

    private func render(_ recipe: Recipe) throws -> (UIImage, UIImage) {
        let url = dir.appendingPathComponent(UUID().uuidString + ".pdf")
        let preview = try MobileEngine.preview(page, recipe: recipe, index: 0, maxPixel: 910)
        try MobileEngine.export([page], recipe: recipe, indices: [0], to: url)
        let copy = try XCTUnwrap(MobileEngine.importFile(url).first)
        XCTAssertTrue(copy.text.contains("Stillwater"))
        let rendered = try MobileEngine.preview(copy, recipe: Recipe(), index: 0, maxPixel: 910)
        XCTAssertEqual(preview.size.width, rendered.size.width, accuracy: 1)
        XCTAssertEqual(preview.size.height, rendered.size.height, accuracy: 1)
        return (preview, rendered)
    }

    private func bytes(_ image: UIImage, x: Int, y: Int, width: Int = 1, height: Int = 1) throws -> Data {
        let rect = CGRect(x: x, y: y, width: width, height: height)
        let pixels = try XCTUnwrap(image.cgImage?.cropping(to: rect))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(pixels, in: CGRect(origin: .zero, size: rect.size))
        return Data(bytes: try XCTUnwrap(ctx.data), count: width * height * 4)
    }

    private func verify(_ note: NotePaper) throws -> Data {
        let recipe = Recipe(edges: ["0", "0", "70", "0"], note: note)
        let (preview, output) = try render(recipe)
        let a = try bytes(preview, x: 656, y: 30, width: 185, height: 820)
        let b = try bytes(output, x: 656, y: 30, width: 185, height: 820)
        let delta = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        XCTAssertLessThan(Double(delta) / Double(a.count), 6.0, "\(note.pattern) / \(note.stock)")
        return b
    }

    func testAllRulingsAndAllMaterials() throws {
        XCTAssertEqual(MobilePattern.allCases.count, 13)
        XCTAssertEqual(MobileStock.allCases.count, 14)
        var patterns = Set<Data>()
        for pattern in MobilePattern.allCases {
            let bytes = try autoreleasepool { try verify(NotePaper(pattern: pattern)) }
            XCTAssertTrue(patterns.insert(bytes).inserted, pattern.rawValue)
        }
        var stocks = Set<Data>()
        for stock in MobileStock.allCases {
            let bytes = try autoreleasepool { try verify(NotePaper(stock: stock)) }
            XCTAssertTrue(stocks.insert(bytes).inserted, stock.rawValue)
            if stock != .white {
                XCTAssertGreaterThan(Set(bytes).count, 4, "Missing grain on \(stock)")
            }
        }
    }

    func testSeparateMarginsAndCorners() throws {
        var n = NotePaper()
        n.divide(true)
        let colors = [0xff0000, 0x00ff00, 0x0000ff, 0xffff00]
        n.zones = colors.map { NotePaper(base: $0) }
        n.divide(false)
        XCTAssertFalse(n.divided)
        n.divide(true)
        let (preview, output) = try render(Recipe(edges: Array(repeating: "30", count: 4), note: n))
        for image in [preview, output] {
            for (x, y, i) in [(15, 300, 0), (100, 20, 1), (666, 300, 2), (100, 880, 3), (15, 15, 1), (655, 880, 3)] {
                let rgb = try bytes(image, x: x, y: y)
                XCTAssertEqual(Int(rgb[0]) << 16 | Int(rgb[1]) << 8 | Int(rgb[2]), colors[i])
            }
        }
    }

    func testIndependentStyleParameters() throws {
        var n = NotePaper(pattern: .engineering, gap: 8, stock: .linen, base: 0xeadac8, ink: 0x992211,
                          strength: 95, horizontalGap: 4, stroke: 0.45, inset: 15, texture: 65, major: 3)
        let first = try verify(n)
        n.pattern = .dots
        n.diameter = 1.5
        XCTAssertNotEqual(first, try verify(n))
        let encoded = try JSONEncoder().encode(n)
        XCTAssertEqual(try JSONDecoder().decode(NotePaper.self, from: encoded), n)
        n.stroke = 2
        XCTAssertThrowsError(try n.validate())
        n.stroke = nil
        n.zones = [NotePaper()]
        XCTAssertThrowsError(try n.validate())
    }

    func testTargetAndProportionalDimensions() throws {
        for target in SheetFormat.allCases.map(\.dimensions) + [Paper(width: "266", height: "315")] {
            let designed = Recipe(edges: ["0","0","70","0"], mirror: true).withTarget(target)
            let url = dir.appendingPathComponent(UUID().uuidString + ".pdf")
            try MobileEngine.export([page], recipe: designed, indices: [0], to: url)
            let output = try XCTUnwrap(MobileEngine.importFile(url).first)
            let size = try MobileEngine.size(output, recipe: Recipe(), index: 0)
            XCTAssertEqual(size.width * 25.4 / 72, try XCTUnwrap(Double(target.width)), accuracy: 0.02)
            XCTAssertEqual(size.height * 25.4 / 72, try XCTUnwrap(Double(target.height)), accuracy: 0.02)
            XCTAssertEqual(designed.withTarget(nil).edges[2], "70")
        }
        let source = try MobileEngine.size(page, recipe: Recipe(), index: 0)
        var recipe = Recipe(edges: ["10", "-3", "50", "12"])
        let target = try MobileEngine.size(page, recipe: recipe, index: 0)
        recipe.setProportional(true, pageSize: source)
        let matched = try MobileEngine.size(page, recipe: recipe, index: 0)
        XCTAssertEqual(matched.width, target.width, accuracy: 0.01)
        XCTAssertEqual(matched.height, target.height, accuracy: 0.01)
        recipe.setProportional(false, pageSize: source)
        XCTAssertEqual(recipe.edges, ["10", "-3", "50", "12"])
    }

    func testLegacyProjectsAndPresets() throws {
        for (name, color) in [("素白", 0xffffff), ("米黄", 0xfff7e2), ("牛皮纸", 0xe7c596), ("雾蓝", 0xeaf4ff)] {
            let json = """
            {"relative":false,"edges":["0","0","80","0"],"mirror":false,"scope":"全部页面","range":"",
            "note":{"pattern":"方格","gap":6,"stock":"\(name)"}}
            """
            let old = try JSONDecoder().decode(Recipe.self, from: Data(json.utf8))
            XCTAssertEqual(old.note?.background, color)
            XCTAssertEqual(old.note?.texture, 0)
            _ = try old.compile()
            let preset = PaperPreset("纸样", old)
            let loaded = try XCTUnwrap(PaperPreset.read(JSONEncoder().encode([preset])).first)
            XCTAssertEqual(loaded.applying(to: Recipe()), old)
            XCTAssertEqual(loaded.applying(to: Recipe(scope: .range, range: "2")).range, "2")
            XCTAssertEqual(PaperPreset("x", Recipe(scope: .range, range: "3")).design.scope, .all)
        }
    }
}
