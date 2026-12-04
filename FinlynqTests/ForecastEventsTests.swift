import Foundation
import Testing
@testable import Finlynq

/// The web app's forecast event and retirement tests, case by case.
struct ForecastEventsTests {
    private typealias Event = ForecastEvent
    private let sample = ForecastSample.self

    private func run(_ inputs: ForecastInputs, _ events: [ForecastEvent], months: Int = 24,
                     assumptions: ForecastAssumptions = ForecastSample.zero) -> ForecastResult {
        ForecastSample.run(inputs, .with(months, events: events, assumptions: assumptions))
    }

    private func run(_ events: [ForecastEvent], months: Int = 24,
                     assumptions: ForecastAssumptions = ForecastSample.zero) -> ForecastResult {
        run(ForecastSample.events(), events, months: months, assumptions: assumptions)
    }

    private func line(_ result: ForecastResult, _ key: String) -> ForecastLineResult? { result.lines.first { $0.key == key } }

    // MARK: Cash events

    @Test func oneOffAndRecurringItemsBecomeTheirOwnLines() throws {
        let result = run([
            sample.event("gift", "2027-03", label: "Inheritance", .oneOff(.init(direction: "in", amount: 20000))),
            sample.event("kid", "2027-06", label: "Daycare",
                         .recurringItem(.init(type: .expense, amount: 900, toMonth: "2027-08", growthPct: 0)))
        ], months: 12)
        let gift = try #require(line(result, "ev:gift"))
        #expect(gift.label == "Inheritance" && gift.type == .income && gift.group == "Events" && gift.total == 20000)
        #expect(gift.amounts[2] == 20000)
        #expect(Array(try #require(line(result, "ev:kid")).amounts[4...8]) == [nil, 900, 900, 900, nil])
        #expect(!result.blankLines.contains { $0.key.hasPrefix("ev:") })
        #expect(result.balances.cash[11] == 165300, "100,000 + 12 × 4,000 + 20,000 − 2,700")
    }

    @Test func anIncomeChangeAppliesToIncomeLinesForItsMonths() {
        let loss = sample.event("loss", "2027-04", label: "Between jobs",
                                .incomeChange(.init(operation: "set", value: 0, toMonth: "2027-06")))
        #expect(line(run([loss], months: 8), "c:1")?.amounts == [6000, 6000, 6000, 0, 0, 0, 6000, 6000])
    }

    @Test func movingMoneyChangesCashAndInvestmentsNeverIncomeOrNetWorth() {
        let move = sample.event("tfsa", "2027-01", .moveMoney(.init(direction: "to_investments", amount: 1000, toMonth: "2027-03")))
        let result = run([move], months: 4)
        #expect(result.totals.toInvestments == [1000, 1000, 1000, 0])
        #expect(result.balances.investments[3] == 53000)
        #expect(result.totals.income == [6000, 6000, 6000, 6000])
        #expect(result.balances.netWorth == run([], months: 4).balances.netWorth)
    }

    // MARK: Loan events

    private var withLoan: ForecastInputs { ForecastSample.events(loans: [ForecastSample.loan(9, "Car loan", 12000, 6, 500)]) }

    private func extra(_ amount: Double, loan: String = "debt:9") -> ForecastEvent {
        sample.event("x", "2027-01", .extraDebtPayment(.init(loanKey: loan, amount: amount)))
    }

    @Test func withoutEventsTheLoanFollowsItsScheduleRows() throws {
        let result = run(withLoan, [], months: 36)
        let row = try #require(withLoan.loans[0].months["2027-01"])
        #expect(line(result, "debt:9")?.amounts[0] == row.payment)
        #expect(result.balances.loans[0] == row.balance)
    }

    @Test func anExtraMonthlyPaymentPaysItOffSoonerWithLessInterest() throws {
        let base = run(withLoan, [], months: 60).loans[0]
        let result = run(withLoan, [extra(250)], months: 60)
        let faster = result.loans[0]
        #expect(try #require(faster.payoffMonth) < (try #require(base.payoffMonth)))
        #expect(faster.interestTotal < base.interestTotal)
        #expect(line(result, "debt:9")?.amounts[0] == 750)
    }

    @Test func isSkippedWithAWarningForALoanThatCantBeReamortized() {
        let typed = ForecastSample.events(loans: [ForecastSample.loan(9, "Typed schedule", 12000, 6, 500, reamortizable: false)])
        let result = run(typed, [extra(250)])
        #expect(result.warnings.map(\.code).contains("loan_not_reamortizable"))
        #expect(line(result, "debt:9")?.amounts[0] == 500)
    }

