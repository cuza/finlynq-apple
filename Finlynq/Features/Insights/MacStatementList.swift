#if os(macOS)
import Charts
import SwiftUI

/// MacStatementList.dc.html, the Mac income statement's default: the four totals and income and expenses by column
/// over one list of categories (StatementCategoryList) with a share bar, a bar per column, the monthly average and the
/// total. Clicking a category
/// shows it in the window's inspector; double-clicking it, or See all, opens its spending page. The Table button swaps the list
/// for MacStatementTable.
struct MacStatementList: View {
    let view: StatementView
    let statement: StatementView.Statement
    @State private var selected: String?
    @State private var opened: AppRoute?

    private var currency: String { view.currency }
    private var lines: [StatementLine] { statement.income.flatMap(\.lines) + statement.expenses.flatMap(\.lines) }
    /// The selected line, else the largest expense.
    private var line: StatementLine? {
        lines.first { $0.id == selected } ?? statement.expenses.flatMap(\.lines).max { $0.total < $1.total } ?? lines.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(view.rangeText) \u{00B7} \(currency)").foregroundStyle(Theme.secondary).monospacedDigit()
                if view.isCustom { view.customPickers.frame(maxWidth: 420) }
                MacStatementTotals(view: view, statement: statement)
                chart
                if lines.isEmpty {
                    EmptyState(title: "Nothing in this range", message: "No income or expenses between these dates.",
                               symbol: "doc.text")
                } else {
                    StatementCategoryList(view: view, statement: statement, selected: line?.id, select: { selected = $0 },
                                          open: { opened = $0 })
                }
                Text("Transfers between your accounts are left out.").foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        }
        .macInspector {
            if let line {
                MacStatementInspector(view: view, statement: statement, line: line, color: color(of: line)).id(line.id)
            }
        }
        .navigationDestination(item: $opened) { RouteDestination(route: $0) }
    }

    private func color(of line: StatementLine) -> Color {
        guard let index = statement.expenses.firstIndex(where: { $0.lines.contains(line) }) else { return Theme.positiveBar }
        return Theme.categoryPalette[min(index, 4)]
    }

    // MARK: Chart

    private var chart: some View {
        let columns = statement.columns
        let tops = columns.map { max(statement.income(in: $0), statement.expenses(in: $0)) }
        return Card(padding: 14) {
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Income and expenses").fontWeight(.bold)
                    swatch(Theme.positiveBar, "Income")
                    swatch(Theme.spendBar, "Expenses")
                    Spacer()
                    if columns.last?.isPartial == true {
                        Text("\(columns.last?.title ?? "") so far").font(.caption).foregroundStyle(Theme.secondary)
                    }
                }
                .frame(width: 150, alignment: .leading)
                Chart {
                    ForEach(columns) { column in
                        BarMark(x: .value("Period", column.id), y: .value("Amount", statement.income(in: column)), width: .ratio(0.35))
                            .position(by: .value("Kind", "Income"))
                            .foregroundStyle(Theme.positiveBar.opacity(column.isPartial ? 0.45 : 1))
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                        BarMark(x: .value("Period", column.id), y: .value("Amount", statement.expenses(in: column)), width: .ratio(0.35))
                            .position(by: .value("Kind", "Expenses"))
                            .foregroundStyle(Theme.spendBar.opacity(column.isPartial ? 0.45 : 1))
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                }
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: columns.map(\.id)) { value in
                        AxisValueLabel { Text(columns.first { $0.id == value.as(String.self) }?.label ?? "") }
                    }
                }
                .barSelection(labels: columns.map(\.id), tops: tops) { index in
                    [columns[index].title,
                     "Income \(statement.income(in: columns[index]).wholeMoney(currency))",
                     "Expenses \(statement.expenses(in: columns[index]).wholeMoney(currency))"]
                }
                .frame(height: 100)
                .accessibilityLabel("Income and expenses by period")
            }
        }
    }

    private func swatch(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 6) { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8); Text(label) }
            .foregroundStyle(Theme.secondary)
    }
}

/// The side panel for one category over the statement's range: its total, a bar per column, where the money went
/// and the latest three transactions, loaded when the category is picked.
private struct MacStatementInspector: View {
    let view: StatementView
    let statement: StatementView.Statement
    let line: StatementLine
    let color: Color
    @Environment(Session.self) private var session
    @State private var rows: [Transaction]?
    @State private var rates: ActivityModel.Rates = [:]
    @State private var failed = false

    private var currency: String { view.currency }
    private var category: Category? { session.categories.first { $0.id == line.categoryId } }
    private var sign: Double { category?.type == "I" ? 1 : -1 }

