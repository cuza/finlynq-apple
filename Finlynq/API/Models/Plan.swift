import Foundation

// MARK: Spotlight, subscriptions, recurring (GET /api/spotlight, /api/subscriptions, /api/recurring)

nonisolated struct SpotlightItem: Decodable, Identifiable, Hashable {
    let id: String
    let type: String
    let severity: String
    let title: String
    let description: String
    let actionUrl: String?
    let amount: Double?
    let currency: String?
}

nonisolated struct Subscription: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String?
    let amount: Double
    let currency: String
    let frequency: String
    let categoryId: Int?
    let categoryName: String?
    let accountId: Int?
    let accountName: String?
    let nextDate: String?
    let status: String
    let cancelReminderDate: String?
    let notes: String?
    let displayCurrency: String?
    let displayAmount: Double?
    var displayName: String { name ?? "Subscription \(id)" }
}

nonisolated struct SubscriptionInput: Encodable {
    var name: String
    var amount: Double
    var currency: String?
    var frequency: String?
    var categoryId: Int?
    var accountId: Int?
    var nextDate: String?
    var notes: String?
    /// "active" or "paused". Nil leaves it as it is.
    var status: String?
}

/// A repeating payee the server found in the ledger.
nonisolated struct RecurringSuggestion: Decodable, Identifiable, Hashable {
    let payee: String
    let avgAmount: Double
    let currency: String?
    let avgAmountDisplay: Double?
    let frequency: String
    let count: Int
    let lastDate: String?
    let nextDate: String?
    let accountId: Int?
    let categoryId: Int?
    var id: String { "\(payee)|\(accountId ?? 0)|\(frequency)" }
}

// MARK: Goals and loans

nonisolated struct Goal: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String?
    let type: String
    let targetAmount: Double
    let currency: String
    let deadline: String?
    let accountId: Int?
    let accountIds: [Int]?
    let accounts: [String]?
    let priority: Int?
    let status: String
    let note: String?
    let currentAmount: Double
    let percentComplete: Double?
    let remaining: Double?
    let monthlyNeeded: Double?
    let displayCurrency: String?
    let targetAmountDisplay: Double?
    let currentAmountDisplay: Double?
    /// "balance" or "growth". A growth goal's `currentAmount` is what the linked accounts gained since `startDate`
    /// (`YYYY-MM-DD`), and can be negative; `startAmount` is their balance then, `balanceNow` today. Missing on older
    /// servers.
    let progressMode: String?
    let startDate: String?
    let startAmount: Double?
    let balanceNow: Double?
    /// Each linked account with how much of it the goal counts. Missing on older servers, where every link counts the
    /// whole account.
    let accountLinks: [AccountLink]?
    var displayName: String { name ?? "Goal \(id)" }
    var isGrowth: Bool { progressMode == "growth" }

    struct AccountLink: Decodable, Hashable {
        let accountId: Int
        let accountName: String?
        /// "percent" or "amount" (in the goal's currency); nil counts the whole account.
        let allocationKind: String?
        let allocationValue: Double?
        /// False when the server stores an allocation but counts the whole account (a debt in a debt payoff goal).
        let allocationApplied: Bool?
        /// What this account counts toward the goal, in the goal's currency.
        let countedAmount: Double?
        /// The account's balance now, in its own currency.
        let accountBalance: Double?
        let accountCurrency: String?
        /// Every open goal's claim on the account. Nil for a debt.
        let claims: AccountClaims?
    }

    /// Every open goal's claim on one account, in the account's currency.
    struct AccountClaims: Decodable, Hashable {
        /// The goals claim more than the account holds, or count it more than once.
        let overAllocated: Bool
        /// What no goal counts: the balance less every claim. Negative when the goals claim more than it holds.
        var unallocated: Double?
        /// Every claim added up, and the balance goals' percents of the account (a whole account is 100).
        var claimed: Double?
        var percentClaimed: Double?
    }
}

/// One of `accountLinks` in a goal write: the account and how much of it the goal counts. No kind is the whole account.
nonisolated struct GoalLinkInput: Encodable, Equatable {
    let accountId: Int
    var allocationKind: String?
    var allocationValue: Double?
}

/// `POST /api/goals`. The server picks the currency from the first linked account, else the display currency.
nonisolated struct GoalInput: Encodable, Equatable {
    var name: String
    var type: String
    var targetAmount: Double
    /// `YYYY-MM-DD`; omitted for a goal without a date.
    var deadline: String?
    var accountIds: [Int]?
    /// The same accounts with what each counts. Newer servers use these over `accountIds`; older servers ignore them.
    var accountLinks: [GoalLinkInput]?
    var note: String?
    /// "balance" or "growth". A growth goal needs `startDate` (`YYYY-MM-DD`, not in the future) and a linked account,
    /// or the server answers 400 with a message to show.
    var progressMode: String?
    var startDate: String?
}

/// `PUT /api/goals`: only the fields that are set change. `deadline: ""` clears the date; `accountIds` replaces the links.
nonisolated struct GoalUpdate: Encodable, Equatable {
    let id: Int
    var name: String?
    var type: String?
    var targetAmount: Double?
    var deadline: String?
    var accountIds: [Int]?
    /// The same accounts with their allocations, so an edit keeps what each counts. Newer servers use these over
    /// `accountIds`, which alone resets every link to the whole account; older servers ignore them.
    var accountLinks: [GoalLinkInput]?
    /// "active" or "completed".
    var status: String?
    var note: String?
    var progressMode: String?
    var startDate: String?
}

