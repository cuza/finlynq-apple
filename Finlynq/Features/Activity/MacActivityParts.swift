#if os(macOS)
import SwiftUI

/// The bar under Mac Activity's toolbar (MacActivity.dc.html, MacCalendar.dc.html): the month stepper, account and
/// category popups, and a note on the right (the sort order, or the calendar month's totals). The category popup also
/// filters to rows that need a category.
struct MacActivityBar: View {
    @Environment(Session.self) private var session
    @Bindable var store: ActivityStore
    let detail: String

    /// Category popup tag for "Needs a category".
    private static let uncategorized = -1

    var body: some View {
        HStack(spacing: 8) {
            // The New list covers every month.
            if store.mode != .new { stepper }
            Menu {
                Picker("Account", selection: $store.accountId) {
                    Text("All accounts").tag(Int?.none)
                    Divider()
                    ForEach(session.accounts.filter { !$0.archived }) { Text($0.displayName).tag(Int?.some($0.id)) }
                }
                .pickerStyle(.inline)
            } label: { MacPopupLabel(text: session.accounts.first { $0.id == store.accountId }?.displayName ?? "All accounts") }
            .fixedSize()
            Menu {
                Picker("Category", selection: category) {
                    Text("All categories").tag(Int?.none)
                    Text("Needs a category").tag(Int?.some(Self.uncategorized))
                    Divider()
                    ForEach(session.categories) { Text($0.displayName).tag(Int?.some($0.id)) }
                }
                .pickerStyle(.inline)
            } label: { MacPopupLabel(text: categoryTitle) }
            .fixedSize()
            Spacer(minLength: 12)
            Text(detail).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.head)
        }
        .labelsHidden()
        .plainMenu()
        .font(.system(size: 13))
        .padding(.horizontal, 20).frame(height: 40)
        .background(Theme.card)
        .overlay(alignment: .bottom) { Divider() }
    }

    /// ‹ November 2026 ›: the month in the middle is a menu of recent months. No months after this one.
    private var stepper: some View {
        let latest = ActivityStore.recentMonths()[0]
        return HStack(spacing: 0) {
            Button { store.monthFilter = MonthStepper.step(store.month, by: -1) } label: { chevron("chevron.left") }
                .accessibilityLabel("Previous month")
            Divider()
            Menu {
                Picker("Month", selection: $store.monthFilter) {
                    if !store.search.isEmpty { Text("Past year").tag(Date?.none) }
                    ForEach(ActivityStore.recentMonths(), id: \.self) { Text(ActivityStore.monthName($0)).tag(Date?.some($0)) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(store.monthFilter == nil ? store.monthTitle : ActivityStore.monthName(store.month))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text).padding(.horizontal, 10).frame(height: 26).contentShape(Rectangle())
            }
            .fixedSize()
            Divider()
            Button { store.monthFilter = MonthStepper.step(store.month, by: 1) } label: { chevron("chevron.right") }
                .accessibilityLabel("Next month")
                .disabled(store.month >= latest)
        }
        .frame(height: 26)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.hairline))
        .fixedSize()
    }

    private func chevron(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.secondary)
            .frame(width: 26, height: 26).contentShape(Rectangle())
    }

    private var categoryTitle: String {
        if store.uncategorizedOnly { return "Needs a category" }
        return session.categories.first { $0.id == store.categoryId }?.displayName ?? "All categories"
    }

    private var category: Binding<Int?> {
        Binding(
            get: { store.uncategorizedOnly ? Self.uncategorized : store.categoryId },
            set: {
                store.uncategorizedOnly = $0 == Self.uncategorized
                store.categoryId = $0 == Self.uncategorized ? nil : $0
            }
        )
    }
}

/// The selected transaction in the window's inspector.
struct ActivityInspector: View {
    @Environment(Session.self) private var session
    let store: ActivityStore

    var body: some View {
        if let transaction = store.rows.first(where: { $0.id == store.selected }) {
            TransactionDetailView(transaction: transaction, layout: .inspector, embedded: true) { Task { await store.load(session) } }
                .id(transaction.id)
                .safeAreaInset(edge: .bottom) { if store.mode == .new { reviewFooter(transaction) } }
        } else {
            EmptyState(title: "Select a transaction", message: "Click a row to see its details.", symbol: "list.bullet")
        }
    }

    /// In the New list (MacActivityNew.dc.html): Mark Reviewed, and when and how the row arrived.
    private func reviewFooter(_ transaction: Transaction) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { Task { await store.markReviewed(ids: [transaction.id], session: session) } } label: {
                Label("Mark Reviewed", systemImage: "checkmark").fontWeight(.medium).foregroundStyle(Theme.positive)
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            if let note = Self.arrivalNote(transaction) {
                Text(note).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
        }
        .padding(.horizontal, 18).padding(.bottom, 14)
        .background(Theme.toolbar)
    }

