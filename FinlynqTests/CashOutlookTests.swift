import Foundation
import Testing
@testable import Finlynq

struct CashOutlookTests {
    private struct Envelope<T: Decodable>: Decodable { let data: T }

    private func run() throws -> ForecastRun {
        try JSONDecoder().decode(Envelope<ForecastRun>.self, from: #require(Fixtures.data(for: "/api/forecast/run", set: "1"))).data
    }

    /// A forecast with 1,000 in cash, 200 owed on a card, and one income and two spending lines. Only Food is budgeted.
    private func sample(cash: Double = 1000) throws -> ForecastRun {
        let base = try run()
        var inputs = base.inputs
        inputs.lines = [ForecastLineDef(key: "c:1", label: "Salary", type: .income, group: "Income"),
                        ForecastLineDef(key: "c:2", label: "Food", type: .expense, group: "Living"),
                        ForecastLineDef(key: "c:3", label: "Fun", type: .expense, group: "Living")]
        inputs.budget = ["c:2": ForecastBudgetSeries(months: ["2026-12": 400, "2027-01": 400], carryFrom: nil, carryAmount: nil)]
        inputs.loans = []
        inputs.accounts = [ForecastPoolAccount(id: 1, label: "Chequing", pool: .cash, balance: cash),
                           ForecastPoolAccount(id: 2, label: "Visa", pool: .otherLiabilities, balance: -200)]
        inputs.history = ["c:1": [:], "c:3": [:]]
        for month in inputs.historyMonths {
            inputs.history["c:1"]?[month] = 900
            inputs.history["c:3"]?[month] = 600
        }
        var scenario = base.scenario
        scenario.assumptions.inflationPct = 0
        return ForecastRun(inputs: inputs, scenario: scenario, result: base.result)
    }

    private func budget(
        salary: Double = 0, food: Double = 0, fun: Double = 0, paid: Double = 0, currency: String = "INR"
    ) throws -> BudgetMonth {
        func line(_ key: String, _ budgeted: String, _ actual: Double) -> String {
            #"{"key":"\#(key)","name":"x","budgeted":\#(budgeted),"actual":\#(actual),"status":"ok"}"#
        }
        let json = """
        {"month":"2026-11","currency":"\(currency)","summary":{"plannedIncome":0,"receivedIncome":0,"plannedSpending":0,"spent":0,
         "plannedDebt":0,"paidDebt":0,"leftToPlan":0,"netCashFlow":0},
         "income":[{"key":"g:income:Income","name":"Income","actual":0,"status":"ok","lines":[\(line("c:1", "null", salary))]}],
         "spending":[{"key":"g:Living","name":"Living","actual":0,"status":"ok",
                      "lines":[\(line("c:2", "400", food)),\(line("c:3", "null", fun))]}],
         "debt":[{"accountId":9,"name":"Car","planned":100,"paid":\(paid)}]}
        """
        return try JSONDecoder().decode(BudgetMonth.self, from: Data(json.utf8))
    }

    @Test func addsWhatIsLeftOfThisMonthThenTheNextTwo() throws {
        // Left this month: 900 in, 400 budgeted food less 150 spent, 600 average fun less 100 spent, 100 loan payment.
        let outlook = try #require(CashOutlook(sample(), budget: budget(food: 150, fun: 100)))
        #expect(outlook.today == 1000)
        #expect(outlook.owed == 200)
        #expect(outlook.months == [.init(id: "2026-11", cash: 1050), .init(id: "2026-12", cash: 950), .init(id: "2027-01", cash: 850)])
        #expect(outlook.short == nil)
    }

    @Test func overspentLinesAndPaidLoansLeaveNothingMoreToPay() throws {
        let outlook = try #require(CashOutlook(sample(), budget: budget(salary: 950, food: 500, fun: 700, paid: 100)))
        #expect(outlook.months.first?.cash == 1000)
    }

    @Test func namesTheFirstMonthBelowZero() throws {
        let outlook = try #require(CashOutlook(sample(cash: 150), budget: budget(salary: 900, food: 400, fun: 600, paid: 100)))
        #expect(outlook.months.map(\.cash) == [150, 50, -50])
        #expect(outlook.short?.id == "2027-01")
    }

    /// The outlook keeps shortfalls negative even when the scenario sells investments to cover them.
    @Test func neverCoversAShortfallWithInvestments() throws {
        let base = try sample(cash: 50)
        var scenario = base.scenario
        scenario.shortfall = .drawInvestments
        var inputs = base.inputs
        inputs.accounts.append(ForecastPoolAccount(id: 3, label: "Brokerage", pool: .investments, balance: 10_000))
        let run = ForecastRun(inputs: inputs, scenario: scenario, result: base.result)
        let outlook = try #require(CashOutlook(run, budget: budget(salary: 900, food: 400, fun: 600, paid: 100)))
        #expect(outlook.months.map(\.cash) == [50, -50, -150])
    }

    @Test func hiddenWithNothingToProject() throws {
        #expect(try CashOutlook(sample(), budget: budget(currency: "USD")) == nil)
        let base = try sample()
        var inputs = base.inputs
        inputs.accounts.removeAll { $0.pool == .cash }
        #expect(try CashOutlook(ForecastRun(inputs: inputs, scenario: base.scenario, result: base.result), budget: budget()) == nil)
        inputs = base.inputs
        (inputs.lines, inputs.budget, inputs.history) = ([], [:], [:])
        let blank = ForecastRun(inputs: inputs, scenario: base.scenario, result: base.result)
        #expect(try CashOutlook(blank, budget: budget(paid: 100)) == nil)
    }
}
