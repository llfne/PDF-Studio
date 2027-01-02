import XCTest

final class NotebookFlow: XCTestCase {
    @MainActor func testNewInsertWriteAndSaveToFiles() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func tap(_ label: String) {
            let element = app.buttons[label].firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 8), label)
            element.tap()
        }
        func ready() {
            let done = app.buttons["完成"].firstMatch
            let e = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true"), object: done)
            XCTAssertEqual(XCTWaiter.wait(for: [e], timeout: 10), .completed)
        }
        tap("新建笔记")
        let title = app.textFields["notebookTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        title.tap()
        title.typeText("Notes")
        tap("notebookCreate")
        tap("更多")
        tap("插入笔记纸")
        tap("notebookCreate")
        tap("手写")
        ready()
        tap("上一页")
        ready()
        let canvas = app.descendants(matching: .any)["inkCanvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 6))
        canvas.pinch(withScale: 1.8, velocity: 1.5)
        tap("适合页面")
        tap("荧光笔")
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.38, dy: 0.46))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.55))
        from.press(forDuration: 0.2, thenDragTo: to)
        tap("下一页")
        ready()
        tap("上一页")
        ready()
        tap("完成")
        tap("更多")
        XCTAssertFalse(app.buttons["顺时针旋转 90°"].firstMatch.isEnabled)
        tap("复制本页图片")
        tap("导出 PDF")
        tap("保存到文件")
        let cancel = app.buttons.matching(NSPredicate(format: "label == '取消' OR label == 'Cancel'")).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        XCTAssertTrue(app.buttons["导出 PDF"].waitForExistence(timeout: 8))
    }
}
