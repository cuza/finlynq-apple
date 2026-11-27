#if os(macOS)
import SwiftUI

/// MacBills.dc.html: what is due in the next 7 days leads, beside the next 30 days and the cost per month and year.
/// Under them, the bills due in the next 30 days in a sortable table, each in its own currency and the display
/// currency, and the recurring payments found in the ledger with a Track button. Right-click or double-click a bill
/// to edit or delete it.
struct MacBills: View {
    let page: BillsView
    let data: BillsView.Data
    @Environment(Session.self) private var session
    @Environment(\.presentEditor) private var present
    @State private var billSelection: String?
    @State private var billOrder = [KeyPathComparator(\Bill.date)]
    @State private var foundOrder = [KeyPathComparator(\RecurringSuggestion.count, order: .reverse)]
    @State private var pendingDelete: Subscription?
    @State private var deleteError: String?

    private var currency: String { page.currency }
    private static let calendar = Calendar(identifier: .gregorian)

    var body: some View {
        VStack(spacing: 14) {
            totals
            upcoming
            found
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .confirmationDialog(
            "Delete \(pendingDelete?.displayName ?? "this bill")?",
            isPresented: Binding { pendingDelete != nil } set: { if !$0 { pendingDelete = nil } }, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { if let bill = pendingDelete { Task { await delete(bill) } } }
        } message: {
            Text("Past transactions stay.")
        }
        .alert("Couldn't delete the bill", isPresented: Binding { deleteError != nil } set: { if !$0 { deleteError = nil } }) {
            Button("OK") {}
        } message: {
            Text(deleteError ?? "")
        }
    }

    private func delete(_ bill: Subscription) async {
        do {
            try await session.api.deleteSubscription(id: bill.id)
            await session.didSave()
        } catch {
            deleteError = error.localizedDescription
        }
    }

    /// Every bill and unpaid loan payment due in the next 30 days, soonest first.
    private var bills: [Bill] {
        let today = page.today
        guard let end = Self.calendar.date(byAdding: .day, value: 30, to: today) else { return [] }
        return BudgetModel.bills(data.subscriptions, budget: data.budget, loanPayers: data.loanPayers, from: today, through: end)
    }

    // MARK: Totals

    /// Loans with a payment planned this month. The Upcoming table lists their payments, so the totals count them.
    private var loans: [BudgetMonth.Debt] { (data.budget?.debt ?? []).filter { $0.planned > 0 } }

    /// Active bills and loans with a planned payment.
    private var trackedCount: Int { page.active(data).count + loans.count }

    private var totals: some View {
        let week = HomeModel.billsThisWeek(data.subscriptions, budget: data.budget, loanPayers: data.loanPayers, today: page.today)
        let monthly = page.perMonth(data) + loans.reduce(0) { $0 + $1.planned }
        let count = trackedCount
        let later = bills.count - week.count
        let month = page.today.formatted(.dateTime.month(.wide))
        return HStack(spacing: 12) {
            MacKPI(label: "Due in the next 7 days", value: week.reduce(0) { $0 + $1.amount }.wholeMoney(currency),
                   detail: "\(week.count) \(week.count == 1 ? "bill" : "bills")")
            MacKPI(label: "Next 30 days", value: page.next30Days(data).wholeMoney(currency),
                   detail: later > 0 ? "\(later) more after this week" : "Nothing else due in \(month)")
            MacKPI(label: "Per month", value: monthly.wholeMoney(currency),
                   detail: "\(count) tracked \(count == 1 ? "bill" : "bills")")
            MacKPI(label: "Per year", value: (monthly * 12).wholeMoney(currency), detail: "If nothing changes")
        }
    }

    // MARK: Upcoming

    private var upcoming: some View {
        let rows = bills.sorted(using: billOrder)
        return MacTableCard(title: "Upcoming", detail: "\(trackedCount) tracked \u{00B7} right-click a bill to edit or delete it") {
            Table(rows, selection: $billSelection, sortOrder: $billOrder) {
                TableColumn("Due", value: \.date) { bill in
                    Text(bill.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        + Text(" " + HomeModel.dueIn(bill.date, today: page.today)).foregroundStyle(.secondary)
                }
                .width(min: 140, ideal: 160)
                TableColumn("Bill", value: \.name) { bill in
                    let icon = Icons.bill(name: bill.name, category: bill.category, isLoan: bill.isLoan)
                    HStack(spacing: 8) {
                        IconTile(symbol: icon.symbol, tint: icon.tint, background: icon.tint.opacity(0.14), size: 22)
                        Text(bill.name).fontWeight(.semibold).lineLimit(1)
                    }
                }
                .width(min: 160, ideal: 260)
                TableColumn("Account") { bill in Text(bill.account ?? "").lineLimit(1) }
                    .width(min: 90, ideal: 130)
                TableColumn("Repeats") { bill in
                    Text(page.subscription(of: bill, in: data).map { AddBillSheet.frequencyLabel($0.frequency) } ?? "Monthly")
                }
                .width(min: 70, ideal: 90)
                TableColumn("Amount") { bill in
                    let native = page.subscription(of: bill, in: data)
                    Text(native.map { $0.amount.money($0.currency) } ?? bill.amount.money(currency)).fontWeight(.semibold).monospacedDigit()
                }
                .width(min: 80, ideal: 110).alignment(.numeric)
                TableColumn("In \(currency)", value: \.amount) { bill in
                    Text(bill.amount.wholeMoney(currency)).foregroundStyle(.secondary).monospacedDigit()
                }
                .width(min: 80, ideal: 100).alignment(.numeric)
            }
            .macCardTable()
            .frame(height: 32 + CGFloat(max(rows.count, 1)) * 36)
            .contextMenu(forSelectionType: String.self) { ids in
                if let bill = editable(ids) {
                    Button("Edit Bill\u{2026}") { present(.editBill(bill)) }
                    Divider()
                    Button("Delete Bill\u{2026}", role: .destructive) { pendingDelete = bill }
                }
            } primaryAction: { ids in
                if let bill = editable(ids) { present(.editBill(bill)) }
            }
            Divider()
            Text(rows.isEmpty ? "Nothing is due in the next 30 days." : "Nothing else is due in the next 30 days.")
                .foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
    }

    /// The subscription behind the selected row. Loan payments are edited on the loan's page, so they have none.
    private func editable(_ ids: Set<String>) -> Subscription? {
        bills.first { ids.contains($0.id) }.flatMap { page.subscription(of: $0, in: data) }
    }

    // MARK: Found

    @ViewBuilder
    private var found: some View {
        let rows = page.untracked(data).sorted(using: foundOrder)
        if data.suggestions == nil || !rows.isEmpty {
            MacTableCard(title: "Found in your transactions", detail: "Recurring payments you don't track yet") {
                if data.suggestions == nil {
                    InlineError(message: "Couldn't load recurring payments") { page.attempt += 1 }.padding(16)
                } else {
                    foundTable(rows)
                }
            }
        }
    }

    private func foundTable(_ rows: [RecurringSuggestion]) -> some View {
        Table(rows, sortOrder: $foundOrder) {
            TableColumn("Payee", value: \.payee) { suggestion in
                let category = session.categories.first { $0.id == suggestion.categoryId }?.displayName
                let icon = Icons.bill(name: suggestion.payee, category: category, isLoan: false)
                HStack(spacing: 8) {
                    IconTile(symbol: icon.symbol, tint: icon.tint, background: icon.tint.opacity(0.14), size: 22)
                    Text(suggestion.payee).fontWeight(.semibold).lineLimit(1)
                }
            }
            TableColumn("Repeats") { suggestion in Text(AddBillSheet.frequencyLabel(suggestion.frequency)) }
                .width(min: 70, ideal: 100)
            TableColumn("Typical amount") { suggestion in
                Text(abs(suggestion.avgAmount).money(suggestion.currency ?? currency)).fontWeight(.semibold).monospacedDigit()
            }
            .width(min: 90, ideal: 120).alignment(.numeric)
            TableColumn("Seen", value: \.count) { suggestion in
                Text("\(suggestion.count) times").foregroundStyle(.secondary).monospacedDigit()
            }
            .width(min: 70, ideal: 100).alignment(.numeric)
            TableColumn("") { suggestion in
                let busy = page.tracking.contains(suggestion.id)
                Button { Task { await page.track(suggestion) } } label: {
                    if busy { ProgressView().controlSize(.small) } else { Text("Track") }
                }
                .buttonStyle(.bordered)
                .disabled(busy)
                .accessibilityLabel("Track \(suggestion.payee)")
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(70)
        }
        .macCardTable()
    }
}

/// A card holding a Mac table: a bold title and a grey detail on one row over the table.
struct MacTableCard<Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).fontWeight(.bold)
                Spacer()
                if let detail { Text(detail).foregroundStyle(Theme.secondary).lineLimit(1) }
            }
            .padding(.horizontal, 16).frame(height: 40)
            content
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
    }
}

extension View {
    /// A Mac table on a card: inset rows without stripes, 36pt rows and the card's background.
    func macCardTable() -> some View {
        tableStyle(.inset(alternatesRowBackgrounds: false))
            .environment(\.defaultMinListRowHeight, 36)
            .scrollContentBackground(.hidden)
    }
}
#endif
