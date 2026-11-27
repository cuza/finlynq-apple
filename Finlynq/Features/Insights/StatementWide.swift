import Charts
import SwiftUI

/// A `.wide` column on iOS, iPad landscape among them (iPadStatement.dc.html): the four totals beside income and
/// expenses by column, over one list of every category with its share, a bar per column, the average and the total.
/// A category's row opens its spending page over the range.
struct StatementWide: View {
    let view: StatementView
    let statement: StatementView.Statement
    @Binding var range: StatementView.Range
    @Binding var quarterly: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if view.isCustom { Card(padding: 12) { view.customPickers } }
                HStack(alignment: .top, spacing: 16) {
                    MacStatementTotals(view: view, statement: statement).frame(width: 400).frame(maxHeight: .infinity, alignment: .top)
                    chart.frame(maxHeight: .infinity)
                }
                .fixedSize(horizontal: false, vertical: true)
                if statement.income.isEmpty && statement.expenses.isEmpty {
                    EmptyState(title: "Nothing in this range", message: "No income or expenses between these dates.", symbol: "doc.text")
                } else {
                    StatementCategoryList(view: view, statement: statement)
                }
                Text("Transfers between your accounts are left out.").font(.footnote).foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 28).padding(.bottom, 24)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) { rangeMenu }
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: view.export(statement), preview: SharePreview(view.export(statement).name)) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Export as CSV")
            }
        }
    }

    /// The board's "This year" button: the range, and the columns by month or quarter.
    private var rangeMenu: some View {
        Menu {
            Picker("Range", selection: $range) {
                Text("This year").tag(StatementView.Range.thisYear)
                Text("Last year").tag(StatementView.Range.lastYear)
                Text("Custom").tag(StatementView.Range.custom)
            }
            .pickerStyle(.inline)
            Picker("Columns", selection: $quarterly) {
                Text("By month").tag(false)
                Text("By quarter").tag(true)
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Text(rangeTitle)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
            }
            .foregroundStyle(Theme.text)
        }
        .accessibilityLabel("Range, \(rangeTitle)")
    }

    private var rangeTitle: String {
        switch range {
        case .thisYear: "This year"
        case .lastYear: "Last year"
        case .custom: "Custom"
        }
    }

    private var chart: some View {
        let partial = statement.columns.last { $0.isPartial }
        return Card(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Income and expenses").font(.headline).foregroundStyle(Theme.text)
                    Spacer(minLength: 8)
                    Text("\(view.rangeText) \u{00B7} \(view.currency)").font(.footnote).foregroundStyle(Theme.secondary)
                        .monospacedDigit().lineLimit(1)
                }
                StatementBars(statement: statement, currency: view.currency).frame(height: 110)
                Spacer(minLength: 0)
                HStack(spacing: 16) {
                    swatch(Theme.positiveBar, "Income")
                    swatch(Theme.spendBar, "Expenses")
                    Spacer()
                    if let partial, let month = partial.months.last {
                        Text("\(StatementModel.date(ofMonth: month).formatted(.dateTime.month(.wide))) so far")
                    }
                }
                .font(.footnote).foregroundStyle(Theme.secondary)
            }
            // Fills the card to the height of the totals beside it.
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func swatch(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 6) { RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10); Text(label) }
    }
}

/// Income and expenses side by side for each column, the running one lighter. The phone card and the wide layout
/// both draw it; the caller sets the height.
struct StatementBars: View {
    let statement: StatementView.Statement
    let currency: String

