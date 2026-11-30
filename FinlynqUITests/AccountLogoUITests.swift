import XCTest

/// Edit account's Logo section in fixture mode: Chequing has a logo, and Remove logo takes it away.
final class AccountLogoUITests: XCTestCase {
    @MainActor
    func testEditAccountShowsTheLogoSectionAndRemovesTheLogo() {
        let app = XCUIApplication()
        app.launchEnvironment["FINLYNQ_FIXTURES"] = "1"
        app.launchEnvironment["FINLYNQ_ROUTE"] = "account:4100"
        app.launch()

        let edit = app.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 15), "the account page loads")
        edit.tap()

        XCTAssertTrue(app.staticTexts["Shown instead of the letter"].waitForExistence(timeout: 5), "the Logo section shows")
        XCTAssertTrue(app.buttons["Get logo"].exists)
        XCTAssertTrue(app.buttons["Choose photo"].exists)
        let remove = app.buttons["Remove logo"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "Chequing has a logo in the fixtures")
        remove.tap()

        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: remove)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(app.buttons["Choose photo"].exists, "uploading stays available")
    }
}
