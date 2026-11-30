import Foundation
import Testing
@testable import Finlynq

struct GrowthGoalTests {
    private let day = { (text: String) in APIDate.parse(text)! }

    private func goal(current: Double, mode: String = "growth") throws -> Goal {
        let json = """
        {"id":1,"name":"Grow investments","type":"investment","targetAmount":12000,"currency":"USD","status":"active",\
        "currentAmount":\(current),"progressMode":"\(mode)","startDate":"2026-01-01","startAmount":37760,"balanceNow":46210}
        """
        return try JSONDecoder().decode(Goal.self, from: Data(json.utf8))
    }

    @Test func growthSeriesStartsAtZeroTheDayBeforeTheStartAndEndsOnTheGrowth() throws {
        let balance = [(day("2025-12-01"), 30000.0), (day("2025-12-31"), 37760), (day("2026-06-01"), 42000), (day("2026-11-09"), 46210)]
        let series = GoalModel.growthSeries(balance, goal: try goal(current: 8450))
        #expect(series.map(\.0) == [day("2025-12-31"), day("2026-06-01"), day("2026-11-09")])
        #expect(series.map(\.1) == [0, 4240, 8450])
        // A balance goal's series is the balance.
        #expect(GoalModel.growthSeries(balance, goal: try goal(current: 46210, mode: "balance")).map(\.1) == balance.map(\.1))
    }

    @Test func paceCountsPartMonthsAndAShrunkGoalNeverProjects() throws {
        // Jan 1 to Dec 2 is 335 days, 11 months.
        #expect(abs(GoalModel.growthPace(growth: 8800, start: day("2026-01-01"), today: day("2026-12-02")) - 799.55) < 0.1)
        #expect(GoalModel.growthPace(growth: 300, start: day("2026-11-01"), today: day("2026-11-09")) == 300)
        let pace = GoalModel.growthPace(growth: -500, start: day("2026-01-01"), today: day("2026-11-09"))
        #expect(pace < 0)
        #expect(GoalModel.projectedDate(current: -500, target: 12000, monthlyPace: pace, today: day("2026-11-09")) == nil)
    }

    @Test func goalCurrencyFiguresShowInThePageCurrency() throws {
        let json = """
        {"id":1,"name":"Grow","type":"investment","targetAmount":20000,"currency":"USD","status":"active",\
        "currentAmount":13252.65,"progressMode":"growth","startDate":"2026-06-01","startAmount":7537,"balanceNow":20789,\
        "targetAmountDisplay":1878400,"currentAmountDisplay":1244689,"displayCurrency":"INR"}
        """
        let goal = try JSONDecoder().decode(Goal.self, from: Data(json.utf8))
        #expect(GoalModel.amounts(goal).currency == "INR")
        #expect(abs(GoalModel.shown(20789, goal) - 20789 * 93.92) < 0.01)
        // Without display amounts the figure stays in the goal's currency, as `amounts` does.
        #expect(GoalModel.shown(20789, try self.goal(current: 8450)) == 20789)
    }

    @Test func linesSayGrewOrDown() throws {
        let start = day("2026-01-01").monthDay
        let grew = "Grew \(8450.0.wholeMoney("USD")) of \(12000.0.wholeMoney("USD")) since \(start)"
        #expect(GoalModel.growthLine(try goal(current: 8450)) == grew)
        let shrunk = try goal(current: -500)
        #expect(GoalModel.growthLine(shrunk) == "Down \(500.0.wholeMoney("USD")) since \(start)")
        #expect(GoalModel.amounts(shrunk).fraction == 0)
        #expect(GoalModel.growthLine(try goal(current: 46210, mode: "balance")) == nil)
    }

    @Test func startBalancesComeFromTheLastPointBeforeTheStart() throws {
        let json = """
        [{"date":"2025-12-30","value":1,"members":[{"id":7,"value":100}]},{"date":"2025-12-31","value":1,"members":[{"id":7,"value":150}]},\
        {"date":"2026-01-01","value":1,"members":[{"id":7,"value":175}]}]
        """
        let series = try JSONDecoder().decode([NetWorthHistory.Point].self, from: Data(json.utf8))
        #expect(GoalModel.balances(before: day("2026-01-01"), in: series) == [7: 150])
        #expect(GoalModel.balances(before: day("2025-12-01"), in: series).isEmpty)
    }

    @Test func growthGoalInputCarriesTheModeAndStartDate() throws {
        let input = GoalInput(name: "Grow", type: "investment", targetAmount: 12000, accountIds: [4102], progressMode: "growth",
                              startDate: "2026-01-01")
        let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any]
        #expect(body?["progressMode"] as? String == "growth" && body?["startDate"] as? String == "2026-01-01")
    }
}
