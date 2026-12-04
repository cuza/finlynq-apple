// Mirrors src/lib/forecast/types.ts, and the snapshot reading in src/lib/forecast/snapshot.ts.
import Foundation

nonisolated struct ForecastLineDef: Codable, Hashable {
    /// `c:<categoryId>`, `g:<group>`, `debt:<accountId>`, or `ev:<eventId>` for a line an event adds.
    var key: String
    var label: String
    var type: ForecastLineType
    var group: String
}

nonisolated struct ForecastBudgetSeries: Codable, Hashable {
    /// Budget per month (`YYYY-MM`), only months that have one.
    var months: [String: Double]
    /// Last month the budget itself covers; months after it may be carried.
    var carryFrom: String?
    var carryAmount: Double?
}

nonisolated struct ForecastLoanInput: Codable, Hashable {
    struct Month: Codable, Hashable {
        var payment: Double
        var interest: Double
        var principal: Double
        var balance: Double
    }

    struct Terms: Codable, Hashable {
        var annualRatePct: Double
        var monthlyPayment: Double
        var residual: Double
        /// False for a hand-typed schedule, a flat or total interest method, or an account with several loans.
        var reamortizable: Bool
    }

    var accountId: Int
    var label: String
    /// Owed today.
    var openingBalance: Double
    /// "account", "projection" or "fixed".
    var balanceSource: String
    /// Per month from the start month on.
    var months: [String: Month]
    /// Fixed monthly payment for a debt account with no loan schedule.
    var fixedPayment: Double?
    var terms: Terms?
}

nonisolated enum ForecastPool: String, Codable, Hashable { case cash, investments, otherAssets, loans, otherLiabilities }

nonisolated struct ForecastPoolAccount: Codable, Hashable {
    var id: Int
    var label: String
    var pool: ForecastPool
    var balance: Double
}

/// The snapshot of real data `GET /api/forecast/run` sends, so the engine can re-run on the device. Money is in `currency`.
nonisolated struct ForecastInputs: Codable, Hashable {
    struct LeftOut: Codable, Hashable {
        var key: String
        var label: String
        var reason: String
    }

    var inputsAsOf: String
    var today: String
    /// First forecast month (next month); opening balances are today's.
    var startMonth: String
    var birthYear: Int?
    var currency: String
    var maxHorizonMonths: Int
    var budgetHorizonEnd: String
    var lines: [ForecastLineDef]
    var budget: [String: ForecastBudgetSeries]
    /// Budget per line for the current month, only to explain blank lines.
    var currentMonthBudget: [String: Double]?
    var loans: [ForecastLoanInput]
    var accounts: [ForecastPoolAccount]
    /// Complete months before the forecast, oldest first.
    var historyMonths: [String]
    var history: [String: [String: Double]]
    var pastBudget: [String: [String: Double]]
    var scheduled: [String: [String: Double]]
    var notes: [String]
    var leftOut: [LeftOut]
}

nonisolated struct ForecastTraceStep: Hashable {
    var layerId: String
    var label: String
    var operation: ForecastCombineOp
    var before: Double?
    var after: Double?
    var detail: String?
}

nonisolated struct ForecastLineResult: Codable, Hashable {
    var key: String
    var label: String
    var type: ForecastLineType
    var group: String
    /// One per month; nil is blank (no layer gave it a value).
    var amounts: [Double?]
    var total: Double
}

nonisolated struct ForecastMilestone: Codable, Hashable {
    enum Kind: String, Codable, Hashable {
        case loanPaidOff = "loan_paid_off", debtFree = "debt_free", cashNegative = "cash_negative"
        case investmentsDepleted = "investments_depleted", retired, moneyRunsOut = "money_runs_out"
    }

    var kind: Kind
    var month: String
    var label: String
    var ref: String?
}

nonisolated struct ForecastWarning: Codable, Hashable {
    var code: String
    var message: String
    var ref: String?
}

/// Assets positive, liabilities as positive amounts owed.
nonisolated struct ForecastSeriesBlock: Codable, Hashable {
    var cash: [Double]
    var investments: [Double]
    var otherAssets: [Double]
    var loans: [Double]
    var otherLiabilities: [Double]
    var netWorth: [Double]
}

nonisolated struct ForecastOpeningBalances: Codable, Hashable {
    var cash: Double
    var investments: Double
    var otherAssets: Double
    var loans: Double
    var otherLiabilities: Double
    var netWorth: Double
}

nonisolated struct ForecastTotals: Hashable {
    var income: [Double]
    var expense: [Double]
    var debtPayment: [Double]
    /// Interest inside loan payments (not a cash flow).
    var interest: [Double]
    /// Income minus expense minus debt payments.
    var net: [Double]
    /// Sold from investments to cover cash.
    var drawn: [Double]
    /// Moved from cash into investments by events (negative is taken out).
    var toInvestments: [Double]
    /// Cash spent buying assets.
    var purchases: [Double]
    /// Loan money received in cash.
    var borrowed: [Double]
    /// Paid from investments to cash by a retirement withdrawal strategy.
    var withdrawn: [Double]

    init(months count: Int) {
        let zeros = [Double](repeating: 0, count: count)
        (income, expense, debtPayment, interest, net, drawn) = (zeros, zeros, zeros, zeros, zeros, zeros)
        (toInvestments, purchases, borrowed, withdrawn) = (zeros, zeros, zeros, zeros)
    }
}

