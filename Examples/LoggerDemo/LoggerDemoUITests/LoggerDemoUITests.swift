import XCTest

// XCUIApplication is main-actor isolated; Xcode 16 needs the test class to say so.
@MainActor
final class LoggerDemoUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        app.launch()
        return app
    }

    private func tapLog(_ id: String, in app: XCUIApplication) {
        app.tabBars.buttons["Log"].tap()
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        var attempts = 0
        while !button.isHittable, attempts < 5 {
            app.swipeUp()
            attempts += 1
        }
        button.tap()
    }

    private func openViewer(_ app: XCUIApplication) {
        app.tabBars.buttons["Viewer"].tap()
        XCTAssertTrue(app.navigationBars["Logs"].waitForExistence(timeout: 5))
    }

    private func row(containing text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'logviewer.row' AND label CONTAINS %@", text))
            .firstMatch
    }

    func testLoggedRecordsAppearInTheViewer() {
        let app = launch()
        tapLog("log.info", in: app)
        tapLog("log.error", in: app)
        openViewer(app)
        XCTAssertTrue(row(containing: "User opened the dashboard", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(row(containing: "Unable to load profile", in: app).exists)
        XCTAssertTrue(row(containing: "Application launched", in: app).exists)
    }

    func testSensitiveAndPrivateValuesAreRedactedInFiles() {
        let app = launch()
        tapLog("log.signin", in: app)
        tapLog("log.url", in: app)
        openViewer(app)
        let signIn = row(containing: "Signed in", in: app)
        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
        XCTAssertTrue(signIn.label.contains("<redacted>"))
        XCTAssertFalse(signIn.label.contains("hunter2"))
        XCTAssertFalse(signIn.label.contains("ada@example.com"))
        XCTAssertFalse(signIn.label.contains("abc.def.ghi"))
        let search = row(containing: "Search request", in: app)
        XCTAssertTrue(search.exists)
        XCTAssertFalse(search.label.contains("private+words"))
    }

    func testSearchFiltersRecords() {
        let app = launch()
        tapLog("log.info", in: app)
        tapLog("log.warning", in: app)
        openViewer(app)
        XCTAssertTrue(row(containing: "Slow response", in: app).waitForExistence(timeout: 5))
        let field = app.searchFields.firstMatch
        if !field.exists { app.swipeDown() }
        field.tap()
        field.typeText("dashboard")
        XCTAssertTrue(row(containing: "User opened the dashboard", in: app).waitForExistence(timeout: 5))
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: row(containing: "Slow response", in: app))
        waitForExpectations(timeout: 5)
    }

    func testRuntimeLevelChangeAppliesWithoutRestart() {
        let app = launch()
        app.tabBars.buttons["Settings"].tap()
        let picker = app.segmentedControls["settings.level"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.buttons["Warning"].tap()
        tapLog("log.debug", in: app)
        tapLog("log.warning", in: app)
        openViewer(app)
        XCTAssertTrue(row(containing: "Slow response", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(row(containing: "Cache hit", in: app).exists)
    }

    func testExportProducesAShareableFile() {
        let app = launch()
        tapLog("log.burst", in: app)
        app.tabBars.buttons["Settings"].tap()
        let export = app.buttons["logs.export"]
        export.swipeUpIfNeeded(in: app)
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        export.tap()
        let share = app.buttons["logs.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        XCTAssertTrue(share.label.contains("Share"))
        XCTAssertTrue(share.label.contains("records"))
    }

    func testDeleteAllClearsStorage() {
        let app = launch()
        tapLog("log.info", in: app)
        app.tabBars.buttons["Settings"].tap()
        // LabeledContent is exposed as one element labelled "Log files, <n> files, <size>".
        let usage = app.staticTexts["storage.usage"]
        XCTAssertTrue(usage.waitForExistence(timeout: 5))
        XCTAssertFalse(usage.label.contains(", 0 files"))
        app.buttons["storage.deleteAll"].tap()
        let empty = NSPredicate(format: "label CONTAINS ', 0 files'")
        expectation(for: empty, evaluatedWith: usage)
        waitForExpectations(timeout: 5)
    }
}

extension XCUIElement {
    func swipeUpIfNeeded(in app: XCUIApplication) {
        var attempts = 0
        while !isHittable, attempts < 5 {
            app.swipeUp()
            attempts += 1
        }
    }
}