    @Test func refinancingReamortizesTheRemainingBalance() throws {
        let refinance = sample.event("rf", "2027-07", .refinance(.init(loanKey: "debt:9", annualRatePct: 3, termMonths: 12)))
        let result = run(withLoan, [refinance])
        let payment = try #require(line(result, "debt:9")?.amounts[6])
        #expect(abs(payment - ForecastEvents.annuityPayment(result.balances.loans[5], 3, 12)) < 0.05)
        #expect(result.loans[0].payoffMonth == "2028-06")
    }

    @Test func aNewLoanAddsCashAndADebtLine() throws {
        let car = sample.event("car", "2027-02", label: "Car loan",
                               .newLoan(.init(principal: 10000, annualRatePct: 0, termMonths: 10, cashIn: true)))
        let result = run([car], months: 14)
        #expect(result.totals.borrowed[1] == 10000)
        let debt = try #require(line(result, "newloan:car"))
        #expect(debt.type == .debt && debt.label == "Car loan")
        #expect(Array(debt.amounts[1...3]) == [0, 1000, 1000])
        let loan = try #require(result.loans.first { $0.key == "newloan:car" })
        #expect(loan.isNew && loan.payoffMonth == "2027-12")
        #expect(result.milestones.filter { $0.kind == .debtFree }.map(\.month) == ["2027-12"])
    }

    @Test func buyingAHomeKeepsNetWorthOnTheDay() {
        let plain = run([], months: 6)
        let home = sample.event("home", "2027-03", label: "House", .buyHome(.init(
            price: 400000, downPayment: 80000, mortgageRatePct: 0, mortgageTermMonths: 320, yearlyCostsPct: 1.2, stopLineKeys: ["c:2"])))
        let result = run([home], months: 6)
        #expect(result.totals.purchases[2] == 80000)
        #expect(result.balances.otherAssets[2] == 400000)
        #expect(result.balances.loans[2] == 320000)
        #expect(line(result, "c:2")?.amounts == [2000, 2000, 0, 0, 0, 0])
        #expect(line(result, "ev:home:costs")?.amounts[2] == 400)
        // In the purchase month: −80k cash, +400k home, +320k owed, rent 0 instead of 2000, costs 400.
        #expect(abs(result.balances.netWorth[2] - plain.balances.netWorth[2] - (2000 - 400)) < 0.005)
    }

    // MARK: Debt strategy

    private var three: ForecastInputs {
        ForecastSample.events(loans: [ForecastSample.loan(1, "Card A", 3000, 19.99, 90), ForecastSample.loan(2, "Car", 9000, 5.5, 300),
                                      ForecastSample.loan(3, "Student", 15000, 4.5, 200)])
    }

    private func strategy(_ method: String, extra: Double = 400) -> ForecastEvent {
        sample.event("s", "2027-01", .debtStrategy(.init(method: method, extraPerMonth: extra)))
    }

    /// The server's debt payoff plan for these loans and 400 extra (either method): Card A in month 7, Car in 17,
    /// Student in 30, 1,835.75 of interest.
    @Test(arguments: ["avalanche", "snowball"])
    func strategyMatchesTheDebtPayoffPlanOrEarlier(method: String) throws {
        let result = run(three, [strategy(method)], months: 240)
        let order = result.loans.filter { $0.payoffMonth != nil }.sorted { ($0.payoffMonth ?? "") < ($1.payoffMonth ?? "") }.map(\.label)
        #expect(order == ["Card A", "Car", "Student"])
        let plan = ["Card A": 7, "Car": 17, "Student": 30]
        let months = ForecastSample.months("2027-01", 600)
        for (name, paidOff) in plan {
            let mine = try #require(result.loans.first { $0.label == name }?.payoffMonth)
            let index = try #require(months.firstIndex(of: mine)) + 1
            #expect(index <= paidOff && paidOff - index <= 1, "\(name)")
        }
        let interest = result.loans.reduce(0) { $0 + $1.interestTotal }
        #expect(interest <= 1835.75 + 0.01)
        #expect(1835.75 - interest < 1835.75 * 0.05)
    }

    @Test func aStrategyBeatsPayingTheMinimums() {
        let base = run(three, [], months: 240)
        let avalanche = run(three, [strategy("avalanche")], months: 240)
        let total = { (result: ForecastResult) in result.loans.reduce(0) { $0 + $1.interestTotal } }
        #expect(total(avalanche) < total(base))
        let free = { (result: ForecastResult) in result.milestones.first { $0.kind == .debtFree }?.month ?? "9999" }
        #expect(free(avalanche) < free(base))
    }

