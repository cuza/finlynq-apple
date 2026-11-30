import Foundation

/// One category's month (CategoryDetailView, MacCategory), as pure functions of the loaded data and a passed-in
/// "today".
nonisolated enum CategoryDetailModel {
    private static let calendar = Calendar(identifier: .gregorian)

    struct Data {
        let budget: BudgetMonth
        let trends: Trends
        /// The last 12 months of this category's transactions; nil when that request failed.
        let transactions: [Transaction]?
        /// The category's budget rules, when it has any and they loaded.
        var rules: BudgetRulesView?
    }

    struct Figures {
        let line: BudgetMonth.Line?
        let group: String
        let spent: Double
        let budgeted: Double
        /// Spending per month key, months without spending left out.
        let byMonth: [String: Double]
        let usual: StatementModel.Usual?
        let lastYear: Double?
        var rules: BudgetRulesView?

        /// Budget plus money carried in, what is left of it, and whether either exists (`BudgetFigures`).
        var available: Double { line?.available ?? 0 }
        var left: Double { line?.remaining ?? -spent }
        var hasBudget: Bool { line?.isBudgeted ?? false }
    }

    /// The 12 month keys that end with `month`, oldest first.
    static func months(_ month: Date) -> [String] {
        StatementModel.months(from: calendar.date(byAdding: .month, value: -11, to: month) ?? month, to: month)
    }

    /// The first day of those 12 months and the last day of `month`, for the trends and transactions loads.
    static func range(_ month: Date) -> (start: String, end: String) {
        let start = months(month).first.map { $0 + "-01" } ?? APIDate.string(month)
        let end = calendar.dateInterval(of: .month, for: month).map { APIDate.string($0.end.addingTimeInterval(-1)) } ?? start
        return (start, end)
    }

    /// The category's transactions over the 12 months.
    static func transactionQuery(categoryId: Int, month: Date) -> TransactionQuery {
        let range = range(month)
        return TransactionQuery(categoryId: categoryId, startDate: range.start, endDate: range.end, limit: 500)
    }

    /// The month's figures: the budget line (by category id, else its `c:<id>` key), what was spent, the 12 months'
    /// spending, the usual month and the same month last year. `group` is the category's own group, when known.
    static func figures(_ data: Data, categoryId: Int, group: String?, month: Date, today: Date) -> Figures {
        let pair = data.budget.spending.flatMap { group in group.lines.map { (group, $0) } }
            .first { $0.1.categoryId == categoryId || $0.1.key == "c:\(categoryId)" }
        let months = months(month)
        let key = BudgetModel.monthKey(month)
        let trend = data.trends.expenses.first { $0.categoryId == categoryId }
        let byMonth = (trend?.periods ?? [:]).filter { months.contains($0.key) && $0.value != 0 }
        let spent = pair?.1.actual ?? byMonth[key] ?? 0
        let lastYearKey = calendar.date(byAdding: .year, value: -1, to: month).map(BudgetModel.monthKey)
        return Figures(
            line: pair?.1, group: group ?? pair?.0.name ?? "", spent: spent, budgeted: pair?.1.budgeted ?? 0,
            byMonth: byMonth,
            usual: StatementModel.usual(spent, periods: byMonth, month: key, share: StatementModel.monthShare(from: month, through: today)),
            lastYear: lastYearKey.flatMap { trend?.periods[$0] }, rules: data.rules
        )
    }

    /// The month's transactions, from the 12 months loaded.
    static func monthRows(_ transactions: [Transaction], month: String) -> [Transaction] {
        transactions.filter { $0.date.hasPrefix(month) }
    }

    /// What `rows` add up to, with their currency. Nil when they mix currencies, which would need converting first.
    static func total(_ rows: [Transaction]) -> (amount: Double, currency: String)? {
        let codes = Set(rows.map(\.currency))
        guard codes.count == 1, let code = codes.first else { return nil }
        return (rows.reduce(0) { $0 + $1.amount }, code)
    }

    /// "₹30,000 from a rule, +₹1,000 this month", "Only this amount this month", "a month" or how to set one, under the
    /// Mac page's Budget figure.
    static func budgetDetail(_ figures: Figures, currency: String) -> String {
        guard let plan = figures.line?.plan, plan.ruleMade else {
            return figures.budgeted > 0 ? "a month" : "Set one from the Budget button"
        }
        if plan.override { return "Only this amount this month" }
        let rules = "\((plan.fromRules ?? 0).wholeMoney(currency)) from \(plan.ruleCount == 1 ? "a rule" : "rules")"
        return plan.adjustment == 0 ? rules : "\(rules), \(signed(plan.adjustment, currency: currency)) this month"
    }

    /// "+$20" or "−$20".
    static func signed(_ value: Double, currency: String) -> String { (value > 0 ? "+" : "") + value.wholeMoney(currency) }

    /// The 3-month average to offer in place of the budget: above 0 and not the budget already, in whole units.
    static func averageToOffer(_ figures: Figures) -> Double? {
        guard let average = figures.line?.average3, average > 0, average.rounded() != figures.budgeted.rounded() else { return nil }
        return average
    }
}
