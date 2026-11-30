import XCTest

/// The v3.7 flows end to end in fixture mode: budget rules and "only this amount", a growth goal, Not a subscription,
/// pending charges and merging payees. The fixture server answers every write with `{}` and never changes what it
/// returns, so after a save these tests check what the app shows next, not a changed list.
final class PlanFlowTests: XCTestCase {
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

    /// The first element of any kind whose label starts with `text`.
    @MainActor
    private func element(_ app: XCUIApplication, beginning text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    @MainActor
    private func button(_ app: XCUIApplication, beginning text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    /// Groceries follows three rules. Its budget sheet saves "only this amount", then its rules page adds a rule.
    @MainActor
    func testBudgetOnlyThisAmountAndANewRule() {
        let app = launch(route: "budget")
        let groceries = button(app, beginning: "Groceries")
        XCTAssertTrue(groceries.waitForExistence(timeout: 10))
        groceries.tap()
        let edit = app.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "the category page shows its budget")
        edit.tap()
        let only = app.switches["Use only this amount"]
        XCTAssertTrue(only.waitForExistence(timeout: 10), "the budget sheet offers only this amount on a rule month")
        only.switches.firstMatch.tap()
        let amount = app.textFields["Amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap()
        amount.typeText("28000")
        attach(app, "budget-only-this-amount")
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(only.waitForNonExistence(timeout: 10), "Save closes the sheet")
        // The fixture month still has Groceries on its rules; Dining is the line set to only this amount there.
        XCTAssertTrue(element(app, beginning: "Budget rules").waitForExistence(timeout: 10))

        button(app, beginning: "Budget rules").tap()
        let add = app.buttons["Add rule"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the rules page opens")
        XCTAssertTrue(element(app, beginning: "₹30,000 a month").exists, "and lists the line's rules")
        add.tap()
        XCTAssertTrue(app.navigationBars["New rule"].waitForExistence(timeout: 5), "Add rule opens the rule editor")
        let ruleAmount = app.textFields.firstMatch
        ruleAmount.tap()
        ruleAmount.typeText("1500")
        attach(app, "budget-new-rule")
        app.navigationBars["New rule"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["New rule"].waitForNonExistence(timeout: 10), "Save closes the editor")
        XCTAssertTrue(add.waitForExistence(timeout: 5), "back on the rules page")
        XCTAssertTrue(element(app, beginning: "₹30,000 a month").waitForExistence(timeout: 10), "which lists the rules again")
    }

    /// A line set to only this amount shows the pin marker on the budget list.
    @MainActor
    func testOnlyThisAmountShowsThePin() {
        let app = launch(route: "budget")
        let pin = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Only this amount this month"))
            .firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 10), "Dining, set to only this amount, shows the pin")
    }

    /// A new growth goal: Grow by an amount from a start date on a linked account. The fixture goal of the same name
    /// shows its growth since its start date.
    @MainActor
    func testGrowthGoal() {
        let app = launch(route: "goals")
        let newGoal = app.buttons["New goal"]
        XCTAssertTrue(newGoal.waitForExistence(timeout: 10))
        newGoal.tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Grow investments")
        app.buttons["Grow by an amount"].tap()
        let target = app.textFields["Target amount"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
        target.typeText("20000")
        XCTAssertTrue(app.staticTexts["Start date"].waitForExistence(timeout: 5), "growth asks for a start date")
        // The compact date picker opens a calendar; November 1 is before the fixtures' today.
        app.datePickers.firstMatch.buttons.firstMatch.tap()
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "November 1")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        app.navigationBars["New goal"].tap()
        XCTAssertEqual(app.datePickers.firstMatch.buttons.firstMatch.value as? String, "Nov 1, 2026", "the start date is November 1")
        let brokerage = app.switches["Brokerage"]
        if !brokerage.isHittable { app.swipeUp() }
        brokerage.switches.firstMatch.tap()
        attach(app, "growth-goal-editor")
        app.navigationBars["New goal"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["New goal"].waitForNonExistence(timeout: 10), "Save closes the editor")

        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Grow investments")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let growth = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Growth since Jun 1")).firstMatch
        XCTAssertTrue(growth.waitForExistence(timeout: 10), "the goal page charts growth since the start date")
        attach(app, "growth-goal")
    }

    /// Not a subscription: the row turns into Undo, Undo brings the suggestion back, and the marked list offers
    /// Suggest again.
    @MainActor
    func testNotASubscription() throws {
        let app = launch(route: "bills")
        let dismiss = button(app, beginning: "Not a subscription: ")
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10))
        let payee = String(dismiss.label.dropFirst("Not a subscription: ".count))
        let track = app.buttons["Track \(payee)"]
        XCTAssertTrue(track.exists)
        dismiss.tap()
        let undo = app.buttons["Undo, suggest \(payee) again"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "the suggestion leaves for an Undo row")
        XCTAssertFalse(track.exists)
        attach(app, "not-a-subscription-undo")
        undo.tap()
        XCTAssertTrue(track.waitForExistence(timeout: 5), "Undo brings the suggestion back")

        app.buttons["Not a subscription: \(payee)"].tap()
        let marked = button(app, beginning: "Marked not a subscription")
        XCTAssertTrue(marked.waitForExistence(timeout: 5))
        if !marked.isHittable { app.swipeUp() }
        marked.tap()
        XCTAssertTrue(app.navigationBars["Not a subscription"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts[payee].waitForExistence(timeout: 5), "the marked list shows the payee")
        XCTAssertTrue(app.buttons["Suggest again"].firstMatch.exists, "with Suggest again")
        attach(app, "not-a-subscription-list")
    }

    /// The account's pending card charges are a group above its posted transactions.
    @MainActor
    func testAccountShowsPendingFirst() {
        let app = launch(route: "account:4100")
        let header = app.staticTexts["Pending \u{00B7} not in the balance"]
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        let charge = element(app, beginning: "Tim Hortons")
        XCTAssertTrue(charge.exists, "the pending charges are listed")
        // Posted rows are buttons labelled "Payee, Category · Chequing, ...".
        let posted = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", " \u{00B7} Chequing")).firstMatch
        XCTAssertTrue(posted.waitForExistence(timeout: 5))
        XCTAssertLessThan(charge.frame.maxY, posted.frame.minY, "the pending group sits above the posted rows")
        attach(app, "account-pending")
    }

    /// Settings > Payees & tags: merging a group of likely duplicates confirms what changed.
    @MainActor
    func testMergePayees() {
        let app = launch(route: "settings")
        let row = button(app, beginning: "Payees & tags")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let merge = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label != %@", "Merge ", "Merge")).firstMatch
        XCTAssertTrue(merge.waitForExistence(timeout: 10), "likely duplicates show with Merge")
        merge.tap()
        let save = button(app, beginning: "Merge into ")
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        attach(app, "merge-sheet")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10), "the merge sheet closes")
        let notice = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Updated ")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 5), "a notice confirms the merge")
        attach(app, "merge-done")
    }
}
