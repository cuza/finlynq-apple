import Foundation

nonisolated enum AppRoute: Hashable, Codable {
    case home, activity, review, budget, bills, goals, accounts, investments, debts, insights
    case forecast
    case account(Int), transaction(Int), category(Int), goal(Int), holding(String), loan(Int)
    case statement, netWorth, tax, calendar, applePay, categories
    /// Settings > Payees & tags.
    case payeesTags
    /// One category's transactions from `start` through `end`, `YYYY-MM-DD`.
    case categorySpending(Int, start: String, end: String)
    /// Activity on this month with its Uncategorized filter on.
    case uncategorized
    /// Home's "Show all" list of what needs attention.
    case attention
    /// Settings > Auto-categorize rules.
    case rules

    var title: String {
        switch self {
        case .home: "Home"
        case .activity, .uncategorized: "Activity"
        case .review: "Review"
        case .budget: "Budget"
        case .bills: "Bills"
        case .goals: "Goals"
        case .forecast: "Forecast"
        case .accounts: "Accounts"
        case .investments: "Investments"
        case .debts: "Debts"
        case .insights: "Insights"
        case .account: "Account"
        case .transaction: "Transaction"
        case .category, .categorySpending: "Category"
        case .goal: "Goal"
        case .holding: "Holding"
        case .loan: "Loan"
        case .statement: "Statement"
        case .netWorth: "Net worth"
        case .tax: "Tax"
        case .calendar: "Calendar"
        case .applePay: "Apple Pay"
        case .categories: "Categories"
        case .payeesTags: "Payees & tags"
        case .rules: "Auto-categorize rules"
        case .attention: "Needs attention"
        }
    }
}
