import XCTest

/// Activity flows in fixture mode: approving a review row and splitting a transaction.
final class ActivityFlowTests: XCTestCase {
    @MainActor
    private func launch(route: String, fixtures: String = "1") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["FINLYNQ_FIXTURES"] = fixtures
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

    /// The split rows' amount fields, top to bottom.
    @MainActor
    private func amounts(_ app: XCUIApplication) -> XCUIElementQuery {
        app.textFields.matching(NSPredicate(format: "placeholderValue == %@ OR label == %@", "Amount", "Amount"))
    }

    /// Replaces a field's text: a number field takes its value when the focus leaves it. The tap lands at the right
    /// edge, after the right-aligned digits, so the deletes clear them.
    @MainActor
    private func replace(_ field: XCUIElement, with text: String) {
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        let current = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2) + text)
    }

    /// Pai Northern (-38.26, Dining) split in two: the badge follows the parts, Save split takes a balanced split,
    /// and once saved the card offers Remove splits.
    @MainActor
    func testSplittingATransaction() {
        let app = launch(route: "transaction:291947")
        let add = app.buttons["Add split"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        XCTAssertTrue(app.staticTexts["Balanced"].waitForExistence(timeout: 5), "the first part is the whole amount")
        add.tap()
        let parts = amounts(app)
        XCTAssertEqual(parts.count, 2)
        replace(parts.element(boundBy: 1), with: "8.26")
        replace(parts.element(boundBy: 0), with: "30")
        // Leaving the field commits the number.
        app.textFields["Add a note"].tap()
        XCTAssertTrue(app.staticTexts["Balanced"].waitForExistence(timeout: 5), "30 + 8.26 is the whole 38.26")
        XCTAssertTrue(app.staticTexts["Split"].exists, "the category row says the row is split")
        attach(app, "split-balanced")
        let save = app.buttons["Save split"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.buttons["Remove splits"].waitForExistence(timeout: 5), "saved: nothing left to save")
        let write = app.staticTexts["fixtureLastWrite"]
        XCTAssertTrue(write.waitForExistence(timeout: 5))
        XCTAssertTrue(write.label.contains("POST /api/transactions/splits"), write.label)
        XCTAssertTrue(write.label.contains("-8.26"), "the parts carry the expense's sign")
    }

    /// An unbalanced split can't be saved and says how much is left.
    @MainActor
    func testAnUnbalancedSplitWaits() {
        let app = launch(route: "transaction:291947")
        let add = app.buttons["Add split"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        replace(amounts(app).element(boundBy: 0), with: "30")
        app.textFields["Add a note"].tap()
        let left = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", " left")).firstMatch
        XCTAssertTrue(left.waitForExistence(timeout: 5))
        XCTAssertTrue(left.label.contains("8.26"), left.label)
        XCTAssertFalse(app.buttons["Save split"].isEnabled)
    }

    /// Review opens on AMZN Mktp CA, which may copy an existing transaction: Approve waits for Keep separate, then
    /// books the bank row in its suggested category (Shopping) and moves on to the next row.
    @MainActor
    func testApprovingAReviewRow() {
        let app = launch(route: "review")
        let approve = app.buttons["Approve"]
        XCTAssertTrue(approve.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["AMZN Mktp CA"].exists, "the newest bank row comes first")
        XCTAssertFalse(approve.isEnabled, "a possible copy needs Link or Keep separate first")
        app.buttons["Keep separate"].tap()
        XCTAssertTrue(approve.isEnabled)
        approve.tap()
        XCTAssertTrue(app.staticTexts["Presto"].waitForExistence(timeout: 5), "the next row shows")
        attach(app, "review-approved")
        let write = app.staticTexts["fixtureLastWrite"]
        XCTAssertTrue(write.waitForExistence(timeout: 5))
        XCTAssertTrue(write.label.contains("POST /api/bank-transactions/bk-01/approve"), write.label)
        XCTAssertTrue(write.label.contains("8492"), "booked in the suggested category")
    }
}
