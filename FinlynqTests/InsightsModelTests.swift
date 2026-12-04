import Foundation
import Testing
@testable import Finlynq

/// Insights' "Where it went", the period bounds, the 12-month totals and the saved share, on November 9, 2026.
struct InsightsModelTests {
    private let calendar = Calendar(identifier: .gregorian)
    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func model(_ period: InsightsView.Period, custom: (Date, Date)? = nil) -> InsightsModel {
        InsightsModel(period: period, today: day(2026, 11, 9), customStart: custom?.0 ?? day(2026, 9, 1),
                      customEnd: custom?.1 ?? day(2026, 11, 9))
    }

    /// Six November categories (500, 300, 200, 100, 50, 25) and one rounding crumb; Rent also spent 100 a month from
    /// March to October, and income and spending by month across the year change.
    private func trends(extra: String = "") throws -> Trends {
        let rent = (3...10).map { #""2026-\#(String(format: "%02d", $0))":100"# }.joined(separator: ",")
        let json = """
        {"displayCurrency":"USD",
         "timeseries":[{"period":"2025-12","income":1000,"expenses":2000},{"period":"2026-10","income":4000,"expenses":3000},
                       {"period":"2026-11","income":2000,"expenses":1000}],
         "income":[{"name":"Interest","categoryId":20,"total":50,"count":1,"periods":{}},
                   {"name":"Salary","categoryId":21,"total":6000,"count":2,"periods":{}}],
         "expenses":[
          {"name":"Rent","categoryId":1,"total":1300,"count":9,"periods":{\(rent),"2026-11":500}},
          {"name":"Food","categoryId":2,"total":300,"count":3,"periods":{"2026-11":300}},
          {"name":"Fuel","categoryId":3,"total":200,"count":2,"periods":{"2026-11":200}},
          {"name":"Gym","categoryId":4,"total":100,"count":1,"periods":{"2026-11":100}},
          {"name":"Books","categoryId":5,"total":50,"count":1,"periods":{"2026-11":50}},
          {"name":"Gifts","categoryId":6,"total":25,"count":1,"periods":{"2026-11":25}},
          {"name":"Fees","categoryId":7,"total":0.001,"count":1,"periods":{"2026-11":0.001}}\(extra)]}
        """
        return try JSONDecoder().decode(Trends.self, from: Data(json.utf8))
    }

    private func empty() throws -> Trends {
        try JSONDecoder().decode(Trends.self, from: Data(#"{"displayCurrency":"USD","timeseries":[],"income":[],"expenses":[]}"#.utf8))
    }

    @Test func theMonthShowsTheFourLargestThenTheRest() throws {
        let (rows, total) = model(.month).spends(year: try trends(), custom: nil)
        #expect(rows.map(\.name) == ["Rent", "Food", "Fuel", "Gym", "2 more"])
        #expect(rows.map(\.amount) == [500, 300, 200, 100, 75])
        #expect(total == 1175, "the crumb under half a cent is left out")
        #expect(rows.last?.categoryId == nil)
        #expect(rows.last?.change == nil)
    }

    @Test func theRunningMonthComparesWithTheSameShareOfAUsualMonth() throws {
        let rows = model(.month).spends(year: try trends(), custom: nil).rows
        // 500 so far against 100 * 9/30 = 30 so far in a usual month.
        let expected = StatementModel.versusUsual(current: 500, previous: [100 * 9 / 30])
        #expect(rows[0].change == expected)
        #expect(rows[1].change == nil, "no earlier month to compare with")
    }

    @Test func threeMonthsAveragesAgainstTheSixMonthsBefore() throws {
        let rows = model(.threeMonths).spends(year: try trends(), custom: nil).rows
        #expect(rows[0].name == "Rent")
        #expect(rows[0].amount == 700, "September, October and November")
        #expect(rows[0].change == StatementModel.versusUsual(current: 700.0 / 3, previous: [100, 100, 100, 100, 100, 100]))
    }

    @Test func aCustomRangeUsesItsOwnTrends() throws {
        let custom = try trends(extra: #",{"name":"Travel","categoryId":9,"total":9000,"count":1,"periods":{"2026-06":9000}}"#)
        let range = model(.custom, custom: (day(2026, 6, 1), day(2026, 6, 30)))
        let (rows, total) = range.spends(year: try trends(), custom: custom)
        #expect(rows.map(\.name) == ["Travel", "Rent"])
        #expect(total == 9100)
        #expect(range.periodBounds == ("2026-06-01", "2026-06-30"))
    }

    @Test func boundsAndRoutesFollowThePeriod() throws {
        #expect(model(.month).periodBounds == ("2026-11-01", "2026-11-09"))
        #expect(model(.threeMonths).periodBounds == ("2026-09-01", "2026-11-09"))
        #expect(model(.year).periodBounds == ("2026-01-01", "2026-11-09"))
        let rows = model(.threeMonths).spends(year: try trends(), custom: nil).rows
        #expect(model(.threeMonths).route(rows[0]) == .categorySpending(1, start: "2026-09-01", end: "2026-11-09"))
        #expect(model(.threeMonths).route(rows[4]) == .statement, "the N more row opens the statement")
        #expect(model(.month).lastYear.first == "2025-12")
        #expect(model(.month).lastYear.count == 12)
    }

    @Test func savedThisYearCountsOnlyThisCalendarYear() throws {
        // 2026: 6,000 in, 4,000 out. December 2025's overspend is last year's.
        let saved = try #require(model(.month).savedThisYear(try trends()))
        #expect(abs(saved - 1.0 / 3) < 0.0001)
        let none = try empty()
        #expect(model(.month).savedThisYear(none) == nil, "no income, no rate")
    }

    @Test func twelveMonthTotalsAndIncomeSources() throws {
        let year = try trends()
        let totals = InsightsModel.totals(year, months: model(.month).lastYear)
        #expect(totals.income == 7000)
        #expect(totals.spending == 6000)
        #expect(InsightsModel.totals(year, months: ["2026-11"]) == (2000, 1000))
        #expect(InsightsModel.incomeSources(year) == "Salary and interest")
        let none = try empty()
        #expect(InsightsModel.incomeSources(none) == nil)
        #expect(model(.year).spends(year: none, custom: nil).rows.isEmpty)
    }

    /// The totals tiles follow the picked period instead of always covering 12 months.
    @Test func periodTotalsFollowThePeriod() throws {
        let year = try trends()
        #expect(model(.month).periodTotals(year: year, custom: nil) == (2000, 1000))
        #expect(model(.threeMonths).periodTotals(year: year, custom: nil) == (6000, 4000), "September to November")
        #expect(model(.year).periodTotals(year: year, custom: nil) == (6000, 4000), "December 2025 is last year")
        let custom = try trends(extra: "")
        #expect(model(.custom, custom: (day(2025, 12, 1), day(2025, 12, 31))).periodTotals(year: year, custom: custom) == (1000, 2000))
    }

    /// The net worth card covers the period: points from its first day, "since" when the history starts later, and a
    /// longer request only for a custom period older than a year.
    @Test func netWorthFollowsThePeriod() throws {
        let days = ["2025-11-09", "2026-01-01", "2026-09-01", "2026-10-31", "2026-11-01", "2026-11-09"]
        let json = "[" + days.enumerated().map { #"{"date":"\#($1)","value":\#($0)}"# }.joined(separator: ",") + "]"
        let series = try JSONDecoder().decode([NetWorthHistory.Point].self, from: Data(json.utf8))
        #expect(model(.month).netWorth(series).points.map(\.date) == ["2026-10-31", "2026-11-01", "2026-11-09"],
                "November's change counts from October 31, as on the Net worth page")
        #expect(model(.threeMonths).netWorth(series).points.first?.date == "2026-09-01", "no point within a month before")
        #expect(model(.year).netWorth(series).points.first?.date == "2026-01-01")
        #expect(model(.month).netWorth(series).since == nil)
        let young = Array(series.suffix(2))
        #expect(model(.year).netWorth(young).since == "since \(day(2026, 11, 1).monthYear)")
        let past = model(.custom, custom: (day(2026, 9, 1), day(2026, 10, 31)))
        #expect(past.netWorth(series).points.map(\.date) == ["2026-09-01", "2026-10-31"], "a custom end trims the tail")
        let later = try JSONDecoder().decode([NetWorthHistory.Point].self, from: Data(#"[{"date":"2026-11-10","value":9}]"#.utf8))
        #expect(model(.month).netWorth(series + later).points.last?.date == "2026-11-10", "a period to today keeps the latest point")
        #expect(past.netWorthRequest == "1y")
        #expect(model(.custom, custom: (day(2025, 1, 1), day(2025, 6, 1))).netWorthRequest == "all")
        #expect(model(.year).netWorthRequest == "1y")
    }
}
