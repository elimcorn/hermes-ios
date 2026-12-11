import XCTest

final class ModelSwitchUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testSwitchingModelUpdatesPill() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "1"]
        app.launch()

        let pill = app.buttons["model.pill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 15), "model pill missing")
        XCTAssertTrue(pill.label.contains("alpha"), "initial pill=\(pill.label)")

        pill.tap()

        let target = app.buttons["model.row.beta|deepseek-v4-1-flash-1017"]
        XCTAssertTrue(target.waitForExistence(timeout: 5), "second model row missing")
        target.tap()

        let updated = app.buttons["model.pill"]
        XCTAssertTrue(updated.waitForExistence(timeout: 5))
        XCTAssertTrue(updated.label.contains("beta"),
                      "pill did not change after selecting beta: \(updated.label)")
    }

    func testNewConversationCellAddsConversation() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "1"]
        app.launch()

        let add = app.buttons["新建对话"]
        XCTAssertTrue(add.waitForExistence(timeout: 15), "new conversation cell missing")
        add.tap()

        let header = app.staticTexts["新对话"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 5), "new conversation header missing")
    }
}
