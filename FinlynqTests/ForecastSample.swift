import Foundation
@testable import Finlynq

/// Inputs and layers for the forecast engine tests, the same as the web app's engine tests use.
nonisolated enum ForecastSample {
    static let zero = ForecastAssumptions(inflationPct: 0, investmentReturnPct: 0, otherAssetGrowthPct: 0)

    static func months(_ start: String, _ count: Int) -> [String] { ForecastLayers.forecastMonths(start, count) }

    static func series(_ months: [String: Double]) -> ForecastBudgetSeries { ForecastBudgetSeries(months: months) }

    static func every(_ amount: Double, from start: String, _ count: Int) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: months(start, count).map { ($0, amount) })
    }

    static func line(_ key: String, _ label: String, _ type: ForecastLineType, _ group: String) -> ForecastLineDef {
        ForecastLineDef(key: key, label: label, type: type, group: group)
    }

    static func account(_ id: Int, _ label: String, _ pool: ForecastPool, _ balance: Double) -> ForecastPoolAccount {
        ForecastPoolAccount(id: id, label: label, pool: pool, balance: balance)
    }

    static func inputs(startMonth: String = "2027-01", lines: [ForecastLineDef], budget: [String: ForecastBudgetSeries] = [:],
                       loans: [ForecastLoanInput] = [], accounts: [ForecastPoolAccount], historyMonths: [String] = [],
                       history: [String: [String: Double]] = [:]) -> ForecastInputs {
        ForecastInputs(inputsAsOf: "2026-12-10T12:00:00.000Z", today: "2026-12-10", startMonth: startMonth, currency: "USD",
                       maxHorizonMonths: 600, budgetHorizonEnd: "2029-11", lines: lines, budget: budget, loans: loans, accounts: accounts,
                       historyMonths: historyMonths, history: history, pastBudget: [:], scheduled: [:], notes: [], leftOut: [])
    }

    /// Three months of salary and groceries, a two-payment car loan, and every kind of balance.
    static func engine() -> ForecastInputs {
        var built = inputs(
            startMonth: "2026-12",
            lines: [line("c:1", "Salary", .income, "Pay"), line("c:2", "Groceries", .expense, "Food"),
                    line("c:3", "Dining", .expense, "Food"), line("debt:9", "Car loan", .debt, "Debt payments")],
            budget: ["c:1": series(["2026-12": 5000, "2027-01": 5000, "2027-02": 5000]), "c:2": series(["2026-12": 600, "2027-01": 600])],
            loans: [ForecastLoanInput(
                accountId: 9, label: "Car loan", openingBalance: 1000, balanceSource: "account",
                months: ["2026-12": .init(payment: 510, interest: 10, principal: 500, balance: 500),
                         "2027-01": .init(payment: 505, interest: 5, principal: 500, balance: 0)],
                terms: .init(annualRatePct: 12, monthlyPayment: 510, residual: 0, reamortizable: true))],
            accounts: [account(1, "Chequing", .cash, 2000), account(2, "Brokerage", .investments, 10000),
                       account(3, "House", .otherAssets, 300000), account(4, "Visa", .otherLiabilities, -400),
                       account(9, "Car loan", .loans, -1000)],
            historyMonths: months("2026-05", 6))
        built.inputsAsOf = "2026-11-25T12:00:00.000Z"
        built.today = "2026-11-25"
        built.maxHorizonMonths = 120
        built.budgetHorizonEnd = "2029-10"
        return built
    }

    /// A loan as the server builds it: schedule rows from the monthly amortization, plus terms.
    static func loan(_ accountId: Int, _ label: String, _ balance: Double, _ ratePct: Double, _ payment: Double,
                     reamortizable: Bool = true) -> ForecastLoanInput {
        var rows: [String: ForecastLoanInput.Month] = [:]
        var owed = balance
        for month in months("2027-01", 600) {
            if owed <= 0.005 { break }
            let interest = round2(owed * ratePct / 100 / 12)
            let pay = min(payment, owed + interest)
            owed = round2(owed + interest - pay)
            rows[month] = .init(payment: pay, interest: interest, principal: pay - interest, balance: max(0, owed))
        }
        return ForecastLoanInput(accountId: accountId, label: label, openingBalance: balance, balanceSource: "account", months: rows,
                                 terms: .init(annualRatePct: ratePct, monthlyPayment: payment, residual: 0, reamortizable: reamortizable))
    }

    /// Salary 6,000 and rent 2,000 a month for three years, 100k cash and 50k invested, with one debt line per loan.
    static func events(loans: [ForecastLoanInput] = []) -> ForecastInputs {
        inputs(lines: [line("c:1", "Salary", .income, "Pay"), line("c:2", "Rent", .expense, "Home")]
                + loans.map { line("debt:\($0.accountId)", $0.label, .debt, "Debt payments") },
               budget: ["c:1": series(every(6000, from: "2027-01", 36)), "c:2": series(every(2000, from: "2027-01", 36))],
               loans: loans, accounts: [account(1, "Chequing", .cash, 100000), account(2, "Brokerage", .investments, 50000)])
    }

    /// Salary 6,000 and living costs 3,000 a month for 50 years, born 1970, 10k cash and 300k invested.
    static func retirement(birthYear: Int? = 1970) -> ForecastInputs {
        var built = inputs(lines: [line("c:1", "Salary", .income, "Pay"), line("c:2", "Living costs", .expense, "Home")],
                           budget: ["c:1": series(every(6000, from: "2027-01", 600)), "c:2": series(every(3000, from: "2027-01", 600))],
                           accounts: [account(1, "Chequing", .cash, 10000), account(2, "Brokerage", .investments, 300000)])
        built.birthYear = birthYear
        return built
    }

    static let history12 = months("2025-12", 12)

    /// Five lines with a year of history: groceries 550 a month, heating 300 in winter and 50 otherwise,
    /// gifts 600 once.
    static func layers() -> ForecastInputs {
        let winter = ["12", "01", "02"]
        var built = inputs(
            lines: [line("c:1", "Salary", .income, "Pay"), line("c:2", "Groceries", .expense, "Food"),
                    line("c:3", "Heating", .expense, "Home"), line("c:4", "Streaming", .expense, "Fun"),
                    line("c:5", "Gifts", .expense, "Other")],
            budget: ["c:1": series(["2027-01": 5000, "2027-02": 5000]), "c:2": series(["2027-01": 500, "2027-02": 500])],
            accounts: [account(1, "Chequing", .cash, 1000)],
            historyMonths: history12,
            history: [
                "c:2": Dictionary(uniqueKeysWithValues: history12.map { ($0, 550) }),
                "c:3": Dictionary(uniqueKeysWithValues: history12.map { ($0, winter.contains(String($0.suffix(2))) ? 300 : 50) }),
                "c:5": ["2026-11": 600]
            ])
        built.maxHorizonMonths = 120
        built.pastBudget = ["c:2": Dictionary(uniqueKeysWithValues: history12.suffix(6).map { ($0, 500) })]
        built.scheduled = ["c:4": ["2027-01": 15, "2027-02": 15], "c:2": ["2027-01": 20]]
        return built
    }

    static func amounts(_ result: ForecastResult) -> [String: [Double?]] {
        Dictionary(uniqueKeysWithValues: result.lines.map { ($0.key, $0.amounts) })
    }

    static func run(_ inputs: ForecastInputs, _ config: ForecastScenarioConfig) -> ForecastResult {
        ForecastEngine.runForecast(inputs, config, computedAt: "2026-11-25T13:00:00.000Z")
    }

    static func event(_ id: String, _ month: String, label: String = "", enabled: Bool = true,
                      _ params: ForecastEvent.Params) -> ForecastEvent {
        ForecastEvent(id: id, label: label, enabled: enabled, month: month, params: params)
    }
}

