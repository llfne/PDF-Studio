import XCTest

final class ReadingFlow: XCTestCase {
    @MainActor func testZoomSearchAndReadingModes() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func tap(_ label: String) {
            let button = app.buttons[label].firstMatch
            XCTAssertTrue(button.exists || button.waitForExistence(timeout: 8), label)
            button.tap()
        }
        func page(_ text: String) {
            let number = app.buttons["readingPosition"].firstMatch
            XCTAssertTrue(number.exists || number.waitForExistence(timeout: 5))
            if number.value as? String == text { return }
            let ready = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", text), object: number)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 6), .completed, "\(number.value ?? "missing")")
        }
        tap("openSample")
        let sheet = app.descendants(matching: .any)["editorCanvas"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 8))
        sheet.doubleTap()
        tap("还原缩放")
        tap("搜索文稿")
        let field = app.textFields["pageSearch"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Headlands")
        tap("pageRow2")
        tap("专注阅读")
        tap("阅读方式")
        tap("双页")
        page("1–2 / 3")
        tap("下一页")
        page("3 / 3")
        tap("放大阅读")
        tap("还原缩放")
        tap("阅读方式")
        tap("单页")
        tap("上一页")
        page("2 / 3")
        tap("阅读方式")
        tap("连续滚动")
        tap("上一页")
        page("1 / 3")
        app.swipeUp()
        let number = app.buttons["readingPosition"].firstMatch
        let moved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value != %@", "1 / 3"), object: number)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 6), .completed)
        tap("readingDone")
        XCTAssertTrue(app.buttons["导出 PDF"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["上一页"].firstMatch.isEnabled)
    }
}
