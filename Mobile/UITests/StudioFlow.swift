import XCTest

final class StudioFlow: XCTestCase {
    @MainActor func testSampleToShare() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func tap(_ label: String) {
            let button = app.buttons[label].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8), label)
            button.tap()
        }
        tap("openSample")
        tap("下一页")
        tap("上一页")
        tap("看原稿")
        tap("看成品")
        let compact = app.buttons["设计"].exists
        if compact { tap("设计") }
        tap("右侧 +60")
        if compact { tap("完成") }
        tap("撤销")
        tap("重做")
        tap("手写")
        let done = app.buttons["完成"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: done)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.45))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.53))
        start.press(forDuration: 0.1, thenDragTo: end)
        tap("完成")
        tap("更多")
        XCTAssertFalse(app.buttons["顺时针旋转 90°"].firstMatch.isEnabled)
        tap("复制本页图片")
        XCTAssertTrue(app.staticTexts["本页图片已复制"].waitForExistence(timeout: 6))
        tap("返回资料库")
        XCTAssertTrue(app.staticTexts["本机文稿"].waitForExistence(timeout: 5))
        tap("openSample")
        tap("导出 PDF")
        tap("只导出当前页")
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 8) ||
                      app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '笔记版'")).firstMatch.exists, app.debugDescription)
    }
}

extension StudioFlow {
    @MainActor func testToolsBookmarksAndSplitShare() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func tap(_ id: String) {
            let e = app.buttons[id].firstMatch
            XCTAssertTrue(e.waitForExistence(timeout: 12), id)
            e.tap()
        }
        tap("openSample")
        tap("工具")
        let ocr = app.switches["toolsOCR"].firstMatch
        XCTAssertTrue(ocr.waitForExistence(timeout: 5))
        ocr.tap()
        let field = app.textFields["toolsWatermark"].firstMatch
        if !field.isHittable { app.swipeUp() }
        field.tap()
        field.typeText("Review")
        tap("toolsGenerate")
        XCTAssertTrue(app.buttons["toolsShare"].waitForExistence(timeout: 15))
        tap("toolsContinue")
        tap("下一页")
        tap("更多")
        tap("书签目录")
        let name = app.textFields["bookmarkName"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Chapter")
        tap("bookmarkSave")
        tap("完成")
        tap("导出 PDF")
        tap("拆分、图片与加密")
        tap("deliveryMode")
        tap("按书签拆章")
        XCTAssertTrue(app.staticTexts["共 2 份，打包为 ZIP"].waitForExistence(timeout: 5))
        tap("deliveryGenerate")
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 8) ||
                      app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '分件'")).firstMatch.exists)
    }
}
