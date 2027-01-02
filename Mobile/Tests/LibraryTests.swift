import XCTest
@testable import PDFStudioMobile

final class LibraryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    @MainActor private func wait(_ studio: MobileStudio) async throws {
        for _ in 0..<200 where !studio.busy.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(studio.busy.isEmpty)
        XCTAssertNil(studio.error)
    }

    @MainActor func testMetadataPersistsAcrossSessionsAndEdits() async throws {
        let studio = MobileStudio(folder: root)
        studio.sample()
        try await wait(studio)
        let title = studio.projectTitle
        let source = try XCTUnwrap(studio.current?.sourceURL)
        let original = try Data(contentsOf: source)
        studio.setBookmark(0, title: "湖光")
        studio.rotate(0)
        studio.home()
        let item = try XCTUnwrap(studio.projects.first)
        studio.sample()
        try await wait(studio)
        XCTAssertEqual(studio.projectTitle, title + " 2")
        studio.home()
        studio.rename(item, to: "  读书笔记  ")
        studio.togglePin(item)
        let second = try XCTUnwrap(studio.projects.last)
        XCTAssertNotEqual(item.id, second.id)
        studio.rename(second, to: "课堂笔记")
        let fresh = MobileStudio(folder: root)
        XCTAssertEqual(fresh.projects.map(\.title), ["读书笔记", "课堂笔记"])
        XCTAssertEqual(fresh.projects.map(\.isPinned), [true, false])
        fresh.open(item)
        try await wait(fresh)
        XCTAssertEqual(fresh.projectTitle, "读书笔记")
        XCTAssertEqual(fresh.current?.rotation, 90)
        XCTAssertEqual(fresh.current?.bookmark, "湖光")
        XCTAssertEqual(fresh.current?.sourceURL, source)
        fresh.move(from: [0], to: 3)
        fresh.home()
        XCTAssertEqual(fresh.projects.first?.title, "读书笔记")
        XCTAssertEqual(fresh.projects.first?.isPinned, true)
        fresh.togglePin(item)
        XCTAssertFalse(fresh.projects.contains(where: \.isPinned))
        XCTAssertEqual(try Data(contentsOf: source), original)
        fresh.delete(item)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(fresh.projects.map(\.id), [second.id])
    }

    @MainActor func testLegacyProjectWithoutMetadataOpensAndRenames() async throws {
        let studio = MobileStudio(folder: root)
        studio.sample()
        try await wait(studio)
        let title = studio.projectTitle
        studio.home()
        let file = try XCTUnwrap(studio.projects.first?.id).appendingPathComponent("project.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        json.removeValue(forKey: "title")
        json.removeValue(forKey: "isPinned")
        try JSONSerialization.data(withJSONObject: json).write(to: file, options: .atomic)
        let restored = MobileStudio(folder: root)
        let item = try XCTUnwrap(restored.projects.first)
        XCTAssertEqual(item.title, title)
        XCTAssertFalse(item.isPinned)
        restored.rename(item, to: "旧版讲义")
        restored.open(item)
        try await wait(restored)
        XCTAssertEqual(restored.pages.count, 3)
        XCTAssertEqual(restored.projectTitle, "旧版讲义")
        restored.delete(item)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        restored.home()
        XCTAssertEqual(restored.projects.first?.title, "旧版讲义")
    }

    @MainActor func testInvalidNameAndStaleRowHaveNoSideEffects() async throws {
        for bad in [" ", ".", "..", "x/y", "a:b", "a\\b", "a\nb", String(repeating: "字", count: 81)] {
            XCTAssertNil(ProjectRecord.normalizedTitle(bad))
        }
        XCTAssertEqual(ProjectRecord.normalizedTitle(" \n 笔记 📚  "), "笔记 📚")
        let studio = MobileStudio(folder: root)
        studio.sample()
        try await wait(studio)
        studio.home()
        let item = try XCTUnwrap(studio.projects.first)
        let file = item.id.appendingPathComponent("project.json")
        let bytes = try Data(contentsOf: file)
        studio.rename(item, to: "../doc")
        XCTAssertNotNil(studio.error)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        studio.error = nil
        studio.delete(item)
        studio.togglePin(item)
        studio.rename(item, to: "不能复活")
        XCTAssertNil(studio.error)
        XCTAssertTrue(studio.projects.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
