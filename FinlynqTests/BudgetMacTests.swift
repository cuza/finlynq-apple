import Foundation
import Testing
@testable import Finlynq

/// The budget page's figures with carried-in money, the Mac table's rows and keys, and what an inline edit sends.
struct BudgetMacTests {
    private let calendar = Calendar(identifier: .gregorian)

    /// November 2026: Food has Dining (rollover, $45 carried in), Snacks (overspent last month, -$50 carried in),
    /// Gifts (no budget, spent) and Treats (nothing); Fun has only an empty line.
    private func month(foodBudgeted: String = "null", foodAverage: String = "null") throws -> BudgetMonth {
        try JSONDecoder().decode(BudgetMonth.self, from: Data("""
        {"month":"2026-11","currency":"USD","income":[],"debt":[],"summary":{"plannedIncome":0,"receivedIncome":0,\
        "plannedSpending":600,"spent":630,"plannedDebt":0,"paidDebt":0,"leftToPlan":0,"netCashFlow":0},"spending":[
          {"key":"g:Food","name":"Food","budgeted":\(foodBudgeted),"actual":630,"left":null,"carriedIn":-5,"status":"over",\
        "average3":\(foodAverage),"lines":[
            {"key":"c:1","name":"Dining","budgeted":400,"actual":300,"left":145,"carriedIn":45,"rollover":true,"status":"ok",\
        "categoryId":1,"average3":320},
            {"key":"c:2","name":"Snacks","budgeted":200,"actual":180,"left":-30,"carriedIn":-50,"rollover":true,"status":"over",\
        "average3":150},
            {"key":"c:3","name":"Gifts","budgeted":null,"actual":150,"left":null,"status":"ok"},
            {"key":"c:4","name":"Treats","budgeted":null,"actual":0,"left":null,"status":"ok"}]},
          {"key":"g:Fun","name":"Fun","budgeted":null,"actual":0,"left":null,"status":"ok","lines":[
            {"key":"c:5","name":"Games","budgeted":null,"actual":0,"left":null,"status":"ok"}]}]}
        """.utf8))
    }

    @Test func linesCountTheMoneyCarriedIn() throws {
        let lines = try month().spending[0].lines
        // Dining: $400 + $45 carried in, $300 spent, $145 left.
        #expect(BudgetModel.barBudget(lines[0]) == 445 && lines[0].remaining == 145)
        // Snacks overspent last month: $200 - $50 = $150 to spend, so $180 is over.
        #expect(BudgetModel.barBudget(lines[1]) == 150)
        #expect(BudgetModel.lineStatus(spent: lines[1].actual, budget: BudgetModel.barBudget(lines[1])) == .over)
        // A line without a budget has no bar to fill.
        #expect(BudgetModel.barBudget(lines[2]) == 0)
        // Left to spend counts the groups' carried-in money: 600 - 5 - 630.
        #expect(try month().spendingTotal.remaining == -35)
    }

    @Test func theMacTableListsLinesWithABudgetCarryOrSpending() throws {
        let budget = try month()
        let groups = BudgetModel.shownGroups(budget)
        #expect(groups.map(\.name) == ["Food"])
        #expect(groups[0].lines.filter(BudgetModel.isShown).map(\.name) == ["Dining", "Snacks", "Gifts"])
        #expect(BudgetModel.showsCarried(budget))
        // Without a group figure from the server, the group adds up its lines.
        #expect(BudgetModel.budgeted(groups[0]) == 600 && BudgetModel.average(groups[0]) == 470)
        let sent = try BudgetModel.shownGroups(month(foodBudgeted: "650", foodAverage: "500"))[0]
        #expect(BudgetModel.budgeted(sent) == 650 && BudgetModel.average(sent) == 500)
    }

    @Test func carriedInUnderFiftyCentsHidesTheColumn() throws {
        let json = """
        {"month":"2026-11","currency":"USD","income":[],"debt":[],"summary":{"plannedIncome":0,"receivedIncome":0,\
        "plannedSpending":400,"spent":0,"plannedDebt":0,"paidDebt":0,"leftToPlan":0,"netCashFlow":0},"spending":[
          {"key":"g:Food","name":"Food","budgeted":400,"actual":0,"left":null,"status":"ok","lines":[
            {"key":"c:1","name":"Dining","budgeted":400,"actual":0,"left":null,"carriedIn":0.3,"status":"ok"}]}]}
        """
        #expect(!BudgetModel.showsCarried(try JSONDecoder().decode(BudgetMonth.self, from: Data(json.utf8))))
    }

