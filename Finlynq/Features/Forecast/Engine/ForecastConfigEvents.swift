// Mirrors the events half of src/lib/forecast/config.ts.
import Foundation

/// A named, dated change. ForecastEvents expands it at run time into lines, layers and simulate-stage changes.
nonisolated struct ForecastEvent: Hashable {
    var id: String
    var label = ""
    var enabled = true
    /// First month the event applies (`YYYY-MM`).
    var month: String
    var note: String?
    /// "user" or "assistant".
    var updatedBy = "user"
    var params: Params

    enum Params: Hashable {
        case oneOff(OneOff)
        case recurringItem(RecurringItem)
        case incomeChange(IncomeChange)
        case moveMoney(MoveMoney)
        case extraDebtPayment(ExtraDebtPayment)
        case newLoan(NewLoan)
        case refinance(Refinance)
        case buyHome(BuyHome)
        case debtStrategy(DebtStrategy)
        case retire(Retire)
    }

    /// A single amount in or out of cash. `direction` is "in" or "out".
    struct OneOff: Codable, Hashable {
        var direction: String
        var amount: Double
    }

    /// A new monthly income or expense line from the event month to `to`.
    struct RecurringItem: Hashable {
        var type: ForecastLineType
        var amount: Double
        var toMonth: String?
        /// Yearly growth; nil is the scenario's inflation, 0 is flat.
        var growthPct: Double? = 0
    }

    /// A raise, pay cut or job loss on income lines (empty is all income). `op` is "scale" (a factor) or "set" (an amount).
    struct IncomeChange: Codable, Hashable {
        var lineKeys: [String] = []
        var operation: String
        var value: Double
        var toMonth: String?
    }

    /// Cash into investments or back. `direction` is "to_investments" or "from_investments"; `frequency` "once" or "monthly".
    struct MoveMoney: Codable, Hashable {
        var direction: String
        var amount: Double
        var frequency = "monthly"
        var toMonth: String?
    }

    /// Pay more on one loan (`debt:<accountId>` or `newloan:<eventId>`), once or every month.
    struct ExtraDebtPayment: Codable, Hashable {
        var loanKey: String
        var amount: Double
        var frequency = "monthly"
        var toMonth: String?
    }

    /// A new loan in the scenario. `cashIn` puts the money in cash.
    struct NewLoan: Codable, Hashable {
        var principal: Double
        var annualRatePct: Double
        var termMonths: Int
        var cashIn = true
    }

    /// New rate and term for one loan from the event month.
    struct Refinance: Codable, Hashable {
        var loanKey: String
        var annualRatePct: Double
        var termMonths: Int
    }

    /// Down payment from cash, a mortgage, the home as an asset, yearly costs, and lines (usually rent) that stop.
    struct BuyHome: Codable, Hashable {
        var price: Double
        var downPayment: Double
        var mortgageRatePct: Double
        var mortgageTermMonths: Int
        /// Property tax, insurance and upkeep, % of the price per year (grows with inflation).
        var yearlyCostsPct = 1.5
        var stopLineKeys: [String] = []
    }

    /// An extra amount at debt every month. `method` is "snowball" (smallest balance first) or "avalanche" (highest rate first).
    struct DebtStrategy: Codable, Hashable {
        var method: String
        var extraPerMonth: Double
    }

    /// From the event month: chosen income stops (none chosen is all income), spending is scaled, pensions start,
    /// contributions stop, and a withdrawal strategy pays cash from investments.
    struct Retire: Codable, Hashable {
        var stopIncomeLineKeys: [String] = []
        /// Spending in retirement as a share of before (0.8 is 80%).
        var spendingFactor = 1.0
        var pensions: [Pension] = []
        var stopContributions = true
        var withdrawal = Withdrawal.coverShortfall
    }

    struct Pension: Hashable {
        var label = "Pension"
        /// Per month, in today's money when `growthPct` is nil (it then grows with inflation from today).
        var amount: Double
        /// When it starts; nil is the retirement month.
        var startMonth: String?
        var growthPct: Double?
    }

    enum Withdrawal: Hashable {
        /// Sell investments only when cash would go below zero.
        case coverShortfall
        /// A yearly % of investments at retirement, paid monthly.
        case fixedPct(pct: Double, growWithInflation: Bool)
        /// A fixed amount every month.
        case fixedAmount(amount: Double, growWithInflation: Bool)
    }

    var kind: String {
        switch params {
        case .oneOff: "one_off"
        case .recurringItem: "recurring_item"
        case .incomeChange: "income_change"
        case .moveMoney: "move_money"
        case .extraDebtPayment: "extra_debt_payment"
        case .newLoan: "new_loan"
        case .refinance: "refinance"
        case .buyHome: "buy_home"
        case .debtStrategy: "debt_strategy"
        case .retire: "retire"
        }
    }
}

extension ForecastEvent: Codable {
    private enum CodingKeys: String, CodingKey { case id, label, enabled, month, note, updatedBy, kind, params }

