import XCTest

// Copy into Mobile/UITests temporarily after staging the fixture using seed_reader.py.
final class LargeReaderFlow: XCTestCase {
    @MainActor func testNavigateAndCancel() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 15), id)
            button.tap()
        }
        let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "已置顶，Stress Reader")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 12))
        item.tap()
        let canvas = app.descendants(matching: .any)["editorCanvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        tap("搜索文稿")
        let field = app.textFields["pageSearch"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("1080")
        tap("pageRow1080")
        XCTAssertTrue(canvas.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["下一页"].firstMatch.isEnabled)
        tap("专注阅读")
        tap("阅读方式")
        tap("双页")
        let position = app.buttons["readingPosition"].firstMatch
        XCTAssertTrue(position.waitForExistence(timeout: 10))
        XCTAssertEqual(position.value as? String, "1079–1080 / 1080")
        tap("上一页")
        tap("放大阅读")
        tap("还原缩放")
        tap("阅读方式")
        tap("连续滚动")
        tap("readingDone")
        tap("导出 PDF")
        tap("拆分、图片与加密")
        tap("deliveryGenerate")
        tap("deliveryCancel")
        XCTAssertTrue(app.buttons["deliveryGenerate"].waitForExistence(timeout: 12))
        tap("关闭")
        tap("导出 PDF")
        tap("只导出当前页")
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10) ||
                      app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '笔记版'")).firstMatch.exists)
    }
}