nonisolated struct ForecastResult: Hashable {
    struct Layer: Codable, Hashable {
        var id: String
        var kind: String
        var label: String
        var enabled: Bool
    }

    struct Loan: Codable, Hashable {
        var key: String
        var accountId: Int?
        var label: String
        var openingBalance: Double
        var payoffMonth: String?
        var interestTotal: Double
        var isNew: Bool
    }

    struct Event: Codable, Hashable {
        var id: String
        var kind: String
        var label: String
        var month: String
        var enabled: Bool
    }

    struct Retirement: Codable, Hashable {
        var month: String
        var age: Int?
        var investmentsAtRetirement: Double
        var netWorthAtRetirement: Double
        /// First month money runs out after retiring; nil is not within the forecast.
        var runsOutMonth: String?
        var runsOutAge: Int?
        var horizonEndMonth: String
        var horizonEndAge: Int?
    }

    struct BlankLine: Codable, Hashable {
        var key: String
        var label: String
        var type: ForecastLineType
    }

    var resultSchemaVersion: Int
    var engineVersion: Int
    var computedAt: String
    var inputsAsOf: String
    var currency: String
    var startMonth: String
    var months: [String]
    var assumptions: ForecastAssumptions
    var shortfall: ForecastShortfall
    var layers: [Layer]
    var lines: [ForecastLineResult]
    var totals: ForecastTotals
    /// Today's balances (the starting point).
    var opening: ForecastOpeningBalances
    var balances: ForecastSeriesBlock
    var loans: [Loan]
    var events: [Event]
    var birthYear: Int?
    /// Set when the scenario has a retire event inside the horizon.
    var retirement: Retirement?
    var milestones: [ForecastMilestone]
    var warnings: [ForecastWarning]
    /// Divide a month's money by this to show it in today's money.
    var deflator: [Double]
    /// Lines with no value in any month.
    var blankLines: [BlankLine]
}

// A snapshot frozen by an older engine can lack later totals and fields. They read as neutral values (zeros, ones,
// empty lists, nil), the way the server's snapshot upgrade fills them, so every reader can rely on them.

extension ForecastTotals: Codable {
    private enum CodingKeys: String, CodingKey {
        case income, expense, debtPayment, interest, net, drawn, toInvestments, purchases, borrowed, withdrawn
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let count = try container.decode([Double].self, forKey: .income).count
        func arr(_ key: CodingKeys) throws -> [Double] {
            let value = try container.decodeIfPresent([Double].self, forKey: key)
            return value?.count == count ? value! : [Double](repeating: 0, count: count)
        }
        (income, expense, debtPayment, interest, net) = try (arr(.income), arr(.expense), arr(.debtPayment), arr(.interest), arr(.net))
        (drawn, toInvestments, purchases, borrowed, withdrawn) =
            try (arr(.drawn), arr(.toInvestments), arr(.purchases), arr(.borrowed), arr(.withdrawn))
    }
}

extension ForecastResult: Codable {
    private enum CodingKeys: String, CodingKey {
        case resultSchemaVersion, engineVersion, computedAt, inputsAsOf, currency, startMonth, months, assumptions, shortfall
        case layers, lines, totals, opening, balances, loans, events, birthYear, retirement, milestones, warnings, deflator
        case blankLines
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        resultSchemaVersion = try container.decode(Int.self, forKey: .resultSchemaVersion)
        engineVersion = try container.decode(Int.self, forKey: .engineVersion)
        computedAt = try container.decode(String.self, forKey: .computedAt)
        inputsAsOf = try container.decode(String.self, forKey: .inputsAsOf)
        currency = try container.decode(String.self, forKey: .currency)
        startMonth = try container.decode(String.self, forKey: .startMonth)
        months = try container.decode([String].self, forKey: .months)
        assumptions = try container.decode(ForecastAssumptions.self, forKey: .assumptions)
        shortfall = try container.decode(ForecastShortfall.self, forKey: .shortfall)
        layers = try container.decode([Layer].self, forKey: .layers)
        lines = try container.decode([ForecastLineResult].self, forKey: .lines)
        totals = try container.decode(ForecastTotals.self, forKey: .totals)
        opening = try container.decode(ForecastOpeningBalances.self, forKey: .opening)
        balances = try container.decode(ForecastSeriesBlock.self, forKey: .balances)
        loans = try container.decodeIfPresent([Loan].self, forKey: .loans) ?? []
        events = try container.decodeIfPresent([Event].self, forKey: .events) ?? []
        birthYear = try container.decodeIfPresent(Int.self, forKey: .birthYear)
        retirement = try container.decodeIfPresent(Retirement.self, forKey: .retirement)
        milestones = try container.decodeIfPresent([ForecastMilestone].self, forKey: .milestones) ?? []
        warnings = try container.decodeIfPresent([ForecastWarning].self, forKey: .warnings) ?? []
        let deflator = try container.decodeIfPresent([Double].self, forKey: .deflator)
        self.deflator = deflator?.count == months.count ? deflator! : [Double](repeating: 1, count: months.count)
        blankLines = try container.decodeIfPresent([BlankLine].self, forKey: .blankLines) ?? []
    }
}
