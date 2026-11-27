import Foundation
import Testing
@testable import Finlynq

struct StatementModelTests {
    private let calendar = Calendar(identifier: .gregorian)
    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func trends() throws -> Trends {
        let json = """
        {"displayCurrency":"USD","timeseries":[],"income":[
          {"name":"Salary","group":"Income","categoryId":1,"total":200,"count":2,"periods":{"2026-10":100,"2026-11":100}}],
         "expenses":[
          {"name":"Rent","group":"Housing","categoryId":2,"total":100,"count":2,"periods":{"2026-10":50,"2026-11":50}},
          {"name":"Dining","group":"Food","categoryId":3,"total":30,"count":3,"periods":{"2026-09":5,"2026-10":10,"2026-11":15}},
          {"name":"Groceries","group":"Food","categoryId":4,"total":60,"count":4,"periods":{"2026-10":40,"2026-11":20}},
          {"name":"Transfer to Savings","group":"Savings","categoryId":5,"total":0,"count":6,"periods":{}}]}
        """
        return try JSONDecoder().decode(Trends.self, from: Data(json.utf8))
    }

    @Test func currentMonthIsMarkedPartial() {
        #expect(StatementModel.isPartial(month: day(2026, 11, 1), today: day(2026, 11, 9)))
        #expect(!StatementModel.isPartial(month: day(2026, 10, 1), today: day(2026, 11, 9)))
        #expect(!StatementModel.isPartial(month: day(2025, 11, 1), today: day(2026, 11, 9)))
    }

    @Test func monthsCoverTheRange() {
        #expect(StatementModel.months(from: day(2026, 1, 1), to: day(2026, 3, 9)) == ["2026-01", "2026-02", "2026-03"])
    }

    @Test func columnsGroupMonthsIntoQuarters() {
        let months = StatementModel.months(from: day(2026, 1, 1), to: day(2026, 11, 9))
        let quarters = StatementModel.columns(months, quarterly: true, today: day(2026, 11, 9))
        #expect(quarters.map(\.label) == ["Q1", "Q2", "Q3", "Q4"])
        #expect(quarters.map(\.isPartial) == [false, false, false, true])
        #expect(quarters[3].months == ["2026-10", "2026-11"])
        let monthly = StatementModel.columns(months, quarterly: false, today: day(2026, 11, 9))
        #expect(monthly.count == 11)
        #expect(monthly.last?.isPartial == true)
    }

    @Test func rowsGroupByCategoryGroupLargestFirst() throws {
        let months = ["2026-10", "2026-11"]
        let groups = StatementModel.rows(from: try trends().expenses, months: months)
        #expect(groups.map(\.name) == ["Housing", "Food"], "Food is 85 in range, Housing 100; the empty transfer group is left out")
        #expect(groups[1].lines.map(\.name) == ["Groceries", "Dining"])
        #expect(groups[1].total == 85, "September is outside the range")
        #expect(groups[1].lines[1].values == [10, 15])
    }

    @Test func savingsRateSkipsPartialAndEmptyMonths() {
        #expect(StatementModel.savingsRate(income: 100, expenses: 60) == 0.4)
        #expect(StatementModel.savingsRate(income: 0, expenses: 60) == nil)
    }

    @Test func usualComparesWithTheAverageOfEarlierMonths() {
        #expect(StatementModel.versusUsual(current: 118, previous: [100, 100, 100]) == 0.18)
        #expect(StatementModel.versusUsual(current: 50, previous: []) == nil)
        #expect(StatementModel.usualLabel(0.03) == "as usual")
        #expect(StatementModel.usualLabel(-0.06) == "6% under usual")
        #expect(StatementModel.usualLabel(0.18) == "18% over usual")
    }

    @Test func usualIsSixWholeMonthsBeforeScaledToThePartMonth() throws {
        // April and November itself are outside the six months before November; the empty August is left out.
        let periods: [String: Double] = [
            "2026-04": 9_000, "2026-05": 300, "2026-06": 300, "2026-08": 0, "2026-09": 300, "2026-10": 300, "2026-11": 99
        ]
        let share = StatementModel.monthShare(from: day(2026, 11, 1), through: day(2026, 11, 9))
        #expect(abs(share - 0.3) < 0.0001)
        let usual = try #require(StatementModel.usual(99, periods: periods, month: "2026-11", share: share))
        #expect(usual.month == 300)
        #expect(abs(usual.soFar - 90) < 0.0001)
        #expect(usual.change == 0.1)
        // A past month is compared whole, and a month not yet started has nothing to compare with.
        #expect(StatementModel.monthShare(from: day(2026, 10, 1), through: day(2026, 11, 9)) == 1)
        #expect(StatementModel.monthShare(from: day(2026, 12, 1), through: day(2026, 11, 9)) == 0)
        #expect(StatementModel.usual(5, periods: ["2026-11": 5], month: "2026-11", share: 1) == nil)
    }

    @Test func csvSignsExpensesAndGuardsFormulas() throws {
        let trends = try trends()
        let months = ["2026-10", "2026-11"]
        let columns = StatementModel.columns(months, quarterly: false, today: day(2026, 11, 9))
        let csv = StatementModel.csv(
            income: StatementModel.rows(from: trends.income, months: months),
            expenses: StatementModel.rows(from: trends.expenses, months: months), columns: columns
        )
        let lines = csv.split(separator: "\n")
        #expect(lines[0] == "Kind,Group,Category,2026-10,2026-11,Total")
        #expect(lines[1] == "Income,Income,Salary,100.00,100.00,200.00")
        #expect(lines[2] == "Expense,Housing,Rent,-50.00,-50.00,-100.00")
        #expect(CSV.text("=SUM(A1)") == "'=SUM(A1)")
        #expect(CSV.text("Food, drink") == "\"Food, drink\"")
    }
}
