#if os(macOS)
import SwiftUI

/// MacAccount.dc.html: four totals, the balance chart, a sortable transactions table with each row's balance after it,
/// and the bank check, details, import settings and this month's top categories in a side panel. Pending card charges
/// are the table's first section. Double-clicking a posted row opens the transaction.
struct MacAccountDetail: View {
    @Environment(Session.self) private var session
    let page: AccountDetailView
    let data: AccountDetailView.AccountData
    @State private var selection: Int?
    @State private var sortOrder = [KeyPathComparator(\Transaction.date, order: .reverse)]
    @Environment(\.openTransaction) private var openTransaction
    /// The row the delete dialog asks about.
    @State private var pendingDelete: Int?
    /// The toolbar search over the account's transactions.
    @State private var search = ""

    private var currency: String { data.balance.currency }
    private var isLiability: Bool { data.balance.isLiability }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text(WealthModel.subtitle(data.balance))
                    .foregroundStyle(Theme.secondary)
                totals
                balanceCard
                table
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            // The panel's fill and edge run up under the toolbar, so the bar above it matches the panel.
            panel.frame(width: 320)
                .background { Theme.toolbar.ignoresSafeArea() }
                .overlay(alignment: .leading) { Divider().ignoresSafeArea() }
        }
        .toolbar {
            ToolbarItem(placement: .automatic) { MacSearchField(text: $search, prompt: "Search transactions").padding(.horizontal, 6) }
                .sharedBackgroundHidden()
        }
        .confirmationDialog(
            "Delete this transaction?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let id = pendingDelete { change { try await session.api.deleteTransaction(id: id) } }
            }
        } message: {
            Text("This cannot be undone.")
        }
    }

    /// Runs a change to a row, then reloads every page that shows it.
    private func change(_ work: @escaping () async throws -> Void) {
        Task {
            try? await work()
            await session.didSave()
        }
    }

    @ViewBuilder
    private func rowMenu(_ ids: Set<Int>) -> some View {
        if ids.count == 1, let id = ids.first {
            Button("Open") { openTransaction(id) }
            Menu("Change Category") {
                ForEach(session.categories) { category in
                    Button(category.displayName) {
                        change { try await session.api.bulkUpdateTransactions(ids: [id], changes: .init(categoryId: category.id)) }
                    }
                }
            }
            Divider()
            Button("Delete", role: .destructive) { pendingDelete = id }
        }
    }

    // MARK: Totals

    private var totals: some View {
        let month = WealthModel.monthTotals(data.rows, today: data.today)
        return HStack(spacing: 12) {
            MacKPI(label: "Balance", value: MoneyText.format(data.balance.balance, currency: currency), detail: isLiability ? "Owed" : nil)
            MacKPI(label: isLiability ? "Charges" : "Money out", value: MoneyText.format(month.moneyOut, currency: currency),
                   detail: "\(month.charges) this month")
            MacKPI(label: isLiability ? "Payments" : "Money in", value: MoneyText.format(month.moneyIn, currency: currency),
                   color: month.moneyIn > 0 ? Theme.positive : Theme.text, detail: "\(month.payments) this month")
            if let check = data.check {
                let status = BalanceCheckCard.status(check, currency: currency)
                MacKPI(label: "Bank check", value: status.text, color: status.tint, detail: check.anchorDate?.monthDay)
            }
        }
    }

    // MARK: Balance

    private var balanceCard: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Balance").fontWeight(.bold)
                    Spacer()
                    page.periodPicker.frame(width: 150)
                }
                if data.historyFailed {
                    InlineError(message: "Couldn't load the balance history") { page.reload() }
                } else if data.history.count > 1 {
                    TimeSeriesChart(points: data.history, color: Theme.accent, height: 150, currency: currency)
                        .accessibilityLabel("Balance over time")
                } else {
                    Text("Not enough history yet.").foregroundStyle(Theme.secondary)
                }
            }
        }
    }

    // MARK: Transactions

    private var table: some View {
        let balances = WealthModel.rowBalances(data.rows, current: data.balance.balance)
        let rows = data.rows.filter { $0.matches(search) }.sorted(using: sortOrder)
        return VStack(spacing: 0) {
            HStack {
                Text("Transactions").fontWeight(.bold)
                Spacer()
                Text(data.pending.isEmpty ? "\(rows.count)" : "\(data.pending.count) pending \u{00B7} \(rows.count) posted")
                    .foregroundStyle(Theme.secondary).monospacedDigit()
            }
            .padding(.horizontal, 16).frame(height: 40)
            Divider()
            if data.rowsFailed {
                InlineError(message: "Couldn't load transactions") { page.reload() }.padding(16)
                Spacer(minLength: 0)
            } else {
                let pending = data.pending.enumerated().map { $0.element.tableRow(index: $0.offset) }
                // Pending rows have negative ids and can't be selected or opened.
                let posted = Binding { selection } set: { selection = ($0 ?? 0) > 0 ? $0 : nil }
                Table(of: Transaction.self, selection: posted, sortOrder: $sortOrder) {
                    columns(balances)
                } rows: {
                    if pending.isEmpty {
                        ForEach(rows) { TableRow($0) }
                    } else {
                        Section { ForEach(pending) { TableRow($0) } } header: { MacPendingHeader(charges: data.pending) }
                        Section { ForEach(rows) { TableRow($0) } } header: { Text("Posted").fontWeight(.semibold) }
                    }
                }
                .tableStyle(.inset(alternatesRowBackgrounds: false))
                .environment(\.defaultMinListRowHeight, 32)
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: Int.self) { rowMenu($0.filter { $0 > 0 }) } primaryAction: { ids in
                    if let id = ids.first(where: { $0 > 0 }) { openTransaction(id) }
                }
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    @TableColumnBuilder<Transaction, KeyPathComparator<Transaction>>
    private func columns(_ balances: [Int: Double]) -> some TableColumnContent<Transaction, KeyPathComparator<Transaction>> {
        TableColumn("Date", value: \.date) { row in
            Text(row.day.formatted(.dateTime.month(.abbreviated).day())).foregroundStyle(.secondary)
        }
        .width(min: 70, ideal: 80)
        TableColumn("Payee", value: \.title) { row in
            Text(row.title).fontWeight(.medium).lineLimit(1).foregroundStyle(row.id < 0 ? Theme.secondary : Theme.text)
        }
        TableColumn("Category") { row in
            if row.id < 0 {
                Label("Pending", systemImage: "clock").font(.caption).foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .overlay(Capsule().strokeBorder(Theme.cardBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                    .help("Pending: not in the balance yet")
            } else {
                CategoryPill(transaction: row)
            }
        }
        .width(min: 110, ideal: 170)
        TableColumn("Amount", value: \.amount) { row in
            Text(MoneyText.format(row.amount, currency: row.currency)).fontWeight(.semibold).monospacedDigit()
                .foregroundStyle(row.id < 0 ? AnyShapeStyle(Theme.secondary)
                    : row.amount > 0 ? AnyShapeStyle(Theme.positive) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .width(min: 90, ideal: 110)
        // Numeric alignment puts the header over the right-aligned figures too.
        .alignment(.numeric)
        TableColumn("Balance") { row in
            Text(balances[row.id].map { MoneyText.format($0, currency: currency) } ?? "")
                .foregroundStyle(.secondary).monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .width(min: 100, ideal: 120)
        .alignment(.numeric)
    }

    // MARK: Panel

    private var panel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let check = data.check {
                    BalanceCheckCard(check: check, currency: currency) { page.importing = true }
                }
                details
                if let account = data.account { imports(account) }
                spending
            }
            .padding(18)
        }
    }

    private var details: some View {
        section("Details") {
            ForEach(WealthModel.details(data.balance, account: data.account), id: \.label) { label, value in
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Text(label).foregroundStyle(Theme.secondary).frame(width: 80, alignment: .leading)
                    Text(value).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 7)
            }
        }
    }

    /// The import settings can only be changed on the website, so they show as label and value, like the details, with
    /// a link to the edit sheet, which says so. A bare "Review imports by hand" read like a switch with no control.
    private func imports(_ account: Account) -> some View {
        let modes = ["auto": "Auto-approve", "approve": "Approve each", "manual": "Review by hand"]
        let mappings = ["confirm": "Confirm each time", "auto": "Automatic"]
        let rows = [("Mode", account.mode.flatMap { modes[$0] }), ("CSV mapping", account.csvMappingMode.flatMap { mappings[$0] })]
        return section("Imports") {
            ForEach(rows, id: \.0) { label, value in
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Text(label).foregroundStyle(Theme.secondary).frame(width: 90, alignment: .leading)
                    Text(value ?? "Not set").foregroundStyle(value == nil ? Theme.secondary : Theme.text)
                }
                .padding(.vertical, 7)
            }
            Divider()
            Button("Account settings") { page.edit() }.buttonStyle(.link).padding(.vertical, 7)
        }
    }

    /// This month's spending on the account by category, the four largest.
    private var spending: some View {
        let totals = WealthModel.topSpending(data.rows, today: data.today)
        let top = max(totals.first?.total ?? 1, 1)
        return section("Where it goes this month") {
            if totals.isEmpty { Text("No spending this month.").foregroundStyle(Theme.secondary) }
            ForEach(totals, id: \.name) { item in
                VStack(spacing: 4) {
                    HStack {
                        Text(item.name).lineLimit(1)
                        Spacer()
                        Text(item.total.wholeMoney(currency)).fontWeight(.semibold).monospacedDigit()
                    }
                    ProgressLine(value: item.total / top, color: Theme.spendBar, height: 4)
                }
                .padding(.top, 6)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// The same card as the bank check above it.
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.headline).padding(.bottom, 6)
                content()
            }
        }
    }
}
#endif
