import XCTest
import PDFKit
import ZIPFoundation
@testable import PDFStudioMobile

final class DeliveryTests: XCTestCase {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var pages = [MobilePage]()

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "山海手记", withExtension: "pdf"))
        pages = try MobileEngine.importFile(sample)
        pages[0].bookmark = "湖面"
        pages[2].bookmark = "第三章 / 山脊"
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func export(_ settings: Delivery) throws -> URL {
        try settings.deliver(pages, recipe: Recipe(), to: root.appendingPathComponent(UUID().uuidString))
    }
    func testOpeningPasswordsAndPermissions() throws {
        var settings = Delivery()
        settings.title = "课堂笔记"
        settings.author = "MarginIsle"
        settings.lock = true
        settings.password = "课堂2026"
        settings.owner = "Teacher2026"
        settings.printing = false
        let url = try export(settings)
        let read = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertTrue(read.isLocked)
        XCTAssertFalse(read.unlock(withPassword: "incorrect"))
        XCTAssertTrue(read.unlock(withPassword: settings.password))
        XCTAssertFalse(read.allowsPrinting)
        XCTAssertFalse(read.allowsCopying)
        XCTAssertFalse(read.allowsDocumentChanges)
        XCTAssertEqual(read.pageCount, 3)
        XCTAssertEqual(read.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, settings.title)
        XCTAssertEqual(Delivery.titles(in: read)[2], pages[2].bookmark)
        let edit = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertTrue(edit.unlock(withPassword: settings.owner))
        XCTAssertEqual(edit.permissionsStatus, .owner)
        XCTAssertTrue(edit.allowsCopying)
        settings.owner = settings.password
        XCTAssertThrowsError(try export(settings))
        settings.owner = String(repeating: "字", count: 43)
        XCTAssertThrowsError(try export(settings))
    }

    func testReorderOutlineAndRemoveMetadata() throws {
        let out = root.appendingPathComponent("chapter.pdf")
        try MobileEngine.export(pages, recipe: Recipe(), indices: [2,0], to: out)
        let imported = try MobileEngine.importFile(out)
        XCTAssertEqual(imported.map(\.bookmark), ["第三章 / 山脊", "湖面"])
        XCTAssertNil(PDFDocument(url: out)?.documentAttributes?[PDFDocumentAttribute.authorAttribute])
        XCTAssertThrowsError(try MobileEngine.export(pages, recipe: Recipe(), indices: [0], to: out))
    }

    func testArchivesAndSourceOrdering() throws {
        var s = Delivery()
        let another = root.appendingPathComponent("copy.pdf")
        try FileManager.default.copyItem(at: pages[0].sourceURL, to: another)
        pages.insert(try MobileEngine.importFile(another)[1], at: 1)
        for (mode,counts) in [(Delivery.Mode.files,[3,1]), (.chapters,[3,1]), (.every,[2,2]), (.images,[1,1,1,1])] {
            s.mode = mode
            s.interval = 2
            s.lock = mode == .every
            s.password = "reader"; s.owner = "editor"
            let url = try export(s)
            let archive = try Archive(url: url, accessMode: .read)
            let entries = Array(archive)
            XCTAssertEqual(entries.count, counts.count)
            for (entry, count) in zip(entries, counts) {
                XCTAssertFalse(entry.path.contains("/"))
                var bytes = Data()
                _ = try archive.extract(entry) { bytes.append($0) }
                if mode == .images {
                    XCTAssertTrue(bytes.starts(with: [137,80,78,71]))
                    XCTAssertNotNil(UIImage(data: bytes))
                } else {
                    let pdf = try XCTUnwrap(PDFDocument(data: bytes))
                    XCTAssertEqual(pdf.isLocked, s.lock)
                    if s.lock { XCTAssertTrue(pdf.unlock(withPassword: s.password)) }
                    XCTAssertEqual(pdf.pageCount, count)
                    if mode == .files && count == 3 { XCTAssertEqual(Delivery.titles(in: pdf)[2], pages[3].bookmark) }
                }
            }
        }
    }

    @MainActor func testPersistentBookmarks() async throws {
        let studio = MobileStudio(folder: root)
        func wait() async throws {
            for _ in 0..<150 where !studio.busy.isEmpty { try await Task.sleep(nanoseconds: 25_000_000) }
            XCTAssertTrue(studio.busy.isEmpty)
            XCTAssertNil(studio.error)
        }
        studio.sample()
        try await wait()
        studio.index = 1
        studio.setBookmark(1, title: "  Chapter 2  ")
        studio.move(from: [1], to: 3)
        studio.setBookmark(2, title: "")
        XCTAssertNil(studio.current?.bookmark)
        studio.undo()
        XCTAssertEqual(studio.current?.bookmark, "Chapter 2")
        studio.home()
        studio.open(try XCTUnwrap(studio.projects.first))
        try await wait()
        XCTAssertEqual(studio.current?.bookmark, "Chapter 2")
    }
}

