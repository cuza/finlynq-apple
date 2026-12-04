import Foundation
import Observation

/// What the Activity and Calendar screens show: one month of transactions plus the filters that chose them.
@Observable
final class ActivityStore {
    var month = ActivityStore.recentMonths()[0]
    /// A search looks through the past year, not only `month`, until a month is picked or the search is cleared.
    var search = "" {
        didSet { if search.isEmpty != oldValue.isEmpty { allMonths = !search.isEmpty } }
    }
    /// The list covers the past year (`recentMonths`) instead of `month`.
    private(set) var allMonths = false

    /// The month picker's value: nil for the past year while searching.
    var monthFilter: Date? {
        get { allMonths ? nil : month }
        set {
            allMonths = newValue == nil
            if let newValue { month = newValue }
        }
    }

    /// "November 2026", for the month menus.
    static func monthName(_ month: Date) -> String { month.formatted(.dateTime.month(.wide).year()) }

    /// "November", or "Past year" while a search covers every recent month.
    var monthTitle: String { allMonths ? "Past year" : month.formatted(.dateTime.month(.wide)) }
    /// What the page shows: the month's rows (`list`, the Mac's `days` sections or the `calendar`), or the rows still
    /// `new` since the last review, from every month.
    enum Mode: Hashable { case list, days, calendar, new }
    var mode = Mode.list
    /// The month calendar in place of the list. Turning it off shows the list.
    var showsCalendar: Bool {
        get { mode == .calendar }
        set { mode = newValue ? .calendar : .list }
    }
    var accountId: Int?
    var categoryId: Int?
    var uncategorizedOnly = false
    /// Set by the Mac window: wide enough for the table beside the system inspector that shows the selected row.
    var wideLayout = false
    /// Whether that inspector is open. The toolbar button and Control-Command-I toggle it.
    var showsInspector = true
    /// The row shown beside the list when there is room for both (iPad landscape, iPhone Duo open). Kept here so
    /// it survives a width change.
    var selected: Int?
    /// The Mac table's selection: one row shows in the inspector, several turn it into the bulk editor.
    var selection: Set<Int> = []
    /// Set by Command-F on a Mac page without its own search, which opens Activity; its search field takes the focus
    /// and clears this.
    var focusesSearch = false

    private(set) var rows: [Transaction] = []
    private(set) var bills: [Subscription] = []
    /// The month's budget, for the calendar's loan payments. Nil when it failed to load.
    private(set) var budget: BudgetMonth?
    private(set) var rates: ActivityModel.Rates = [:]
    /// The server's whole-day totals by `YYYY-MM-DD`, for the day headings. Empty from a server without them.
    private(set) var dayTotals: [String: DayTotals.Day] = [:]
    /// How many rows the New list has, for its badge. Nil until loaded, or from a server without the New list.
    private(set) var newCount: Int?
    private(set) var loaded = false
    private(set) var error: String?
    /// Why the last bulk change or delete failed. Kept apart from `error`, which is a failed load, and set after the
    /// reload that follows the write, so the reload doesn't clear it. The page shows it as an alert and clears it.
    var writeError: String?

    private let pageSize = 500

    var visible: [Transaction] { uncategorizedOnly ? ActivityModel.uncategorized(rows) : rows }
    var hasFilters: Bool { !search.isEmpty || accountId != nil || categoryId != nil || uncategorizedOnly }

    /// Changes whenever the server query changes. Search is debounced by the caller.
    var queryKey: String { "\(bounds.start)|\(bounds.end)|\(search)|\(accountId ?? 0)|\(categoryId ?? 0)|\(mode == .new)" }

    /// The dates the list covers: `month`, or the past year while searching.
    var bounds: (start: String, end: String) {
        let months = Self.recentMonths()
        guard allMonths, let oldest = months.last, let newest = months.first else { return ActivityModel.bounds(of: month) }
        return (ActivityModel.bounds(of: oldest).start, ActivityModel.bounds(of: newest).end)
    }

    /// Bumped by every load. A load that finds a newer number when it finishes drops its result.
    private var generation = 0

    func load(_ session: Session) async { await load(api: session.api, currency: session.currency) }

