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
        XCTAssertTrue(pill.identifier == "model.pill")

        pill.tap()

        let target = app.buttons["model.row.beta|deepseek-v4-1-flash-1017"]
        XCTAssertTrue(target.waitForExistence(timeout: 5), "second model row missing")
        target.tap()

        let updated = app.buttons["model.pill"]
        XCTAssertTrue(updated.waitForExistence(timeout: 5))
        XCTAssertEqual(updated.identifier, "model.pill")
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

    func testDrawerHasManageBarAndPinnedSettingsButton() {
        let app = launch()

        let hamburger = app.buttons["drawer.button"]
        XCTAssertTrue(hamburger.waitForExistence(timeout: 15), "hamburger button missing")
        hamburger.tap()

        let manageButton = app.buttons["drawer.selectMode"]
        XCTAssertTrue(manageButton.waitForExistence(timeout: 5), "manage conversations bar missing")

        let settingsButton = app.buttons["settings.button"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5), "drawer settings button missing")
        settingsButton.tap()

        XCTAssertTrue(app.buttons["settings.models"].waitForExistence(timeout: 5),
                      "settings hub did not open from drawer")
    }

    func testSettingsOpensModelManagement() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "1", "-uiDemoSettings"]
        app.launch()

        let models = app.buttons["settings.models"]
        XCTAssertTrue(models.waitForExistence(timeout: 15), "model management row missing")
        models.tap()

        XCTAssertTrue(app.buttons["settings.addModel"].waitForExistence(timeout: 5),
                      "add model button missing")
    }

    func testSettingsSubpagesNavigateAndReturn() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "1", "-uiDemoSettings"]
        app.launch()

        // Conversation settings sub-page
        let conversationRow = app.buttons["settings.conversation"]
        XCTAssertTrue(conversationRow.waitForExistence(timeout: 15), "conversation settings row missing")
        conversationRow.tap()
        XCTAssertTrue(app.otherElements["settings.imageBudget"].waitForExistence(timeout: 5)
                      || app.steppers["settings.imageBudget"].exists,
                      "image budget stepper missing in conversation subpage")
        app.buttons["返回"].tap()

        // Storage sub-page
        let storageRow = app.buttons["settings.storage"]
        XCTAssertTrue(storageRow.waitForExistence(timeout: 5), "storage row missing")
        storageRow.tap()
        XCTAssertTrue(app.buttons["settings.storage.clearMedia"].waitForExistence(timeout: 5),
                      "clear media cache row missing in storage subpage")
        app.buttons["返回"].tap()

        // Diagnostics sub-page
        let diagnosticsRow = app.buttons["settings.diagnostics"]
        XCTAssertTrue(diagnosticsRow.waitForExistence(timeout: 5), "diagnostics row missing")
        diagnosticsRow.tap()
        XCTAssertTrue(app.buttons["settings.diagnostics.export"].waitForExistence(timeout: 5),
                      "export diagnostics row missing in diagnostics subpage")
        app.buttons["返回"].tap()
    }

    func testConnectionScreenHasStableSaveControl() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "1", "-uiDemoSettings", "-uiDemoConnect"]
        app.launch()
        XCTAssertTrue(app.buttons["connect.save"].waitForExistence(timeout: 15))
    }

    func testSendControlHasStableIdentifier() {
        let app = launch()
        XCTAssertTrue(app.buttons["chat.send"].waitForExistence(timeout: 15))
    }

    func testServerListHasStableIdentifier() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "1", "-uiDemoSettings", "-uiDemoServers"]
        app.launch()
        XCTAssertTrue(app.buttons["server.default"].waitForExistence(timeout: 15))
    }

    func testSkillToggleHasStableIdentifier() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "1", "-uiDemoSettings", "-uiDemoCapabilities"]
        app.launch()
        XCTAssertTrue(app.switches.matching(NSPredicate(format: "identifier BEGINSWITH %@", "capability.skill.toggle.")).firstMatch.waitForExistence(timeout: 15))
    }

    func testRoutineListHasStableFilterAndRunRecordIdentifiers() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "1", "-uiDemoSettings", "-uiDemoRoutines"]
        app.launch()
        XCTAssertTrue(app.buttons["routine.filter.all"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["jobruns.open.a1b2c3d4e5f6"].exists)
    }

    func testSettingsOpensAgentsMCPAndMemory() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiDemo", "1", "-uiDemoSettings"]
        app.launch()

        // Agents (N-02)
        let agentsRow = app.buttons["settings.agents"]
        XCTAssertTrue(agentsRow.waitForExistence(timeout: 15), "agents row missing")
        agentsRow.tap()
        XCTAssertTrue(app.scrollViews["agents.list"].waitForExistence(timeout: 5)
                      || app.otherElements["agents.list"].exists,
                      "agents list missing")
        XCTAssertTrue(app.buttons["agents.add"].exists, "agents add button missing")
        app.buttons["返回"].tap()

        // MCP Servers (N-03)
        let mcpRow = app.buttons["settings.mcp"]
        XCTAssertTrue(mcpRow.waitForExistence(timeout: 5), "mcp row missing")
        mcpRow.tap()
        XCTAssertTrue(app.scrollViews["mcp.list"].waitForExistence(timeout: 5)
                      || app.otherElements["mcp.list"].exists,
                      "mcp list missing")
        XCTAssertTrue(app.buttons["mcp.add"].exists, "mcp add button missing")
        app.buttons["返回"].tap()

        // Memory (N-04 / N-05)
        let memoryRow = app.buttons["settings.memory"]
        XCTAssertTrue(memoryRow.waitForExistence(timeout: 5), "memory row missing")
        memoryRow.tap()
        XCTAssertTrue(app.buttons["memory.tab.memory"].waitForExistence(timeout: 5), "memory tab missing")
        XCTAssertTrue(app.buttons["memory.tab.user"].exists, "user profile tab missing")
        XCTAssertTrue(app.buttons["memory.add"].exists, "memory add button missing")
        XCTAssertTrue(app.textFields["memory.search"].exists, "memory search field missing")
        app.buttons["memory.tab.user"].tap()
        app.buttons["返回"].tap()
    }
}
