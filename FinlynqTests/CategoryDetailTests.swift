import Foundation
import Testing
@testable import Finlynq

/// A category's month: which line and months it reads, what is left with money carried in, and the Mac page's texts.
struct CategoryDetailTests {
    private let calendar = Calendar(identifier: .gregorian)
    private var november: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))! }
    /// After November, so the whole month counts against the usual one.
    private var december: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 15))! }

    /// Groceries in November: $400 budgeted, $30 carried in, $300 spent. `line` replaces the budget line's JSON.
    private func data(line: String? = nil) throws -> CategoryDetailModel.Data {
        let groceries = line ?? """
        {"key":"c:8486","name":"Groceries","budgeted":400,"actual":300,"left":130,"carriedIn":30,"rollover":true,\
        "status":"ok","categoryId":8486,"average3":320}
        """
        let budget = try JSONDecoder().decode(BudgetMonth.self, from: Data("""
        {"month":"2026-11","currency":"USD","income":[],"debt":[],"summary":{"plannedIncome":0,"receivedIncome":0,\
        "plannedSpending":400,"spent":300,"plannedDebt":0,"paidDebt":0,"leftToPlan":0,"netCashFlow":0},"spending":[
          {"key":"g:Food","name":"Food","budgeted":400,"actual":300,"left":130,"status":"ok","lines":[\(groceries)]}]}
        """.utf8))
        // 2025-11 is last year's November, outside the 12 months. May has no spending.
        let trends = try JSONDecoder().decode(Trends.self, from: Data("""
        {"displayCurrency":"USD","timeseries":[],"income":[],"expenses":[{"name":"Groceries","group":"Food","categoryId":8486,\
        "total":1610,"count":40,"periods":{"2025-11":310,"2026-05":0,"2026-06":200,"2026-07":300,"2026-08":400,\
        "2026-10":100,"2026-11":300}}]}
        """.utf8))
        return CategoryDetailModel.Data(budget: budget, trends: trends, transactions: [], rules: nil)
    }

    @Test func theLoadsAskForTwelveMonthsEndingWithThisOne() {
        let months = CategoryDetailModel.months(november)
        #expect(months.count == 12 && months.first == "2025-12" && months.last == "2026-11")
        let range = CategoryDetailModel.range(november)
        #expect(range.start == "2025-12-01" && range.end == "2026-11-30")
        #expect(CategoryDetailModel.transactionQuery(categoryId: 8486, month: november)
            == TransactionQuery(categoryId: 8486, startDate: "2025-12-01", endDate: "2026-11-30", limit: 500))
    }

    @Test func figuresCountTheMoneyCarriedIn() throws {
        let figures = CategoryDetailModel.figures(try data(), categoryId: 8486, group: "Food", month: november, today: december)
        #expect(figures.spent == 300 && figures.budgeted == 400 && figures.available == 430 && figures.left == 130)
        #expect(figures.hasBudget && figures.group == "Food")
        // The 12 months without the empty one, and last November apart from them.
        #expect(figures.byMonth == ["2026-06": 200, "2026-07": 300, "2026-08": 400, "2026-10": 100, "2026-11": 300])
        #expect(figures.lastYear == 310)
        // The usual month averages the months before with spending: (200 + 300 + 400 + 100) / 4.
        #expect(figures.usual?.month == 250 && figures.usual?.change == 0.2)
    }

    @Test func aLineFoundByItsKeyOrNotBudgetedAtAll() throws {
        let byKey = try data(line: """
        {"key":"c:8486","name":"Groceries","budgeted":null,"actual":300,"left":null,"status":"ok"}
        """)
        let figures = CategoryDetailModel.figures(byKey, categoryId: 8486, group: nil, month: november, today: december)
        #expect(figures.line != nil && !figures.hasBudget && figures.budgeted == 0 && figures.group == "Food")
        // Not in the budget: spending comes from the trends, and all of it reads as over.
        let other = try data(line: """
        {"key":"c:1","name":"Dining","budgeted":100,"actual":50,"left":50,"status":"ok","categoryId":1}
        """)
        let missing = CategoryDetailModel.figures(other, categoryId: 8486, group: nil, month: november, today: december)
        #expect(missing.line == nil && missing.spent == 300 && missing.left == -300 && missing.group.isEmpty)
    }

    @Test func theMacTableListsTheMonthAndTotalsOneCurrency() throws {
        func row(_ id: Int, _ date: String, _ amount: Double, _ currency: String = "USD") throws -> Transaction {
            let json = #"{"id":\#(id),"date":"\#(date)","currency":"\#(currency)","amount":\#(amount)}"#
            return try JSONDecoder().decode(Transaction.self, from: Data(json.utf8))
        }
        let rows = [try row(1, "2026-11-03", -120), try row(2, "2026-10-28", -80), try row(3, "2026-11-20", 20)]
        let november = CategoryDetailModel.monthRows(rows, month: "2026-11")
        #expect(november.map(\.id) == [1, 3])
        #expect(CategoryDetailModel.total(november)?.amount == -100 && CategoryDetailModel.total(november)?.currency == "USD")
        #expect(CategoryDetailModel.total(november + [try row(4, "2026-11-04", -5, "EUR")]) == nil)
        #expect(CategoryDetailModel.total([]) == nil)
    }

    @Test func theMacBudgetDetailSaysWhereTheBudgetComesFrom() throws {
        func figures(budgeted: String, plan: String = "null") throws -> CategoryDetailModel.Figures {
            let line = """
            {"key":"c:8486","name":"Groceries","budgeted":\(budgeted),"actual":0,"left":null,"status":"ok","categoryId":8486,\
            "plan":\(plan)}
            """
            return CategoryDetailModel.figures(try data(line: line), categoryId: 8486, group: nil, month: november, today: december)
        }
        let usd = { (value: Double) in value.wholeMoney("USD") }
        #expect(CategoryDetailModel.budgetDetail(try figures(budgeted: "400"), currency: "USD") == "a month")
        #expect(CategoryDetailModel.budgetDetail(try figures(budgeted: "null"), currency: "USD") == "Set one from the Budget button")
        let adjusted = #"{"ruleCount":1,"fromRules":412,"adjustment":20,"override":false,"open":true}"#
        #expect(CategoryDetailModel.budgetDetail(try figures(budgeted: "432", plan: adjusted), currency: "USD")
            == "\(usd(412)) from a rule, +\(usd(20)) this month")
        let twoRules = #"{"ruleCount":2,"fromRules":500,"adjustment":-12,"override":false,"open":true}"#
        #expect(CategoryDetailModel.budgetDetail(try figures(budgeted: "488", plan: twoRules), currency: "USD")
            == "\(usd(500)) from rules, \(usd(-12)) this month")
        let only = #"{"ruleCount":1,"fromRules":412,"adjustment":0,"override":true,"open":true}"#
        #expect(CategoryDetailModel.budgetDetail(try figures(budgeted: "300", plan: only), currency: "USD")
            == "Only this amount this month")
        // A month that has ended is a plain budget, whatever its rules were.
        let closed = #"{"ruleCount":1,"fromRules":null,"adjustment":0,"override":false,"open":false}"#
        #expect(CategoryDetailModel.budgetDetail(try figures(budgeted: "300", plan: closed), currency: "USD") == "a month")
    }

    @Test func theAverageIsOfferedOnlyWhenItDiffersFromTheBudget() throws {
        func offer(budgeted: String, average: String) throws -> Double? {
            let line = """
            {"key":"c:8486","name":"Groceries","budgeted":\(budgeted),"actual":0,"left":null,"status":"ok","average3":\(average)}
            """
            let data = try data(line: line)
            return CategoryDetailModel.averageToOffer(CategoryDetailModel.figures(data, categoryId: 8486, group: nil, month: november,
                                                                                today: december))
        }
        #expect(try offer(budgeted: "400", average: "320") == 320)
        #expect(try offer(budgeted: "400", average: "400.4") == nil)
        #expect(try offer(budgeted: "null", average: "0") == nil)
        #expect(try offer(budgeted: "null", average: "null") == nil)
    }

    /// "Use 3-month average" offers the average of the three months before this one, as the category's chart draws them.
    @Test func theOfferedAverageIsTheThreeMonthsBefore() async throws {
        let api = APIClient(baseURL: URL(string: "https://fixtures.invalid")!, fixtures: FixtureServer(set: "1"))
        let budget = try await api.budgetMonth("2026-11")
        let trends = try await api.trends(from: "2025-12-01", to: "2026-11-30")
        let groceries = try #require(budget.spending.flatMap(\.lines).first { $0.categoryId == 8486 })
        let periods = try #require(trends.expenses.first { $0.categoryId == 8486 }).periods
        let average = ["2026-08", "2026-09", "2026-10"].reduce(0) { $0 + (periods[$1] ?? 0) } / 3
        #expect(abs((groceries.average3 ?? 0) - average) < 0.01)
        #expect(groceries.average3 != groceries.actual, "not this month's spending")
    }
}
