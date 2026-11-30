import XCTest

/// The iPad sidebar shell, in full screen. Skips on iPhone, which has tabs instead.
final class SidebarTests: XCTestCase {
    @MainActor
    private func launch(route: String, then: String? = nil) throws -> XCUIApplication {
        // By device, not by looking for a tab bar: an iPhone hides its tab bar on the account page the picks push.
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPhone: tabs, no sidebar") }
        let app = XCUIApplication()
        app.launchEnvironment["FINLYNQ_FIXTURES"] = "1"
        app.launchEnvironment["FINLYNQ_ROUTE"] = route
        if let then { app.launchEnvironment["FINLYNQ_THEN"] = then }
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5))
        return app
    }

    /// Any element whose label contains `text`.
    @MainActor
    private func text(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Picking a second account in the sidebar shows that account, not the first one's page again. Chequing's newest
    /// row is "Visa payment", Savings' is "Bank interest" (the fixture server filters rows by account).
    @MainActor
    func testPickingAnotherAccountShowsIt() throws {
        let app = try launch(route: "accounts", then: "account:4100,account:4101")
        XCTAssertTrue(text(app, "Bank interest").waitForExistence(timeout: 15), "Savings' rows")
        XCTAssertTrue(app.navigationBars["Savings"].exists, "Savings' title")
        XCTAssertFalse(text(app, "Visa payment").exists, "none of Chequing's rows")
    }

    /// Accounts opens each account from its list, with that account's rows.
    @MainActor
    func testAccountsOpensEachAccount() throws {
        let app = try launch(route: "accounts")
        for (name, row, other) in [("Chequing", "Visa payment", "Bank interest"), ("Savings", "Bank interest", "Visa payment")] {
            let link = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            XCTAssertTrue(link.waitForExistence(timeout: 10), "\(name) on Accounts")
            link.tap()
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 10), "\(name)'s page")
            XCTAssertTrue(text(app, row).waitForExistence(timeout: 10), "\(name)'s rows")
            XCTAssertFalse(text(app, other).exists, "no other account's rows on \(name)")
            // On iPad the bar's first button is Hide Sidebar.
            app.navigationBars[name].buttons["BackButton"].tap()
        }
    }

    /// The sidebar opens each page.
    @MainActor
    func testSidebarOpensEachPage() throws {
        let app = try launch(route: "home")
        for (row, title) in [("Activity", "Activity"), ("Bills", "Bills"), ("Accounts", "Accounts"), ("Insights", "Insights"),
                             ("Home", "Home")] {
            let item = app.buttons[row].firstMatch.exists ? app.buttons[row].firstMatch : app.staticTexts[row].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "\(row) in the sidebar")
            item.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), "\(row) opens \(title)")
        }
    }
}