    /// "Arrived Nov 2 by bank feed".
    static func arrivalNote(_ transaction: Transaction) -> String? {
        guard let day = transaction.arrivalDay else { return nil }
        let how = ["connector": " by bank feed", "import": " from an import", "auto_rule": " by a rule"][transaction.source ?? ""] ?? ""
        return "Arrived " + day.formatted(.dateTime.month(.abbreviated).day()) + how
    }
}

/// The inspector while several rows are selected (MacActivity.dc.html): their count, payees, dates and total, and
/// the fields that change them all at once. Tags are added to each row's own tags.
struct ActivityBulkInspector: View {
    @Environment(Session.self) private var session
    let store: ActivityStore
    let rows: [Transaction]
    let delete: () -> Void
    @State private var tags = ""

    var body: some View {
        let total = Self.total(rows, rates: store.rates, currency: session.currency)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(rows.count) transactions").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                Text(subtitle).foregroundStyle(Theme.secondary).lineLimit(2)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(total.native).font(.system(size: 22, weight: .bold)).monospacedDigit().foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                if let converted = total.converted { Text(converted).foregroundStyle(Theme.secondary).monospacedDigit() }
            }
            VStack(spacing: 0) {
                field("Category") {
                    Picker("Category", selection: common(\.categoryId) { .init(categoryId: $0) }) {
                        Text("Mixed").tag(Int?.none)
                        ForEach(session.categories) { Text($0.displayName).tag(Int?.some($0.id)) }
                    }
                }
                Divider()
                field("Account") {
                    Picker("Account", selection: common(\.accountId) { .init(accountId: $0) }) {
                        Text("Mixed").tag(Int?.none)
                        ForEach(session.accounts.filter { !$0.archived }) { Text($0.displayName).tag(Int?.some($0.id)) }
                    }
                }
                Divider()
                field("Tags") {
                    TextField(rows.count == 2 ? "Add to both" : "Add to all", text: $tags).textFieldStyle(.roundedBorder)
                        .onSubmit(addTags)
                }
                Divider()
                field("Date") { Text(dates).foregroundStyle(Theme.text) }
            }
            .labelsHidden()
            .padding(.horizontal, 12)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.cardBorder))
            Text("Changes apply to every selected row. \u{2318}-click adds or removes a row, \u{21E7}-click selects a range, "
                + "\u{2318}A selects all. Right-click the selection for the same actions.")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
            Button(role: .destructive, action: delete) {
                Text("Delete \(rows.count) Transactions\u{2026}").foregroundStyle(Theme.negative).frame(maxWidth: .infinity)
            }
            .controlSize(.large)
        }
        .font(.system(size: 13))
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func field(_ label: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 10) {
            Text(label).foregroundStyle(Theme.secondary).frame(width: 70, alignment: .leading)
            control().frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 36)
    }

    /// A popup's value: the rows' shared one, or nil ("Mixed"). Picking a value applies it to every row.
    private func common(_ key: KeyPath<Transaction, Int?>, _ change: @escaping (Int) -> TransactionChanges) -> Binding<Int?> {
        Binding {
            ActivityModel.common(rows, key)
        } set: { value in
            guard let value else { return }
            let ids = rows.map(\.id)
            Task { await store.change(ids: ids, change(value), session: session) }
        }
    }

    /// "Metro, Loblaws · Nov 1 to Nov 4".
    private var subtitle: String {
        var names: [String] = []
        for row in rows where !names.contains(row.title) { names.append(row.title) }
        let shown = names.prefix(2).joined(separator: ", ") + (names.count > 2 ? " and \(names.count - 2) more" : "")
        return shown + " \u{00B7} " + dates
    }

    private var dates: String {
        let days = rows.map(\.day)
        guard let first = days.min(), let last = days.max() else { return "" }
        let format = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return first == last ? first.formatted(format) : "\(first.formatted(format)) to \(last.formatted(format))"
    }

    /// Adds the typed tags to each row's own, then clears the field.
    private func addTags() {
        let text = tags
        guard !ActivityStore.tagChanges(adding: text, to: rows).isEmpty else { return }
        tags = ""
        Task { await store.addTags(text, to: rows, session: session) }
    }

    /// The rows' sum in their own currency, with the display-currency figure beside it ("≈ ₹19,534 in INR"). Rows in
    /// several currencies add up in the display currency only.
    static func total(_ rows: [Transaction], rates: ActivityModel.Rates, currency: String) -> (native: String, converted: String?) {
        let converted = rows.compactMap { row in rates[row.currency].map { row.amount * $0 } }.reduce(0, +)
        let currencies = Set(rows.map(\.currency))
        guard currencies.count == 1, let code = currencies.first else {
            return ("\u{2248} " + MoneyText.format(converted, currency: currency), nil)
        }
        let sum = rows.reduce(0) { $0 + $1.amount }
        let note = code == currency || rates[code] == nil
            ? nil : "\u{2248} " + MoneyText.format(converted, currency: currency, cents: false) + " in \(currency)"
        return (MoneyText.format(sum, currency: code), note)
    }
}
#endif