extension DeliveryTests {
    @MainActor func testProtectedProjectReopensWithExplicitOwnerPermission() async throws {
        var settings = Delivery()
        settings.lock = true
        settings.password = "Reader-only"
        settings.owner = "Author-approved"
        let url = try export(settings)
        let original = try Data(contentsOf: url)
        let studio = MobileStudio(folder: root.appendingPathComponent("Projects"))
        func reply(_ password: String?) async throws {
            for _ in 0..<200 where studio.protectedName == nil && !studio.busy.isEmpty {
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            XCTAssertEqual(studio.protectedName, url.lastPathComponent)
            studio.answerPassword(password)
            for _ in 0..<200 where !studio.busy.isEmpty { try await Task.sleep(nanoseconds: 25_000_000) }
            XCTAssertTrue(studio.busy.isEmpty)
        }
        studio.load([url])
        try await reply(nil)
        XCTAssertNil(studio.error)
        XCTAssertTrue(studio.pages.isEmpty)
        studio.load([url])
        try await reply(settings.password)
        XCTAssertNotNil(studio.error)
        XCTAssertTrue(studio.pages.isEmpty)
        studio.error = nil
        studio.load([url])
        try await reply(settings.owner)
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.pages.count, 3)
        let input = try XCTUnwrap(studio.current?.sourceURL)
        XCTAssertEqual(try Data(contentsOf: input), original)
        studio.home()
        let record = try XCTUnwrap(studio.projects.first)
        let manifest = try String(contentsOf: record.id.appendingPathComponent("project.json"))
        XCTAssertFalse(manifest.contains(settings.owner))
        XCTAssertFalse(manifest.contains(settings.password))
        studio.open(record)
        try await reply(settings.owner)
        XCTAssertEqual(studio.current?.bookmark, "湖面")
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    @MainActor func testSaveToFilesAndCleanup() async throws {
        let studio = MobileStudio(folder: root)
        studio.sample()
        for _ in 0..<100 where !studio.busy.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        studio.export(saveToFiles: true)
        for _ in 0..<100 where !studio.busy.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        guard case .saveCopy(let file) = studio.panel else { return XCTFail(studio.error ?? "missing picker") }
        let url = file.url
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 3)
        XCTAssertTrue(url.lastPathComponent.hasPrefix(studio.projectTitle))
        FileOutput.discard(url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let source = try XCTUnwrap(studio.current?.sourceURL)
        FileOutput.discard(source)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(FileOutput.stem(" ... "), "文稿")
        XCTAssertFalse(FileOutput.stem("a/b:c").contains("/"))
        XCTAssertLessThan(FileOutput.stem(String(repeating:"🐳", count: 250)).utf8.count, 150)
    }
}

extension DeliveryTests {
    func testCancelWhileArchivingDropsPartialCopyAndAllowsRetry() async throws {
        var s = Delivery()
        s.mode = .every
        s.interval = 2
        let originals = pages
        let folder = root.appendingPathComponent(UUID().uuidString)
        let task = Task.detached {
            try s.deliver(originals, recipe: Recipe(), to: folder) { fraction in
                if fraction > 0.375 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled export returned an archive")
        } catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        var steps = [Double]()
        let result = try s.deliver(originals, recipe: Recipe(), to: folder) { steps.append($0) }
        XCTAssertEqual(steps, steps.sorted())
        XCTAssertEqual(steps.last, 1)
        XCTAssertEqual(try Array(Archive(url: result, accessMode: .read)).count, 2)
    }
}
