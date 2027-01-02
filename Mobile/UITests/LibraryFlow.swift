import XCTest

final class LibraryFlow: XCTestCase {
    @MainActor func testManageLocalCopy() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.exists || button.waitForExistence(timeout: 8), id)
            button.tap()
        }
        tap("openSample")
        let editor = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "山海手记")).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        let sourceTitle = editor.label
        tap("返回资料库")
        tap("libraryOptions-" + sourceTitle)
        tap("重命名")
        tap("清除名称")
        let input = app.textFields["libraryName"].firstMatch
        input.tap()
        let title = "Notes" + String(UUID().uuidString.prefix(6))
        input.typeText(title)
        tap("保存")
        let search = app.textFields["librarySearch"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(title.lowercased() + "missing")
        XCTAssertTrue(app.staticTexts["没有匹配的文稿"].waitForExistence(timeout: 5))
        tap("清除搜索")
        search.typeText(title.lowercased())
        tap("完成")
        tap("libraryOptions-" + title)
        tap("置顶")
        let pinned = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "已置顶，" + title)).firstMatch
        XCTAssertTrue(pinned.waitForExistence(timeout: 5))
        pinned.tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
        tap("返回资料库")
        tap("libraryOptions-" + title)
        tap("取消置顶")
        tap("libraryOptions-" + title)
        tap("删除本机副本")
        tap("取消")
        tap("libraryOptions-" + title)
        tap("删除本机副本")
        tap("删除")
        XCTAssertTrue(app.buttons["libraryOptions-" + title].waitForNonExistence(timeout: 5))
    }
}
