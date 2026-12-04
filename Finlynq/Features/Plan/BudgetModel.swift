import Foundation

/// Budget and bills figures, as pure functions of the loaded data and a passed-in "today".
nonisolated enum BudgetModel {
    enum LineStatus: Equatable {
        case ok // swiftlint:disable:this identifier_name
        case warn, over
    }

    /// The budget list's filter chips.
    enum Filter: Hashable { case all, over, notBudgeted }

    private static let calendar = Calendar(identifier: .gregorian)

    /// Days left in `month`, today included: 22 on November 9. A future month has all its days, a past one none.
    static func daysRemaining(today: Date, month: Date) -> Int {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return 0 }
        let start = calendar.startOfDay(for: today)
        if start < interval.start { return calendar.range(of: .day, in: .month, for: month)?.count ?? 30 }
        if start >= interval.end { return 0 }
        return (calendar.dateComponents([.day], from: start, to: interval.end).day ?? 0)
    }

    /// What can be spent per day for the rest of `month`, today included. Nothing when the month is over or overspent.
    static func leftPerDay(left: Double, today: Date, month: Date) -> Double {
        let days = daysRemaining(today: today, month: month)
        return days > 0 ? max(left, 0) / Double(days) : 0
    }

    /// `.warn` from 90% of the budget, `.over` past it. A budget spent exactly is paid, so `.ok`. A negative budget
    /// (a carried-in overspend larger than this month's budget) is already over.
    static func lineStatus(spent: Double, budget: Double) -> LineStatus {
        guard budget > 0 else { return budget < 0 ? .over : .ok }
        if spent > budget { return .over }
        if spent < budget && spent / budget >= HomeModel.warnAt { return .warn }
        return .ok
    }

    /// Spending lines to list: those with a budget, money carried in or spending, filtered by a chip.
    static func lines(_ budget: BudgetMonth, filter: Filter) -> [(group: BudgetMonth.Group, line: BudgetMonth.Line)] {
        budget.spending.flatMap { group in group.lines.map { (group, $0) } }.filter { _, line in
            switch filter {
            case .all: return line.isBudgeted || line.actual > 0
            case .over: return line.isBudgeted && line.remaining < 0
            case .notBudgeted: return !line.isBudgeted && line.actual > 0
            }
        }
    }

    /// Lines split into those over budget, most overspent first, and the rest in list order: the two cards of iPhone
    /// Duo's open display (DuoInnerBudget), or one list with the over-budget lines first (iPadPBudget).
    static func overAndOnTrack<Row>(_ rows: [Row], line: (Row) -> BudgetMonth.Line) -> (over: [Row], onTrack: [Row]) {
        let lines = rows.map(line)
        let isOver = lines.map { $0.isBudgeted && $0.remaining < 0 }
        let over = zip(rows, lines).enumerated().filter { isOver[$0.offset] }
            .sorted { $0.element.1.remaining < $1.element.1.remaining }
            .map(\.element.0)
        return (over, zip(rows, isOver).filter { !$0.1 }.map(\.0))
    }

    /// The summary's last figure. With no income planned, "Left to plan" is only the budgets as a negative, which reads
    /// as overspending on any month, so it shows what is budgeted instead. The amount is negative only when planned
    /// income exists and the budgets pass it.
    static func leftToPlan(_ summary: BudgetMonth.Summary) -> (label: String, amount: Double) {
        guard summary.plannedIncome > 0 else { return ("Budgets and debts", summary.plannedSpending + summary.plannedDebt) }
        return ("Left to plan", summary.leftToPlan)
    }

    /// "₹57,089 of ₹88,600 spent": spent against this month's budgets plus the money carried in, the same total "Left to
    /// spend" is worked out from, so the two figures add up.
    static func spentText(_ budget: BudgetMonth, currency: String) -> String {
        "\(budget.summary.spent.wholeMoney(currency)) of \(budget.spendingTotal.available.wholeMoney(currency)) spent"
    }

    /// `month` ended before `today`.
    static func isPast(_ month: Date, today: Date) -> Bool {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return false }
        return calendar.startOfDay(for: today) >= interval.end
    }

    /// The summary's title: what is left to spend, what went unspent in a past month, or how far it went over.
    static func leftTitle(left: Double, month: Date, today: Date) -> String {
        left < 0 ? "Over budget" : isPast(month, today: today) ? "Left unspent" : "Left to spend"
    }

    /// `YYYY-MM` for a date.
    static func monthKey(_ date: Date) -> String { String(APIDate.string(date).prefix(7)) }

    /// "22 days · $41/day": the days left in `month` and what can be spent each.
    /// Nil for a month that has ended.
    static func perDayText(left: Double, today: Date, month: Date, currency: String) -> String? {
        let days = daysRemaining(today: today, month: month)
        guard days > 0 else { return nil }
        let amount = leftPerDay(left: left, today: today, month: month)
        return "\(days) \(days == 1 ? "day" : "days") \u{00B7} \(amount.wholeMoney(currency))/day"
    }

    /// What a line's bar measures against: its budget plus money carried in, or 0 for a line without a budget.
    static func barBudget(_ line: BudgetMonth.Line) -> Double { line.isBudgeted ? line.available : 0 }

    /// The category a line budgets: its id, else the number in its `c:<id>` key.
    static func categoryId(_ line: BudgetMonth.Line) -> Int? { line.categoryId ?? Int(line.key.dropFirst(2)) }

    /// Fill from average for one month: the 3-month average into every spending line, as a preview or for real.
    static func fillRequest(month: String, preview: Bool) -> BudgetFillRequest {
        BudgetFillRequest(months: [month], source: .init(months: 3), overwrite: true, preview: preview)
    }

    // MARK: Mac table

    /// A line the Mac table lists: it has a budget, money carried in or spending.
    static func isShown(_ line: BudgetMonth.Line) -> Bool { line.isBudgeted || line.actual > 0 }

    /// The spending groups with a line to list.
    static func shownGroups(_ budget: BudgetMonth) -> [BudgetMonth.Group] { budget.spending.filter { $0.lines.contains(where: isShown) } }

    /// A group's budget: the server's, else what its lines budget.
    static func budgeted(_ group: BudgetMonth.Group) -> Double { group.budgeted ?? group.lines.compactMap(\.budgeted).reduce(0, +) }

    /// A group's 3-month average: the server's, else its lines' averages added up.
    static func average(_ group: BudgetMonth.Group) -> Double { group.average3 ?? group.lines.compactMap(\.average3).reduce(0, +) }

    /// The Carried in column shows when any line carried money in (MacPlan board).
    static func showsCarried(_ budget: BudgetMonth) -> Bool { budget.spending.flatMap(\.lines).contains { abs($0.carriedIn ?? 0) >= 0.5 } }

    /// The line Up or Down selects, across groups: the first with nothing selected, and no further than either end.
    static func nextKey(_ keys: [String], from selected: String?, upward: Bool) -> String? {
        guard !keys.isEmpty else { return nil }
        let index = selected.flatMap { keys.firstIndex(of: $0) }
        return keys[index.map { upward ? max($0 - 1, 0) : min($0 + 1, keys.count - 1) } ?? 0]
    }

    /// What Return in a budget cell does.
    enum CellEdit: Equatable {
        /// Nothing to send: the amount didn't change.
        case keep
        /// The text isn't a number: put the saved amount back in the field.
        case reset
        /// Send this budget; nil clears it.
        case save(Double?)
    }

    /// An empty field clears the budget; text that is not a number leaves it as it was.
    static func cellEdit(_ text: String, budgeted: Double?) -> CellEdit {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return budgeted == nil ? .keep : .save(nil) }
        guard let parsed = amount(text) else { return .reset }
        return parsed == budgeted ? .keep : .save(parsed)
    }

    // MARK: Bills

    /// A payment's cost per month: weekly is 52/12 a month, annual is 1/12.
    static func perMonth(_ amount: Double, frequency: String) -> Double {
        switch frequency {
        case "weekly": amount * 52 / 12
        case "biweekly": amount * 26 / 12
        case "quarterly": amount / 3
        case "semi-annual", "semiannual": amount / 6
        case "annual", "yearly": amount / 12
        default: amount
        }
    }

    /// Due dates from `next`, stepping by `frequency`, that fall from `start` through `end`.
    static func occurrences(next: Date, frequency: String, from start: Date, through end: Date) -> [Date] {
        let step: DateComponents = switch frequency {
        case "weekly": DateComponents(day: 7)
        case "biweekly": DateComponents(day: 14)
        case "quarterly": DateComponents(month: 3)
        case "semi-annual", "semiannual": DateComponents(month: 6)
        case "annual", "yearly": DateComponents(year: 1)
        default: DateComponents(month: 1)
        }
        var dates: [Date] = []
        var date = next
        while date <= end, dates.count < 60 {
            if date >= calendar.startOfDay(for: start) { dates.append(date) }
            guard let following = calendar.date(byAdding: step, to: date) else { break }
            date = following
        }
        return dates
    }

    /// Every bill due from `start` through `end`, soonest first, as Bills and the calendar list them: each active
    /// subscription on every due date (a weekly one four or five times a month), and each unpaid loan payment from
    /// the month's budget on its due dates. Amounts are in the display currency. `loanPayers` maps a loan's account
    /// id to the account that pays it (`Session.loanPayers`).
    static func bills(
        _ subscriptions: [Subscription], budget: BudgetMonth?, loanPayers: [Int: (id: Int, name: String)] = [:],
        from start: Date, through end: Date
    ) -> [Bill] {
        let fromSubscriptions = subscriptions.filter { $0.status == "active" }.flatMap { sub in
            BudgetModel.occurrences(next: APIDate.parse(sub.nextDate ?? "") ?? .distantPast, frequency: sub.frequency, from: start,
                                    through: end)
            .map {
                Bill(id: "s\(sub.id)-\(APIDate.string($0))", name: sub.displayName, date: $0, amount: sub.displayAmount ?? sub.amount,
                     category: sub.categoryName, account: sub.accountName, accountId: sub.accountId)
            }
        }
        let first = calendar.startOfDay(for: start)
        let loans = (budget?.debt ?? []).filter { $0.paid < $0.planned }.flatMap { debt -> [Bill] in
            let payer = loanPayers[debt.accountId]
            return (debt.dueDates ?? []).compactMap(APIDate.parse).filter { $0 >= first && $0 <= end }.map {
                Bill(id: "l\(debt.accountId)-\(APIDate.string($0))", name: debt.name, date: $0, amount: debt.planned - debt.paid,
                     category: "Payment", account: payer?.name, accountId: payer?.id, isLoan: true)
            }
        }
        return (fromSubscriptions + loans).sorted { $0.date < $1.date }
    }

    /// Recurring payments the user doesn't track yet: outgoing, not a transfer, and no subscription of the same name.
    /// `tracked` holds lowercased subscription names.
    static func untracked(
        _ suggestions: [RecurringSuggestion], tracked: Set<String>, transferCategories: Set<Int>
    ) -> [RecurringSuggestion] {
        suggestions.filter { suggestion in
            let payee = suggestion.payee.lowercased()
            return suggestion.avgAmount < 0
                && !transferCategories.contains(suggestion.categoryId ?? -1)
                && !tracked.contains { $0.contains(payee) || payee.contains($0) }
        }
        .sorted { $0.count > $1.count }
    }

    struct Payee: Identifiable, Equatable {
        let name: String
        let total: Double
        let count: Int
        let currency: String
        var id: String { name }
    }

    /// The three payees with the most spending, transfers left out.
    static func topPayees(_ transactions: [Transaction]) -> [Payee] {
        // ponytail: sums in each transaction's own currency; add conversion if a payee spans currencies.
        Dictionary(grouping: transactions.filter { !$0.isTransfer }, by: \.title).map { name, rows in
            Payee(name: name, total: rows.reduce(0) { $0 - $1.amount }, count: rows.count, currency: rows[0].currency)
        }
        .sorted { $0.total > $1.total }
        .prefix(3).map { $0 }
    }

    /// A typed budget amount in the user's locale ("1,450.50", "1450,5", "1.450,50"), rounded to cents.
    /// Nil for text that isn't a number, so a typo never clears or rewrites a budget.
    static func amount(_ text: String, locale: Locale = .current) -> Double? {
        guard let number = AddModel.number(text, locale: locale) else { return nil }
        return (NSDecimalNumber(decimal: number).doubleValue * 100).rounded() / 100
    }

    /// An amount as the edit field shows it: the locale's decimal separator, no grouping.
    static func draft(_ amount: Double, locale: Locale = .current) -> String {
        amount.formatted(.number.grouping(.never).precision(.fractionLength(0...2)).locale(locale))
    }
}
