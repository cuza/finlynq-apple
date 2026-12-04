import Charts
import SwiftUI

/// One category's spending over a period (CategorySpending.dc.html, CategorySpendingYear.dc.html): the total against
/// the usual, a bar per month for longer periods, payees by amount and every transaction. Opens from Insights' "Where it
/// went" with its period, and from the income statement with its range. A wide Mac window gets MacCategorySpending.dc.html
/// and a `.wide` iOS column iPadCategorySpending.dc.html.
struct CategorySpendingView: View {
    let categoryId: Int
    /// `YYYY-MM-DD`, both included.
    let start: String
    let end: String
    @Environment(Session.self) private var session
    @Environment(\.layoutWidth) private var width
    @Environment(\.layoutColumn) private var column
    @State private var showAllPayees = false

    struct Data {
        /// The category's line in the range's trends; nil when it had nothing.
        let line: Trends.Line?
        /// The same category in the six months before the range, for "usual". Only loaded for a one-month range.
        let earlier: Trends.Line?
        let rows: [Transaction]
        let rates: ActivityModel.Rates
        /// Every expense (or income, for an income category) over the range, for the category's share of it.
        let kindTotal: Double
        /// This month's budget for the category with any money carried in, for the running month of an expense
        /// category that has one.
        var budget: Double?
    }

    private static let calendar = Calendar(identifier: .gregorian)
    var currency: String { session.currency }
    var category: Category? { session.categories.first { $0.id == categoryId } }
    var isIncome: Bool { category?.type == "I" }
    /// -1 for spending, so amounts add up positive.
    var sign: Double { isIncome ? 1 : -1 }
    var startDate: Date { APIDate.parse(start) ?? Fixtures.today }
    var endDate: Date { APIDate.parse(end) ?? Fixtures.today }
    var months: [String] { StatementModel.months(from: startDate, to: endDate) }
    var oneMonth: Bool { months.count == 1 }

