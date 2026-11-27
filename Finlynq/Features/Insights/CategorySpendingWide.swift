import Charts
import SwiftUI

/// The category's total, its transactions, the average full month (or the usual month for a one-month range) and the
/// highest month, in a row (MacCategorySpending.dc.html, iPadCategorySpending.dc.html). On iOS a total without a
/// usual month to compare with shows its share of the range's expenses, as the iPad board does.
struct CategorySpendingTotals: View {
    let page: CategorySpendingView
    let data: CategorySpendingView.Data

    var body: some View {
        let currency = page.currency
        let months = page.months
        let values = months.map { data.line?.periods[$0] ?? 0 }
        let total = page.total(data)
        let current = BudgetModel.monthKey(Fixtures.today)
        let full = zip(months, values).filter { $0.0 != current }
        let average = full.isEmpty ? nil : full.reduce(0) { $0 + $1.1 } / Double(full.count)
        let highest = full.max { $0.1 < $1.1 }
        let usual = page.usual(data)
        #if os(iOS)
        let kind = page.isIncome ? "income" : "expenses"
        let share = data.kindTotal > 0
            ? "\((total / data.kindTotal).formatted(.percent.precision(.fractionLength(0)))) of \(kind)" : nil
        #else
        let share: String? = nil
        #endif
        #if os(iOS)
        // iPadCategorySpendingMonth.dc.html: a month leads with the usual figure and the budget.
        if page.oneMonth {
            HStack(spacing: 12) {
                MacKPI(label: page.spentLabel, value: total.wholeMoney(currency), detail: usual.flatMap(page.verdict) ?? share)
                if let usual {
                    let title = page.usualTitle(usual)
                    MacKPI(label: title.label, value: usual.soFar.wholeMoney(currency), detail: title.detail)
                }
                if page.hasBudgetLink { budgetTile(total) }
                MacKPI(label: "Transactions", value: "\(data.rows.count)",
                       detail: data.rows.isEmpty ? nil : "\((total / Double(data.rows.count)).wholeMoney(currency)) average")
            }
        } else {
            row(total: total, usual: usual, share: share, average: average, full: full.count, highest: highest)
        }
        #else
        row(total: total, usual: usual, share: share, average: average, full: full.count, highest: highest)
        #endif
    }

    // swiftlint:disable:next function_parameter_count
    private func row(total: Double, usual: StatementModel.Usual?, share: String?, average: Double?, full: Int,
                     highest: (String, Double)?) -> some View {
        let currency = page.currency
        return HStack(spacing: 12) {
            MacKPI(label: page.spentLabel, value: total.wholeMoney(currency),
                   detail: usual?.change.map(StatementModel.usualLabel) ?? share)
            MacKPI(label: "Transactions", value: "\(data.rows.count)",
                   detail: data.rows.isEmpty ? nil : "\((total / Double(data.rows.count)).wholeMoney(currency)) average")
            if let average {
                MacKPI(label: "A month", value: average.wholeMoney(currency),
                       detail: "\(full) full \(full == 1 ? "month" : "months")")
            } else if let usual {
                let title = page.usualTitle(usual)
                MacKPI(label: title.label, value: usual.soFar.wholeMoney(currency), detail: title.detail)
            }
            if let highest {
                MacKPI(label: "Highest", value: highest.1.wholeMoney(currency),
                       detail: StatementModel.date(ofMonth: highest.0).formatted(.dateTime.month(.wide)))
            }
        }
    }

    /// "Budget ₹30,000, ₹10,466 left · See budget", opening the category's budget page.
    private func budgetTile(_ total: Double) -> some View {
        NavigationLink(value: AppRoute.category(page.categoryId)) {
            if let budget = data.budget {
                let left = budget - total
                MacKPI(label: "Budget", value: budget.wholeMoney(page.currency),
                       detail: "\(abs(left).wholeMoney(page.currency)) \(left >= 0 ? "left" : "over") \u{00B7} See budget")
            } else {
                MacKPI(label: "Budget", value: "Not set", color: Theme.secondary, detail: "See budget")
            }
        }
        .buttonStyle(.plain)
    }
}

#if os(iOS)
/// A `.wide` column on iOS, iPad landscape among them (iPadCategorySpending.dc.html): four totals, a bar per month
/// that shows only its month's transactions when tapped, every transaction by month in one card, and the payees beside
/// them. A one-month range has no month chart and groups its transactions by day.
struct CategorySpendingWide: View {
    let page: CategorySpendingView
    let data: CategorySpendingView.Data
    /// The month the transactions show, `YYYY-MM`; nil for the whole range.
    @State private var month: String?

