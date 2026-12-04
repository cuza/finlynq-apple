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

    // MARK: Shared accounts

    static func accountIds(_ goal: Goal) -> [Int] { goal.accountIds ?? goal.accountId.map { [$0] } ?? [] }

    /// The goal's link to `account` when it counts part of the account: a percent, or up to an amount. Nil when it
    /// counts the whole account, as every link does on older servers.
    static func partLink(_ goal: Goal, account: Int) -> Goal.AccountLink? {
        goal.accountLinks?.first { $0.accountId == account && $0.allocationKind != nil && $0.allocationApplied != false }
    }

    /// Whether `goals` count the same money in `account`: one of them counts all of it, or together they claim more
    /// than it holds.
    static func doubleCounted(_ account: Int, _ goals: [Goal]) -> Bool {
        goals.contains { goal in
            partLink(goal, account: account) == nil
                || goal.accountLinks?.contains { $0.accountId == account && $0.claims?.overAllocated == true } == true
        }
    }

    /// Whether `goal` and `other` count the same money in an account they both link. Goals that split an account
    /// between them don't.
    static func countsSame(_ goal: Goal, _ other: Goal) -> Bool {
        Set(accountIds(goal)).intersection(accountIds(other)).contains { doubleCounted($0, [goal, other]) }
    }

    /// What a part link counts of `value` (an account's balance, or its growth for a growth goal, in the currency
    /// `amounts` shows): that percent of it, or up to the amount and never below 0.
    static func counted(_ value: Double, _ link: Goal.AccountLink, goal: Goal) -> Double {
        guard let allocation = link.allocationValue else { return value }
        return link.allocationKind == "percent" ? value * allocation / 100 : min(max(value, 0), shown(allocation, goal))
    }

    /// What the goal counts of each linked account, as Goals and the goal page say it: "60% of Savings",
    /// "$1,500 of Savings", or the account's name when it counts all of it.
    static func countsText(_ goal: Goal) -> String {
        guard !accountIds(goal).isEmpty else { return (goal.accounts ?? []).joined(separator: ", ") }
        return accountIds(goal).enumerated().map { index, id in
            let link = goal.accountLinks?.first { $0.accountId == id }
            let name = link?.accountName?.readable ?? (goal.accounts ?? []).dropFirst(index).first ?? "Account \(id)"
            guard let part = partLink(goal, account: id), let value = part.allocationValue else { return name }
            return part.allocationKind == "percent" ? "\(percentText(value)) of \(name)" : "\(value.wholeMoney(goal.currency)) of \(name)"
        }
        .joined(separator: ", ")
    }

    /// "60%", or "12.5%".
    static func percentText(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) + "%" }

    /// Mark complete's question: how far the goal is from its target when it is short of it, then what completing does.
    static func completeMessage(_ goal: Goal) -> String {
        let amounts = amounts(goal)
        let after = "It moves to completed goals, and you can mark it active again any time."
        guard amounts.current < amounts.target else { return after }
        // As the progress ring rounds it, but never 100% while short.
        let percent = min(Int((amounts.fraction * 100).rounded()), 99)
        return "It's at \(percent)%, \(amounts.current.wholeMoney(amounts.currency)) of \(amounts.target.wholeMoney(amounts.currency)), "
            + "so it's short of its target. " + after
    }

    /// What the open goals claim of one account, in the account's currency, as the server sums it.
    struct Claim: Equatable {
        /// The balance goals' percents of the account; a whole account is 100.
        let percent: Double
        let claimed: Double
        let goals: Int
        let balance: Double
        /// More than the account holds, or more than 100% of it. A warning only: Save still works.
        var over: Bool { percent > 100.0001 || claimed > max(balance, 0) + 0.005 }
        /// What no goal counts yet.
        var unclaimed: Double { max(max(balance, 0) - claimed, 0) }
    }

    /// The claims on `account` (holding `balance`) once the goal being edited (`editing`, nil for a new goal) counts
    /// what `draft` sets for it. Another goal's amount claims that amount and anything else claims what it counts now. A
    /// growth goal's claim is its growth, which the form can't know until saved, so it keeps its saved figure.
    /// ponytail: amounts are compared as they are, without converting a goal in another currency than the account.
    static func claim(account: Int, balance: Double, draft: GoalDraft, editing: Int?, goals: [Goal]) -> Claim {
        let allocation = draft.allocations[account]
        let growth = draft.growth
        var percent = 0.0
        var claimed = 0.0
        let others = goals.filter { $0.id != editing && $0.status != "completed" && accountIds($0).contains(account) }
        for goal in others {
            let link = goal.accountLinks?.first { $0.accountId == account }
            let kind = link?.allocationApplied == false ? nil : link?.allocationKind
            let value = link?.allocationValue ?? 0
            claimed += kind == "amount" ? value : max(link?.countedAmount ?? balance, 0)
            if !goal.isGrowth, kind != "amount" { percent += kind == "percent" ? value : 100 }
        }
        let saved = goals.first { $0.id == editing }?.accountLinks?.first { $0.accountId == account }?.countedAmount ?? 0
        switch (allocation?.kind ?? .whole, allocation?.number) {
        case (.amount, let value): claimed += value ?? 0
        case (.percent, let value?) where !growth:
            claimed += max(balance, 0) * value / 100
            percent += value
        case (.whole, _) where !growth:
            claimed += max(balance, 0)
            percent += 100
        default: claimed += max(saved, 0)
        }
        return Claim(percent: percent, claimed: claimed, goals: others.count + 1, balance: balance)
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
