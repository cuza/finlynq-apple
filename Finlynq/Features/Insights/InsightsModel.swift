import Foundation

/// The Insights figures as functions of the loaded trends, the picked period and a passed-in "today", shared by the
/// iPhone, iPad and Mac layouts.
struct InsightsModel {
    let period: InsightsView.Period
    let today: Date
    let customStart: Date
    let customEnd: Date

    private static let calendar = Calendar(identifier: .gregorian)

    /// The 12 month keys the overview loads, oldest first.
    var lastYear: [String] {
        StatementModel.months(from: Self.calendar.date(byAdding: .month, value: -11, to: today) ?? today, to: today)
    }

    /// The months the period covers, and the trends that hold them.
    func selection(year: Trends, custom: Trends?) -> (months: [String], trends: Trends) {
        let current = BudgetModel.monthKey(today)
        switch period {
        case .month: return ([current], year)
        case .threeMonths: return (Array(lastYear.suffix(3)), year)
        case .year: return (lastYear.filter { $0.hasPrefix(String(current.prefix(4))) }, year)
        case .custom: return (StatementModel.months(from: customStart, to: customEnd), custom ?? year)
        }
    }

    /// The period's first and last day, `YYYY-MM-DD`, for a category's spending page.
    var periodBounds: (start: String, end: String) {
        switch period {
        case .custom: return (APIDate.string(customStart), APIDate.string(customEnd))
        default:
            let current = BudgetModel.monthKey(today)
            let first = switch period {
            case .threeMonths: lastYear.suffix(3).first ?? current
            case .year: String(current.prefix(4)) + "-01"
            default: current
            }
            return (first + "-01", APIDate.string(today))
        }
    }

    /// Where a "Where it went" row goes: its category's spending in the period, or the statement for "N more".
    func route(_ row: InsightsView.Spend) -> AppRoute {
        guard let id = row.categoryId else { return .statement }
        let (start, end) = periodBounds
        return .categorySpending(id, start: start, end: end)
    }

    /// The share of this month that has passed, today included: 9/30 on November 9.
    private var monthElapsed: Double {
        StatementModel.monthShare(from: Self.calendar.dateInterval(of: .month, for: today)?.start ?? today, through: today)
    }

    /// The four largest categories, then the rest as one grey row. Month and 3M compare with the months before.
    func spends(year: Trends, custom: Trends?) -> (rows: [InsightsView.Spend], total: Double) {
        let (months, trends) = selection(year: year, custom: custom)
        let earlier = lastYear.filter { $0 < (months.first ?? "") }.suffix(6)
        let lines = trends.expenses.map { line in (line, months.reduce(0) { $0 + (line.periods[$1] ?? 0) }) }
            .filter { $0.1 > 0.005 }
            .sorted { $0.1 > $1.1 }
        let total = lines.reduce(0) { $0 + $1.1 }
        var rows = lines.prefix(4).enumerated().map { index, item in
            let previous = earlier.compactMap { item.0.periods[$0] }
            let change: Double? = switch period {
            // The running month is compared with the same share of a usual month, not a whole one.
            case .month: StatementModel.usual(item.1, periods: item.0.periods, month: months[0], share: monthElapsed)?.change
            case .threeMonths: StatementModel.versusUsual(current: item.1 / Double(max(months.count, 1)), previous: previous)
            default: nil
            }
            return InsightsView.Spend(id: item.0.id, categoryId: item.0.categoryId, name: item.0.name, amount: item.1,
                                      change: change, color: Theme.categoryPalette[index])
        }
        if lines.count > 4 {
            let rest = lines.dropFirst(4)
            rows.append(InsightsView.Spend(id: "more", name: "\(rest.count) more", amount: rest.reduce(0) { $0 + $1.1 },
                                           change: nil, color: Theme.categoryPalette[4]))
        }
        return (rows, total)
    }

    /// Share of income kept this calendar year.
    func savedThisYear(_ year: Trends) -> Double? {
        let key = String(BudgetModel.monthKey(today).prefix(4))
        let months = year.timeseries.filter { $0.period.hasPrefix(key) }
        return StatementModel.savingsRate(income: months.reduce(0) { $0 + $1.income }, expenses: months.reduce(0) { $0 + $1.expenses })
    }

    /// Income and spending in the picked period.
    func periodTotals(year: Trends, custom: Trends?) -> (income: Double, spending: Double) {
        let (months, trends) = selection(year: year, custom: custom)
        return Self.totals(trends, months: months)
    }

    /// The net worth history to request: a year covers every period but a custom one that starts earlier.
    var netWorthRequest: String {
        let yearAgo = Self.calendar.date(byAdding: .year, value: -1, to: today) ?? today
        return period == .custom && customStart < yearAgo ? "all" : "1y"
    }

    /// The net worth points inside the period, and "since May 2026" when the history starts after the period does.
    /// The period's change counts from the day before it starts (October 31 for November), as the Net worth page and
    /// Home do, so that point leads the list when the history has one within a month. A period that runs to today keeps
    /// the history's latest point even when it is dated later.
    func netWorth(_ series: [NetWorthHistory.Point]) -> (points: [NetWorthHistory.Point], since: String?) {
        let (start, end) = periodBounds
        let open = end >= APIDate.string(today)
        var points = series.filter { $0.date >= start && (open || $0.date <= end) }
        guard let first = points.first else { return (points, nil) }
        let monthBefore = Self.calendar.date(byAdding: .month, value: -1, to: APIDate.parse(start) ?? today) ?? today
        if let base = series.last(where: { $0.date < start }), base.day >= monthBefore {
            points.insert(base, at: 0)
        }
        guard first.date.prefix(7) > start.prefix(7) else { return (points, nil) }
        return (points, "since \(first.day.monthYear)")
    }

    /// Income and spending over `months`.
    static func totals(_ trends: Trends, months: [String]) -> (income: Double, spending: Double) {
        let byMonth = Dictionary(trends.timeseries.map { ($0.period, $0) }) { first, _ in first }
        return (months.reduce(0) { $0 + (byMonth[$1]?.income ?? 0) }, months.reduce(0) { $0 + (byMonth[$1]?.expenses ?? 0) })
    }

    /// "Salary and interest": the two largest income categories, the second in lower case mid-sentence. Nil without income.
    static func incomeSources(_ trends: Trends) -> String? {
        let top = trends.income.sorted { $0.total > $1.total }.prefix(2).map(\.name)
        let sources = top.prefix(1) + top.dropFirst().map { $0.lowercased() }
        return sources.isEmpty ? nil : sources.joined(separator: " and ")
    }
}