    var body: some View {
        let columns = statement.columns
        let full = columns.filter { !$0.isPartial }
        let average = full.isEmpty ? nil : full.reduce(0) { $0 + line.value(in: $1) } / Double(full.count)
        let highest = zip(full, full.map { line.value(in: $0) }).max { $0.1 < $1.1 }
        VStack(alignment: .leading, spacing: 14) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(line.name).font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                        Text([category?.group, view.rangeText].compactMap { $0 }.joined(separator: " \u{00B7} "))
                            .font(.callout).foregroundStyle(Theme.secondary)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text(line.total.wholeMoney(currency)).font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.text)
                        Spacer()
                        if let rows {
                            Text("\(rows.count) \(rows.count == 1 ? "transaction" : "transactions")").foregroundStyle(Theme.secondary)
                        }
                    }
                    .monospacedDigit()
                    panel {
                        HStack {
                            Text(columns.first.map { $0.months.count > 1 } == true ? "By quarter" : "By month").fontWeight(.bold)
                            Spacer()
                            if let average { Text("Avg \(average.wholeMoney(currency))").foregroundStyle(Theme.secondary) }
                        }
                        Chart {
                            ForEach(columns) { column in
                                BarMark(x: .value("Period", column.id), y: .value("Amount", line.value(in: column)), width: .ratio(0.7))
                                    .foregroundStyle(color.opacity(column.isPartial ? 0.4 : column.id == highest?.0.id ? 1 : 0.75))
                                    .clipShape(RoundedRectangle(cornerRadius: 3))
                            }
                            if let average, average > 0 {
                                RuleMark(y: .value("Average", average)).foregroundStyle(Theme.secondary)
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            }
                        }
                        .chartYAxis(.hidden)
                        .chartXAxis {
                            AxisMarks(values: columns.map(\.id)) { value in
                                AxisValueLabel {
                                    let column = columns.first { $0.id == value.as(String.self) }
                                    Text(column.map { $0.label.hasPrefix("Q") ? $0.label : String($0.label.prefix(1)) } ?? "")
                                }
                            }
                        }
                        .frame(height: 90)
                        if let highest {
                            Divider()
                            Text("Highest: \(highest.0.title), \(highest.1.wholeMoney(currency))")
                                .font(.callout).foregroundStyle(Theme.secondary)
                        }
                    }
                    if line.categoryId != nil { details }
                }
                .padding(18)
            }
            if let route = view.spendingRoute(line.categoryId) {
                NavigationLink(value: route) {
                    Text(rows.map { "See all \($0.count) transactions" } ?? "See all transactions").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .padding(.horizontal, 18).padding(.bottom, 18)
            }
        }
        .task { await load() }
    }

    @ViewBuilder private var details: some View {
        if failed {
            InlineError(message: "Couldn't load the transactions.") { failed = false; Task { await load() } }
        } else if let rows {
            let payees = CategorySpendingModel.payees(rows, rates: rates, sign: sign)
            let spent = payees.reduce(0) { $0 + max($1.total, 0) }
            if !payees.isEmpty {
                panel {
                    Text(sign > 0 ? "Where it came from" : "Where the money went").fontWeight(.bold)
                    ForEach(payees.prefix(4)) { payee in
                        VStack(spacing: 4) {
                            HStack {
                                Text(payee.name).fontWeight(.medium).lineLimit(1)
                                Spacer()
                                Text((spent > 0 ? max(payee.total, 0) / spent : 0).formatted(.percent.precision(.fractionLength(0))))
                                    .foregroundStyle(Theme.secondary)
                                Text(payee.total.wholeMoney(currency)).fontWeight(.semibold)
                            }
                            ProgressLine(value: max(payee.total, 0) / max(payees[0].total, 1), color: color, height: 4)
                        }
                        .monospacedDigit()
                    }
                    if payees.count > 4 {
                        let rest = payees.dropFirst(4)
                        HStack {
                            Text("\(rest.count) more \(rest.count == 1 ? "payee" : "payees")")
                            Spacer()
                            Text(rest.reduce(0) { $0 + $1.total }.wholeMoney(currency)).fontWeight(.semibold).foregroundStyle(Theme.text)
                        }
                        .foregroundStyle(Theme.secondary).monospacedDigit()
                    }
                }
            }
            if !rows.isEmpty {
                panel {
                    Text("Latest").fontWeight(.bold)
                    ForEach(rows.prefix(3)) { row in
                        NavigationLink(value: AppRoute.transaction(row.id)) {
                            HStack {
                                Text(row.day.formatted(.dateTime.month(.abbreviated).day())).foregroundStyle(Theme.secondary)
                                    .frame(width: 50, alignment: .leading)
                                Text(row.title).fontWeight(.medium).foregroundStyle(Theme.text).lineLimit(1)
                                Spacer()
                                Text(MoneyText.format(row.amount, currency: row.currency)).fontWeight(.semibold).foregroundStyle(Theme.text)
                            }
                            .monospacedDigit().contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity)
        }
    }

    private func panel(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    private func load() async {
        guard let id = line.categoryId else { return }
        let api = session.api
        let query = TransactionQuery(categoryId: id, startDate: APIDate.string(view.bounds.start), endDate: APIDate.string(view.bounds.end))
        do {
            async let loaded = api.allTransactions(query)
            async let fxRates = optionalLoad("exchange rates") { try await api.fxRates(target: currency) }
            let all = try await loaded
            rates = await fxRates ?? [currency: 1]
            rows = all.sorted { $0.date > $1.date }
        } catch is CancellationError {
        } catch {
            failed = true
        }
    }
}
#endif
