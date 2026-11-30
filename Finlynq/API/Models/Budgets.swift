import Foundation

// MARK: Budgets (GET /api/budgets/month, enveloped)

/// `POST /api/budgets/fill` for one month's spending lines from the average of the months before it.
/// `preview: true` returns the rows without saving them.
nonisolated struct BudgetFillRequest: Encodable, Equatable {
    struct Source: Encodable, Equatable {
        var kind = "average"
        var months: Int
    }

    var months: [String]
    var source: Source
    var overwrite: Bool
    var preview: Bool
}

nonisolated struct BudgetFillResult: Decodable {
    struct Row: Decodable {
        let key: String
        let name: String
        let month: String
        let amount: Double
        let previous: Double?
    }

    let rows: [Row]
    let applied: Bool
    let total: Double
    let currency: String
}

nonisolated struct BudgetMonth: Decodable {
    let month: String
    let currency: String
    let summary: Summary
    let income: [Group]
    let spending: [Group]
    let debt: [Debt]
    /// Server counts for the filter chips. Missing on older servers.
    let counts: Counts?

    struct Counts: Decodable {
        let notBudgeted: Int?
        let overspent: Int?
    }

    struct Summary: Decodable {
        let plannedIncome: Double
        let receivedIncome: Double
        let plannedSpending: Double
        let spent: Double
        let plannedDebt: Double
        let paidDebt: Double
        let leftToPlan: Double
        let netCashFlow: Double
    }

    struct Debt: Decodable, Identifiable {
        let accountId: Int
        let name: String
        let planned: Double
        let paid: Double
        let dueDates: [String]?
        var id: Int { accountId }
    }

    struct Group: Decodable, Identifiable, BudgetFigures {
        let key: String
        let name: String
        let budgeted: Double?
        let actual: Double
        let left: Double?
        let carriedIn: Double?
        let rollover: Bool?
        let status: String
        let lines: [Line]
        var average3: Double?
        var id: String { key }
    }

    struct Line: Decodable, Identifiable, BudgetFigures {
        let key: String
        let name: String
        let budgeted: Double?
        let actual: Double
        let left: Double?
        /// Money a rollover line brought from last month (negative when it overspent). Nil without rollover.
        let carriedIn: Double?
        /// Rollover is set per month, so it can differ between months for the same line.
        let rollover: Bool?
        let status: String
        var categoryId: Int?
        /// Average spending of the three months before this one.
        var average3: Double?
        /// "carry" or "reset": whether a rollover line carries overspending into next month.
        var rolloverNegative: String?
        /// The line's budget rules this month (BudgetRuleEndpoints.swift). Nil without rules or on an older server.
        var plan: BudgetLinePlan?
        var id: String { key }
    }
}

nonisolated extension BudgetMonth {
    /// The month's spending as one budget: planned spending, spent, and the money the spending groups carried in.
    /// "Left to spend" is its `remaining` on every platform.
    struct Total: BudgetFigures {
        let budgeted: Double?
        let actual: Double
        let left: Double?
        let carriedIn: Double?
    }

    var spendingTotal: Total {
        Total(budgeted: summary.plannedSpending, actual: summary.spent, left: nil,
              carriedIn: spending.compactMap(\.carriedIn).reduce(0, +))
    }
}

/// The figures budget lines and groups share, and what is left of them.
nonisolated protocol BudgetFigures {
    var budgeted: Double? { get }
    var actual: Double { get }
    var left: Double? { get }
    var carriedIn: Double? { get }
}

nonisolated extension BudgetFigures {
    /// What the month can spend: its own budget plus the money carried in.
    var available: Double { (budgeted ?? 0) + (carriedIn ?? 0) }

    /// What is left: the server's `left` (budget plus carried in, less spent), else budget less spent.
    var remaining: Double { left ?? available - actual }

    /// A budget of its own, or a rollover line with money carried in and no budget this month.
    var isBudgeted: Bool { (budgeted ?? 0) > 0 || (carriedIn ?? 0) > 0 }
}