nonisolated extension ForecastLayer {
    static func budget(enabled: Bool = true, carry: Bool = true) -> ForecastLayer {
        ForecastLayer(id: "budget", label: "Budget", enabled: enabled, operation: .fill,
                      params: .budget(.init(carryForwardBeyondHorizon: carry)))
    }

    static let inflation = ForecastScenarioConfig.baseline().layers[1]

    static func manual(_ id: String, _ operation: ForecastCombineOp, _ amount: Double, scope: ForecastLayerScope = .init(),
                       from: String? = nil, toMonth: String? = nil) -> ForecastLayer {
        ForecastLayer(id: id, label: id, scope: scope, from: from, toMonth: toMonth, operation: operation,
                      params: .manual(.init(amount: amount)))
    }

    static func history(_ id: String = "h", operation: ForecastCombineOp = .fill, lookback: Int = 6, method: String = "average",
                        seasonal: Bool = false, enabled: Bool = true) -> ForecastLayer {
        ForecastLayer(id: id, label: "History", enabled: enabled, operation: operation,
                      params: .history(.init(lookbackMonths: lookback, method: method, seasonal: seasonal)))
    }
}

nonisolated extension ForecastLayerScope {
    static func keys(_ keys: String...) -> ForecastLayerScope { ForecastLayerScope(lineKeys: keys) }
}

nonisolated extension ForecastScenarioConfig {
    /// A config with only the given layers and events, no inflation or returns unless asked.
    static func with(_ horizonMonths: Int, layers: [ForecastLayer] = [.budget()], events: [ForecastEvent] = [],
                     assumptions: ForecastAssumptions = ForecastSample.zero) -> ForecastScenarioConfig {
        ForecastScenarioConfig(horizonMonths: horizonMonths, assumptions: assumptions, layers: layers, events: events)
    }
}
