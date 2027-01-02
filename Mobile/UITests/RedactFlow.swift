import XCTest

final class RedactFlow: XCTestCase {
    @MainActor func testRedactReviewAndShare() throws {
        try checkFlow(share: true)
    }

    @MainActor func testRedactReviewAndContinue() throws {
        try checkFlow(share: false)
    }

    @MainActor private func checkFlow(share: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        func tap(_ label: String) {
            let button = app.buttons[label].firstMatch
            XCTAssertTrue(button.exists || button.waitForExistence(timeout: 10), label)
            button.tap()
        }
        func mark() {
            let canvas = app.descendants(matching: .any)["redactCanvas"].firstMatch
            XCTAssertTrue(canvas.waitForExistence(timeout: 10))
            let visible = canvas.frame.intersection(app.frame)
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let from = origin.withOffset(CGVector(dx: visible.midX, dy: visible.midY))
            let to = from.withOffset(CGVector(dx: -60, dy: -35))
            from.press(forDuration: 0.1, thenDragTo: to)
        }
        tap("openSample")
        tap("更多")
        tap("隐私涂销")
        let generate = app.buttons["redactGenerate"].firstMatch
        XCTAssertTrue(generate.waitForExistence(timeout: 8))
        XCTAssertFalse(generate.isEnabled)
        mark()
        XCTAssertTrue(generate.isEnabled)
        tap("redactUndo")
        XCTAssertFalse(generate.isEnabled)
        tap("放大页面")
        tap("切回框选")
        mark()
        tap("还原大小")
        tap("redactNext")
        mark()
        tap("清空本页")
        XCTAssertTrue(generate.isEnabled)
        tap("redactPrevious")
        tap("redactGenerate")
        tap("涂销并生成副本")
        XCTAssertTrue(app.buttons["redactShare"].firstMatch.waitForExistence(timeout: 30))
        if share {
            tap("redactShare")
            XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 8) ||
                          app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '已涂销副本'")).firstMatch.exists)
            return
        }
        tap("redactContinue")
        XCTAssertTrue(app.buttons["更多"].firstMatch.waitForExistence(timeout: 10))
        tap("返回资料库")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '已涂销副本'")).firstMatch.waitForExistence(timeout: 8))
    }
}
