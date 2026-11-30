import Foundation

/// Goal figures, as pure functions of the loaded data and a passed-in "today".
nonisolated enum GoalModel {
    private static let calendar = Calendar(identifier: .gregorian)

    /// Calendar months from `start`'s month to `end`'s month: November 2026 to December 2027 is 13.
    static func months(from start: Date, to end: Date) -> Int {
        let first = calendar.dateComponents([.year, .month], from: start)
        let last = calendar.dateComponents([.year, .month], from: end)
        return ((last.year ?? 0) - (first.year ?? 0)) * 12 + (last.month ?? 0) - (first.month ?? 0)
    }

    /// What must be saved each month to reach `target` by `targetDate`, counting calendar months from this month.
    /// A target this month or earlier asks for the whole remainder.
    static func monthlyNeeded(current: Double, target: Double, targetDate: Date, today: Date) -> Double {
        let remaining = max(target - current, 0)
        return remaining / Double(max(months(from: today, to: targetDate), 1))
    }

    /// When the goal is reached at `monthlyPace`, in whole months from today. Nil when the pace is not positive.
    static func projectedDate(current: Double, target: Double, monthlyPace: Double, today: Date) -> Date? {
        guard monthlyPace > 0 else { return nil }
        let months = Int((max(target - current, 0) / monthlyPace).rounded(.up))
        return calendar.date(byAdding: .month, value: months, to: today)
    }

    /// Average change per month over the last six months of a balance series (or since its first point).
    static func monthlyPace(_ series: [(Date, Double)], today: Date) -> Double {
        guard let last = series.last, let sixMonthsAgo = calendar.date(byAdding: .month, value: -6, to: today) else { return 0 }
        guard let base = series.last(where: { $0.0 <= sixMonthsAgo }) ?? series.first else { return 0 }
        let span = months(from: base.0, to: last.0)
        return span > 0 ? (last.1 - base.1) / Double(span) : 0
    }

    /// The goal's display name for its type, e.g. "Emergency fund" for `emergency_fund`.
    static func typeName(_ type: String) -> String {
        switch type {
        case "emergency_fund", "emergency": "Emergency fund"
        case "debt_payoff", "debt": "Debt payoff"
        case "investment": "Investment"
        default: "Savings"
        }
    }

    static func isDebt(_ goal: Goal) -> Bool { goal.type.hasPrefix("debt") }

    /// Current and target in the display currency when the server sends them, else in the goal's currency.
    struct Amounts {
        let current: Double
        let target: Double
        let currency: String

        /// Progress from 0: a growth goal whose accounts shrank since its start has a negative `current`.
        var fraction: Double { target > 0 ? max(current / target, 0) : 0 }
    }

    static func amounts(_ goal: Goal) -> Amounts {
        if let current = goal.currentAmountDisplay, let target = goal.targetAmountDisplay, let currency = goal.displayCurrency {
            return Amounts(current: current, target: target, currency: currency)
        }
        return Amounts(current: goal.currentAmount, target: goal.targetAmount, currency: goal.currency)
    }

    /// A figure the server sends only in the goal's currency (`balanceNow`, `startAmount`), in the currency `amounts`
    /// shows, so one page doesn't mix currencies. Uses the rate the server applied to the target.
    static func shown(_ value: Double, _ goal: Goal) -> Double {
        guard goal.currentAmountDisplay != nil, goal.displayCurrency != nil, let target = goal.targetAmountDisplay,
              goal.targetAmount != 0 else { return value }
        return value * target / goal.targetAmount
    }

    /// Where the target line sits on a chart of the linked accounts' balance, `balanceNow` being its last point. A
    /// growth goal's target is growth since its start date, so the line sits that far above the balance it started
    /// from (today's balance less the growth so far, in the chart's currency).
    static func chartTarget(_ goal: Goal, balanceNow: Double) -> Double {
        let amounts = amounts(goal)
        return goal.isGrowth ? balanceNow - amounts.current + amounts.target : amounts.target
    }

    // MARK: Growth goals

    /// A growth goal's start date; nil for a balance goal.
    static func startDate(_ goal: Goal) -> Date? { goal.isGrowth ? goal.startDate.flatMap(APIDate.parse) : nil }

    /// A growth goal's chart: the linked balance less the balance the goal started from, from the day before its start
    /// date on (that day's closing balance is the starting point). The starting balance is the last point less the
    /// growth so far, so the chart ends on the goal's own figure. A balance goal's series comes back unchanged.
    static func growthSeries(_ balance: [(Date, Double)], goal: Goal) -> [(Date, Double)] {
        guard let last = balance.last, let start = startDate(goal) else { return balance }
        let base = last.1 - amounts(goal).current
        let from = calendar.date(byAdding: .day, value: -1, to: start) ?? start
        return balance.filter { $0.0 >= from }.map { ($0.0, $0.1 - base) }
    }

    /// Growth a month since the start date, counting part months by days. Less than a month counts as one.
    static func growthPace(growth: Double, start: Date, today: Date) -> Double {
        let days = calendar.dateComponents([.day], from: start, to: today).day ?? 0
        return growth / max(Double(days) / (365.25 / 12), 1)
    }

    /// Each account's closing balance on the day before `start`, from the last history point before it. Empty when
    /// the history starts later.
    static func balances(before start: Date, in series: [NetWorthHistory.Point]) -> [Int: Double] {
        let point = series.last { $0.day < start && $0.members != nil }
        return Dictionary((point?.members ?? []).map { ($0.id, $0.value) }) { first, _ in first }
    }

    /// "Grew $8,450 of $12,000 since Jan 1", or "Down $500 since Jan 1" when the accounts shrank. Nil for a balance goal.
    static func growthLine(_ goal: Goal) -> String? {
        guard let start = startDate(goal) else { return nil }
        let amounts = amounts(goal)
        guard amounts.current >= 0 else { return changeLine(amounts.current, currency: amounts.currency, start: start) }
        let target = amounts.target.wholeMoney(amounts.currency)
        return "Grew \(amounts.current.wholeMoney(amounts.currency)) of \(target) since \(start.monthDay)"
    }

    /// "Grew $5,920 since Jan 1" or "Down $120 since Jan 1": one account's change.
    static func changeLine(_ change: Double, currency: String, start: Date) -> String {
        "\(change < 0 ? "Down" : "Grew") \(abs(change).wholeMoney(currency)) since \(start.monthDay)"
    }

    /// On track when the pace reaches the target by the target month, or the target is already reached.
    static func onTrack(projected: Date?, deadline: Date, current: Double, target: Double) -> Bool {
        if current >= target { return true }
        return projected.map { months(from: $0, to: deadline) >= 0 } ?? false
    }
}