    @Test func arrowKeysStepThroughTheLinesAndStopAtTheEnds() {
        let keys = ["c:1", "c:2", "c:3"]
        #expect(BudgetModel.nextKey(keys, from: nil, upward: false) == "c:1")
        #expect(BudgetModel.nextKey(keys, from: "c:1", upward: false) == "c:2")
        #expect(BudgetModel.nextKey(keys, from: "c:3", upward: false) == "c:3")
        #expect(BudgetModel.nextKey(keys, from: "c:1", upward: true) == "c:1")
        #expect(BudgetModel.nextKey(keys, from: "c:3", upward: true) == "c:2")
        // A selection the table no longer lists starts again at the top.
        #expect(BudgetModel.nextKey(keys, from: "c:9", upward: true) == "c:1")
        #expect(BudgetModel.nextKey([], from: "c:1", upward: false) == nil)
    }

    @Test func returnInABudgetCellSendsOnlyAChange() {
        #expect(BudgetModel.cellEdit("300", budgeted: 250) == .save(300))
        #expect(BudgetModel.cellEdit("  300 ", budgeted: nil) == .save(300))
        #expect(BudgetModel.cellEdit("250", budgeted: 250) == .keep)
        // An empty field clears the budget, or does nothing on a line without one.
        #expect(BudgetModel.cellEdit("", budgeted: 250) == .save(nil))
        #expect(BudgetModel.cellEdit("  ", budgeted: nil) == .keep)
        // A typo never clears or rewrites the budget: the field goes back to the saved amount.
        #expect(BudgetModel.cellEdit("abc", budgeted: 250) == .reset)
    }

    @Test func aSaveFindsTheCategoryFromTheKeyWhenTheIdIsMissing() throws {
        let lines = try month().spending[0].lines
        #expect(BudgetModel.categoryId(lines[0]) == 1 && BudgetModel.categoryId(lines[1]) == 2)
        let group = try JSONDecoder().decode(BudgetMonth.Line.self, from: Data(#"""
        {"key":"g:Food","name":"Food","budgeted":null,"actual":0,"left":null,"status":"ok"}
        """#.utf8))
        #expect(BudgetModel.categoryId(group) == nil)
    }

    @Test func fillFromAveragePreviewsThenApplies() throws {
        let preview = try BillsModelTests.json(BudgetModel.fillRequest(month: "2026-11", preview: true))
        #expect(preview["months"] as? [String] == ["2026-11"] && preview["overwrite"] as? Bool == true)
        #expect(preview["preview"] as? Bool == true)
        let source = preview["source"] as? [String: Any]
        #expect(source?["kind"] as? String == "average" && source?["months"] as? Int == 3)
        #expect(try BillsModelTests.json(BudgetModel.fillRequest(month: "2026-11", preview: false))["preview"] as? Bool == false)
    }

    @Test func perDayTextCountsTodayAndNeverGoesNegative() {
        let today = calendar.date(from: DateComponents(year: 2026, month: 11, day: 9))!
        let november = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        #expect(BudgetModel.perDayText(left: 2200, today: today, month: november, currency: "USD")
            == "22 days \u{00B7} \(100.0.wholeMoney("USD"))/day")
        #expect(BudgetModel.perDayText(left: -50, today: today, month: november, currency: "USD")
            == "22 days \u{00B7} \(0.0.wholeMoney("USD"))/day")
        let lastDay = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30))!
        #expect(BudgetModel.perDayText(left: 40, today: lastDay, month: november, currency: "USD")?.hasPrefix("1 day \u{00B7}") == true)
    }

    @Test func thePopoverAddsCarriedInMoneyToTheRules() throws {
        let line = try JSONDecoder().decode(BudgetMonth.Line.self, from: Data(#"""
        {"key":"c:1","name":"Dining","budgeted":432,"actual":0,"left":null,"carriedIn":-50,"rollover":true,"status":"ok",\#
        "plan":{"ruleCount":1,"fromRules":412,"adjustment":20,"override":false,"open":true}}
        """#.utf8))
        var draft = BudgetLineDraft(line: line)
        #expect(draft.total == 432 && draft.available == 382)
        draft.adjustment = "-12"
        #expect(draft.total == 400 && draft.available == 350)
        draft.adjustment = "x"
        #expect(draft.total == nil && draft.available == -50)
    }
}
