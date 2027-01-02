import XCTest
@testable import PDFStudioMobile

final class LargeImportTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testBoundedCopyAndNoOverwrite() throws {
        let input = root.appendingPathComponent("原稿.pdf")
        let expected = Data(repeating: 0x67, count: LargeImport.block * 3 + 17)
        try expected.write(to: input)
        for clone in [true, false] {
            let output = root.appendingPathComponent(UUID().uuidString)
            var offsets = [Int64]()
            let size = try LargeImport.copy(input, to: output, preferClone: clone, progress: { done, total in
                XCTAssertEqual(total, Int64(expected.count))
                offsets.append(done)
            })
            XCTAssertEqual(offsets.first, 0)
            XCTAssertEqual(offsets.last, size)
            if !clone { XCTAssertEqual(offsets[1], Int64(LargeImport.block)) }
            XCTAssertEqual(try Data(contentsOf: output), expected)
            try Data([42]).write(to: output, options: .atomic)
            XCTAssertThrowsError(try LargeImport.copy(input, to: output, preferClone: clone))
            XCTAssertEqual(try Data(contentsOf: output), Data([42]))
            XCTAssertEqual(try Data(contentsOf: input), expected)
        }
    }

    func testCancellationCapacityAndTruncationDiscardPartialCopies() throws {
        let input = root.appendingPathComponent("scan.pdf")
        let output = root.appendingPathComponent("copy.pdf")
        let bytes = Data(repeating: 0x77, count: LargeImport.block * 2 + 5)
        try bytes.write(to: input)
        XCTAssertThrowsError(try LargeImport.copy(input, to: output, preferClone: false, progress: { done, total in
            if done > 0 && done < total { throw CancellationError() }
        })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertThrowsError(try LargeImport.copy(input, to: output, preferClone: false, reserve: { required, _ in
            XCTAssertEqual(required, Int64(bytes.count))
            try StorageBudget.validate(required, free: StorageBudget.reserve + required - 1)
        }))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertEqual(try Data(contentsOf: input), bytes)
        XCTAssertThrowsError(try LargeImport.copy(input, to: output, preferClone: false, progress: { done, total in
            if done == 0 {
                let writer = try FileHandle(forWritingTo: input)
                try writer.truncate(atOffset: UInt64(total - 1))
                try writer.close()
            }
        }))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    @MainActor private func waitForIdle(_ studio: MobileStudio) async throws {
        for _ in 0..<200 where !studio.busy.isEmpty { try await Task.sleep(nanoseconds: 25_000_000) }
        XCTAssertTrue(studio.busy.isEmpty)
        XCTAssertNil(studio.cancelOperation)
        XCTAssertNil(studio.fraction)
    }

    @MainActor func testCancelDoesNotLeaveDraftOrPropagateToNextJob() async throws {
        let studio = MobileStudio(folder: root)
        studio.sample()
        let stop = try XCTUnwrap(studio.cancelOperation)
        stop()
        try await waitForIdle(studio)
        XCTAssertNil(studio.error)
        XCTAssertTrue(studio.pages.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
        studio.sample()
        stop()
        try await waitForIdle(studio)
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.pages.count, 3)
        let original = try XCTUnwrap(studio.current?.sourceURL)
        studio.load([original,original])
        studio.cancelOperation?()
        try await waitForIdle(studio)
        XCTAssertEqual(studio.pages.count, 3)
        XCTAssertFalse(studio.canUndo)
        studio.home()
        let item = try XCTUnwrap(studio.projects.first)
        studio.open(item)
        studio.cancelOperation?()
        try await waitForIdle(studio)
        XCTAssertTrue(studio.pages.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        studio.open(item)
        try await waitForIdle(studio)
        XCTAssertEqual(studio.pages.count, 3)
    }

    @MainActor func testFailedAppendRetainsOriginalAndUndoHistory() async throws {
        let studio = MobileStudio(folder: root)
        studio.sample()
        try await waitForIdle(studio)
        let original = try XCTUnwrap(studio.current?.sourceURL)
        let dir = original.deletingLastPathComponent().deletingLastPathComponent()
        let manifest = dir.appendingPathComponent("project.json")
        let fm = FileManager.default
        try fm.moveItem(at: manifest, to: dir.appendingPathComponent("backup"))
        try fm.createDirectory(at: manifest, withIntermediateDirectories: false)
        let before = try fm.contentsOfDirectory(atPath: dir.path).sorted()
        studio.load([original])
        try await waitForIdle(studio)
        XCTAssertNotNil(studio.error)
        XCTAssertEqual(studio.current?.sourceURL, original)
        XCTAssertEqual(studio.pages.count, 3)
        XCTAssertFalse(studio.canUndo)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.path).sorted(), before)
    }
}