    func load(api: APIClient, currency: String) async {
        generation += 1
        let mine = generation
        let bounds = bounds
        let isNew = mode == .new
        var query = isNew
            // Every month, newest arrival first. The phone layouts hide the account and category filters here.
            ? TransactionQuery(
                search: search.isEmpty ? nil : search, accountId: wideLayout ? accountId : nil, categoryId: wideLayout ? categoryId : nil,
                limit: pageSize, newOnly: true
            )
            : TransactionQuery(
                search: search.isEmpty ? nil : search, accountId: accountId, categoryId: categoryId,
                startDate: bounds.start, endDate: bounds.end, limit: pageSize, dayTotals: true
            )
        var all: [Transaction] = []
        var days: [DayTotals.Day] = []
        do {
            // ponytail: loads the whole month so the totals are exact; page the list if a month passes a few thousand rows.
            while all.count < 5000 {
                query.offset = all.count
                let page = try await api.transactions(query)
                all += page.data
                days += page.dayTotals?.days ?? []
                if page.data.count < pageSize || all.count >= page.total { break }
            }
        } catch is CancellationError {
            return
        } catch let failure as URLError where failure.code == .cancelled {
            return
        } catch {
            if mine == generation { self.error = error.localizedDescription }
            return
        }
        async let subscriptions = try? api.subscriptions()
        async let fxRates = try? api.fxRates(target: currency)
        async let count = try? api.newTransactionCount()
        let loadedBills = await subscriptions
        let loadedRates = await fxRates
        let loadedCount = await count
        guard mine == generation, !Task.isCancelled else { return }
        rows = isNew ? all : all.filter { $0.date.prefix(10) >= bounds.start && $0.date.prefix(10) <= bounds.end }
        dayTotals = Dictionary(days.map { ($0.date, $0) }) { first, _ in first }
        newCount = loadedCount ?? newCount
        error = nil
        loaded = true
        bills = loadedBills ?? bills
        rates = loadedRates ?? (rates.isEmpty ? [currency: 1] : rates)
    }

    /// The month's budget, for the calendar's loan payments. Only the calendar reads it, so it loads when the calendar
    /// shows rather than with every list load.
    func loadBudget(api: APIClient) async {
        let loaded = try? await api.budgetMonth(BudgetModel.monthKey(month))
        guard !Task.isCancelled else { return }
        budget = loaded
    }

    func remove(ids: [Int], session: Session) async {
        await write(session) { for id in ids { try await session.api.deleteTransaction(id: id) } }
    }

    /// Takes rows off the New list.
    func markReviewed(ids: [Int], session: Session) async {
        await write(session) { try await session.api.markReviewed(ids: ids) }
    }

    /// Takes every row up to the newest arrival shown off the New list. Rows that arrive later stay.
    func markAllReviewed(session: Session) async {
        let newest = rows.compactMap(\.createdAt).max()
        await write(session) { try await session.api.markAllReviewed(upTo: newest) }
    }

    /// A day's money in and out and its row count: the server's whole-day totals when it sent them, else the shown
    /// rows' own (from an older server, or under the Uncategorized filter, which the server doesn't apply).
    func dayTotal(_ day: Date, rows: [Transaction]) -> DayTotals.Day {
        let date = APIDate.string(day)
        if !uncategorizedOnly, let total = dayTotals[date] { return total }
        let totals = ActivityModel.monthTotals(rows, rates: rates)
        return DayTotals.Day(date: date, income: totals.income, spending: totals.spent, count: rows.count)
    }

    func change(ids: [Int], _ changes: TransactionChanges, session: Session) async {
        await write(session) { try await session.api.bulkUpdateTransactions(ids: ids, changes: changes) }
    }

    /// Runs a bulk write, then reloads so the list shows what the server kept, even after a failure.
    private func write(_ session: Session, _ body: () async throws -> Void) async {
        var failure: String?
        do { try await body() } catch { failure = error.localizedDescription }
        await load(session)
        if let failure { writeError = failure }
    }

    /// Adds the typed tags to each row's own. Rows that end up with the same tags share a request.
    func addTags(_ text: String, to rows: [Transaction], session: Session) async {
        for (value, ids) in Self.tagChanges(adding: text, to: rows) { await change(ids: ids, .init(tags: value), session: session) }
    }

    /// Each row's tags with the typed ones added after its own (no repeats), grouped by the result: tags to row ids.
    /// Empty when nothing is typed.
    static func tagChanges(adding text: String, to rows: [Transaction]) -> [String: [Int]] {
        let added = tagList(text)
        guard !added.isEmpty else { return [:] }
        return Dictionary(grouping: rows) { row in
            let current = tagList(row.tags ?? "")
            return (current + added.filter { !current.contains($0) }).joined(separator: ", ")
        }
        .mapValues { $0.map(\.id) }
    }

    private static func tagList(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The last 12 months, newest first, for the month menu.
    static func recentMonths(from today: Date = Fixtures.today) -> [Date] {
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.dateInterval(of: .month, for: today)?.start ?? today
        return (0..<12).compactMap { calendar.date(byAdding: .month, value: -$0, to: start) }
    }

    /// The New list's day headings: "Arrived today", "Arrived Saturday, Nov 8", or "Arrived earlier" for rows without
    /// an arrival time.
    static func arrivalTitle(_ day: Date, today: Date = Fixtures.today) -> String {
        if day == .distantPast { return "Arrived earlier" }
        let title = dayTitle(day, today: today)
        return "Arrived " + (title == "Today" ? "today" : title)
    }

    /// "Today", or "Saturday, Nov 8"; the short form is "Nov 8".
    static func dayTitle(_ day: Date, today: Date = Fixtures.today, abbreviated: Bool = false) -> String {
        if Calendar(identifier: .gregorian).isDate(day, inSameDayAs: today) { return "Today" }
        if abbreviated { return day.formatted(.dateTime.month(.abbreviated).day()) }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}
