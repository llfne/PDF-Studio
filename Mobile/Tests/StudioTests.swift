import PencilKit
import XCTest
import PDFKit
@testable import PDFStudioMobile

final class StudioTests: XCTestCase {
    @MainActor private func waitForIdle(_ studio: MobileStudio) async throws {
        for _ in 0..<400 {
            if studio.busy.isEmpty { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("Operation timed out \(studio.busy)")
    }

    @MainActor func testProjectLifecycle() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = MobileStudio(folder: root)
        studio.sample()
        try await waitForIdle(studio)
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.pages.count, 3)
        XCTAssertEqual(studio.recipe.edges[2], "80")
        let source = try XCTUnwrap(studio.current?.sourceURL)
        let original = try Data(contentsOf: source)
        studio.rotate(0)
        studio.duplicate(0)
        studio.move(from: [1], to: 4)
        XCTAssertEqual(studio.index, 3)
        studio.remove(1)
        studio.undo()
        XCTAssertEqual(studio.pages.count, 4)
        studio.redo()
        XCTAssertEqual(studio.pages.count, 3)
        studio.home()
        let reopened = MobileStudio(folder: root)
        let item = try XCTUnwrap(reopened.projects.first)
        reopened.open(item)
        try await waitForIdle(reopened)
        XCTAssertNil(reopened.error)
        XCTAssertEqual(reopened.index, 2)
        XCTAssertEqual(reopened.current?.rotation, 90)
        reopened.copyPage()
        try await waitForIdle(reopened)
        XCTAssertTrue(UIPasteboard.general.hasImages)
        reopened.export([2, 0])
        try await waitForIdle(reopened)
        guard case .result(let result) = reopened.panel else { return XCTFail(reopened.error ?? "No exported file") }
        defer { try? FileManager.default.removeItem(at: result.deletingLastPathComponent()) }
        XCTAssertEqual(PDFDocument(url: result)?.pageCount, 2)
        XCTAssertEqual(try Data(contentsOf: source), original)
        reopened.panel = nil
        reopened.load([source, root.appendingPathComponent("absent.pdf")])
        try await waitForIdle(reopened)
        XCTAssertNotNil(reopened.error)
        XCTAssertEqual(reopened.pages.count, 3)
        reopened.home()
        reopened.delete(item)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertTrue(reopened.projects.isEmpty)
    }

    @MainActor func testRecognition() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = MobileStudio(folder: root)
        studio.sample()
        try await waitForIdle(studio)
        studio.recognize()
        try await waitForIdle(studio)
        guard case .text(let result) = studio.panel else { return XCTFail(studio.error ?? "Missing OCR result") }
        XCTAssertTrue(result.localizedCaseInsensitiveContains("Stillwater"), result)
    }
}

extension StudioTests {
    @MainActor func testMixedOfficeImportAndDiscardedCopies() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let word = try WordTests.document("<w:p><w:r><w:t>Office demo</w:t></w:r></w:p>", in: root)
        let deck = try EngineTests.presentation(in: root)
        let source = try [word, deck].map { try Data(contentsOf: $0) }
        let studio = MobileStudio(folder: root.appendingPathComponent("Library"))
        studio.load([word, deck])
        try await waitForIdle(studio)
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.pages.count, 3)
        let page = try XCTUnwrap(studio.pages.first)
        XCTAssertTrue(page.text.contains("Office demo"))
        XCTAssertTrue(try XCTUnwrap(studio.pages.last).text.contains("Slide1"))
        studio.export()
        try await waitForIdle(studio)
        guard case .result(let result) = studio.panel else { return XCTFail(studio.error ?? "Export failed") }
        defer { try? FileManager.default.removeItem(at: result.deletingLastPathComponent()) }
        XCTAssertEqual(PDFDocument(url: result)?.pageCount, 3)
        studio.panel = nil
        studio.remove(0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: page.sourceURL.path))
        studio.home()
        XCTAssertFalse(FileManager.default.fileExists(atPath: page.sourceURL.path))
        studio.open(try XCTUnwrap(studio.projects.first))
        try await waitForIdle(studio)
        XCTAssertEqual(studio.pages.count, 2)
        XCTAssertEqual(try [word, deck].map { try Data(contentsOf: $0) }, source)
    }

    @MainActor func testInkAndCropProtection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = MobileStudio(folder: root)
        studio.sample()
        try await waitForIdle(studio)
        let deck = try EngineTests.presentation(in: root)
        studio.setRecipe(Recipe(edges: ["0", "0", "0", "-220"]))
        XCTAssertNil(studio.error)
        studio.load([deck])
        try await waitForIdle(studio)
        XCTAssertNotNil(studio.error)
        XCTAssertEqual(studio.pages.count, 3)
        studio.error = nil
        studio.setRecipe(Recipe(edges: ["0", "0", "60", "0"], mirror: true))
        studio.applyInk(Data([1]))
        studio.duplicate(0)
        XCTAssertNotNil(studio.error)
        XCTAssertEqual(studio.pages.count, 3)
    }
}

extension StudioTests {
    @MainActor func testExternalOpenNeverMergesAndInkSaveFailureIsRetryable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = MobileStudio(folder: root)
        studio.sample()
        try await waitForIdle(studio)
        let input = try XCTUnwrap(studio.current?.sourceURL)
        let manifest = input.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("project.json")
        let backup = root.appendingPathComponent("restore.json")
        let manager = FileManager.default
        try manager.moveItem(at: manifest, to: backup)
        try manager.createDirectory(at: manifest, withIntermediateDirectories: false)
        let ink = PKDrawing().dataRepresentation()
        XCTAssertFalse(studio.applyInk(ink))
        XCTAssertNil(studio.current?.ink)
        XCTAssertFalse(studio.canUndo)
        XCTAssertNotNil(studio.error)
        studio.error = nil
        studio.openExternal(input)
        XCTAssertNotNil(studio.error)
        XCTAssertEqual(studio.current?.sourceURL, input)
        try manager.removeItem(at: manifest)
        try manager.moveItem(at: backup, to: manifest)
        studio.error = nil
        XCTAssertTrue(studio.applyInk(ink))
        XCTAssertEqual(studio.current?.ink, ink)
        studio.openExternal(input)
        try await waitForIdle(studio)
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.pages.count, 3)
        XCTAssertNil(studio.current?.ink)
        XCTAssertNotEqual(studio.current?.sourceURL, input)
        studio.home()
        XCTAssertEqual(studio.projects.count, 2)
        studio.open(try XCTUnwrap(studio.projects.first(where: { $0.id == manifest.deletingLastPathComponent() })))
        try await waitForIdle(studio)
        XCTAssertEqual(studio.current?.ink, ink)
    }
}

extension StudioTests {
    @MainActor func testProcessingFailureKeepsOriginalProjectAndRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = MobileStudio(folder: root)
        studio.sample()
        try await waitForIdle(studio)
        let source = try XCTUnwrap(studio.current?.sourceURL)
        studio.panel = .tools
        do {
            try await studio.adoptCopy(root.appendingPathComponent("missing.pdf"))
            XCTFail("Invalid input")
        } catch {}
        XCTAssertEqual(studio.current?.sourceURL, source)
        XCTAssertNotNil(studio.panel)
        XCTAssertEqual(studio.recipe.edges[2], "80")
        try await studio.adoptCopy(source)
        XCTAssertNil(studio.panel)
        XCTAssertNotEqual(studio.current?.sourceURL, source)
        XCTAssertEqual(studio.pages.count, 3)
        XCTAssertEqual(studio.recipe, Recipe())
        studio.home()
        XCTAssertEqual(studio.projects.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }
}
