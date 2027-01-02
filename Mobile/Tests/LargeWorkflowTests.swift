import XCTest
import PDFKit
import ZIPFoundation
@testable import PDFStudioMobile

final class LargeWorkflowTests: XCTestCase {
    // Opt in by placing the generated fixture in the test app's Documents
    // directory. Ordinary CI does not need 10 GiB of additional free space.
    @MainActor func testTenGiB() async throws {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let input = docs.appendingPathComponent("Stress-10GiB.pdf")
        try XCTSkipUnless(fm.fileExists(atPath: input.path), "See Mobile/Stress/README.md")
        let inputSize = StorageBudget.size(input)
        XCTAssertGreaterThan(inputSize, 10 * 1024 * 1024 * 1024)
        let destination = docs.appendingPathComponent("Stress-output-\(UUID()).pdf")
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let studio = MobileStudio(folder: root)
        let start = Date()
        func milestone(_ value: String) {
            var info = rusage()
            getrusage(RUSAGE_SELF, &info)
            print("LARGE", value, "seconds", Date().timeIntervalSince(start), "peakRSS", info.ru_maxrss)
        }
        func idle() async throws {
            for _ in 0..<12000 where !studio.busy.isEmpty {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            XCTAssertEqual(studio.busy, "")
            XCTAssertNil(studio.error)
        }
        milestone("start")
        studio.load([input])
        try await idle()
        guard studio.pages.count == 1080 else { return XCTFail("Wrong number of pages") }
        milestone("import")
        let samples = [0,214,429,540,999,1079]
        for i in samples {
            studio.index = i
            try autoreleasepool {
                let page = studio.pages[i]
                XCTAssertTrue(page.text.contains(String(format: "SCAN %04d", i + 1)))
                let image = try MobileEngine.preview(page, recipe: Recipe(), index: i, maxPixel: 1100)
                XCTAssertEqual(image.cgImage?.height, 1100)
            }
        }
        milestone("initial previews")
        let list = studio.pages
        let hits = try await Task.detached {
            try list.indices.filter { n in
                try Task.checkCancellation()
                return autoreleasepool { list[n].text.contains("SCAN 1080") }
            }
        }.value
        XCTAssertEqual(hits,[1079])
        milestone("search")
        studio.setRecipe(Recipe(edges:["0","0","60","0"],note: NotePaper(pattern: .squares)))
        studio.setBookmark(1079,title:"末章")
        studio.rotate(540)
        studio.move(from:[1079], to:0)
        studio.undo()
        studio.redo()
        studio.home()
        studio.open(try XCTUnwrap(studio.projects.first))
        try await idle()
        XCTAssertEqual(studio.pages.first?.bookmark,"末章")
        XCTAssertEqual(studio.pages[541].rotation,90)
        milestone("edit and reopen")
        studio.export()
        for _ in 0..<800 where !studio.busy.isEmpty && (studio.fraction ?? 0) < 0.33 {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertNotNil(studio.cancelOperation)
        studio.cancelOperation?()
        try await idle()
        XCTAssertNil(studio.panel)
        XCTAssertEqual(studio.pages.count,1080)
        milestone("cancel")
        studio.export()
        try await idle()
        guard case .result(let file) = studio.panel else { return XCTFail("Missing export") }
        defer { FileOutput.discard(file) }
        try fm.moveItem(at: file, to: destination)
        print("LARGE file",destination.lastPathComponent,StorageBudget.size(destination))
        milestone("export")
        let pages = try MobileEngine.importFile(destination)
        guard pages.count == 1080 else { return XCTFail("Output page count") }
        XCTAssertEqual(pages[0].bookmark,"末章")
        for i in samples + [541] {
            let n = i == 0 ? 1080 : i
            try autoreleasepool {
                let page = pages[i]
                XCTAssertTrue(page.text.contains(String(format: "SCAN %04d",n)), "Output \(i + 1)")
                let size = try MobileEngine.size(page, recipe: Recipe(), index: i)
                XCTAssertEqual(size.width, (i == 541 ? 842 : 595) + 60 * 72 / 25.4, accuracy: 0.1)
                let image = try MobileEngine.preview(page, recipe: Recipe(), index: i, maxPixel: 1280)
                XCTAssertNotNil(image.cgImage)
            }
        }
        XCTAssertEqual(inputSize,StorageBudget.size(input))
        milestone("reimport and verify")
    }
}

extension LargeWorkflowTests {
    // The extended run writes >40 GB in total. Do not make it part of a normal
    // build even if a previous 10 GiB input is still in the simulator.
    func testTenGiBExtended() throws {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let input = docs.appendingPathComponent("Stress-10GiB.pdf")
        try XCTSkipUnless(fm.fileExists(atPath: docs.appendingPathComponent("Stress-extended").path),
                          "See Mobile/Stress/README.md")
        let count = StorageBudget.size(input)
        XCTAssertGreaterThan(count, 10 * 1024 * 1024 * 1024)
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        func report(_ status: String) {
            var info = rusage()
            getrusage(RUSAGE_SELF, &info)
            print("EXTENDED", status, "peakRSS", info.ru_maxrss)
        }
        let local = root.appendingPathComponent("provider.pdf")
        try StorageBudget.require(count * 3, at: root)
        XCTAssertEqual(try LargeImport.copy(input, to: local, preferClone: false), count)
        let pages = try MobileEngine.importFile(local)
        guard pages.count == 1080 else { return XCTFail("Truncated input") }
        XCTAssertTrue(pages[1079].text.contains("SCAN 1080"))
        report("provider copy")
        try autoreleasepool {
            let sheets = root.appendingPathComponent("sheets.pdf")
            var options = ToolsOptions()
            options.layout = .two
            options.watermark = "CLASS"
            options.numbers = true
            let stats = try ToolsEngine.process(pages, recipe: Recipe(), options: options, to: sheets)
            XCTAssertEqual(stats.sheets, 540)
            let result = try MobileEngine.importFile(sheets)
            guard result.count == 540 else { return XCTFail("Missing sheets") }
            for (i,page) in result.enumerated() {
                autoreleasepool {
                    let text = page.text
                    XCTAssertTrue(text.contains(String(format: "SCAN %04d", i * 2 + 1)), "\(i)")
                    XCTAssertTrue(text.contains(String(format: "SCAN %04d", i * 2 + 2)), "\(i)")
                    XCTAssertTrue(text.contains("CLASS"), "\(i)")
                }
            }
            XCTAssertGreaterThan(StorageBudget.size(sheets), 10 * 1024 * 1024 * 1024)
            report("540 sheets, 2-up + watermark + page numbers")
        }
        try fm.removeItem(at: root.appendingPathComponent("sheets.pdf"))
        var mode = Delivery()
        mode.mode = .every
        mode.interval = 540
        let archiveURL = try mode.deliver(pages, recipe: Recipe(), to: root.appendingPathComponent("split"))
        let archive = try Archive(url: archiveURL, accessMode: .read)
        let entries = Array(archive)
        XCTAssertEqual(entries.count, 2)
        for entry in entries {
            XCTAssertGreaterThan(entry.uncompressedSize, UInt64(UInt32.max))
            var total: UInt64 = 0
            let checksum = try archive.extract(entry, bufferSize: 1024 * 1024) { chunk in
                if total == 0 { XCTAssertTrue(chunk.starts(with: "%PDF-".utf8)) }
                total += UInt64(chunk.count)
            }
            XCTAssertEqual(total, entry.uncompressedSize)
            XCTAssertEqual(checksum, entry.checksum)
            report("ZIP64 verified \(entry.path) \(total)")
        }
        XCTAssertEqual(StorageBudget.size(input), count)
    }
}