nonisolated struct Loan: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String?
    /// What the user calls the loan. Newer servers send the label ("Mortgage", "Car loan") as both `type` and `label`;
    /// older ones send a key such as "mortgage" or "student_loan" in `type` only.
    let type: String
    let label: String?
    /// "standard" (paid down to 0) or "balloon" (a lump sum, `residualValue`, at the end). Missing on older servers.
    let repayment: String?
    /// The exact number of payments, when the loan was entered that way.
    let paymentCount: Int?
    /// The expense category the loan's interest is booked under.
    let interestCategoryId: Int?
    let accountId: Int?
    let accountName: String?
    let currency: String
    let principal: Double
    let annualRate: Double
    let termMonths: Int?
    let startDate: String
    let paymentAmount: Double?
    let paymentFrequency: String?
    let extraPayment: Double?
    let residualValue: Double?
    let note: String?
    let interestMethod: String?
    let interestAmount: Double?
    let monthlyPayment: Double?
    let paymentPerPeriod: Double?
    let monthlyEquivalentPayment: Double?
    let totalInterest: Double?
    let payoffDate: String?
    let remainingBalance: Double?
    let principalPaid: Double?
    let interestPaid: Double?
    let periodsRemaining: Int?
    let scheduleMode: String?
    let effectiveAnnualRate: Double?
    let displayCurrency: String?
    let remainingBalanceDisplay: Double?
    let monthlyEquivalentPaymentDisplay: Double?
    let totalInterestDisplay: Double?
    var displayName: String { name ?? "Loan \(id)" }
}

/// `POST /api/loans`: a new loan. Give `termMonths`, `paymentCount` or `paymentAmount`; the server solves the rest.
/// `label` and `type` carry the same value: newer servers read `label`, older ones need `type`. `repayment` is
/// "standard" or "balloon"; a balloon loan needs `residualValue` above 0. Older servers ignore the newer fields.
nonisolated struct LoanInput: Encodable {
    var name: String
    var type: String
    var label: String
    var repayment = "standard"
    var accountId: Int?
    var currency: String
    var principal: Double
    var annualRate: Double
    var termMonths: Int?
    var paymentCount: Int?
    var startDate: String
    var paymentAmount: Double?
    var paymentFrequency: String
    var extraPayment: Double
    var residualValue: Double?
    var interestCategoryId: Int?
    var note: String?
}

/// `PUT /api/loans`: the loan's id and only the fields being changed. Nil fields are left out of the body; the
/// double optionals send `null` for `.some(nil)`, which clears the field (unlinks the account, drops the term).
nonisolated struct LoanUpdate: Encodable {
    let id: Int
    var name: String?
    var label: String?
    var type: String?
    var repayment: String?
    var accountId: Int??
    var principal: Double?
    var residualValue: Double?
    var startDate: String?
    var paymentFrequency: String?
    var termMonths: Int??
    var paymentCount: Int??
    var paymentAmount: Double??
    var annualRate: Double?
    var extraPayment: Double?
    var interestCategoryId: Int??
    var note: String?
}

/// `POST /api/loans` with `action: "amortization"`.
nonisolated struct Amortization: Decodable {
    let monthlyPayment: Double
    let paymentPerPeriod: Double?
    /// The sum of every payment, an amount (not a count).
    let totalPayments: Double?
    let totalInterest: Double
    let payoffDate: String
    let schedule: [Row]
    let monthlyAccrual: [Accrual]?

    struct Row: Decodable, Identifiable, Hashable {
        let period: Int
        let date: String
        let payment: Double
        let principal: Double
        let interest: Double
        let extraPayment: Double?
        let balance: Double
        var id: Int { period }
    }

    struct Accrual: Decodable, Hashable {
        let month: String
        let interest: Double
    }
}

// MARK: Reports (GET /api/reports?type=income-statement)

nonisolated struct IncomeStatement: Decodable {
    let displayCurrency: String
    let income: [Line]
    let expenses: [Line]
    let totalIncome: Double
    let totalExpenses: Double
    let netSavings: Double
    let savingsRate: Double
    let unrealized: Unrealized?

    struct Line: Decodable, Identifiable, Hashable {
        let categoryId: Int?
        let categoryGroup: String
        let categoryName: String
        let total: Double
        let count: Int
        var id: String { "\(categoryId ?? 0)|\(categoryName)" }
    }

    struct Unrealized: Decodable {
        let totals: Totals
    }

    struct Totals: Decodable {
        let costBasis: Double
        let marketValue: Double
        let valuationGL: Double
        let fxGL: Double
        let totalGL: Double
    }
}

// MARK: Trends (GET /api/reports/trends?period=monthly)

/// Income and expenses per category with a value for each month. Months without activity are missing from `periods`.
nonisolated struct Trends: Decodable {
    let displayCurrency: String
    let timeseries: [Period]
    let income: [Line]
    let expenses: [Line]

    struct Period: Decodable, Hashable {
        /// `YYYY-MM`.
        let period: String
        let income: Double
        let expenses: Double
    }

    struct Line: Decodable, Identifiable, Hashable {
        let name: String
        let group: String?
        let categoryId: Int?
        let total: Double
        let count: Int
        /// Amount per `YYYY-MM`, positive for both income and expenses.
        let periods: [String: Double]
        var id: String { "\(categoryId ?? 0)|\(name)" }
    }
}