    var body: some View {
        Chart {
            ForEach(statement.columns) { column in
                let opacity = column.isPartial ? 0.45 : 1
                BarMark(x: .value("Period", column.id), y: .value("Amount", statement.income(in: column)), width: .ratio(0.75))
                    .foregroundStyle(Theme.positiveBar.opacity(opacity)).position(by: .value("Kind", "Income"))
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                BarMark(x: .value("Period", column.id), y: .value("Amount", statement.expenses(in: column)), width: .ratio(0.75))
                    .foregroundStyle(Theme.spendBar.opacity(opacity)).position(by: .value("Kind", "Expenses"))
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            }
        }
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: statement.columns.map(\.id)) { value in
                AxisValueLabel {
                    let column = statement.columns.first { $0.id == value.as(String.self) }
                    Text(column.map { $0.label.hasPrefix("Q") ? $0.label : String($0.label.prefix(1)) } ?? "")
                }
            }
        }
        .barSelection(
            labels: statement.columns.map(\.id),
            tops: statement.columns.map { max(statement.income(in: $0), statement.expenses(in: $0)) }
        ) { index in
            let column = statement.columns[index]
            return [column.title, "Income \(statement.income(in: column).wholeMoney(currency))",
                    "Expenses \(statement.expenses(in: column).wholeMoney(currency))"]
        }
        .accessibilityLabel("Income and expenses by period")
    }
}

/// The statement's income, expenses, net savings and savings rate: in a row on the Mac (MacStatement.dc.html,
/// MacStatementList.dc.html), two by two on iOS (iPadStatement.dc.html).
struct MacStatementTotals: View {
    let view: StatementView
    let statement: StatementView.Statement

    var body: some View {
        let currency = view.currency
        let income = statement.totalIncome
        let expenses = statement.totalExpenses
        let net = income - expenses
        let rate = StatementModel.savingsRate(income: income, expenses: expenses)
        let top = statement.income.flatMap(\.lines).max { $0.total < $1.total }
        let fullMonths = statement.months.filter { $0 != BudgetModel.monthKey(Fixtures.today) }.count
        let percent = { (value: Double) in value.formatted(.percent.precision(.fractionLength(0))) }
        let tiles = Group {
            MacKPI(label: "Income", value: MoneyText.format(income, currency: currency, signed: true, cents: false),
                   color: Theme.positive,
                   detail: top.map { "\($0.name) \(percent(income > 0 ? $0.total / income : 0))" })
            MacKPI(label: "Expenses", value: MoneyText.format(-expenses, currency: currency, cents: false),
                   detail: fullMonths > 0 ? "\((expenses / Double(statement.months.count)).wholeMoney(currency)) a month" : nil)
            MacKPI(label: "Net savings", value: MoneyText.format(net, currency: currency, signed: true, cents: false),
                   color: net >= 0 ? Theme.positive : Theme.negative,
                   detail: "Since \(view.bounds.start.formatted(.dateTime.month(.abbreviated).day()))")
            MacKPI(label: "Savings rate", value: rate.map(percent) ?? "\u{2013}",
                   detail: "Of income")
        }
        #if os(macOS)
        HStack(spacing: 14) { tiles }
        #else
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) { tiles }
        #endif
    }
}

/// Every category in one card, under a header row: Income, then each expense group with its share of expenses.
/// Each row has the category's share bar, a bar per column, its average and its total. On the Mac (MacStatementList.dc.html)
/// clicking a row selects it for the side panel and double-clicking opens its spending page; on iOS
/// (iPadStatement.dc.html) the row opens it.
struct StatementCategoryList: View {
    let view: StatementView
    let statement: StatementView.Statement
    /// The Mac's selected row, by line id.
    var selected: String?
    var select: (String) -> Void = { _ in }
    var open: (AppRoute) -> Void = { _ in }

    private var currency: String { view.currency }

    /// The list's width, measured on iOS. A `.medium` column (iPad portrait, from 500pt) can't fit every column, so
    /// the trend drops out under 740pt and the share under 600pt, keeping at least 150pt for the name.
    @State private var width: CGFloat = .infinity
    private var showsTrend: Bool { width >= 740 }
    private var showsShare: Bool { width >= 600 }
    /// Under 600pt (iPadPStatement.dc.html) the share and average move under the name, so the name keeps its width.
    private var stacked: Bool { !showsShare }

