import Foundation

nonisolated struct CalendarDay: Identifiable {
    let date: Date
    let spent: Double
    let income: Double
    /// Bills still due on this day, today or later: past days have none.
    let bills: [Bill]
    let isToday: Bool
    let isFuture: Bool
    var id: Date { date }
    var number: Int { Calendar(identifier: .gregorian).component(.day, from: date) }
}

nonisolated enum CalendarModel {
    private static var calendar: Calendar { Calendar(identifier: .gregorian) }

    /// One entry per day of the month. Spent, income and bills are in the display currency. Bills are the ones Bills
    /// lists (`BudgetModel.bills`): every due date of each subscription and the month's unpaid loan payments.
    static func days(
        month: Date, rows: [Transaction], subscriptions: [Subscription], budget: BudgetMonth? = nil, today: Date = Fixtures.today,
        rates: ActivityModel.Rates
    ) -> [CalendarDay] {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [] }
        let todayKey = APIDate.string(today)
        let counted = rows.filter(ActivityModel.counts)
        let byDay = Dictionary(grouping: counted, by: { String($0.date.prefix(10)) })
        let lastDay = interval.end.addingTimeInterval(-1)
        let bills = BudgetModel.bills(subscriptions, budget: budget, from: max(interval.start, today), through: lastDay)
        let billsByDay = Dictionary(grouping: bills, by: { APIDate.string($0.date) })
        let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 0
        return (0..<count).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: interval.start) else { return nil }
            let key = APIDate.string(date)
            let totals = ActivityModel.monthTotals(byDay[key] ?? [], rates: rates)
            return CalendarDay(
                date: date, spent: totals.spent, income: totals.income, bills: billsByDay[key] ?? [],
                isToday: key == todayKey, isFuture: key > todayKey
            )
        }
    }

    /// Bills still due (today or later) on days after `day`, soonest first, with their dates.
    static func billsAfter(_ day: Date, in days: [CalendarDay]) -> [(date: Date, bill: Bill)] {
        days.filter { ($0.isFuture || $0.isToday) && $0.date > day }.flatMap { entry in entry.bills.map { (entry.date, $0) } }
    }

    /// The bill chips a Mac calendar cell has room for: every bill when they fit, else one fewer and a count of the rest.
    static func chips(_ bills: [Bill], room: Int) -> (shown: [Bill], more: Int) {
        guard bills.count > room else { return (bills, 0) }
        let shown = max(room - 1, 0)
        return (Array(bills.prefix(shown)), bills.count - shown)
    }

    /// Empty cells before the 1st so the grid starts on Sunday.
    static func leadingBlanks(month: Date) -> Int {
        guard let start = calendar.dateInterval(of: .month, for: month)?.start else { return 0 }
        return calendar.component(.weekday, from: start) - 1
    }
}
