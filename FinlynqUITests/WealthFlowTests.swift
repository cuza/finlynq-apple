import XCTest

/// Wealth in fixture mode: Accounts opens Investments, a holding opens with its position, and Debts opens the loan.
/// On iPad landscape the holding and the loan show beside their lists instead of being pushed; the checks hold either way.
final class WealthFlowTests: XCTestCase {
    @MainActor
    private func launch(route: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["FINLYNQ_FIXTURES"] = "1"
        app.launchEnvironment["FINLYNQ_ROUTE"] = route
        app.launch()
        return app
    }

    /// The first element whose label starts with `prefix`.
    @MainActor
    private func element(_ app: XCUIApplication, startingWith prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    @MainActor
    private func button(_ app: XCUIApplication, startingWith prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    @MainActor
    func testAccountsOpensInvestments() {
        let app = launch(route: "accounts")
        // iPhone and iPad portrait have the Investments card; iPad landscape lists the brokerage account under Investments.
        let card = button(app, startingWith: "Investments")
        let link = card.waitForExistence(timeout: 15) ? card : button(app, startingWith: "Brokerage")
        XCTAssertTrue(link.waitForExistence(timeout: 5), "Accounts links to Investments")
        link.tap()
        XCTAssertTrue(element(app, startingWith: "Market value").waitForExistence(timeout: 10), "Investments loads its total")
        XCTAssertTrue(button(app, startingWith: "VTI").waitForExistence(timeout: 5), "and lists the holdings")
    }

    @MainActor
    func testInvestmentsOpensAHolding() {
        let app = launch(route: "investments")
        let vti = button(app, startingWith: "VTI")
        XCTAssertTrue(vti.waitForExistence(timeout: 15), "Investments lists VTI")
        vti.tap()
        XCTAssertTrue(element(app, startingWith: "Your position").waitForExistence(timeout: 10), "the holding's position shows")
        XCTAssertTrue(element(app, startingWith: "Open lots").waitForExistence(timeout: 10), "with its lots")
        XCTAssertTrue(app.buttons["Buy"].exists && app.buttons["Sell"].exists)
    }

    @MainActor
    func testDebtsOpensTheLoan() {
        let app = launch(route: "debts")
        XCTAssertTrue(element(app, startingWith: "Total owed").waitForExistence(timeout: 15), "Debts loads")
        let loan = button(app, startingWith: "Car loan")
        if loan.waitForExistence(timeout: 5) { loan.tap() }
        XCTAssertTrue(element(app, startingWith: "Left to pay").waitForExistence(timeout: 10), "the loan page shows what is left")
        XCTAssertTrue(button(app, startingWith: "Record").waitForExistence(timeout: 10), "with Record payment")
    }
}
