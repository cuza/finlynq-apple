#if os(macOS)
import SwiftUI

/// MacCategory.dc.html: what is left this month beside the budget, this month against the usual and the monthly
/// average, then a year of monthly spending and the month's transactions, with the top payees and the 3-month average
/// in a side column, and the line's budget rules. The Budget popover in the toolbar edits the month's budget.
struct MacCategory: View {
    let page: CategoryDetailView
    let data: CategoryDetailView.Data
    let figures: CategoryDetailView.Figures
    @State private var selection: Int?
    @State private var sortOrder = [KeyPathComparator(\Transaction.date, order: .reverse)]
    @Environment(\.openTransaction) private var openTransaction
    @State private var showsTransactions = false
    @State private var showsRules = false

    private var lineData: BudgetLineData { BudgetLineData(line: figures.line, rules: figures.rules) }

    private var currency: String { page.currency }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                summary
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 14) {
                        spendingCard
                        table
                    }
                    VStack(spacing: 14) {
                        page.payeesCard(data)
                        ruleCard
                        averageCard
                    }
                    .frame(width: 320)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        }
        .navigationDestination(isPresented: $showsTransactions) {
            ActivityView(categoryId: page.categoryId, month: page.month).measuresLayoutWidth()
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                MacBudgetButton(categoryId: page.categoryId, name: page.category?.displayName ?? "Category", month: page.month,
                                data: lineData)
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Show Transactions", systemImage: "list.bullet") { showsTransactions = true }.pageActionLabel()
            }
        }
        .sheet(isPresented: $showsRules) {
            MacBudgetRules(categoryId: page.categoryId, name: page.category?.displayName ?? "Category", month: page.monthKey)
        }
    }

    // MARK: Summary

    private var summary: some View {
        let left = figures.left
        let change = figures.usual?.change
        let changeColor = (change ?? 0) > 0.05 ? Theme.warning : (change ?? 0) < -0.05 ? Theme.positive : Theme.secondary
        return Card(padding: 18) {
            HStack(alignment: .bottom, spacing: 24) {
                if figures.hasBudget {
                    leftTile(left)
                } else {
                    stat("Spent this month", figures.spent.wholeMoney(currency), detail: nil, hero: true)
                        .frame(width: 330, alignment: .leading)
                }
                stat("Budget", figures.budgeted > 0 ? figures.budgeted.wholeMoney(currency) : "Not set", detail: budgetDetail)
                stat("This month", figures.spent.wholeMoney(currency), detail: change.map(StatementModel.usualLabel), color: changeColor)
                stat("Monthly average", figures.usual.map { $0.month.wholeMoney(currency) } ?? "\u{2013}", detail: "last 6 months")
            }
        }
    }

    /// "Left this month" (or "Over this month"), the bar with the share used, and what is spent, days left and per day.
    private func leftTile(_ left: Double) -> some View {
        let used = figures.spent / figures.available
        let days = BudgetModel.daysRemaining(today: Fixtures.today, month: page.month)
        let perDay = BudgetModel.leftPerDay(left: left, today: Fixtures.today, month: page.month)
        let spent = "\(figures.spent.wholeMoney(currency)) of \(figures.available.wholeMoney(currency)) spent"
        let rest = days > 0 ? " \u{00B7} \(days) \(days == 1 ? "day" : "days") left \u{00B7} \(perDay.wholeMoney(currency)) a day" : ""
        return VStack(alignment: .leading, spacing: 6) {
            Text(left >= 0 ? "Left this month" : "Over this month").fontWeight(.medium).foregroundStyle(Theme.secondary)
            Text(abs(left).wholeMoney(currency)).font(.system(size: 30, weight: .bold)).monospacedDigit()
                .foregroundStyle(left >= 0 ? Theme.text : Theme.negative)
            HStack(spacing: 8) {
                ProgressLine(value: used, color: page.statusColor(figures), height: 8, meaning: "used")
                Text(used.formatted(.percent.precision(.fractionLength(0)))).fontWeight(.semibold).monospacedDigit()
            }
            Text(spent + rest).foregroundStyle(Theme.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(width: 330, alignment: .leading)
    }

    private var budgetDetail: String { CategoryDetailModel.budgetDetail(figures, currency: currency) }

    private func stat(_ label: String, _ value: String, detail: String?, color: Color = Theme.secondary, hero: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).fontWeight(.medium).foregroundStyle(Theme.secondary)
            Text(value).font(.system(size: hero ? 30 : 18, weight: .bold)).foregroundStyle(Theme.text).monospacedDigit()
            if let detail {
                Text(detail).fontWeight(color == Theme.secondary ? .regular : .semibold).foregroundStyle(color).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Monthly spending

    private var spendingCard: some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Monthly spending").fontWeight(.bold)
                    Spacer()
                    Text("12 months").foregroundStyle(Theme.secondary)
                }
                page.chart(figures, height: 190, wideLabels: true)
                legend
            }
        }
    }

    /// Whole amounts in compact form (₹30K), so the legend keeps one line beside long rupee figures.
    private var legend: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(Theme.spendBar).frame(width: 9, height: 9); Text("Spent") }
            if figures.budgeted > 0 {
                HStack(spacing: 5) {
                    Capsule().fill(Theme.warning).frame(width: 14, height: 2)
                    Text("Budget \(figures.budgeted.compactMoney(currency))")
                }
            }
            if let average = figures.usual?.month {
                HStack(spacing: 5) { Text("- -").fontWeight(.bold); Text("Average \(average.compactMoney(currency))") }
            }
        }
        .foregroundStyle(Theme.secondary).monospacedDigit().lineLimit(1)
    }

    // MARK: Transactions

    private var table: some View {
        let rows = CategoryDetailModel.monthRows(data.transactions ?? [], month: page.monthKey).sorted(using: sortOrder)
        let total = CategoryDetailModel.total(rows).map { MoneyText.format($0.amount, currency: $0.currency) }
        return VStack(spacing: 0) {
            HStack {
                Text("\(page.month.formatted(.dateTime.month(.wide))) transactions").fontWeight(.bold)
                Spacer()
                Text(["\(rows.count)", total].compactMap { $0 }.joined(separator: " \u{00B7} "))
                    .foregroundStyle(Theme.secondary).monospacedDigit()
            }
            .padding(.horizontal, 16).frame(height: 40)
            Divider()
            if data.transactions == nil {
                InlineError(message: "Couldn't load transactions") { page.attempt += 1 }.padding(16)
            } else {
                Table(rows, selection: $selection, sortOrder: $sortOrder) {
                    TableColumn("Date", value: \.date) { row in
                        Text(row.day.formatted(.dateTime.month(.abbreviated).day())).foregroundStyle(.secondary)
                    }
                    .width(min: 60, ideal: 70)
                    TableColumn("Payee", value: \.title) { row in Text(row.title).fontWeight(.medium).lineLimit(1) }
                    TableColumn("Account") { row in Text(row.accountName ?? "").lineLimit(1) }
                    TableColumn("Amount", value: \.amount) { row in
                        Text(MoneyText.format(row.amount, currency: row.currency)).fontWeight(.semibold).monospacedDigit()
                            .foregroundStyle(row.amount > 0 ? AnyShapeStyle(Theme.positive) : AnyShapeStyle(.primary))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 90, ideal: 110)
                    .alignment(.numeric)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: false))
                .environment(\.defaultMinListRowHeight, 30)
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: Int.self) { ids in
                    if let id = ids.first { Button("Open") { openTransaction(id) } }
                } primaryAction: { ids in
                    if let id = ids.first { openTransaction(id) }
                }
                .frame(minHeight: CGFloat(max(rows.count, 2)) * 30 + 34)
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    // MARK: Budget rule

    private var monthName: String { page.month.formatted(.dateTime.month(.wide)) }

    /// The rules covering this month, or all the line's rules when none does.
    @ViewBuilder
    private var ruleCard: some View {
        if let rules = figures.rules, !rules.rules.isEmpty {
            let active = lineData.active(in: page.monthKey)
            let list = active.isEmpty ? rules.rules : active
            Card(padding: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(list.count == 1 ? "Budget rule" : "Budget rules", systemImage: "repeat").fontWeight(.bold)
                        Spacer()
                        Button("Edit Rules\u{2026}") { showsRules = true }.buttonStyle(.link)
                    }
                    ForEach(list) { rule in
                        let increase = BudgetRuleModel.increaseText(rule.increase) { $0.wholeMoney(currency) }
                        let suffix = increase.isEmpty ? "" : " \u{00B7} \(increase)"
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(Text("\(rule.amount.wholeMoney(currency)) a month").fontWeight(.semibold))\(suffix)")
                            Text(BudgetRuleModel.range(rule.input).replacingOccurrences(of: " \u{00B7} ", with: ", "))
                                .foregroundStyle(Theme.secondary)
                        }
                        .monospacedDigit()
                    }
                    Text("Rules fill this month and later. Months that have ended keep their budgets.")
                        .font(.callout).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: 3-month average

    @ViewBuilder
    private var averageCard: some View {
        if let average = CategoryDetailModel.averageToOffer(figures) {
            let gap = figures.budgeted - average
            Card(padding: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("3-month average").fontWeight(.bold)
                    Group {
                        if figures.line?.plan?.ruleMade == true {
                            Text("Your last three months average \(average.wholeMoney(currency)). A rule sets this budget, so the "
                                + "average replaces it for \(monthName) only.")
                        } else if figures.budgeted > 0 {
                            Text("Your last three months average \(average.wholeMoney(currency)), "
                                + "\(abs(gap).wholeMoney(currency)) \(gap >= 0 ? "under" : "over") this budget.")
                        } else {
                            Text("Your last three months average \(average.wholeMoney(currency)).")
                        }
                    }
                    .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    Button { Task { await page.save(average.rounded()) } } label: {
                        Text(figures.line?.plan?.ruleMade == true ? "Use \(average.wholeMoney(currency)) for \(monthName) Only"
                            : "Use \(average.wholeMoney(currency)) as the Budget").frame(maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
#endif