    /// Column widths and row heights. iOS widths include the board's 12pt gap and end in a chevron column.
    private enum Metrics {
        #if os(macOS)
        static let share: CGFloat = 120, trend: CGFloat = 150, average: CGFloat = 90, total: CGFloat = 100, chevron: CGFloat = 0
        static let header: CGFloat = 30, group: CGFloat = 30, row: CGFloat = 40, icon: CGFloat = 26, inset: CGFloat = 16
        static let headerFont = Font.callout, groupFont = Font.body, nameFont = Font.body.weight(.medium), smallFont = Font.body
        #else
        static let share: CGFloat = 136, trend: CGFloat = 162, average: CGFloat = 104, total: CGFloat = 122, chevron: CGFloat = 34
        static let header: CGFloat = 34, group: CGFloat = 40, row: CGFloat = 52, icon: CGFloat = 30, inset: CGFloat = 18
        static let headerFont = Font.footnote, groupFont = Font.subheadline, nameFont = Font.body, smallFont = Font.subheadline
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Category").frame(maxWidth: .infinity, alignment: .leading)
                if showsShare { Text("Share").frame(width: Metrics.share, alignment: .leading) }
                if showsTrend { Text(trendTitle).frame(width: Metrics.trend, alignment: .leading) }
                if !stacked {
                    Text(quarterly ? "Avg / quarter" : "Avg / month").frame(width: Metrics.average, alignment: .trailing)
                }
                Text("Total").frame(width: Metrics.total, alignment: .trailing)
                Color.clear.frame(width: Metrics.chevron, height: 1)
            }
            .font(Metrics.headerFont).foregroundStyle(Theme.secondary)
            .padding(.horizontal, Metrics.inset).frame(height: Metrics.header)
            Divider()
            if !statement.income.isEmpty {
                groupHeader("Income", color: nil, total: statement.totalIncome, sign: 1, share: nil)
                ForEach(statement.income.flatMap(\.lines)) { line in
                    row(line, share: statement.totalIncome, sign: 1, color: Theme.positiveBar)
                }
            }
            ForEach(Array(statement.expenses.enumerated()), id: \.element.id) { index, group in
                let color = Theme.categoryPalette[min(index, 4)]
                groupHeader(group.name, color: color, total: group.total, sign: -1,
                            share: statement.totalExpenses > 0 ? group.total / statement.totalExpenses : nil)
                ForEach(group.lines) { line in row(line, share: statement.totalExpenses, sign: -1, color: color) }
            }
        }
        .monospacedDigit()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
        #if os(iOS)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        #endif
    }

    private var quarterly: Bool { statement.columns.first.map { $0.months.count > 1 } == true }

    /// A hairline under a row. A bare Divider in an HStack's overlay draws vertically on iOS.
    private var rule: some View { VStack(spacing: 0) { Divider() } }

    /// "Jan to Nov", or "Q1 to Q4".
    private var trendTitle: String {
        guard let first = statement.columns.first?.label, let last = statement.columns.last?.label else { return "" }
        return first == last ? first : "\(first) to \(last)"
    }

    private func groupHeader(_ name: String, color: Color?, total: Double, sign: Double, share: Double?) -> some View {
        HStack(spacing: 6) {
            if let color { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8) }
            Text(name).fontWeight(color == nil ? .bold : .semibold)
            Spacer()
            let amount = MoneyText.format(sign * total, currency: currency, signed: sign > 0, cents: false)
            Text(share.map { "\(amount) \u{00B7} \($0.formatted(.percent.precision(.fractionLength(0))))" } ?? amount)
                .fontWeight(.semibold).foregroundStyle(sign > 0 ? Theme.positive : Theme.secondary)
            #if os(iOS)
            Color.clear.frame(width: Metrics.chevron - 6, height: 1)
            #endif
        }
        .font(Metrics.groupFont)
        .padding(.horizontal, Metrics.inset).frame(height: Metrics.group)
        .background(Theme.page.opacity(0.6), in: Rectangle())
        .overlay(alignment: .bottom) { rule }
    }

    private func cells(_ line: StatementLine, share total: Double, sign: Double, color: Color) -> some View {
        let columns = statement.columns
        let share = total > 0 ? line.total / total : 0
        let full = columns.filter { !$0.isPartial }
        let average = full.isEmpty ? line.total : full.reduce(0) { $0 + line.value(in: $1) } / Double(full.count)
        let icon = Icons.category(line.name)
        return HStack(spacing: 0) {
            HStack(spacing: 10) {
                IconTile(symbol: icon.0, tint: icon.1, background: icon.1.opacity(0.14), size: Metrics.icon)
                VStack(alignment: .leading, spacing: 1) {
                    Text(line.name).font(Metrics.nameFont).foregroundStyle(Theme.text).lineLimit(1)
                    if stacked {
                        // "53% of expenses · ₹104,251 a month"
                        let percent = share < 0.01 ? "<1%" : share.formatted(.percent.precision(.fractionLength(0)))
                        let averageText = MoneyText.format(average, currency: currency, cents: false)
                        let kind = sign > 0 ? "income" : "expenses"
                        Text("\(percent) of \(kind) \u{00B7} \(averageText) a \(quarterly ? "quarter" : "month")")
                            .font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
            }
            .padding(.leading, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsShare {
                HStack(spacing: 6) {
                    ProgressLine(value: share, color: color, height: 5).frame(width: 64)
                    Text(share < 0.01 ? "<1%" : share.formatted(.percent.precision(.fractionLength(0)))).font(.callout)
                        .foregroundStyle(Theme.secondary)
                }
                .frame(width: Metrics.share, alignment: .leading)
            }
            if showsTrend {
                Sparkline(values: columns.map { line.value(in: $0) }, partial: columns.map(\.isPartial), color: color)
                    .frame(width: Metrics.trend - 18, height: 20).frame(width: Metrics.trend, alignment: .leading)
            }
            if !stacked {
                Text(MoneyText.format(average, currency: currency, cents: false)).font(Metrics.smallFont).foregroundStyle(Theme.secondary)
                    .frame(width: Metrics.average, alignment: .trailing)
            }
            Text(MoneyText.format(sign * line.total, currency: currency, signed: sign > 0, cents: false)).fontWeight(.semibold)
                .foregroundStyle(sign > 0 ? Theme.positive : Theme.text)
                .frame(width: Metrics.total, alignment: .trailing)
            chevron(line)
        }
        .lineLimit(1)
        .padding(.horizontal, Metrics.inset).frame(height: stacked ? 58 : Metrics.row)
    }

    @ViewBuilder
    private func chevron(_ line: StatementLine) -> some View {
        #if os(iOS)
        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
            .opacity(line.categoryId == nil ? 0 : 1)
            .frame(width: Metrics.chevron, alignment: .trailing)
        #endif
    }

    @ViewBuilder
    private func row(_ line: StatementLine, share total: Double, sign: Double, color: Color) -> some View {
        #if os(macOS)
        let isSelected = line.id == selected
        cells(line, share: total, sign: sign, color: color)
            .background(isSelected ? Theme.accentTint : .clear)
            .overlay(alignment: .bottom) { rule }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { if let route = view.spendingRoute(line.categoryId) { open(route) } }
            .onTapGesture { select(line.id) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { select(line.id) }
        #else
        if let route = view.spendingRoute(line.categoryId) {
            NavigationLink(value: route) {
                cells(line, share: total, sign: sign, color: color).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .bottom) { rule }
            .accessibilityElement(children: .combine)
        } else {
            cells(line, share: total, sign: sign, color: color)
                .overlay(alignment: .bottom) { rule }
                .accessibilityElement(children: .combine)
        }
        #endif
    }
}