    var body: some View {
        let id = "\(categoryId)|\(start)|\(end)|\(session.revision)"
        Reloader(id: id, source: "category spending") { try await load() } content: { data in
            #if os(macOS)
            if LayoutWidth.fitsMacDesign(width, column: column, needs: MacDesignWidth.categorySpending) {
                MacCategorySpending(page: self, data: data)
            } else {
                page(data)
            }
            #else
            Group {
                if width == .wide {
                    CategorySpendingWide(page: self, data: data)
                } else if width == .medium && oneMonth {
                    CategorySpendingMonthPage(page: self, data: data)
                } else {
                    page(data)
                }
            }
            .toolbar {
                // iPadCategorySpending.dc.html and DuoInnerCategorySpending.dc.html; the phone board has no export.
                if width != .compact {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: export(data), preview: SharePreview(export(data).name)) {
                            // Text, as the iPad boards label it: a toolbar ShareLink drops a Label's title.
                            Text("Export CSV")
                        }
                        .accessibilityLabel("Export as CSV")
                    }
                }
            }
            #endif
        }
        .background(Theme.page)
        .pushedPageTitle(category?.displayName ?? "Category")
    }

    /// iPhone and iPad, and a narrow Mac window.
    private func page(_ data: Data) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(subtitle).font(.subheadline).foregroundStyle(Theme.secondary)
                summaryCard(data)
                payeesCard(data)
                transactions(data)
            }
            .padding(.horizontal, width == .compact ? 20 : 28).padding(.bottom, 24)
            .frame(maxWidth: width == .compact ? .infinity : 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The range's transactions as a CSV file, as Activity exports them.
    func export(_ data: Data) -> CSVExport {
        CSVExport(name: CategorySpendingModel.exportName(category: category?.displayName, start: start, end: end),
                  text: ActivityModel.csv(data.rows))
    }

    private func load() async throws -> Data {
        let api = session.api
        let id = categoryId
        async let trends = api.trends(from: start, to: end)
        let (from, until) = (earlierStart, earlierEnd)
        async let earlier: Trends? = oneMonth ? optionalLoad("usual spending") { try await api.trends(from: from, to: until) } : nil
        async let rates = optionalLoad("exchange rates") { try await api.fxRates(target: currency) }
        async let budget = hasBudgetLink ? optionalLoad("category budget") { try await api.budgetMonth(String(start.prefix(7))) } : nil
        let rows = try await api.allTransactions(TransactionQuery(categoryId: id, startDate: start, endDate: end))
        let range = try await trends
        func find(_ trends: Trends?) -> Trends.Line? { trends.flatMap { ($0.expenses + $0.income).first { $0.categoryId == id } } }
        let keys = months
        let kindTotal = (isIncome ? range.income : range.expenses).reduce(0) { sum, line in
            sum + keys.reduce(0) { $0 + (line.periods[$1] ?? 0) }
        }
        let line = await budget?.spending.flatMap(\.lines).first { $0.categoryId == id || $0.key == "c:\(id)" }
        let available = line.flatMap { $0.available > 0 ? $0.available : nil }
        return await Data(line: find(range), earlier: find(earlier), rows: rows.sorted { $0.date > $1.date },
                          rates: rates ?? [currency: 1], kindTotal: kindTotal, budget: available)
    }

    /// The six whole months before the range.
    private var earlierStart: String {
        (Self.calendar.date(byAdding: .month, value: -6, to: StatementModel.date(ofMonth: months.first ?? "")))
            .map { APIDate.string($0) } ?? start
    }

    private var earlierEnd: String {
        Self.calendar.date(byAdding: .day, value: -1, to: StatementModel.date(ofMonth: months.first ?? "")).map(APIDate.string) ?? start
    }

    // MARK: Figures

    /// "Food · November 2026", or "Food · Jan 1 to Nov 13, 2026".
    var subtitle: String {
        let wholeMonth = oneMonth && start.hasSuffix("-01")
        let range: String
        if wholeMonth {
            range = startDate.formatted(.dateTime.month(.wide).year())
        } else {
            let sameYear = Self.calendar.component(.year, from: startDate) == Self.calendar.component(.year, from: endDate)
            let first = startDate.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
            range = "\(first) to \(endDate.formatted(.dateTime.month(.abbreviated).day().year()))"
        }
        return [category?.group, range].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    var spentLabel: String {
        let verb = isIncome ? "Received" : "Spent"
        if oneMonth && start.hasSuffix("-01") { return "\(verb) in \(startDate.formatted(.dateTime.month(.wide)))" }
        let year = String(BudgetModel.monthKey(Fixtures.today).prefix(4))
        if start == "\(year)-01-01" && end == APIDate.string(Fixtures.today) { return "\(verb) this year" }
        return verb
    }

    func total(_ data: Data) -> Double { months.reduce(0) { $0 + (data.line?.periods[$1] ?? 0) } }

    /// The usual month from the six before, scaled to the share of the month the range covers (`StatementModel.usual`).
    func usual(_ data: Data) -> StatementModel.Usual? {
        guard oneMonth, let periods = data.earlier?.periods else { return nil }
        return StatementModel.usual(total(data), periods: periods, month: String(start.prefix(7)),
                                    share: StatementModel.monthShare(from: startDate, through: endDate))
    }

    /// The usual figure the verdict compares with: "Usual by Nov 9" for a month so far, else "Usual". The detail is the
    /// whole usual month when the two differ.
    func usualTitle(_ usual: StatementModel.Usual) -> (label: String, detail: String) {
        usual.soFar < usual.month ? ("Usual by \(endDate.monthDay)", "\(usual.month.wholeMoney(currency)) a full month")
            : ("Usual", "6 months before")
    }

    /// "15% over usual by Nov 9" for a month so far, else "15% over usual".
    func verdict(_ usual: StatementModel.Usual) -> String? {
        usual.change.map { StatementModel.usualLabel($0) + (usual.soFar < usual.month ? " by \(endDate.monthDay)" : "") }
    }

    /// The verdict's color: amber over the usual spending (under the usual income), green the other way.
    func verdictColor(_ change: Double) -> Color {
        let over = isIncome ? change < -0.05 : change > 0.05
        return abs(change) < 0.05 ? Theme.secondary : over ? Theme.warning : Theme.positive
    }

    // MARK: Summary

    private func summaryCard(_ data: Data) -> some View {
        let total = total(data)
        let usual = usual(data)
        return Card(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text(spentLabel).font(.footnote.weight(.medium)).foregroundStyle(Theme.secondary)
                AdaptiveStack(alignment: .firstTextBaseline) {
                    Text(total.wholeMoney(currency)).font(.largeTitle.bold()).monospacedDigit().foregroundStyle(Theme.text).amountFit()
                    Spacer()
                    if let change = usual?.change {
                        let over = isIncome ? change < -0.05 : change > 0.05
                        Text(StatementModel.usualLabel(change)).font(.footnote.weight(.semibold))
                            .foregroundStyle(abs(change) < 0.05 ? Theme.secondary : over ? Theme.warning : Theme.positive)
                    } else {
                        Text(count(data.rows.count)).font(.footnote).foregroundStyle(Theme.secondary)
                    }
                }
                if let usual {
                    AdaptiveStack {
                        Text(count(data.rows.count))
                        Spacer()
                        Text("\(usualTitle(usual).label): \(usual.soFar.wholeMoney(currency))")
                    }
                    .font(.footnote).foregroundStyle(Theme.secondary).monospacedDigit()
                }
                if months.count > 1 { monthChart(data) }
                budgetLink(budget: data.budget, spent: total)
            }
        }
    }

    func count(_ count: Int) -> String { "\(count) \(count == 1 ? "transaction" : "transactions")" }

    private func monthChart(_ data: Data) -> some View {
        let values = months.map { data.line?.periods[$0] ?? 0 }
        let current = BudgetModel.monthKey(Fixtures.today)
        let full = zip(months, values).filter { $0.0 != current }
        let average = full.isEmpty ? nil : full.reduce(0) { $0 + $1.1 } / Double(full.count)
        let highest = full.max { $0.1 < $1.1 }
        let color = isIncome ? Theme.positiveBar : Theme.spendBar
        return VStack(alignment: .leading, spacing: 10) {
            Chart {
                ForEach(Array(zip(months, values)), id: \.0) { key, value in
                    BarMark(x: .value("Month", key), y: .value("Amount", value), width: .ratio(0.7))
                        .foregroundStyle(color.opacity(key == current ? 0.45 : 1))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .accessibilityLabel(StatementModel.monthTitle(key))
                        .accessibilityValue(value.wholeMoney(currency))
                }
                if let average, average > 0 {
                    RuleMark(y: .value("Average", average)).foregroundStyle(Theme.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                }
            }
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: months) { value in
                    AxisValueLabel {
                        let date = StatementModel.date(ofMonth: value.as(String.self) ?? "")
                        Text(months.count > 12 || width == .compact ? String(date.formatted(.dateTime.month(.narrow)))
                             : date.formatted(.dateTime.month(.abbreviated)))
                    }
                }
            }
            .barSelection(labels: months, tops: values) { index in
                [StatementModel.monthTitle(months[index]), values[index].wholeMoney(currency)]
            }
            .frame(height: 110)
            .accessibilityLabel("\(category?.displayName ?? "Category") by month")
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            if let average {
                Divider()
                HStack {
                    Text("Average \(Text(average.wholeMoney(currency)).fontWeight(.semibold).foregroundStyle(Theme.text)) a month")
                    Spacer()
                    if let highest {
                        let month = StatementModel.date(ofMonth: highest.0).formatted(.dateTime.month(.wide))
                        Text("Highest: \(month), \(highest.1.wholeMoney(currency))")
                    }
                }
                .font(.footnote).foregroundStyle(Theme.secondary).monospacedDigit()
            }
        }
        .padding(.top, 4)
    }

    /// This month of an expense category, which has a budget page to link to.
    var hasBudgetLink: Bool { oneMonth && !isIncome && months.first == BudgetModel.monthKey(Fixtures.today) }

    /// "₹19,534 of ₹30,000 · 65%" (CategorySpending.dc.html), or "See budget" when the category has none.
    @ViewBuilder private func budgetLink(budget: Double?, spent: Double) -> some View {
        if hasBudgetLink {
            Divider()
            NavigationLink(value: AppRoute.category(categoryId)) {
                HStack {
                    Text("Budget").foregroundStyle(Theme.text)
                    Spacer()
                    Text(budget.map { "\(spent.wholeMoney(currency)) of \($0.wholeMoney(currency)) \u{00B7} "
                        + (spent / $0).formatted(.percent.precision(.fractionLength(0))) } ?? "See budget")
                        .foregroundStyle(Theme.secondary).monospacedDigit()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

extension CategorySpendingView {
    // MARK: Payees

    /// The payees by amount, the first `limit` until "more payees" is tapped.
    @ViewBuilder
    func payeesCard(_ data: Data, limit: Int = 4) -> some View {
        let payees = CategorySpendingModel.payees(data.rows, rates: data.rates, sign: sign)
        if !payees.isEmpty {
            let shown = showAllPayees ? payees : Array(payees.prefix(limit))
            let rest = payees.dropFirst(shown.count)
            // Shares are of what was spent; a payee whose refunds outweigh its spending counts as nothing.
            let all = payees.reduce(0) { $0 + max($1.total, 0) }
            let top = max(payees[0].total, 1)
            Card(padding: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(isIncome ? "Where it came from" : "Where the money went").font(.headline).foregroundStyle(Theme.text)
                        .padding(.bottom, 4)
                    DividedRows(items: shown) { payee in payeeRow(payee, share: all > 0 ? max(payee.total, 0) / all : 0, top: top) }
                    if !rest.isEmpty {
                        Divider()
                        Button { withAnimation { showAllPayees = true } } label: {
                            HStack {
                                Text("\(rest.count) more \(rest.count == 1 ? "payee" : "payees")").foregroundStyle(Theme.accent)
                                Spacer()
                                Text(rest.reduce(0) { $0 + max($1.total, 0) }.wholeMoney(currency))
                                    .fontWeight(.semibold).foregroundStyle(Theme.text)
                            }
                            .font(.subheadline).monospacedDigit().padding(.top, 8).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func payeeRow(_ payee: CategorySpendingModel.Payee, share: Double, top: Double) -> some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(payee.name).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer()
                Text(share < 0.01 ? "<1%" : share.formatted(.percent.precision(.fractionLength(0))))
                    .font(.footnote).foregroundStyle(Theme.secondary)
                Text(payee.total.wholeMoney(currency)).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                    .frame(minWidth: 64, alignment: .trailing).fixedSize()
            }
            HStack(spacing: 8) {
                ProgressLine(value: max(payee.total, 0) / top, color: isIncome ? Theme.positiveBar : Theme.spendBar, height: 6)
                Text("\(payee.count) \(payee.count == 1 ? "payment" : "payments")").font(.caption).foregroundStyle(Theme.secondary)
                    .frame(width: 92, alignment: .trailing)
            }
        }
        .monospacedDigit()
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    // MARK: Transactions

    @ViewBuilder
    private func transactions(_ data: Data) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Transactions").font(.title3.weight(.bold)).foregroundStyle(Theme.text)
            Spacer()
            Text("\(data.rows.count)").font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .padding(.horizontal, 4).padding(.top, 8)
        if data.rows.isEmpty {
            Text("No transactions in this period.").font(.subheadline).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
        } else {
            ForEach(rowGroups(data.rows, data: data)) { section in group(section.title, rows: section.rows, total: section.total) }
        }
    }

    struct RowGroup: Identifiable {
        let title: String
        let total: Double
        let rows: [Transaction]
        var id: String { title }
    }

    /// `rows` by day for a one-month range, else by month, each with what it adds up to.
    func rowGroups(_ rows: [Transaction], data: Data) -> [RowGroup] {
        func sum(_ rows: [Transaction]) -> Double {
            rows.filter(ActivityModel.counts).reduce(0) { $0 + sign * $1.amount * (data.rates[$1.currency] ?? 0) }
        }
        if oneMonth {
            return ActivityModel.groupByDay(rows).map { day in
                RowGroup(title: ActivityStore.dayTitle(day.day, abbreviated: true), total: sum(day.rows), rows: day.rows)
            }
        }
        let current = BudgetModel.monthKey(Fixtures.today)
        return CategorySpendingModel.groupByMonth(rows).map { month in
            let name = StatementModel.date(ofMonth: month.month)
                .formatted(month.month.prefix(4) == current.prefix(4) ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
            return RowGroup(title: month.month == current ? "\(name), so far" : name,
                            total: data.line?.periods[month.month] ?? sum(month.rows), rows: month.rows)
        }
    }

    /// The account, after the day when the rows are grouped by month.
    func rowDetail(_ transaction: Transaction) -> String {
        let day = transaction.day.formatted(.dateTime.month(.abbreviated).day())
        return (oneMonth ? [transaction.account] : [day, transaction.account]).filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }

    /// A day or month heading with its total, over a card of rows that each open their transaction.
    private func group(_ title: String, rows: [Transaction], total: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                // Signed and in whole units, like the rows under it.
                Text((sign * total).total(currency, over: rows.map(\.currency)))
            }
            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary).monospacedDigit()
            .padding(.horizontal, 4).padding(.top, 6)
            Card(padding: 16) {
                DividedRows(items: rows) { transaction in
                    NavigationLink(value: AppRoute.transaction(transaction.id)) {
                        ActivityRow(transaction: transaction, detail: rowDetail(transaction))
                            .padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