    // MARK: Events in variants

    @Test func eventsRoundTripThroughDiffAndApply() {
        let gift = { (month: String) in self.sample.event("a", month, .oneOff(.init(direction: "in", amount: 1))) }
        let parent = ForecastScenarioConfig.with(24, events: [gift("2027-03")])
        let snowball = sample.event("b", "2027-01", .debtStrategy(.init(method: "snowball", extraPerMonth: 100)))
        let edited = ForecastScenarioConfig.with(24, events: [gift("2027-04"), snowball])
        let patch = ForecastVariants.diffFromParent(parent, edited)
        #expect(Array(patch.eventOverrides.keys) == ["a"])
        #expect(patch.addedEvents.map(\.id) == ["b"])
        #expect(ForecastVariants.applyPatch(parent, patch) == edited)
        var removed = parent
        removed.events = []
        #expect(ForecastVariants.diffFromParent(parent, removed).removedEventIds == ["a"])
    }

    @Test func disabledEventsAndEventsPastTheHorizonDoNothing() {
        let result = run([
            sample.event("off", "2027-02", enabled: false, .oneOff(.init(direction: "out", amount: 5000))),
            sample.event("late", "2040-01", .oneOff(.init(direction: "out", amount: 5000)))
        ], months: 6)
        #expect(!result.lines.contains { $0.key.hasPrefix("ev:") })
    }

    // MARK: Plan against actual, and interest in comparisons

    @Test func comparesASnapshotsFinishedMonthsWithWhatHappened() throws {
        let snapshot = run([sample.event("gift", "2027-01", .oneOff(.init(direction: "in", amount: 100)))], months: 6)
        var later = ForecastSample.events()
        later.startMonth = "2027-03"
        later.historyMonths = ["2026-12", "2027-01", "2027-02"]
        later.history = ["c:1": ["2027-01": 6000, "2027-02": 5500], "c:2": ["2027-01": 2100, "2027-02": 2000]]
        let plan = ForecastCompare.planVsActual(snapshot, later)
        #expect(plan.months == ["2027-01", "2027-02"])
        let salary = try #require(plan.lines.first { $0.key == "c:1" })
        #expect(salary.plannedTotal == 12000 && salary.actualTotal == 11500 && salary.diff == -500)
        let rent = try #require(plan.lines.first { $0.key == "c:2" })
        #expect(rent.plannedTotal == 4000 && rent.actualTotal == 4100 && rent.diff == 100)
        #expect(plan.plannedIncome == 12000 && plan.actualIncome == 11500 && plan.plannedSpending == 4000 && plan.actualSpending == 4100)
        #expect(plan.skipped == 1, "the one-off has no actual")
        #expect(plan.lines[0].key == "c:1", "biggest difference first")
    }

    @Test func aSnapshotWithNoFinishedMonthsHasNothingToCompare() {
        #expect(ForecastCompare.planVsActual(run([], months: 6), ForecastSample.events()).months.isEmpty)
    }

    @Test func compareReportsInterestSaved() {
        let first = run(withLoan, [], months: 36)
        let second = run(withLoan, [extra(300)], months: 36)
        let comparison = ForecastCompare.compareResults(first, second)
        #expect(comparison.interest.diff < 0)
        #expect(abs(comparison.interest.valueA - first.loans[0].interestTotal) < 0.05)
    }

    // MARK: Retirement

    private func retire(_ month: String, _ params: Event.Retire = .init()) -> ForecastEvent {
        sample.event("ret", month, label: "Retire", .retire(params))
    }

    @Test func retiringStopsIncomeScalesSpendingStartsAPensionAndStopsContributions() throws {
        let save = sample.event("save", "2027-01", .moveMoney(.init(direction: "to_investments", amount: 1000)))
        let pension = Event.Pension(label: "State pension", amount: 1500, startMonth: "2029-01", growthPct: 0)
        let retiring = retire("2028-01", .init(spendingFactor: 0.8, pensions: [pension]))
        let result = run(ForecastSample.retirement(), [save, retiring], months: 36)
        func value(_ key: String, _ month: String) -> Double?? { line(result, key)?.amounts[result.months.firstIndex(of: month) ?? 0] }
        #expect(value("c:1", "2027-12") == 6000 && value("c:1", "2028-01") == 0)
        #expect(value("c:2", "2027-12") == 3000 && value("c:2", "2028-01") == 2400)
        #expect(value("ev:ret:p0", "2028-12") == .some(nil) && value("ev:ret:p0", "2029-01") == 1500)
        #expect(result.totals.toInvestments[11] == 1000 && result.totals.toInvestments[12] == 0)
        let retired = try #require(result.milestones.first { $0.kind == .retired })
        #expect(retired.month == "2028-01" && retired.label == "Retire at 58")
    }

