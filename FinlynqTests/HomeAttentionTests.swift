import Foundation
import Testing
@testable import Finlynq

/// The budget warnings on Home's attention card, worded in the display currency.
struct HomeAttentionTests {
    private let today = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 9))!

    private func budget(dining actual: Double) throws -> BudgetMonth {
        let json = """
        {"month":"2026-11","currency":"JPY",
         "summary":{"plannedIncome":0,"receivedIncome":0,"plannedSpending":500,"spent":\(actual),
          "plannedDebt":0,"paidDebt":0,"leftToPlan":0,"netCashFlow":0},
         "income":[],"debt":[],
         "spending":[{"key":"g:Food","name":"Food","budgeted":500,"actual":\(actual),"left":null,"status":"ok","lines":[
           {"key":"c:1","name":"Dining","budgeted":400,"actual":\(actual),"left":\(400 - actual),"status":"ok"},
           {"key":"c:2","name":"Groceries","budgeted":100,"actual":90,"left":10,"status":"ok"}]}]}
        """
        return try JSONDecoder().decode(BudgetMonth.self, from: Data(json.utf8))
    }

    private func yen(_ amount: Double) -> String { amount.wholeMoney("JPY") }

    @Test func aWarningNearTheLimitSaysWhatIsLeftAndForHowLong() throws {
        let items = HomeModel.attention(stagedCount: 0, budget: try budget(dining: 368), bills: [], today: today, currency: "JPY")
        #expect(items.map(\.title) == ["Dining is at 92%"], "the phone shows the worst warning only")
        #expect(items[0].subtitle == "\(yen(32)) left with \(HomeModel.daysLeft(in: today)) days to go")
        #expect(HomeModel.daysLeft(in: today) == 22)
    }

    @Test func wideLayoutsListEveryWarningWorstFirst() throws {
        let items = HomeModel.attention(
            stagedCount: 0, budget: try budget(dining: 450), bills: [], today: today, currency: "JPY", wide: true
        )
        #expect(items.map(\.title) == ["Dining is \(yen(50)) over", "Groceries is at 90%"])
        #expect(items[0].subtitle == "\(yen(450)) spent of \(yen(400))")
        #expect(items[0].kind == .budgetWarning(categoryName: "Dining", percent: 112, left: -50))
        #expect(items.map(\.route) == [.category(1), .category(2)], "a warning opens its category")
    }

    @Test func theTrailingFormMovesTheAmountToTheEnd() throws {
        let items = HomeModel.attention(
            stagedCount: 0, budget: try budget(dining: 450), bills: [], today: today, currency: "JPY", wide: true, trailing: true
        )
        #expect(items.map(\.title) == ["Dining", "Groceries"])
        #expect(items.map(\.trailing) == ["\(yen(50)) over", "\(yen(10)) left"])
        #expect(items[1].subtitle == "\(yen(90)) spent of \(yen(100))")
    }

    @Test func theLastDayOfTheMonthIsOneDay() throws {
        let last = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 30))!
        let items = HomeModel.attention(stagedCount: 0, budget: try budget(dining: 10), bills: [], today: last, currency: "JPY")
        #expect(items.first?.subtitle == "\(yen(10)) left with 1 day to go")
    }
}
