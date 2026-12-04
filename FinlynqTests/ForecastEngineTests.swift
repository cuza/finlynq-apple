import Foundation
import Testing
@testable import Finlynq

/// The web app's forecast engine tests, case by case: the layer stack, the money rules in the simulate stage,
/// milestones, the versioned result, the yearly view and comparing results.
struct ForecastEngineTests {
    private func config(_ horizon: Int = 3, assumptions: ForecastAssumptions? = nil, layers: [ForecastLayer]? = nil,
                        shortfall: ForecastShortfall = .negative) -> ForecastScenarioConfig {
        var built = ForecastScenarioConfig.baseline(horizonMonths: horizon)
        if let assumptions { built.assumptions = assumptions }
        if let layers { built.layers = layers }
        built.shortfall = shortfall
        return built
    }

    private func near(_ value: Double?, _ expected: Double, _ digits: Double = 2) -> Bool {
        guard let value else { return false }
        return abs(value - expected) < pow(10, -digits) / 2
    }

    // MARK: Plan stage

    @Test func budgetFillsBudgetedLinesAndLeavesTheRestBlank() {
        let result = ForecastSample.run(ForecastSample.engine(), config())
        let lines = ForecastSample.amounts(result)
        #expect(result.months == ["2026-12", "2027-01", "2027-02"])
        #expect(lines["c:1"] == [5000, 5000, 5000])
        #expect(lines["c:2"] == [600, 600, nil])
        #expect(lines["c:3"] == [nil, nil, nil])
        #expect(result.blankLines.map(\.key) == ["c:3"])
    }

    @Test func carriesABudgetPastTheHorizonAndInflatesOnlyCarriedMonths() {
        var inputs = ForecastSample.engine()
        inputs.startMonth = "2029-09"
        inputs.budget = ["c:2": ForecastBudgetSeries(months: ["2029-09": 600, "2029-10": 600], carryFrom: "2029-10", carryAmount: 600)]
        let inflated = ForecastAssumptions(inflationPct: 12, investmentReturnPct: 0, otherAssetGrowthPct: 0)
        let groceries = ForecastSample.amounts(ForecastSample.run(inputs, config(15, assumptions: inflated)))["c:2"] ?? []
        #expect(groceries[0] == 600 && groceries[1] == 600)
        #expect(near(groceries[2], 600 * pow(1.12, 1.0 / 12)))
        #expect(near(groceries[13], 600 * 1.12))
        let off = config(15, layers: [.budget(carry: false), .inflation])
        #expect(ForecastSample.amounts(ForecastSample.run(inputs, off))["c:2"]?[2] == .some(nil))
    }

    @Test func combineOpsAndSwitchingTheBudgetOff() {
        let stacked = ForecastScenarioConfig(horizonMonths: 3, layers: [
            .budget(),
            .manual("raise", .scale, 1.1, scope: .keys("c:1")),
            .manual("daycare", .add, 150, scope: .keys("c:3")),
            .manual("dining-cap", .cap, 100, scope: .keys("c:3")),
            .manual("groceries-min", .floor, 700, scope: .keys("c:2"))
        ])
        let lines = ForecastSample.amounts(ForecastSample.run(ForecastSample.engine(), stacked))
        #expect(lines["c:1"] == [5500, 5500, 5500])
        #expect(lines["c:3"] == [100, 100, 100], "150 added to blank, then capped at 100")
        #expect(lines["c:2"] == [700, 700, 700], "floor fills the blank February too")

        let manualOnly = ForecastScenarioConfig(horizonMonths: 3,
                                                layers: [.budget(enabled: false), .manual("rent", .set, 2000, scope: .keys("c:3"))])
        let manual = ForecastSample.amounts(ForecastSample.run(ForecastSample.engine(), manualOnly))
        #expect(manual["c:1"] == [nil, nil, nil])
        #expect(manual["c:3"] == [2000, 2000, 2000])
    }

    @Test func respectsALayersMonthsAndNeverTouchesDebtLines() {
        let january = ForecastLayer.manual("jan", .set, 1, from: "2027-01", toMonth: "2027-01")
        let window = ForecastScenarioConfig(horizonMonths: 3, layers: [.budget(), january])
        let lines = ForecastSample.amounts(ForecastSample.run(ForecastSample.engine(), window))
        #expect(lines["c:1"] == [5000, 1, 5000])
        #expect(lines["debt:9"] == [510, 505, 0])
    }

    @Test func explainsANumberStepByStep() {
        var inputs = ForecastSample.engine()
        inputs.startMonth = "2029-10"
        inputs.budget = ["c:2": ForecastBudgetSeries(months: ["2029-10": 600], carryFrom: "2029-10", carryAmount: 600)]
        let steps = ForecastLayers.traceCell(inputs, .baseline(horizonMonths: 3), "c:2", "2029-12")
        #expect(steps.map(\.layerId) == ["budget", "inflation"])
        #expect(steps[0].before == nil && steps[0].after == 600 && steps[0].detail == "budget of 2029-10 carried forward")
        #expect(near(steps[1].after, 600 * pow(1.025, 2.0 / 12)))
    }

