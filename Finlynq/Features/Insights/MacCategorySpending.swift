#if os(macOS)
import Charts
import SwiftUI
import UniformTypeIdentifiers

/// MacCategorySpending.dc.html: four totals, a bar per month that filters the table to its month when clicked, a
/// sortable transactions table, and the payees in a side panel. Double-clicking a row opens the transaction.
struct MacCategorySpending: View {
    let page: CategorySpendingView
    let data: CategorySpendingView.Data
    /// The month the table shows, `YYYY-MM`; nil for the whole range.
    @State private var month: String?
    @State private var selection: Int?
    @State private var sortOrder = [KeyPathComparator(\Transaction.date, order: .reverse)]
    @Environment(\.openTransaction) private var openTransaction
    @State private var showAllPayees = false
    @State private var exportFile: CSVFile?
    /// The toolbar search over the category's transactions.
    @State private var search = ""

    private var currency: String { page.currency }
    private var months: [String] { page.months }
    private var color: Color { page.isIncome ? Theme.positiveBar : Theme.spendBar }
    private var values: [Double] { months.map { data.line?.periods[$0] ?? 0 } }
    private var rows: [Transaction] {
        let shown = month.map { key in data.rows.filter { $0.date.hasPrefix(key) } } ?? data.rows
        return shown.filter { $0.matches(search) }.sorted(using: sortOrder)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text(page.subtitle).foregroundStyle(Theme.secondary)
                CategorySpendingTotals(page: page, data: data)
                if months.count > 1 { chart }
                table
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            Divider()
            payees.frame(width: 320).background(Theme.toolbar, ignoresSafeAreaEdges: [])
        }
        // The search field is the last item (the Mac search rule).
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button("Export CSV", systemImage: "square.and.arrow.up", action: exportRows)
                    .macTitleAndIcon().help("Export these transactions as CSV (Shift-Command-E)")
            }
            ToolbarItem(placement: .automatic) { MacSearchField(text: $search, prompt: "Search transactions").padding(.horizontal, 6) }
                .sharedBackgroundHidden()
        }
        .focusedSceneValue(\.exportCSV, exportRows)
        .fileExporter(
            isPresented: Binding(get: { exportFile != nil }, set: { if !$0 { exportFile = nil } }),
            document: exportFile, contentType: .commaSeparatedText, defaultFilename: page.export(data).name
        ) { _ in exportFile = nil }
    }

    /// The range's transactions, as the iPad's share button exports them.
    private func exportRows() { exportFile = CSVFile(text: page.export(data).text) }

    // MARK: Chart

    private var chart: some View {
        let current = BudgetModel.monthKey(Fixtures.today)
        return Card(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("By month").fontWeight(.bold)
                    Spacer()
                    if let month {
                        Button("Show all months") { self.month = nil }.buttonStyle(.link)
                        Text("\u{00B7} showing \(StatementModel.monthTitle(month))").foregroundStyle(Theme.secondary)
                    } else {
                        Text("Click a month to show only its transactions").foregroundStyle(Theme.secondary)
                    }
                }
                Chart(Array(zip(months, values)), id: \.0) { key, value in
                    BarMark(x: .value("Month", key), y: .value("Amount", value), width: .ratio(0.55))
                        .foregroundStyle(color.opacity(month == nil ? (key == current ? 0.45 : 0.9) : key == month ? 1 : 0.3))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: months) { value in
                        AxisValueLabel {
                            let key = value.as(String.self) ?? ""
                            VStack(spacing: 2) {
                                Text(StatementModel.date(ofMonth: key).formatted(.dateTime.month(.abbreviated)))
                                    .foregroundStyle(Theme.secondary)
                                Text((data.line?.periods[key] ?? 0).wholeMoney(currency)).fontWeight(.medium).foregroundStyle(Theme.text)
                            }
                            .font(.caption).monospacedDigit()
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
                .frame(height: 130)
                .accessibilityLabel("\(page.category?.displayName ?? "Category") by month")
            }
        }
    }

    // MARK: Transactions

    private var table: some View {
        let shown = rows
        return VStack(spacing: 0) {
            HStack {
                Text("Transactions").fontWeight(.bold)
                Spacer()
                Text("\(shown.count)").foregroundStyle(Theme.secondary).monospacedDigit()
            }
            .padding(.horizontal, 16).frame(height: 40)
            Divider()
            Table(shown, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Date", value: \.date) { row in
                    Text(row.day.formatted(.dateTime.month(.abbreviated).day().year())).foregroundStyle(.secondary)
                }
                .width(min: 90, ideal: 110)
                TableColumn("Payee", value: \.title) { row in Text(row.title).fontWeight(.medium).lineLimit(1) }
                TableColumn("Account", value: \.account) { row in AccountCell(transaction: row) }
                    .width(min: 100, ideal: 160)
                // A row without a payee already shows its note as the title.
                TableColumn("Note") { row in Text(row.note == row.title ? "" : row.note ?? "").foregroundStyle(.secondary).lineLimit(1) }
                    .width(min: 80, ideal: 180)
                TableColumn("Amount", value: \.amount) { row in
                    Text(MoneyText.format(row.amount, currency: row.currency)).fontWeight(.medium).monospacedDigit()
                        .foregroundStyle(row.amount > 0 ? AnyShapeStyle(Theme.positive) : AnyShapeStyle(.primary))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 90, ideal: 110)
                .alignment(.numeric)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: false))
            .environment(\.defaultMinListRowHeight, 32)
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: Int.self) { _ in } primaryAction: { ids in
                if let id = ids.first { openTransaction(id) }
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    // MARK: Payees

    private var payees: some View {
        let all = CategorySpendingModel.payees(data.rows, rates: data.rates, sign: page.sign)
        let shown = showAllPayees ? all : Array(all.prefix(8))
        let rest = all.dropFirst(shown.count)
        let spent = all.reduce(0) { $0 + max($1.total, 0) }
        let top = max(all.first?.total ?? 1, 1)
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(page.isIncome ? "Where it came from" : "Where the money went").font(.title3.weight(.bold))
                if all.isEmpty {
                    Text("No payees in this period.").foregroundStyle(Theme.secondary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(shown) { payee in
                            payeeRow(payee, share: spent > 0 ? max(payee.total, 0) / spent : 0, top: top)
                            Divider()
                        }
                        if !rest.isEmpty {
                            Button { showAllPayees = true } label: {
                                HStack {
                                    Text("\(rest.count) more \(rest.count == 1 ? "payee" : "payees")").foregroundStyle(Theme.accent)
                                    Spacer()
                                    Text(rest.reduce(0) { $0 + $1.total }.wholeMoney(currency)).fontWeight(.semibold)
                                }
                                .padding(.vertical, 9).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.cardBorder))
                }
            }
            .padding(18)
        }
    }

    private func payeeRow(_ payee: CategorySpendingModel.Payee, share: Double, top: Double) -> some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(payee.name).fontWeight(.medium).lineLimit(1)
                Spacer()
                Text(share < 0.01 ? "<1%" : share.formatted(.percent.precision(.fractionLength(0)))).foregroundStyle(Theme.secondary)
                Text(payee.total.wholeMoney(currency)).fontWeight(.semibold)
            }
            HStack(spacing: 8) {
                ProgressLine(value: max(payee.total, 0) / top, color: color, height: 4)
                Text("\(payee.count) \(payee.count == 1 ? "payment" : "payments")").font(.caption).foregroundStyle(Theme.secondary)
                    .frame(width: 76, alignment: .trailing)
            }
        }
        .monospacedDigit()
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}
#endif
