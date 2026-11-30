import XCTest

/// Payee and tag suggestions in fixture mode, from Fixtures/payees.json and Fixtures/transactions-tags.json.
final class SuggestionTests: XCTestCase {
    @MainActor
    private func launch(route: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["FINLYNQ_FIXTURES"] = "1"
        app.launchEnvironment["FINLYNQ_ROUTE"] = route
        app.launch()
        return app
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A row whose label starts with `text`: a suggestion's label is its name followed by its details.
    @MainActor
    private func row(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    @MainActor
    func testPickingAPayeeFillsItsCategory() {
        let app = launch(route: "add")
        let payee = app.textFields["payee"]
        // The iPhone opens the Payee and note page from a chip; wider sheets show the field inline.
        let details = app.buttons["addDetails"]
        XCTAssertTrue(details.waitForExistence(timeout: 10) || payee.exists)
        if details.exists { details.tap() }
        XCTAssertTrue(payee.waitForExistence(timeout: 5))
        payee.tap()
        payee.typeText("Lob")
        let loblaws = row(app, "Loblaws,")
        XCTAssertTrue(loblaws.waitForExistence(timeout: 5), "Loblaws is suggested for Lob")
        XCTAssertTrue(row(app, "The Lobby Bar").exists, "a name containing the text is suggested too")
        attach(app, "payee-suggestions")
        loblaws.tap()
        XCTAssertEqual(payee.value as? String, "Loblaws")
        // Done goes back from the iPhone page to the sheet.
        let done = app.navigationBars.buttons["Done"]
        if done.exists { done.tap() }
        XCTAssertTrue(app.staticTexts["Groceries, as last time at Loblaws"].waitForExistence(timeout: 5))
        attach(app, "payee-picked")
    }

    @MainActor
    func testTagsSuggestAndFlagANearDuplicate() {
        let app = launch(route: "transaction:291947")
        let tags = app.textFields["Tags"]
        XCTAssertTrue(tags.waitForExistence(timeout: 10))
        tags.tap()
        XCTAssertTrue(row(app, "weekly").waitForExistence(timeout: 5), "the most used tag shows before typing")
        tags.typeText("Vacations,")
        XCTAssertTrue(app.buttons["Use vacation"].waitForExistence(timeout: 5), "a new tag close to an existing one is flagged")
        let chips = app.buttons.matching(NSPredicate(format: "label == %@", "Remove tag Vacations"))
        XCTAssertEqual(chips.count, 1, "a comma finishes the tag once")
        tags.typeText("we")
        XCTAssertTrue(row(app, "weekend").waitForExistence(timeout: 5))
        XCTAssertEqual(tags.value as? String, "we", "the finished tag leaves the field")
        attach(app, "tag-suggestions")
        row(app, "weekend").tap()
        XCTAssertTrue(app.buttons["Remove tag weekend"].waitForExistence(timeout: 5), "a picked suggestion becomes a chip")
        app.buttons["Use vacation"].tap()
        XCTAssertFalse(app.buttons["Use vacation"].exists)
    }
}
