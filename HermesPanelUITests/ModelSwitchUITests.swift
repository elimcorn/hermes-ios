import XCTest

final class ModelSwitchUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "1"]
        app.launch()
        return app
    }

    func testSwitchingModelUpdatesPill() {
        let app = launch()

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

    func testDrawerCreatesConversationAndCloses() {
        let app = launch()

        let hamburger = app.buttons["drawer.button"]
        XCTAssertTrue(hamburger.waitForExistence(timeout: 15), "hamburger button missing")
        hamburger.tap()

        let newButton = app.buttons["drawer.new"]
        XCTAssertTrue(newButton.waitForExistence(timeout: 5), "new conversation button missing")
        newButton.tap()

        XCTAssertTrue(app.staticTexts["chat.title"].firstMatch.waitForExistence(timeout: 5),
                      "centred conversation title missing")

        let closed = expectation(for: NSPredicate(format: "exists == false"),
                                 evaluatedWith: newButton)
        wait(for: [closed], timeout: 5)
    }

    func testSettingsOpensModelManagement() {
        let app = XCUIApplication()
        // The overflow Menu cannot be driven reliably through accessibility, so the
        // settings sheet is opened by its demo flag and only the navigation is tested.
        app.launchArguments = ["-uiDemo", "1", "-uiDemoSettings"]
        app.launch()

        let models = app.buttons["settings.models"]
        XCTAssertTrue(models.waitForExistence(timeout: 15), "model management row missing")
        models.tap()

        XCTAssertTrue(app.buttons["settings.addModel"].waitForExistence(timeout: 5),
                      "add model button missing")
    }
}
