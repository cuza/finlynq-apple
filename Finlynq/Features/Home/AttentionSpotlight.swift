import Foundation

/// The server's spotlight items (GET /api/spotlight) on Home's attention card, merged with the rows Home works out
/// itself (HomeAttention.dc.html, HomeAttentionAll.dc.html).
nonisolated extension HomeModel {
    /// The card shows this many rows; "Show all" lists the rest.
    static let attentionLimit = 5

    /// `local` with the server's items added, most urgent first: critical, then `local` in its own order, then
    /// warnings, then info. Server items keep the server's order within their group. Overspent budgets are left out
    /// (the local budget rows say more), and so are large bills and renewals already in `bills`.
    static func merge(
        _ local: [AttentionItem], spotlight: [SpotlightItem], bills: [Bill], today: Date, currency: String?
    ) -> [AttentionItem] {
        let billIds = Set(bills.map(\.id))
        let server = spotlight.filter { keeps($0, billIds: billIds) }.map { attentionItem($0, today: today, currency: currency) }
        return (local + server).enumerated()
            .sorted { ($0.element.group.rawValue, $0.offset) < ($1.element.group.rawValue, $1.offset) }
            .map(\.element)
    }

    /// The rows under each heading of the "Show all" page, in group order, leaving out empty groups.
    static func grouped(_ items: [AttentionItem]) -> [(group: AttentionItem.Group, items: [AttentionItem])] {
        AttentionItem.Group.allCases.compactMap { group in
            let rows = items.filter { $0.group == group }
            return rows.isEmpty ? nil : (group, rows)
        }
    }

    /// What the Mac "Show all" table's Opens column says for a row's page.
    static func opensLabel(_ route: AppRoute) -> String {
        switch route {
        case .categorySpending: "Category spending"
        case .uncategorized: "Activity, uncategorized"
        default: route.title
        }
    }

    private static func keeps(_ item: SpotlightItem, billIds: Set<String>) -> Bool {
        switch item.type {
        case "overspent_budget": return false
        case "large_bill", "subscription_renewal":
            guard let id = trailingId(item.id, after: ["large-bill-sub-", "sub-renewal-"]) else { return true }
            return !billIds.contains("s\(id)")
        default: return true
        }
    }

    /// One row for a server item. A kind the app knows gets its own symbol and wording; a kind it doesn't know, or
    /// text it can't read the figures from, shows the server's title and description.
    static func attentionItem(_ item: SpotlightItem, today: Date, currency: String?) -> AttentionItem {
        let group: AttentionItem.Group = switch item.severity {
        case "critical": .critical
        case "warning": .warning
        default: .info
        }
        let known = symbols[item.type]
        let text = known == nil ? nil : spotlightText(item, today: today, currency: item.currency ?? currency)
        return AttentionItem(
            kind: .spotlight(id: item.id, symbol: known ?? "info.circle", tone: known == nil ? .info : group),
            title: text?.title ?? item.title, subtitle: text?.subtitle ?? item.description,
            route: route(item, today: today), group: group
        )
    }

    private static let symbols = [
        "goal_deadline": "target", "spending_anomaly": "chart.line.uptrend.xyaxis", "uncategorized": "tag",
        "unrecorded_bank_rows": "tray.and.arrow.down", "loan_interest_mismatch": "percent", "low_balance": "banknote",
        "subscription_renewal": "arrow.triangle.2.circlepath", "large_bill": "calendar", "overspent_budget": "exclamationmark.circle"
    ]

    /// The page that fixes an item, with the id read from the item's own id ("goal-deadline-714"). An id that doesn't
    /// read as a number opens the list the item belongs to.
    static func route(_ item: SpotlightItem, today: Date) -> AppRoute {
        func number(_ prefix: String) -> Int? { trailingId(item.id, after: [prefix]) }
        switch item.type {
        case "goal_deadline": return number("goal-deadline-").map(AppRoute.goal) ?? .goals
        case "spending_anomaly":
            let start = BudgetModel.monthKey(today) + "-01"
            return number("anomaly-").map { .categorySpending($0, start: start, end: APIDate.string(today)) } ?? .insights
        case "uncategorized": return .uncategorized
        case "unrecorded_bank_rows": return .review
        case "loan_interest_mismatch": return number("loan-interest-").map(AppRoute.loan) ?? .debts
        case "low_balance": return number("low-balance-").map(AppRoute.account) ?? .accounts
        case "large_bill", "subscription_renewal": return .bills
        case "overspent_budget": return .budget
        default: return .insights
        }
    }

    private static func trailingId(_ id: String, after prefixes: [String]) -> Int? {
        prefixes.first { id.hasPrefix($0) }.flatMap { Int(id.dropFirst($0.count)) }
    }

    // MARK: Wording

    /// The row's text for a known kind, from its amount and the names and figures in the server's text. Nil when
    /// those can't be read, so the row falls back to the server's own text.
    private static func spotlightText(_ item: SpotlightItem, today: Date, currency: String?) -> (title: String, subtitle: String)? {
        let money = { (value: Double) in value.wholeMoney(currency) }
        switch item.type {
        case "goal_deadline": return goalText(item, money: money)
        case "spending_anomaly": return spikeText(item, money: money)
        case "uncategorized":
            guard let count = leadingCount(item.title) else { return nil }
            let what = count == 1 ? "transaction needs" : "transactions need"
            return ("\(count) \(what) a category", today.formatted(.dateTime.month(.wide)) + " so far")
        case "unrecorded_bank_rows": return importedText(item, money: money)
        case "loan_interest_mismatch": return loanText(item, money: money)
        case "low_balance":
            guard item.title.hasSuffix(" balance is low"), let balance = item.amount else { return nil }
            return ("\(item.title.dropLast(15)) is running low", "\(money(balance)) left")
        case "subscription_renewal", "large_bill": return billText(item, today: today, currency: currency)
        default: return nil
        }
    }

    /// "Trip to Japan due in 6 days", "54% saved, $1,840 to go".
    private static func goalText(_ item: SpotlightItem, money: (Double) -> String) -> (title: String, subtitle: String)? {
        guard let match = item.title.firstMatch(of: /^"(.+)" deadline in (-?\d+) days?$/), let days = Int(match.2),
              let percent = numbers(item.description).first, let left = item.amount else { return nil }
        return ("\(match.1) \(due(days))", "\(Int(percent))% saved, \(money(left)) to go")
    }

    /// "Shopping is up 131%", "$486 this month, average $210".
    private static func spikeText(_ item: SpotlightItem, money: (Double) -> String) -> (title: String, subtitle: String)? {
        let figures = numbers(item.description)
        guard item.title.hasSuffix(" spending spike"), figures.count >= 3 else { return nil }
        return ("\(item.title.dropLast(15)) is up \(Int(figures[2]))%", "\(money(figures[0])) this month, average \(money(figures[1]))")
    }

    /// "17 imported rows not recorded", "Visa Rewards · $654 not in reports".
    private static func importedText(_ item: SpotlightItem, money: (Double) -> String) -> (title: String, subtitle: String)? {
        guard let count = leadingCount(item.title), let account = beforeDot(item.description), let total = item.amount else { return nil }
        return ("\(count) imported \(count == 1 ? "row" : "rows") not recorded", "\(account) \u{00B7} \(money(total)) not in reports")
    }

    /// "Car loan interest is above schedule", "$312 booked vs $247 calculated. A rate of about 8.2% would match."
    private static func loanText(_ item: SpotlightItem, money: (Double) -> String) -> (title: String, subtitle: String)? {
        guard let name = beforeDot(item.description) else { return nil }
        let rest = String(item.description.dropFirst(name.count + 3))
        let figures = numbers(rest)
        guard figures.count >= 2 else { return nil }
        let verdict = item.title.contains("higher") ? "is above schedule"
            : item.title.contains("lower") ? "is below schedule" : "doesn't follow the schedule"
        let rate = rest.firstMatch(of: /about ([\d.]+)%/).map { " A rate of about \($0.1)% would match." } ?? ""
        return ("\(name) interest \(verdict)", "\(money(figures[0])) booked vs \(money(figures[1])) calculated." + rate)
    }

    /// "Spotify renews in 7 days", "$11.99 monthly, on Sun, Nov 16"; a large bill is "due" instead.
    private static func billText(_ item: SpotlightItem, today: Date, currency: String?) -> (title: String, subtitle: String)? {
        let renewal = item.type == "subscription_renewal"
        guard let match = item.title.firstMatch(of: /^(.+) (?:renewing|due) (?:tomorrow|in (\d+) days?)$/),
              let amount = item.amount, let space = item.description.firstIndex(of: " ") else { return nil }
        let days = match.2.flatMap { Int($0) } ?? 1
        var frequency = item.description[item.description.index(after: space)...]
        if frequency.hasSuffix(" payment") { frequency = frequency.dropLast(8) }
        let date = Calendar(identifier: .gregorian).date(byAdding: .day, value: days, to: today) ?? today
        let dateText = date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let when = days <= 0 ? "today" : days == 1 ? "tomorrow" : "in \(days) days"
        let price = amount.formatted(.currency(code: currency ?? "USD"))
        return ("\(match.1) \(renewal ? "renews" : "is due") \(when)", "\(price) \(frequency), on \(dateText)")
    }

    /// "due in 6 days", "due tomorrow", "due today".
    private static func due(_ days: Int) -> String {
        days <= 0 ? "due today" : days == 1 ? "due tomorrow" : "due in \(days) days"
    }

    /// The figures in a server sentence, in order: "₹486.00 this month vs ₹210.00 avg (+131%)" is 486, 210, 131.
    /// The server writes amounts with comma thousands separators.
    static func numbers(_ text: String) -> [Double] {
        text.matches(of: /\d[\d,]*(?:\.\d+)?/).compactMap { Double($0.output.replacing(",", with: "")) }
    }

    private static func leadingCount(_ text: String) -> Int? { Int(text.prefix { $0.isNumber }).flatMap { $0 > 0 ? $0 : nil } }

    /// The name before " · " in "Visa Rewards · ₹654.00 imported but not yet recorded".
    private static func beforeDot(_ text: String) -> String? {
        text.range(of: " \u{00B7} ").map { String(text[..<$0.lowerBound]) }.flatMap { $0.isEmpty ? nil : $0 }
    }
}