    // MARK: Simulate stage

    @Test func incomeAddsSpendingAndLoanPaymentsTakeFromCash() {
        let result = ForecastSample.run(ForecastSample.engine(), config(assumptions: ForecastSample.zero))
        let opening = result.opening
        #expect(opening.cash == 2000 && opening.investments == 10000 && opening.otherAssets == 300000)
        #expect(opening.loans == 1000 && opening.otherLiabilities == 400)
        #expect(opening.netWorth == 310600)
        #expect(result.totals.income == [5000, 5000, 5000])
        #expect(result.totals.expense == [600, 600, 0])
        #expect(result.totals.debtPayment == [510, 505, 0])
        #expect(result.totals.interest == [10, 5, 0])
        let cash: [Double] = [5890, 9785, 14785] // 2000 + 5000 − 600 − 510, then + 5000 − 600 − 505, then + 5000
        #expect(result.balances.cash == cash)
        #expect(result.balances.loans == [500, 0, 0])
        #expect(result.balances.otherLiabilities == [400, 400, 400], "cards assumed paid in full: flat")
        #expect(near(result.balances.netWorth[0] - opening.netWorth, 5000 - 600 - 10))
    }

    @Test func growsInvestmentsMonthlyAndRecordsMilestones() {
        let growth = ForecastAssumptions(inflationPct: 0, investmentReturnPct: 12, otherAssetGrowthPct: 0)
        let result = ForecastSample.run(ForecastSample.engine(), config(assumptions: growth))
        #expect(near(result.balances.investments[2], 10000 * pow(1.12, 3.0 / 12), 1))
        #expect(result.milestones == [
            ForecastMilestone(kind: .loanPaidOff, month: "2027-01", label: "Car loan paid off", ref: "debt:9"),
            ForecastMilestone(kind: .debtFree, month: "2027-01", label: "All loans paid off")
        ])
        #expect(result.loans[0].payoffMonth == "2027-01" && result.loans[0].interestTotal == 15)
    }

    @Test func aCashShortfallGoesNegativeOrIsCoveredFromInvestments() {
        var poor = ForecastSample.engine()
        poor.accounts = [ForecastSample.account(1, "Chequing", .cash, 100), ForecastSample.account(2, "Brokerage", .investments, 1000)]
        let negative = ForecastSample.run(poor, config(assumptions: ForecastSample.zero, layers: [.budget(enabled: false)]))
        #expect(negative.balances.cash[0] == -410)
        #expect(negative.warnings.map(\.code).contains("cash_negative"))
        #expect(negative.milestones.contains { $0.kind == .cashNegative })

        let draw = ForecastSample.run(poor, config(assumptions: ForecastSample.zero, layers: [.budget(enabled: false)],
                                                   shortfall: .drawInvestments))
        #expect(draw.balances.cash[0] == 0)
        #expect(draw.balances.investments[0] == 590)
        #expect(draw.totals.drawn[0] == 410)
        #expect(draw.balances.investments[1] == 85, "590 − 505")
    }

    @Test func paysADebtAccountWithNoLoanByItsFixedAmount() {
        var inputs = ForecastSample.engine()
        inputs.loans = [ForecastLoanInput(accountId: 9, label: "Family loan", openingBalance: 250, balanceSource: "fixed", months: [:],
                                          fixedPayment: 100,
                                          terms: .init(annualRatePct: 0, monthlyPayment: 100, residual: 0, reamortizable: true))]
        let result = ForecastSample.run(inputs, config())
        #expect(result.totals.debtPayment == [100, 100, 50])
        #expect(result.balances.loans == [150, 50, 0])
        #expect(result.totals.interest == [0, 0, 0])
    }

    // MARK: Result

    @Test func stampsVersionsCurrencyDataDateAndLabels() throws {
        let result = ForecastSample.run(ForecastSample.engine(), config())
        #expect(result.resultSchemaVersion == ForecastConfig.resultSchemaVersion && result.engineVersion == ForecastConfig.engineVersion)
        #expect(result.computedAt == "2026-11-25T13:00:00.000Z" && result.inputsAsOf == "2026-11-25T12:00:00.000Z")
        #expect(result.currency == "USD" && result.startMonth == "2026-12")
        #expect(result.assumptions.inflationPct == 2.5 && result.assumptions.investmentReturnPct == 5)
        let groceries = try #require(result.lines.first { $0.key == "c:2" })
        #expect(groceries.label == "Groceries" && groceries.type == .expense && groceries.group == "Food")
        let decoded = try JSONDecoder().decode(ForecastResult.self, from: JSONEncoder().encode(result))
        #expect(decoded == result, "plain JSON")
    }

    @Test func isDeterministic() {
        #expect(ForecastSample.run(ForecastSample.engine(), config()) == ForecastSample.run(ForecastSample.engine(), config()))
    }

    @Test func deflatesByInflationForTodaysMoney() {
        let result = ForecastSample.run(ForecastSample.engine(), config())
        #expect(near(result.deflator[0], pow(1.025, 1.0 / 12), 6))
        #expect(near(result.deflator[2], pow(1.025, 3.0 / 12), 6))
    }

    @Test func warnsWhenNothingIsBudgeted() {
        var inputs = ForecastSample.engine()
        inputs.budget = [:]
        #expect(ForecastSample.run(inputs, config()).warnings.map(\.code).contains("no_budget"))
    }

    // MARK: Years

    @Test func yearlyViewSumsFlowsAndTakesBalancesAtYearEnd() {
        let result = ForecastSample.run(ForecastSample.engine(), config(assumptions: ForecastSample.zero))
        let yearly = ForecastEngine.yearlyView(result)
        #expect(yearly.years == ["2026", "2027"])
        #expect(yearly.totals.income == [5000, 10000])
        #expect(yearly.lines.first { $0.key == "c:3" }?.amounts == [nil, nil])
        #expect(yearly.balances.cash == [result.balances.cash[0], result.balances.cash[2]])
    }

    @Test func alignsTheHorizonToWholeYears() {
        #expect(ForecastEngine.alignHorizonToYears("2026-12", 60, .rolling) == 60)
        #expect(ForecastEngine.alignHorizonToYears("2026-12", 50, .rolling) == 60)
        #expect(ForecastEngine.alignHorizonToYears("2026-12", 60, .calendar) == 61)
        #expect(ForecastEngine.alignHorizonToYears("2027-01", 60, .calendar) == 60)
        #expect(ForecastEngine.alignHorizonToYears("2027-03", 60, .calendar) == 70)
        #expect(ForecastEngine.alignHorizonToYears("2026-12", 3, .calendar) == 3)
        #expect(ForecastEngine.alignHorizonToYears("2026-12", 600, .calendar) == 600)
    }

    @Test func rollingYearsAreTwelveMonthsFromTheFirstMonth() {
        let horizon = ForecastEngine.alignHorizonToYears("2026-12", 20, .rolling)
        let result = ForecastSample.run(ForecastSample.engine(), config(horizon, assumptions: ForecastSample.zero))
        let yearly = ForecastEngine.yearlyView(result, .rolling)
        #expect(yearly.years == ["2026-12", "2027-12"])
        #expect(yearly.monthCounts == [12, 12])
        #expect(yearly.labels == ["Dec 26 – Nov 27", "Dec 27 – Nov 28"])
        #expect(yearly.endMonths == ["2027-11", "2028-11"])
        #expect(yearly.balances.cash[1] == result.balances.cash[23])
    }

    @Test func calendarYearsEndInDecemberAndLabelAPartialFirstYear() {
        let horizon = ForecastEngine.alignHorizonToYears("2026-12", 24, .calendar)
        let result = ForecastSample.run(ForecastSample.engine(), config(horizon, assumptions: ForecastSample.zero))
        let yearly = ForecastEngine.yearlyView(result)
        #expect(yearly.years == ["2026", "2027", "2028"])
        #expect(yearly.monthCounts == [1, 12, 12])
        #expect(yearly.labels == ["2026 · 1 mo", "2027", "2028"])
        #expect(yearly.endMonths[2] == "2028-12")
    }

    // MARK: Compare and helpers

    @Test func compareAlignsByMonthAndLineAcrossHorizonsLabelsAndCurrencies() throws {
        let first = ForecastSample.run(ForecastSample.engine(), config())
        var renamed = ForecastSample.engine()
        renamed.lines[1].label = "Food shopping"
        var more = ForecastScenarioConfig.baseline(horizonMonths: 2)
        more.layers.append(.manual("m", .add, 100, scope: .keys("c:2")))
        var second = ForecastSample.run(renamed, more)
        let comparison = ForecastCompare.compareResults(first, second)
        #expect(comparison.months == ["2026-12", "2027-01", "2027-02"])
        #expect(comparison.balances["netWorth"]?[2].valueB == nil, "the second horizon is shorter")
        let food = try #require(comparison.lines.first { $0.key == "c:2" })
        #expect(food.label == "Food shopping" && food.totalA == 1200 && food.totalB == 1400 && food.diff == 200)
        #expect(comparison.endNetWorth.month == "2027-01")
        #expect(comparison.currencyMismatch == nil)
        second.currency = "EUR"
        #expect(ForecastCompare.compareResults(first, second).currencyMismatch == .init(valueA: "USD", valueB: "EUR"))
    }

    @Test func monthMath() {
        #expect(ForecastLayers.shiftMonth("2026-12", 1) == "2027-01")
        #expect(ForecastLayers.shiftMonth("2027-01", -2) == "2026-11")
        #expect(ForecastLayers.monthsBetween("2026-11", "2028-02") == 15)
    }

    @Test func roundsHalfCentsUpLikeJavaScript() {
        #expect(round2(1.005) == 1) // 1.005 is 1.00499… in binary
        #expect(jsRound(2.5) == 3 && jsRound(-2.5) == -2 && jsRound(-2.6) == -3)
        #expect(round2(0.125) == 0.13 && round2(-0.125) == -0.12)
    }
}