    @Test func aPensionInTodaysMoneyGrowsWithInflationFromToday() throws {
        let inflation = ForecastAssumptions(inflationPct: 12, investmentReturnPct: 0, otherAssetGrowthPct: 0)
        let result = run(ForecastSample.retirement(), [retire("2028-01", .init(pensions: [.init(amount: 1000)]))], assumptions: inflation)
        let amount = try #require(line(result, "ev:ret:p0")?.amounts[12])
        #expect(abs(amount - 1000 * pow(1.12, 13.0 / 12)) < 0.05, "January 2028 is 13 months after today's month")
    }

    @Test func coverShortfallSellsOnlyWhatsNeededAndSaysWhenMoneyRunsOut() throws {
        let result = run(ForecastSample.retirement(), [retire("2028-01")], months: 240)
        let index = try #require(result.months.firstIndex(of: "2028-01"))
        let retirement = try #require(result.retirement)
        #expect(retirement.month == "2028-01" && retirement.age == 58 && retirement.investmentsAtRetirement == 300000)
        #expect(result.totals.withdrawn[index] == 0, "the 46k of cash is used first")
        let firstSell = try #require(result.totals.withdrawn.firstIndex { $0 > 0 })
        #expect(abs(result.balances.cash[firstSell]) < 0.005)
        // 46,000 cash + 300,000 invested at 3,000 a month = 115.33 months: runs out in the 116th month of retirement.
        #expect(retirement.runsOutMonth == ForecastSample.months("2028-01", 200)[115])
        #expect(retirement.runsOutAge == 2037 - 1970)
        #expect(result.milestones.contains { $0.kind == .moneyRunsOut })
        #expect(abs(result.balances.netWorth[index] - result.balances.netWorth[index - 1] + 3000) < 0.005, "withdrawals are transfers")
    }

    @Test func moneyLastingPastTheForecastGivesTheAgeAtTheEnd() {
        let retiring = retire("2028-01", .init(pensions: [.init(amount: 3000, growthPct: 0)]))
        let result = run(ForecastSample.retirement(), [retiring], months: 600)
        #expect(result.retirement?.runsOutMonth == nil && result.retirement?.horizonEndAge == 2076 - 1970)
    }

    @Test func fourPercentRuleGrowsWithInflationAndWarnsWhenShort() throws {
        let inflation = ForecastAssumptions(inflationPct: 12, investmentReturnPct: 0, otherAssetGrowthPct: 0)
        let params = Event.Retire(withdrawal: .fixedPct(pct: 4, growWithInflation: true))
        let result = run(ForecastSample.retirement(), [retire("2028-01", params)], months: 60, assumptions: inflation)
        let index = try #require(result.months.firstIndex(of: "2028-01"))
        let start = try #require(result.retirement).investmentsAtRetirement * 0.04 / 12
        #expect(abs(result.totals.withdrawn[index] - start) < 0.05)
        #expect(abs(result.totals.withdrawn[index + 12] - start * 1.12) < 0.5)
        #expect(result.warnings.map(\.code).contains("withdrawals_short"))
    }

    @Test func fixedAmountWithdrawals() throws {
        let params = Event.Retire(withdrawal: .fixedAmount(amount: 3000, growWithInflation: false))
        let result = run(ForecastSample.retirement(), [retire("2028-01", params)], months: 36)
        let index = try #require(result.months.firstIndex(of: "2028-01"))
        #expect(Array(result.totals.withdrawn[index...(index + 2)]) == [3000, 3000, 3000])
        #expect(result.balances.cash[index] == result.balances.cash[index - 1], "3,000 in, 3,000 out")
    }

    @Test func withoutABirthYearAgesAreLeftOut() {
        let result = run(ForecastSample.retirement(birthYear: nil), [retire("2028-01")])
        #expect(result.retirement?.age == nil && result.retirement?.horizonEndAge == nil)
        #expect(result.milestones.first { $0.kind == .retired }?.label == "Retire")
        #expect(result.birthYear == nil)
        #expect(run(ForecastSample.retirement(), [], months: 12).retirement == nil)
    }
}
