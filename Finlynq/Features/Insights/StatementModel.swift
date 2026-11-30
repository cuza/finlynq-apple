import Foundation

/// One category in the income statement, with its amount for each month in range.
nonisolated struct StatementLine: Identifiable, Hashable {
    let id: String
    let categoryId: Int?
    let name: String
    /// Amount per `YYYY-MM`, in range only.
    let byMonth: [String: Double]
    /// Amounts in month order, aligned with the statement's months.
    let values: [Double]
    var total: Double { values.reduce(0, +) }

    func value(in column: StatementModel.Column) -> Double { column.months.reduce(0) { $0 + (byMonth[$1] ?? 0) } }
}

/// A category group ("Housing", "Food") and its lines, largest first.
nonisolated struct StatementGroup: Identifiable, Hashable {
    let name: String
    let lines: [StatementLine]
    var id: String { name }
    var total: Double { lines.reduce(0) { $0 + $1.total } }

    func value(in column: StatementModel.Column) -> Double { lines.reduce(0) { $0 + $1.value(in: column) } }
}

/// Income statement figures. The server's trends route gives a value per category per month; quarters and
/// ranges are built here from those months.
nonisolated enum StatementModel {
    /// A table column: one month, or a quarter of up to three months.
    struct Column: Identifiable, Hashable {
        let label: String
        let months: [String]
        /// Holds today, so the figures are "so far".
        let isPartial: Bool
        var id: String { months.first ?? label }
        /// "November 2026", or "Q3 2026" for a quarter: the chart tooltip's title.
        var title: String {
            let date = StatementModel.date(ofMonth: id)
            return months.count > 1 || label.hasPrefix("Q")
                ? "\(label) \(date.formatted(.dateTime.year()))" : StatementModel.monthTitle(id)
        }
    }

    enum Range: Hashable { case thisYear, lastYear, custom }

    private static let calendar = Calendar(identifier: .gregorian)

    /// The range's first and last day. "This year" ends today.
    static func bounds(_ range: Range, today: Date, custom: (start: Date, end: Date)) -> (start: Date, end: Date) {
        let year = calendar.component(.year, from: today)
        func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? today
        }
        switch range {
        case .thisYear: return (day(year, 1, 1), today)
        case .lastYear: return (day(year - 1, 1, 1), day(year - 1, 12, 31))
        case .custom: return custom
        }
    }

    static func exportName(_ bounds: (start: Date, end: Date)) -> String {
        "Finlynq income statement \(APIDate.string(bounds.start)) to \(APIDate.string(bounds.end)).csv"
    }

    /// True when `month` is today's month, which is still running.
    static func isPartial(month: Date, today: Date) -> Bool {
        calendar.isDate(month, equalTo: today, toGranularity: .month)
    }

    /// `YYYY-MM` keys from `start`'s month through `end`'s month.
    static func months(from start: Date, to end: Date) -> [String] {
        guard var month = calendar.dateInterval(of: .month, for: start)?.start else { return [] }
        var keys: [String] = []
        while month <= end, keys.count < 240 {
            keys.append(BudgetModel.monthKey(month))
            guard let next = calendar.date(byAdding: .month, value: 1, to: month) else { break }
            month = next
        }
        return keys
    }

    static func date(ofMonth key: String) -> Date { APIDate.parse(key + "-01") ?? .distantPast }
    /// "November 2026" for "2026-11".
    static func monthTitle(_ key: String) -> String { date(ofMonth: key).formatted(.dateTime.month(.wide).year()) }

    /// One column per month ("Jan"), or per calendar quarter ("Q1") when `quarterly`.
    static func columns(_ months: [String], quarterly: Bool, today: Date) -> [Column] {
        let partial = BudgetModel.monthKey(today)
        guard quarterly else {
            return months.map { key in
                Column(label: date(ofMonth: key).formatted(.dateTime.month(.abbreviated)), months: [key], isPartial: key == partial)
            }
        }
        var columns: [Column] = []
        for key in months {
            let month = calendar.component(.month, from: date(ofMonth: key))
            let label = "Q\((month - 1) / 3 + 1)"
            if let last = columns.last, last.label == label, last.months.count < 3,
               let first = last.months.first, first.prefix(4) == key.prefix(4) {
                columns[columns.count - 1] = Column(label: label, months: last.months + [key], isPartial: last.isPartial || key == partial)
            } else {
                columns.append(Column(label: label, months: [key], isPartial: key == partial))
            }
        }
        return columns
    }

    /// Lines grouped by category group, groups and lines largest first. Lines with nothing in range are left out.
    static func rows(from lines: [Trends.Line], months: [String]) -> [StatementGroup] {
        let inRange = Set(months)
        let statementLines = lines.compactMap { line -> (String, StatementLine)? in
            let byMonth = line.periods.filter { inRange.contains($0.key) }
            let row = StatementLine(
                id: line.id, categoryId: line.categoryId, name: line.name, byMonth: byMonth, values: months.map { byMonth[$0] ?? 0 }
            )
            return abs(row.total) > 0.005 ? (line.group ?? "Other", row) : nil
        }
        return Dictionary(grouping: statementLines, by: \.0)
            .map { StatementGroup(name: $0.key, lines: $0.value.map(\.1).sorted { $0.total > $1.total }) }
            .sorted { $0.total > $1.total }
    }

    /// Share of income kept. Nil without income.
    static func savingsRate(income: Double, expenses: Double) -> Double? {
        income > 0 ? (income - expenses) / income : nil
    }

    /// How `current` compares with the average of `previous`, as a fraction rounded to whole percent: 0.18 is 18% more.
    static func versusUsual(current: Double, previous: [Double]) -> Double? {
        guard !previous.isEmpty else { return nil }
        let average = previous.reduce(0, +) / Double(previous.count)
        guard average > 0 else { return nil }
        return ((current / average - 1) * 100).rounded() / 100
    }

    /// One category's month against its usual month. Insights, category spending and the category budget page all
    /// use it, so the same month gets the same verdict everywhere.
    struct Usual: Equatable {
        /// The average whole month: the six calendar months before, counting only months with spending.
        let month: Double
        /// The same share of that month as the one compared: 9/30 of it on November 9, all of it for a past month.
        let soFar: Double
        /// From `versusUsual`, against `soFar`.
        let change: Double?
    }

    /// `current` (the total of `month`, a `YYYY-MM` key) against the usual month in `periods`, scaled to `share` of a
    /// month so a month so far compares with the same part of a usual one. Nil when no earlier month has spending.
    static func usual(_ current: Double, periods: [String: Double], month: String, share: Double) -> Usual? {
        let start = date(ofMonth: month)
        let values = (1...6).compactMap { back in
            calendar.date(byAdding: .month, value: -back, to: start).flatMap { periods[BudgetModel.monthKey($0)] }
        }
        .filter { $0 > 0 }
        guard !values.isEmpty else { return nil }
        let average = values.reduce(0, +) / Double(values.count)
        return Usual(month: average, soFar: average * share, change: versusUsual(current: current, previous: [average * share]))
    }

    /// How much of `start`'s month the days from `start` through `end` cover: 9/30 for November 1 to 9. 1 for a whole
    /// or past month, 0 for one that hasn't started.
    static func monthShare(from start: Date, through end: Date) -> Double {
        let days = Double(calendar.range(of: .day, in: .month, for: start)?.count ?? 30)
        let covered = Double((calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1)
        return min(max(covered / days, 0), 1)
    }

    /// "as usual" within 5%, else "18% over usual" or "6% under usual".
    static func usualLabel(_ change: Double) -> String {
        if abs(change) < 0.05 { return "as usual" }
        let percent = abs(change).formatted(.percent.precision(.fractionLength(0)))
        return "\(percent) \(change > 0 ? "over" : "under") usual"
    }

    // MARK: CSV

    /// The statement as CSV: a row per category with its group and kind, a value per column, and the total.
    /// Expenses are negative so a column sums to its net.
    static func csv(income: [StatementGroup], expenses: [StatementGroup], columns: [Column]) -> String {
        let header = (["Kind", "Group", "Category"] + columns.map { $0.months.joined(separator: " ") } + ["Total"])
            .map(CSV.text).joined(separator: ",")
        func rows(_ groups: [StatementGroup], kind: String, sign: Double) -> [String] {
            groups.flatMap { group in
                group.lines.map { line in
                    let amounts = (columns.map { line.value(in: $0) } + [line.total]).map { CSV.number(sign * $0) }
                    return ([kind, group.name, line.name].map(CSV.text) + amounts).joined(separator: ",")
                }
            }
        }
        return ([header] + rows(income, kind: "Income", sign: 1) + rows(expenses, kind: "Expense", sign: -1)).joined(separator: "\n") + "\n"
    }
}
