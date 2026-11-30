import Foundation

// Budget rule models (server src/app/api/budgets/{rules,adjust}). Amounts are in the display currency.

/// A line's budget rules for the month, on each line of `/api/budgets/month`. `open` is the current month or later;
/// a month that has ended is a plain value, so its `fromRules` is nil.
nonisolated struct BudgetLinePlan: Decodable, Equatable {
    let ruleCount: Int
    /// What the rules active this month add up to; nil when none is.
    let fromRules: Double?
    /// Typed on top of the rules; negative takes off.
    let adjustment: Double
    /// "Use only this amount": the rules are ignored this month.
    let override: Bool
    let open: Bool

    /// Rules make this month's budget: an open month a rule covers, or one set to "only this amount".
    var ruleMade: Bool { open && (fromRules != nil || override) }
}

nonisolated struct BudgetRuleIncrease: Codable, Equatable {
    /// "percent" or "amount".
    var mode: String
    /// 3 is +3%; negative lowers.
    var value: Double
    /// "month" or "year".
    var every: String
    /// 1 to 12, the month a yearly step lands in.
    var stepMonth: Int?
}

/// A rule as the server takes it: an amount from a start month to an optional end month, with an optional increase.
nonisolated struct BudgetRuleInput: Encodable, Equatable {
    var amount: Double
    var startMonth: String
    var endMonth: String?
    var increase: BudgetRuleIncrease?
}

nonisolated struct BudgetRule: Decodable, Identifiable, Equatable {
    let id: Int
    let key: String
    let amount: Double
    let currency: String
    let startMonth: String
    let endMonth: String?
    let increase: BudgetRuleIncrease?
    /// The rule's amount in the first month of the view, nil when it isn't active then.
    let fromMonthAmount: Double?

    var input: BudgetRuleInput { .init(amount: amount, startMonth: startMonth, endMonth: endMonth, increase: increase) }
}

/// `GET /api/budgets/rules?key=&month=`: a line's rules and its next 12 months.
nonisolated struct BudgetRulesView: Decodable {
    struct Month: Decodable, Identifiable, Equatable {
        let month: String
        let fromRules: Double
        let adjustment: Double
        let override: Bool
        let total: Double?
        var id: String { month }
    }

    let key: String
    let currency: String
    /// The first month shown: the month asked for, or the current month when that has ended.
    let from: String
    let rules: [BudgetRule]
    let months: [Month]
}

/// `PUT /api/budgets/adjust` on an open month a rule covers.
nonisolated enum BudgetAdjustment: Equatable {
    /// Added to the rules' amount. `stopOnly` also turns "only this amount" off.
    case adjust(Double, stopOnly: Bool)
    /// "Use only this amount": the rules are ignored this month.
    case only(Double)
}