    private var currency: String { page.currency }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(page.subtitle).font(.subheadline).foregroundStyle(Theme.secondary)
                CategorySpendingTotals(page: page, data: data)
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 16) {
                        if page.months.count > 1 { chart }
                        if page.oneMonth, let usual = page.usual(data) {
                            Card(padding: 16) { CategorySpendingPace(page: page, data: data, usual: usual, titled: true) }
                        }
                        transactions
                    }
                    page.payeesCard(data, limit: 8).frame(width: 300)
                }
            }
            .padding(.horizontal, 28).padding(.bottom, 24)
        }
    }

    // MARK: Chart

    private var chart: some View {
        let months = page.months
        let values = months.map { data.line?.periods[$0] ?? 0 }
        let current = BudgetModel.monthKey(Fixtures.today)
        let full = zip(months, values).filter { $0.0 != current }
        let average = full.isEmpty ? nil : full.reduce(0) { $0 + $1.1 } / Double(full.count)
        let highest = full.max { $0.1 < $1.1 }?.0
        let color = page.isIncome ? Theme.positiveBar : Theme.spendBar
        func opacity(_ key: String) -> Double {
            if let month { return key == month ? 1 : 0.3 }
            return key == current ? 0.45 : key == highest ? 1 : 0.75
        }
        return Card(padding: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("By month").font(.headline).foregroundStyle(Theme.text)
                    Spacer(minLength: 8)
                    if let month {
                        Text("Showing \(StatementModel.monthTitle(month))").foregroundStyle(Theme.secondary)
                        Button("Show all") { self.month = nil }.foregroundStyle(Theme.accent)
                    } else {
                        Text("Tap a month to see only its transactions").foregroundStyle(Theme.secondary)
                    }
                }
                .font(.footnote).lineLimit(1)
                Chart {
                    ForEach(Array(zip(months, values)), id: \.0) { key, value in
                        BarMark(x: .value("Month", key), y: .value("Amount", value), width: .ratio(0.62))
                            .foregroundStyle(color.opacity(opacity(key)))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    if let average, average > 0 {
                        RuleMark(y: .value("Average", average)).foregroundStyle(Theme.secondary)
                            .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                    }
                }
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: months) { value in
                        AxisValueLabel {
                            let key = value.as(String.self) ?? ""
                            VStack(spacing: 2) {
                                Text(StatementModel.date(ofMonth: key).formatted(.dateTime.month(.narrow))).font(.footnote)
                                    .foregroundStyle(Theme.secondary)
                                // Smaller than the board's 13pt so four-figure amounts in thousands ("₹49.7K") don't touch.
                                Text((data.line?.periods[key] ?? 0).compactMoney(currency)).font(.caption2.weight(.semibold))
                                    .foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .monospacedDigit()
                        }
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .onTapGesture { location in
                                guard let plot = proxy.plotFrame,
                                      let key: String = proxy.value(atX: location.x - geometry[plot].origin.x) else { return }
                                month = month == key ? nil : key
                            }
                    }
                }
                .frame(height: 150)
                .accessibilityLabel("\(page.category?.displayName ?? "Category") by month")
            }
        }
    }

    // MARK: Transactions

    private var transactions: some View {
        let rows = month.map { key in data.rows.filter { $0.date.hasPrefix(key) } } ?? data.rows
        return CategoryTransactionsCard(page: page, data: data, rows: rows)
    }
}

/// Every transaction in one card under day or month headings with their totals (iPadCategorySpending.dc.html,
/// iPadPSpending.dc.html). Each row opens its transaction.
struct CategoryTransactionsCard: View {
    let page: CategorySpendingView
    let data: CategorySpendingView.Data
    let rows: [Transaction]

    private var currency: String { page.currency }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Transactions").font(.headline).foregroundStyle(Theme.text)
                Spacer()
                Text("\(rows.count) \u{00B7} newest first").font(.subheadline).foregroundStyle(Theme.secondary).monospacedDigit()
            }
            .padding(.horizontal, 18).frame(height: 50)
            if rows.isEmpty {
                Text("No transactions in this period.").font(.subheadline).foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 14)
                    .overlay(alignment: .top) { VStack(spacing: 0) { Divider() } }
            }
            ForEach(page.rowGroups(rows, data: data)) { group in
                HStack {
                    Text(group.title)
                    Spacer()
                    Text(group.total.wholeMoney(currency)).padding(.trailing, 26)
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary).monospacedDigit()
                .padding(.horizontal, 18).frame(height: 36)
                .background(Theme.page.opacity(0.6), in: Rectangle())
                .overlay(alignment: .top) { VStack(spacing: 0) { Divider() } }
                ForEach(group.rows) { row in
                    NavigationLink(value: AppRoute.transaction(row.id)) { transactionRow(row) }.buttonStyle(.plain)
                }
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    private func transactionRow(_ row: Transaction) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).font(.body).foregroundStyle(Theme.text)
                Text(page.rowDetail(row)).font(.subheadline).foregroundStyle(Theme.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            RowAmount(amount: row.amount, currency: row.currency, font: .body.weight(.semibold),
                      color: row.amount > 0 ? Theme.positive : Theme.text)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
        }
        .padding(.horizontal, 18).frame(minHeight: 58)
        .overlay(alignment: .top) { VStack(spacing: 0) { Divider() } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
#endif