    // swiftlint:disable:next cyclomatic_complexity
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decode(String.self, forKey: .label)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        month = try container.decode(String.self, forKey: .month)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        updatedBy = try container.decode(String.self, forKey: .updatedBy)
        func decodeParams<T: Decodable>(_ type: T.Type) throws -> T { try container.decode(T.self, forKey: .params) }
        switch try container.decode(String.self, forKey: .kind) {
        case "one_off": params = .oneOff(try decodeParams(OneOff.self))
        case "recurring_item": params = .recurringItem(try decodeParams(RecurringItem.self))
        case "income_change": params = .incomeChange(try decodeParams(IncomeChange.self))
        case "move_money": params = .moveMoney(try decodeParams(MoveMoney.self))
        case "extra_debt_payment": params = .extraDebtPayment(try decodeParams(ExtraDebtPayment.self))
        case "new_loan": params = .newLoan(try decodeParams(NewLoan.self))
        case "refinance": params = .refinance(try decodeParams(Refinance.self))
        case "buy_home": params = .buyHome(try decodeParams(BuyHome.self))
        case "debt_strategy": params = .debtStrategy(try decodeParams(DebtStrategy.self))
        case "retire": params = .retire(try decodeParams(Retire.self))
        case let kind: throw DecodingError.dataCorruptedError(forKey: .kind, in: container, debugDescription: "Unknown event kind \(kind)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(label, forKey: .label)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(month, forKey: .month)
        try container.encodeIfPresent(note, forKey: .note)
        try container.encode(updatedBy, forKey: .updatedBy)
        try container.encode(kind, forKey: .kind)
        switch params {
        case .oneOff(let value): try container.encode(value, forKey: .params)
        case .recurringItem(let value): try container.encode(value, forKey: .params)
        case .incomeChange(let value): try container.encode(value, forKey: .params)
        case .moveMoney(let value): try container.encode(value, forKey: .params)
        case .extraDebtPayment(let value): try container.encode(value, forKey: .params)
        case .newLoan(let value): try container.encode(value, forKey: .params)
        case .refinance(let value): try container.encode(value, forKey: .params)
        case .buyHome(let value): try container.encode(value, forKey: .params)
        case .debtStrategy(let value): try container.encode(value, forKey: .params)
        case .retire(let value): try container.encode(value, forKey: .params)
        }
    }
}

// `growthPct` is sent as null rather than left out: the server reads a missing one as its default (0 for a
// recurring item), not as "use inflation".
extension ForecastEvent.RecurringItem: Codable {
    private enum CodingKeys: String, CodingKey { case type, amount, toMonth = "to", growthPct }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(ForecastLineType.self, forKey: .type)
        amount = try container.decode(Double.self, forKey: .amount)
        toMonth = try container.decodeIfPresent(String.self, forKey: .toMonth)
        growthPct = try container.decodeIfPresent(Double.self, forKey: .growthPct)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try container.encode(amount, forKey: .amount)
        try container.encodeIfPresent(toMonth, forKey: .toMonth)
        try container.encode(growthPct, forKey: .growthPct)
    }
}

extension ForecastEvent.Pension: Codable {
    private enum CodingKeys: String, CodingKey { case label, amount, startMonth, growthPct }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        label = try container.decode(String.self, forKey: .label)
        amount = try container.decode(Double.self, forKey: .amount)
        startMonth = try container.decodeIfPresent(String.self, forKey: .startMonth)
        growthPct = try container.decodeIfPresent(Double.self, forKey: .growthPct)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(label, forKey: .label)
        try container.encode(amount, forKey: .amount)
        try container.encodeIfPresent(startMonth, forKey: .startMonth)
        try container.encode(growthPct, forKey: .growthPct)
    }
}

extension ForecastEvent.Withdrawal: Codable {
    private enum CodingKeys: String, CodingKey { case method, pct, amount, growWithInflation }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .method) {
        case "fixed_pct":
            self = .fixedPct(pct: try container.decode(Double.self, forKey: .pct),
                             growWithInflation: try container.decode(Bool.self, forKey: .growWithInflation))
        case "fixed_amount":
            self = .fixedAmount(amount: try container.decode(Double.self, forKey: .amount),
                                growWithInflation: try container.decode(Bool.self, forKey: .growWithInflation))
        default: self = .coverShortfall
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .coverShortfall: try container.encode("cover_shortfall", forKey: .method)
        case .fixedPct(let pct, let grow):
            try container.encode("fixed_pct", forKey: .method)
            try container.encode(pct, forKey: .pct)
            try container.encode(grow, forKey: .growWithInflation)
        case .fixedAmount(let amount, let grow):
            try container.encode("fixed_amount", forKey: .method)
            try container.encode(amount, forKey: .amount)
            try container.encode(grow, forKey: .growWithInflation)
        }
    }
}

extension ForecastEvent.IncomeChange {
    private enum CodingKeys: String, CodingKey { case lineKeys, operation = "op", value, toMonth = "to" }
}

extension ForecastEvent.MoveMoney {
    private enum CodingKeys: String, CodingKey { case direction, amount, frequency, toMonth = "to" }
}

extension ForecastEvent.ExtraDebtPayment {
    private enum CodingKeys: String, CodingKey { case loanKey, amount, frequency, toMonth = "to" }
}
