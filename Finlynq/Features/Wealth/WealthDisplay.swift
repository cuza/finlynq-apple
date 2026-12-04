import Foundation

// What the Wealth screens show for accounts, holdings and debts, as pure functions of the loaded data. A value the
// server sent still encrypted ("v1:...") is never shown: the app has no key to read it.

nonisolated extension Dashboard.Balance {
    /// The alias after the name in grey, as in "Chequing (4821)": nil when blank, the same as the name, or encrypted.
    var shownAlias: String? { WealthModel.aliasSuffix(alias, name: name) }
    /// The account's group, or "" while it is encrypted.
    var shownGroup: String { accountGroup.readable ?? "" }
}

nonisolated extension PortfolioOverview.Holding {
    /// The ticker, else the name: how every list and page titles a holding.
    var title: String { symbol?.readable ?? name.readable ?? "Holding" }
    /// The security's long name, else the holding's name when it isn't the ticker. Nil when neither is readable.
    var longName: String? { description?.readable ?? (name == symbol ? nil : name.readable) }
    /// The line under the ticker in the holdings list: the long name, else the kind for crypto, cash and metals. With
    /// no fund name, "Stock" under an ETF's ticker says nothing true, so only kinds that differ from a listed security
    /// get a label.
    var listSubtitle: String {
        if let description = description?.readable, !description.isEmpty, description != symbol { return description }
        if name != symbol, let name = name.readable { return name }
        return ["crypto": "Crypto", "cash": "Cash", "metal": "Metal"][assetType] ?? ""
    }
}