extension LargeImportTests {
    func testInterruptedWorkKeepsCommittedSourcesAndOnlyDiscardsUnfinishedJobs() throws {
        let fm = FileManager.default
        let scratch = root.appendingPathComponent("temp")
        let library = root.appendingPathComponent("library")
        let project = library.appendingPathComponent(UUID().uuidString)
        let manifest = project.appendingPathComponent("project.json")
        let dirs = (0..<3).map { _ in project.appendingPathComponent(UUID().uuidString) }
        for dir in dirs {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data([42]).write(to: dir.appendingPathComponent("scan.pdf"))
        }
        let kept = dirs[0].lastPathComponent
        try Data("{\"pages\":[{\"folder\":\"\(kept)\"}]}".utf8).write(to: manifest)
        let receipt = try PendingFiles.start(project, inputs: Array(dirs.prefix(2)))
        let output = scratch.appendingPathComponent(UUID().uuidString)
        let ready = scratch.appendingPathComponent(UUID().uuidString)
        for dir in [output, ready] {
            let marker = try PendingFiles.start(dir)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data([42]).write(to: dir.appendingPathComponent("result.pdf"))
            if dir == ready { PendingFiles.finish(marker) }
        }
        PendingFiles.recover(library: library, temporary: scratch)
        XCTAssertTrue(fm.fileExists(atPath: output.path))
        XCTAssertTrue(fm.fileExists(atPath: dirs[1].path))
        PendingFiles.recover(library: library, temporary: scratch, sessionID: UUID())
        XCTAssertFalse(fm.fileExists(atPath: receipt.path))
        XCTAssertTrue(fm.fileExists(atPath: manifest.path))
        XCTAssertEqual(try Data(contentsOf: dirs[0].appendingPathComponent("scan.pdf")), Data([42]))
        XCTAssertFalse(fm.fileExists(atPath: dirs[1].path))
        XCTAssertTrue(fm.fileExists(atPath: dirs[2].path))
        XCTAssertFalse(fm.fileExists(atPath: output.path))
        XCTAssertTrue(fm.fileExists(atPath: ready.path))
    }

    func testInterruptedWorkDoesNotDeleteUnreadableProjectsOrFollowSymlinks() throws {
        let fm = FileManager.default
        let scratch = root.appendingPathComponent("temp")
        let library = root.appendingPathComponent("library")
        let project = library.appendingPathComponent(UUID().uuidString)
        let source = project.appendingPathComponent(UUID().uuidString)
        let manifest = project.appendingPathComponent("project.json")
        let marker = try PendingFiles.start(project, inputs: [source])
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try Data([1]).write(to: manifest)
        let link = scratch.appendingPathComponent(UUID().uuidString)
        _ = try PendingFiles.start(link)
        try fm.createSymbolicLink(at: link, withDestinationURL: project)
        PendingFiles.recover(library: library, temporary: scratch, sessionID: UUID())
        XCTAssertTrue(fm.fileExists(atPath: source.path))
        XCTAssertTrue(fm.fileExists(atPath: link.path))
        XCTAssertTrue(fm.fileExists(atPath: marker.path))
        try fm.removeItem(at: manifest)
        PendingFiles.recover(library: library, temporary: scratch, sessionID: UUID())
        XCTAssertFalse(fm.fileExists(atPath: project.path))
        XCTAssertFalse(fm.fileExists(atPath: marker.path))
    }
}