nonisolated extension WealthModel {
    // MARK: Accounts

    /// The alias shown after an account's name: trimmed, and nil when blank, the same as the name, or encrypted.
    static func aliasSuffix(_ alias: String?, name: String) -> String? {
        guard let alias = alias?.trimmingCharacters(in: .whitespaces).readable, !alias.isEmpty, alias != name else { return nil }
        return alias
    }

    /// "Banks · USD": the account's group and currency, under its name.
    static func subtitle(_ balance: Dashboard.Balance) -> String {
        [balance.shownGroup, balance.currency].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }

    /// The Mac account page's Details: type, group, currency, alias and note, each when it has a readable value.
    static func details(_ balance: Dashboard.Balance, account: Account?) -> [(label: String, value: String)] {
        let type = balance.isInvestment ? "Investment" : balance.isLiability ? "Liability" : "Asset"
        let rows: [(String, String?)] = [
            ("Type", type), ("Group", balance.shownGroup), ("Currency", balance.currency),
            ("Alias", (account?.alias ?? balance.alias)?.readable), ("Note", account?.readableNote)
        ]
        return rows.compactMap { label, value in value.flatMap { $0.isEmpty ? nil : (label, $0) } }
    }

    // MARK: Totals

    /// The accounts' total in the display currency: each one's converted balance, whatever its own currency.
    static func total(_ balances: [Dashboard.Balance]) -> Double { balances.reduce(0) { $0 + $1.convertedBalance } }

    /// What `debts` owe in the display currency, never below zero: an overpaid card's credit offsets the rest.
    static func owed(_ debts: [Dashboard.Balance]) -> Double { max(-total(debts), 0) }

    /// An overpaid card (a positive balance) holds a credit, not a debt.
    static func isCredit(_ card: Dashboard.Balance) -> Bool { card.balance > 0 }

    /// Active liabilities with no loan linked to them, such as credit cards, largest owed first.
    static func cards(_ balances: [Dashboard.Balance], loans: [Loan]) -> [Dashboard.Balance] {
        debts(balances).filter { balance in !loans.contains { $0.accountId == balance.accountId } }
    }

    /// The accounts Add loan can link: open liabilities.
    static func loanAccounts(_ accounts: [Account]) -> [Account] { accounts.filter { $0.type == "L" && !$0.archived } }

    /// The active accounts' currencies other than the display currency, sorted.
    static func otherCurrencies(_ balances: [Dashboard.Balance], display: String) -> [String] {
        Set(balances.filter { !$0.archived }.map(\.currency)).subtracting([display]).sorted()
    }

    /// The account's money out and in this month, as the Mac page's totals: positive amounts and the row counts.
    struct MonthTotals: Equatable {
        var moneyOut = 0.0
        var charges = 0
        var moneyIn = 0.0
        var payments = 0
    }

    static func monthTotals(_ rows: [Transaction], today: Date) -> MonthTotals {
        let month = APIDate.string(today).prefix(7)
        return rows.filter { $0.date.hasPrefix(month) }.reduce(into: MonthTotals()) { totals, row in
            if row.amount < 0 {
                totals.moneyOut -= row.amount
                totals.charges += 1
            } else if row.amount > 0 {
                totals.moneyIn += row.amount
                totals.payments += 1
            }
        }
    }

    /// This month's spending by category, the four largest, as positive amounts. Transfers aren't spending.
    static func topSpending(_ rows: [Transaction], today: Date) -> [(name: String, total: Double)] {
        let month = APIDate.string(today).prefix(7)
        let spent = rows.filter { $0.date.hasPrefix(month) && $0.amount < 0 && !$0.isTransfer }
        return Array(Dictionary(grouping: spent) { $0.categoryName ?? "Uncategorized" }
            .map { (name: $0.key, total: -$0.value.reduce(0) { $0 + $1.amount }) }
            .sorted { $0.total > $1.total }
            .prefix(4))
    }

    // MARK: Holdings

    /// The accounts holding `positions`, by readable name, sorted.
    static func heldIn(_ positions: [PortfolioOverview.Position]) -> [String] {
        Set(positions.compactMap { $0.accountName?.readable }).sorted()
    }

    /// The holding's value per day from the per-holding performance: its rows' members (by id, or by name for a
    /// member without one), inside `period`.
    static func holdingSeries(
        _ performance: HoldingPerformance, holding: PortfolioOverview.Holding, positionIds: Set<Int>, period: String, today: Date
    ) -> [ValuePoint] {
        let series = performance.points.compactMap { point -> ValuePoint? in
            let members = point.members.filter { ($0.id.map(positionIds.contains) ?? false) || $0.name == holding.symbol }
            return members.isEmpty ? nil : ValuePoint(day: point.day, value: members.reduce(0) { $0 + $1.value })
        }
        return trim(series, period: period, today: today) { $0.day }
    }

    /// The portfolio's value and cost inside `period`, scaled so the last point is today's display-currency value
    /// (the series is in the server's currency).
    static func performancePoints(_ performance: PortfolioPerformance, display: Double?, period: String, today: Date) -> [ValuePoint] {
        let scale = displayScale(performance.series.last?.marketValue, display: display)
        return trim(performance.series, period: period, today: today) { $0.day }
            .map { ValuePoint(day: $0.day, value: $0.marketValue * scale, cost: $0.costBasis.map { $0 * scale }) }
    }

    /// A holding's figures in its own currency when every account holds it in one (the server then sends the native
    /// fields), else in the display currency.
    struct HoldingFigures: Equatable {
        let currency: String
        let price: Double?
        /// Today's change per share.
        let dayChange: Double?
        /// Today's change of the whole position.
        let positionChange: Double?
        let value: Double
        let avgCost: Double?
        let unrealized: Double
        let totalReturn: Double
        let dividends: Double
        /// The gains in percent of cost, in `currency`. The server's percents are in the display currency, where the
        /// cost is converted at each purchase's rate and the value at today's, so they differ from the native ones.
        var unrealizedPct: Double?
        var totalReturnPct: Double?
    }

    static func figures(_ holding: PortfolioOverview.Holding, display: String) -> HoldingFigures {
        let native = holding.nativeCurrency != nil && holding.currentPriceNative != nil
        let change = native ? holding.dayChangeNative : holding.dayChangeDisplay
        let unrealized = native ? holding.unrealizedGainNative ?? holding.unrealizedGainDisplay : holding.unrealizedGainDisplay
        let total = native ? holding.totalReturnNative ?? holding.totalReturnDisplay : holding.totalReturnDisplay
        let cost = native ? holding.costBasisNative : nil
        let ofCost = { (gain: Double, server: Double?) -> Double? in
            guard native else { return server }
            return cost.flatMap { $0 > 0 ? gain / $0 * 100 : nil }
        }
        return HoldingFigures(
            currency: native ? holding.nativeCurrency ?? display : display,
            price: native ? holding.currentPriceNative : holding.currentPriceDisplay,
            dayChange: holding.totalQty > 0 ? change.map { $0 / holding.totalQty } : nil,
            positionChange: change,
            value: native ? holding.marketValueNative ?? holding.marketValueDisplay : holding.marketValueDisplay,
            avgCost: native ? holding.avgCostNative : holding.avgCostDisplay,
            unrealized: unrealized,
            totalReturn: total,
            dividends: native ? holding.dividendsNative ?? holding.dividendsDisplay : holding.dividendsDisplay,
            unrealizedPct: ofCost(unrealized, holding.unrealizedGainPct),
            totalReturnPct: ofCost(total, holding.totalReturnPct)
        )
    }

    /// An open lot's gain in percent at `price`. Nil without a cost, or when the lot is in another currency than the
    /// figures, since the two can't be compared.
    static func lotGain(_ lot: HoldingLots.Lot, price: Double?, currency: String) -> Double? {
        guard let price, lot.costPerShare > 0, lot.currency == currency else { return nil }
        return (price - lot.costPerShare) / lot.costPerShare * 100
    }

    /// A lot held less than a year by `today`.
    static func isShortTerm(_ lot: HoldingLots.Lot, today: Date) -> Bool {
        guard let opened = APIDate.parse(lot.openDate) else { return false }
        return (Calendar(identifier: .gregorian).dateComponents([.day], from: opened, to: today).day ?? 0) < 365
    }

    // MARK: Debts

    /// Older servers' type keys as the labels newer servers store for them. Keys compare lower-case without spaces,
    /// dashes or underscores, so "student_loan" and "Student loan" are one key.
    private static let loanLabels = [
        "mortgage": "Mortgage", "lease": "Lease", "loan": "Loan", "studentloan": "Student loan", "student": "Student loan",
        "auto": "Car loan", "autoloan": "Car loan", "car": "Car loan", "carloan": "Car loan", "personal": "Personal loan",
        "personalloan": "Personal loan", "financing": "Financing", "creditcard": "Credit card"
    ]

    /// A balloon loan ends with a lump sum. Older servers send no `repayment`, and read an end payment above 0 or the
    /// type "lease" as balloon.
    static func isBalloon(_ loan: Loan) -> Bool {
        loan.repayment.map { $0 == "balloon" } ?? ((loan.residualValue ?? 0) > 0 || loan.type.lowercased() == "lease")
    }

    /// The loan page's kind: the label as written ("Car loan", "Mortgage"), or "Amortizing loan" and "Balloon loan"
    /// for a plain "Loan".
    static func loanKind(_ loan: Loan) -> String {
        let raw = (loan.label ?? loan.type).trimmingCharacters(in: .whitespaces)
        let label = loanLabels[raw.lowercased().filter { !" _-".contains($0) }] ?? raw
        guard label.isEmpty || label == "Loan" else { return label }
        return isBalloon(loan) ? "Balloon loan" : "Amortizing loan"
    }

    /// "$1,240 a month" for a monthly loan, "$600 / payment" for any other frequency.
    static func monthlyText(_ loan: Loan) -> String {
        (loan.paymentFrequency ?? "monthly") == "monthly" ? payment(loan).wholeMoney(loan.currency) + " a month"
            : paymentLabel(loan, short: false)
    }

    /// The Debts summary's figures in the display currency, from the server's loans and schedules.
    struct DebtSummary: Equatable {
        var monthly = 0.0
        var interestThisYear = 0.0
        var interestLeft = 0.0
        /// The last loan's payoff. Nil without any.
        var debtFree: Date?
    }

    static func debtSummary(_ loans: [Loan], schedules: [Int: Amortization], today: Date) -> DebtSummary {
        let year = Calendar(identifier: .gregorian).component(.year, from: today)
        return loans.reduce(into: DebtSummary()) { summary, loan in
            let rate = displayRate(loan)
            let facts = facts(loan, schedule: schedules[loan.id], today: today)
            summary.monthly += loan.monthlyEquivalentPaymentDisplay ?? payment(loan) * rate
            summary.interestThisYear += interest(schedules[loan.id]?.schedule ?? [], year: year) * rate
            summary.interestLeft += (facts.interestLeft ?? 0) * rate
            if let payoff = facts.payoff { summary.debtFree = max(summary.debtFree ?? payoff, payoff) }
        }
    }
}
